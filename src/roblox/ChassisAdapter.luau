--!strict
--[[
	Connects one Roblox assembly with the pure vehicle simulation. Runs on the peer that owns the
	car. Per physics frame:
	  before(dt)  RunService.PreSimulation  - cache body state, Vehicle.step, set force + torque
	  after()     RunService.PostSimulation - compare the real motion with the free-motion
	              prediction; the difference is a collision
	The state cached in `before` is what the damage model needs: velocities BEFORE the solver
	resolved the contact.
]]
local CollectionService = game:GetService("CollectionService")
local ChassisBuilder = require("./ChassisBuilder")
local ContactProbe = require("./ContactProbe")
local Convert = require("./Convert")
local DamageTypes = require("../damage/Types")
local GroundQuery = require("./GroundQuery")
local ImpactEstimator = require("./ImpactEstimator")
local PhysicsTypes = require("../physics/Types")
local Players = game:GetService("Players")
local Protocol = require("../network/Protocol")
local Signal = require("../core/Signal")
local Vehicle = require("../physics/Vehicle")
local Weather = require("../world/Weather")
local World = require("../world/World")

local ChassisAdapter = {}
ChassisAdapter.__index = ChassisAdapter

type Fields = {
	model: Model,
	root: BasePart,
	spec: PhysicsTypes.VehicleSpec,
	sim: Vehicle.Sim,
	controls: PhysicsTypes.Controls,
	env: PhysicsTypes.Environment,
	weather: Weather.State?, -- nil = dry
	exposure: number, -- share of the rain that reaches the road here
	impacts: Signal.Signal<DamageTypes.Impact>, -- body frame, SI; pre-collision velocity
	body: PhysicsTypes.BodyState, -- state before the current physics step
	simulating: boolean, -- false while the car is anchored or gone, or physics is paused
	_force: VectorForce,
	_torque: Torque,
	_query: GroundQuery.Query,
	_halfSize: vector,
	_center: vector,
	_predicted: vector?,
	_predictedSpin: vector,
	_stepDt: number,
	_quietUntil: number,
	_others: ContactProbe.Motions, -- motion of all other cars before the step
	loose: { BasePart }, -- further bodies whose motion before the step counts in a crash
}
export type ChassisAdapter = typeof(setmetatable({} :: Fields, ChassisAdapter))

local function readBody(root: BasePart, out: PhysicsTypes.BodyState)
	local frame = root.CFrame
	out.position = Convert.meters(frame.Position)
	out.right = Convert.toVector(frame.XVector)
	out.up = Convert.toVector(frame.YVector)
	out.back = Convert.toVector(frame.ZVector)
	out.velocity = Convert.meters(root.AssemblyLinearVelocity)
	out.angularVelocity = Convert.toVector(root.AssemblyAngularVelocity)
end

local function toBody(body: PhysicsTypes.BodyState, v: vector): vector
	return vector.create(vector.dot(v, body.right), vector.dot(v, body.up), vector.dot(v, body.back))
end

local function toWorld(body: PhysicsTypes.BodyState, v: vector): vector
	return body.right * v.x + body.up * v.y + body.back * v.z
end

function ChassisAdapter.new(
	model: Model,
	spec: PhysicsTypes.VehicleSpec,
	refine: World.Refine?,
	onError: (message: string) -> ()
): ChassisAdapter
	local root = model.PrimaryPart
	assert(root, "car model has no root part")
	local force = root:FindFirstChild(ChassisBuilder.FORCE)
	local torque = root:FindFirstChild(ChassisBuilder.TORQUE)
	assert(force and force:IsA("VectorForce") and torque and torque:IsA("Torque"), "car model has no actuators")

	-- Bounding box of the contact shell
	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, box in ChassisBuilder.shell(spec) do
		low = vector.min(low, box.center - box.size / 2)
		high = vector.max(high, box.center + box.size / 2)
	end
	local env = Vehicle.defaultEnvironment()
	local self = setmetatable(
		{
			model = model,
			root = root,
			spec = spec,
			sim = Vehicle.new(spec, env),
			controls = Vehicle.neutralControls(),
			env = env,
			weather = nil,
			exposure = 1,
			impacts = Signal.new(onError) :: Signal.Signal<DamageTypes.Impact>,
			body = {
				position = vector.zero,
				right = vector.create(1, 0, 0),
				up = vector.create(0, 1, 0),
				back = vector.create(0, 0, 1),
				velocity = vector.zero,
				angularVelocity = vector.zero,
			},
			simulating = false,
			_force = force,
			_torque = torque,
			_query = GroundQuery.new({ model }, refine),
			_halfSize = (high - low) / 2,
			_center = (high + low) / 2,
			_predicted = nil,
			_predictedSpin = vector.zero,
			_stepDt = 1 / 60,
			_quietUntil = 0,
			_others = {},
			loose = {},
		} :: Fields,
		ChassisAdapter
	)
	readBody(root, self.body)
	return self
