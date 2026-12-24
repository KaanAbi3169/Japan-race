--!strict
--[[
	Authoritative damage of one car. Input: claims from the owner's client (geometry only) and the
	server's own observation of the speed. Output: a DamageState that is replicated one way.
]]
local ChassisBuilder = require("@game/ReplicatedStorage/Redline/roblox/ChassisBuilder")
local Codec = require("@game/ReplicatedStorage/Redline/damage/Codec")
local ContactProbe = require("@game/ReplicatedStorage/Redline/roblox/ContactProbe")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local DamageModel = require("@game/ReplicatedStorage/Redline/damage/DamageModel")
local DamageProfile = require("@game/ReplicatedStorage/Redline/damage/Profile")
local DamageState = require("@game/ReplicatedStorage/Redline/damage/State")
local DamageTypes = require("@game/ReplicatedStorage/Redline/damage/Types")
local DriverState = require("@game/ReplicatedStorage/Redline/network/DriverState")
local Failure = require("@game/ReplicatedStorage/Redline/damage/Failure")
local ImpactAnalysis = require("@game/ReplicatedStorage/Redline/damage/ImpactAnalysis")
local ImpactReport = require("@game/ReplicatedStorage/Redline/network/ImpactReport")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Settings = require("@game/ReplicatedStorage/Redline/damage/Settings")
local Vehicle = require("@game/ReplicatedStorage/Redline/physics/Vehicle")

local CarDamage = {}
CarDamage.__index = CarDamage

local CODEC_INTERVAL = 0.2 -- s between replications while something changes
local QUIET_AFTER_TELEPORT = 1.5 -- s

type Fields = {
	model: Model,
	root: BasePart,
	state: DamageTypes.DamageState,
	encoded: buffer,
	_profile: DamageProfile.Profile,
	_settings: Settings.Settings,
	_merger: ImpactAnalysis.Merger,
	_watch: ImpactReport.SpeedWatch,
	_telemetry: PhysicsTypes.Telemetry, -- neutral except for the fields the client reports
	_halfSize: vector,
	_center: vector,
	_recentSpeed: number,
	_quietUntil: number,
	_sinceSend: number,
}
export type CarDamage = typeof(setmetatable({} :: Fields, CarDamage))

function CarDamage.new(model: Model, root: BasePart, spec: PhysicsTypes.VehicleSpec, mode: Settings.Mode): CarDamage
	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, box in ChassisBuilder.shell(spec) do
		low = vector.min(low, box.center - box.size / 2)
		high = vector.max(high, box.center + box.size / 2)
	end
	local state = DamageState.new()
	return setmetatable(
		{
			model = model,
			root = root,
			state = state,
			encoded = Codec.encode(state),
			_profile = DamageProfile.fromSpec(spec),
			_settings = Settings.get(mode),
			_merger = ImpactAnalysis.newMerger(),
			_watch = ImpactReport.newWatch(),
			_telemetry = Vehicle.new(spec).telemetry,
			_halfSize = (high - low) / 2,
			_center = (high + low) / 2,
			_recentSpeed = 0,
			_quietUntil = 0,
			_sinceSend = 0,
		} :: Fields,
		CarDamage
	)
end

-- The server teleported the car (its speed change is no crash).
function CarDamage.placed(self: CarDamage, now: number, repair: boolean)
	self._merger = ImpactAnalysis.newMerger()
	ImpactReport.resetWatch(self._watch, 0)
	self._recentSpeed = 0
	self._quietUntil = now + QUIET_AFTER_TELEPORT
	if repair then
		self.state = DamageState.new()
		self._telemetry.engineTemperature = 80
	end
end

function CarDamage.driverState(self: CarDamage, state: DriverState.DriverState)
	self._telemetry.rpm = state.rpm
	self._telemetry.engineTemperature = state.engineTemperature
end

local function addImpact(self: CarDamage, claim: ImpactReport.Claim, now: number)
	local frame = self.root.CFrame
	local point = Convert.meters(frame:PointToWorldSpace(Convert.studs(claim.position)))
	local normal = Convert.toVector(frame:VectorToWorldSpace(Convert.toVector3(claim.normal)))
	-- The server sees the car where it was a network delay ago or already bounced off.
	local reach = 1 + math.min(self._recentSpeed * 0.15, 6)
	local obstacle = ContactProbe.find(self.model, point, normal, reach)
	ImpactAnalysis.add(self._merger, {
		position = claim.position,
		-- Orientation of the surface as the server knows it, not as claimed
		normal = Convert.toVector(frame:VectorToObjectSpace(Convert.toVector3(obstacle.normal))),
		relativeVelocity = claim.relativeVelocity,
		otherMass = obstacle.mass,
		otherMaterial = obstacle.material,
		time = now,
		otherId = obstacle.id,
	})
end

function CarDamage.claim(self: CarDamage, payload: unknown, now: number)
	if now < self._quietUntil then
		return
	end
	local claim = ImpactReport.decode(payload)
	if not claim then
		return
	end
	-- Another car may approach as fast as this one.
	local bounded = ImpactReport.bound(claim, self._halfSize, self._center, self._recentSpeed * 2)
	if bounded then
		ImpactReport.explain(self._watch, bounded)
		addImpact(self, bounded, now)
	end
end

-- Returns the encoded state when clients need an update.
function CarDamage.step(self: CarDamage, now: number, dt: number): buffer?
	local velocity = Convert.meters(self.root.AssemblyLinearVelocity)
	local speed = vector.magnitude(velocity)
	if speed ~= speed then
		return nil
	end
	if now < self._quietUntil then
		self._recentSpeed = speed
		ImpactReport.resetWatch(self._watch, speed)
	else
		self._recentSpeed = math.max(speed, self._recentSpeed - 15 * dt)
		local hidden = ImpactReport.watch(self._watch, speed, dt)
		if hidden then
			-- Nobody reported this stop: assume a square hit on the leading face.
			local forward = self.root.CFrame.LookVector:Dot(self.root.AssemblyLinearVelocity) >= 0
			local sign = if forward then 1 else -1
			addImpact(self, {
				position = self._center - vector.create(0, 0, sign * self._halfSize.z),
				normal = vector.create(0, 0, sign),
				relativeVelocity = vector.create(0, 0, -sign * hidden),
			}, now)
		end
	end

	for _, impact in ImpactAnalysis.flush(self._merger, now) do
		DamageModel.apply(self.state, self._profile, impact, self._settings)
	end
	Failure.tick(self.state, self._telemetry, dt, self._profile, self._settings)

	self._sinceSend += dt
	if self._sinceSend < CODEC_INTERVAL then
		return nil
	end
	self._sinceSend = 0
	local encoded = Codec.encode(self.state)
	if buffer.tostring(encoded) == buffer.tostring(self.encoded) then
		return nil
	end
	self.encoded = encoded
	return encoded
end

return table.freeze(CarDamage)
