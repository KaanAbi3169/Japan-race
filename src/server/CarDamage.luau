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
local DamageTypes = require("@game/ReplicatedStorage/Redline/damage/Types")
local DriverState = require("@game/ReplicatedStorage/Redline/network/DriverState")
local Failure = require("@game/ReplicatedStorage/Redline/damage/Failure")
local ImpactAnalysis = require("@game/ReplicatedStorage/Redline/damage/ImpactAnalysis")
local ImpactReport = require("@game/ReplicatedStorage/Redline/network/ImpactReport")
local KerbContact = require("@game/ReplicatedStorage/Redline/roblox/KerbContact")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local Settings = require("@game/ReplicatedStorage/Redline/damage/Settings")
local SurfaceTags = require("@game/ReplicatedStorage/Redline/roblox/SurfaceTags")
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
	recentSpeed: number, -- m/s, decaying maximum of the observed speed
	_lastPosition: vector,
	_lastVelocity: vector,
	_rotation: CFrame, -- orientation before a loss of speed that is still unexplained
	_quietUntil: number,
	_sinceSend: number,
}
export type CarDamage = typeof(setmetatable({} :: Fields, CarDamage))

-- state: the damage the car already has. It is changed in place, so the owner of the table always sees it up to date.
function CarDamage.new(
	model: Model,
	root: BasePart,
	spec: PhysicsTypes.VehicleSpec,
	mode: Settings.Mode,
	state: DamageTypes.DamageState
): CarDamage
	local low, high = ChassisBuilder.extents(spec)
	model:SetAttribute(Protocol.ATTRIBUTE_DENTS, Codec.dentsToText(state.dents))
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
			recentSpeed = 0,
			_lastPosition = vector.zero,
			_lastVelocity = vector.zero,
			_rotation = root.CFrame.Rotation,
			_quietUntil = 0,
			_sinceSend = 0,
		} :: Fields,
		CarDamage
	)
end

--[[
	Applies all collisions that are complete at `now`. Only what was applied may explain a loss of
	speed, and only as much as such a hit can cost: claims alone hide nothing.
]]
local function applyImpacts(self: CarDamage, now: number)
	for _, impact in ImpactAnalysis.flush(self._merger, now) do
		local report = DamageModel.apply(self.state, self._profile, impact, self._settings)
		if report and impact.otherId then -- without id: inferred from the loss itself
			local a = report.analysis
			-- A car rolls over a kerb. Elsewhere friction adds to the push along the normal.
			local cost = if a.kerb
				then math.sqrt(2 * a.totalEnergy / self._profile.mass)
				else math.min(a.closingSpeed, 1.5 * a.deltaV + 3)
			local normal = self.root.CFrame:VectorToWorldSpace(Convert.toVector3(a.normal))
			ImpactReport.explain(self._watch, cost, Convert.toVector(normal))
		end
	end
end

-- Nobody reported this collision: assume a square hit on the face opposite to the push.
local function addHidden(self: CarDamage, speed: number, push: vector, now: number)
	local p = Convert.toVector(self._rotation:VectorToObjectSpace(Convert.toVector3(push)))
	-- Mainly along the car or mainly across it
	local normal = if math.abs(p.z) >= math.abs(p.x)
		then vector.create(0, 0, if p.z >= 0 then 1 else -1)
		else vector.create(if p.x >= 0 then 1 else -1, 0, 0)
	ImpactAnalysis.add(self._merger, {
		position = self._center - normal * self._halfSize,
		normal = normal,
		relativeVelocity = normal * -speed,
		otherMass = math.huge,
		otherMaterial = "wall",
		time = now,
	})
end

--[[
	Call BEFORE the server moves the car: its change of speed is no crash, but a crash just before
	it still counts, otherwise a quick reset would undo it.
]]
function CarDamage.placed(self: CarDamage, now: number)
	if now >= self._quietUntil then
		applyImpacts(self, math.huge)
		local loss, push = ImpactReport.settle(self._watch, Convert.meters(self.root.AssemblyLinearVelocity))
		if loss > 0 then
			addHidden(self, loss, push, now)
			applyImpacts(self, math.huge)
		end
	end
	self._merger = ImpactAnalysis.newMerger()
	ImpactReport.resetWatch(self._watch, vector.zero)
	self.recentSpeed = 0
	self._quietUntil = now + QUIET_AFTER_TELEPORT
end

--[[
	Before the workshop touches the car or it disappears: whatever has happened so far becomes damage at once.
	Unlike `placed` it starts no quiet time, so asking for it often hides nothing.
]]
function CarDamage.settle(self: CarDamage, now: number)
	if now < self._quietUntil then
		return
	end
	-- Outside the world (fell out, already removed) the part has no motion of its own any more.
	local here = self.root:IsDescendantOf(workspace)
	local velocity = if here then Convert.meters(self.root.AssemblyLinearVelocity) else self._lastVelocity
	applyImpacts(self, math.huge)
	local loss, push = ImpactReport.settle(self._watch, velocity)
	if loss > 0 then
		addHidden(self, loss, push, now)
		applyImpacts(self, math.huge)
	end