end

-- After a teleport or a change of owner: no old wheel speeds, no phantom impact.
function ChassisAdapter.reset(self: ChassisAdapter)
	Vehicle.resetTransients(self.sim)
	-- The next frame may be drawn before the next step: the instruments must not show the old values.
	local telemetry = self.sim.telemetry
	telemetry.speed, telemetry.boost = 0, 0
	telemetry.rpm = self.sim.spec.engine.idleRpm
	self._predicted = nil
	self._quietUntil = os.clock() + 0.5
	self._force.Force = Vector3.zero
	self._torque.Torque = Vector3.zero
end

-- The pose now, for a driver who decides before the step
function ChassisAdapter.read(self: ChassisAdapter)
	readBody(self.root, self.body)
end

function ChassisAdapter.before(self: ChassisAdapter, dt: number)
	local root = self.root
	self._predicted = nil
	-- The engine offers no documented way to ask "do I simulate this part?". Without ownership the
	-- forces set here have no effect. A streaming pause stops the body, so the engine stops too.
	local player = Players.LocalPlayer
	self.simulating = root.Parent ~= nil and not root.Anchored and not (player and player.GameplayPaused)
	if not self.simulating or dt <= 0 then
		self._force.Force = Vector3.zero
		self._torque.Torque = Vector3.zero
		return
	end
	local body = self.body
	readBody(root, body)
	local standing = self._query.takeWater()
	if self.weather then
		Weather.apply(self.weather, self.exposure, standing, self.env)
	else
		self.env.waterDepth = standing
	end
	local force, torque = Vehicle.step(self.sim, body, self.controls, self._query.cast, self.env, dt)
	self._force.Force = Convert.force(force)
	self._torque.Torque = Convert.torque(torque)

	table.clear(self._others)
	local function note(other: BasePart)
		self._others[other] = {
			position = Convert.meters(other.Position),
			velocity = Convert.meters(other.AssemblyLinearVelocity),
			spin = Convert.toVector(other.AssemblyAngularVelocity),
		}
	end
	for _, other in CollectionService:GetTagged(Protocol.CAR_TAG) do
		local otherRoot = other ~= self.model and other:IsA("Model") and other.PrimaryPart
		if otherRoot then
			note(otherRoot)
		end
	end
	for _, other in self.loose do
		note(other)
	end

	self._stepDt = dt
	self._predicted, self._predictedSpin = ImpactEstimator.predict(
		self.spec.mass,
		self.spec.inertia,
		self.env.gravity,
		body.velocity,
		toBody(body, body.angularVelocity),
		force,
		toBody(body, torque),
		dt
	)
end

function ChassisAdapter.after(self: ChassisAdapter)
	local predicted = self._predicted
	if not predicted or os.clock() < self._quietUntil then
		return
	end
	local root, body = self.root, self.body
	local delta = Convert.meters(root.AssemblyLinearVelocity) - predicted
	-- Resting contact produces about g*dt per frame; a hit must exceed that clearly.
	if vector.magnitude(delta) < 0.25 + 1.5 * self.env.gravity * self._stepDt then
		return
	end
	local spin = toBody(body, Convert.toVector(root.AssemblyAngularVelocity)) - self._predictedSpin
	local contact = ImpactEstimator.estimate(
		self.spec.mass,
		self.spec.inertia,
		self._halfSize,
		self._center,
		toBody(body, delta),
		spin
	)
	if not contact then
		return
	end
	local point = body.position + toWorld(body, contact.position)
	-- The car moved while the solver worked: search around the contact at both poses.
	local reach = 0.5 + vector.magnitude(body.velocity) * self._stepDt
	local obstacle = ContactProbe.find(self.model, point, toWorld(body, contact.normal), reach, self._others)
	local arm = toWorld(body, contact.position)
	local velocity = body.velocity + vector.cross(body.angularVelocity, arm) - obstacle.velocity
	self.impacts:emit({
		position = contact.position,
		normal = toBody(body, obstacle.normal),
		relativeVelocity = toBody(body, velocity),
		otherMass = obstacle.mass,
		otherMaterial = obstacle.material,
		time = os.clock(),
		otherId = obstacle.id,
	})
end

return table.freeze(ChassisAdapter)