end

-- After a repair: from now on this table describes the car.
function CarDamage.adopt(self: CarDamage, state: DamageTypes.DamageState)
	self.state = state
end

function CarDamage.driverState(self: CarDamage, state: DriverState.DriverState)
	self._telemetry.rpm = state.rpm
	self._telemetry.engineTemperature = state.engineTemperature
end

-- Is there a kerb in the path of this wheel, up to `reach` ahead or (already passed) behind?
local function kerbInLane(self: CarDamage, wheel: number, normal: vector, reach: number): boolean
	local box = self._profile.wheels[wheel]
	local direction = vector.normalize(vector.create(normal.x, 0, normal.z))
	local width = math.max(0.1, 2 * vector.dot(box.half, vector.abs(vector.create(direction.z, 0, direction.x))) * 0.8)
	local frame = self.root.CFrame
		* CFrame.lookAlong(
			Convert.studs(vector.create(box.center.x, self._profile.groundY + 0.1, box.center.z)),
			Convert.toVector3(direction)
		)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { self.model }
	params.RespectCanCollide = true
	local size = Convert.studs(vector.create(width, 0.4, 2 * (reach + box.half.y)))
	for _, part in workspace:GetPartBoundsInBox(frame, size, params) do
		if part.Anchored and SurfaceTags.damageMaterial(part) == "kerb" then
			return true
		end
	end
	return false
end

-- nearbySpeed: highest recent speed of the cars around, they may have caused the contact.
function CarDamage.claim(self: CarDamage, payload: unknown, now: number, nearbySpeed: number)
	if now < self._quietUntil then
		return
	end
	local claim = ImpactReport.decode(payload)
	if not claim or not ImpactReport.onBody(claim, self._halfSize, self._center) then
		return
	end
	local speeds = self.recentSpeed + nearbySpeed
	claim = ImpactReport.limitSpeed(claim, speeds)

	local frame = self.root.CFrame
	local point = Convert.meters(frame:PointToWorldSpace(Convert.studs(claim.position)))
	local push = Convert.toVector(frame:VectorToWorldSpace(Convert.toVector3(claim.normal)))
	-- The server sees the car where it was a network delay ago or already bounced off.
	local reach = 1 + math.min(speeds * 0.15, 6)
	local obstacle = ContactProbe.find(self.model, point, push, reach)
	-- Without a surface that faces the push there is nothing to hit; a real loss of speed is found
	-- by the watch. Other cars move, so network delay may show them at a wrong angle.
	if not obstacle.measured and obstacle.material ~= "vehicle" then
		return
	end
	-- Mass, material and orientation as the server knows them, not as claimed
	local normal = Convert.toVector(frame:VectorToObjectSpace(Convert.toVector3(obstacle.normal)))
	if ImpactReport.isLate(self._watch, -vector.dot(claim.relativeVelocity, normal)) then
		return
	end
	local function add(position: vector, id: number)
		ImpactAnalysis.add(self._merger, {
			position = position,
			normal = normal,
			relativeVelocity = claim.relativeVelocity,
			otherMass = obstacle.mass,
			otherMaterial = obstacle.material,
			time = now,
			otherId = id,
		})
	end
	if obstacle.material == "kerb" then
		local contacts = KerbContact.perWheel(self._profile, claim.position, normal, function(wheel)
			return kerbInLane(self, wheel, normal, reach)
		end)
		for wheel, position in contacts do
			add(position, obstacle.id + wheel / 8) -- own id, otherwise they are merged again
		end
		if next(contacts) then
			return
		end
	end
	add(claim.position, obstacle.id)
end

-- Returns the encoded state when the driver needs an update.
function CarDamage.step(self: CarDamage, now: number, dt: number): buffer?
	local velocity = Convert.meters(self.root.AssemblyLinearVelocity)
	local position = Convert.meters(self.root.Position)
	local speed = vector.magnitude(velocity)
	if not (speed < math.huge) then
		return nil
	end
	local frozen = position == self._lastPosition and velocity == self._lastVelocity
	self._lastPosition, self._lastVelocity = position, velocity
	applyImpacts(self, now)
	if now < self._quietUntil then
		self.recentSpeed = speed
		ImpactReport.resetWatch(self._watch, velocity)
	else
		self.recentSpeed = math.max(speed, self.recentSpeed - 15 * dt)
		local hidden, push = ImpactReport.watch(self._watch, velocity, dt, frozen)
		if hidden and push then
			addHidden(self, hidden, push, now)
		end
	end
	if self._watch.loss == 0 then
		self._rotation = self.root.CFrame.Rotation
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
	-- An attribute reaches every client that has the car, also one that joins or drives up later.
	local dents = Codec.dentsToText(self.state.dents)
	if self.model:GetAttribute(Protocol.ATTRIBUTE_DENTS) ~= dents then
		self.model:SetAttribute(Protocol.ATTRIBUTE_DENTS, dents)
	end
	return encoded
end

return table.freeze(CarDamage)
