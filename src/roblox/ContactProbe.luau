--!strict
--[[
	Identifies what a car touched at a world point (SI). Runs on the client to compute relative
	velocities and again on the server, which trusts only its own answer for the obstacle's mass,
	material and surface normal.
]]
local Convert = require("./Convert")
local DamageTypes = require("../damage/Types")
local ImpactAnalysis = require("../damage/ImpactAnalysis")
local Protocol = require("../network/Protocol")
local SurfaceTags = require("./SurfaceTags")
local Units = require("../shared/Units")
local VehicleSpecs = require("./VehicleSpecs")

local ContactProbe = {}

export type Motion = { position: vector, velocity: vector, spin: vector }
export type Motions = { [BasePart]: Motion }

export type Obstacle = {
	material: DamageTypes.Material,
	mass: number, -- kg, EFFECTIVE mass at the contact along the normal; math.huge = static
	normal: vector, -- world, real surface normal, pointing to the car
	velocity: vector, -- world, at the contact
	id: number, -- stable while the contact lasts
	-- false: nothing is there or its surface does not face the push; `normal` is then only the
	-- given push and the server must not rely on it.
	measured: boolean,
}

local ids: { [Instance]: number } = setmetatable({}, { __mode = "k" }) :: any
local materialIds: { [string]: number } = {}
local nextId = 0

local function newId(): number
	nextId += 1
	return nextId
end

local function idOf(instance: Instance): number
	local id = ids[instance] or newId()
	ids[instance] = id
	return id
end

-- Rails, kerbs and roads consist of many parts: sliding along them is one contact.
local function idOfMaterial(material: string): number
	local id = materialIds[material] or newId()
	materialIds[material] = id
	return id
end

-- Impulses contain friction, so their direction is not the surface normal: measure it.
local function surfaceNormal(part: BasePart, center: Vector3, push: Vector3, reach: number): vector?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { part }
	local hit = workspace:Raycast(center + push * reach, -push * (2 * reach), params)
	if not hit then
		-- The push line passes the part: aim at its nearest point instead.
		local start = center + push * reach
		local aim = part:GetClosestPointOnSurface(center) - start
		if aim.Magnitude < 1e-3 then
			return nil
		end
		hit = workspace:Raycast(start, aim * 1.1, params)
	end
	-- Friction can tilt the push by about 45 degrees at most; anything else is another face.
	if hit and hit.Normal:Dot(push) > 0.5 then
		return Convert.toVector(hit.Normal)
	end
	return nil
end

-- contact: a point ON the body; metres beside it the lever arm would be far too long.
local function effectiveMass(root: BasePart, contact: Vector3, normal: vector): number
	local mass = math.max(root.AssemblyMass * Units.KG_PER_RMU, 0.1)
	local frame = root.CFrame
	local inertia: vector
	local model = root.Parent
	local id = model and model:GetAttribute(Protocol.ATTRIBUTE_VEHICLE)
	local spec = if type(id) == "string" then VehicleSpecs.get(id, "") else nil -- parts change little here
	if spec then
		mass, inertia = spec.mass, spec.inertia
	else
		-- Loose objects: solid box
		local s = Convert.meters(root.Size)
		inertia = vector.create(s.y ^ 2 + s.z ^ 2, s.x ^ 2 + s.z ^ 2, s.x ^ 2 + s.y ^ 2) * (mass / 12)
	end
	local arm = Convert.meters(frame:VectorToObjectSpace(contact - root.AssemblyCenterOfMass))
	local direction = Convert.toVector(frame:VectorToObjectSpace(Convert.toVector3(normal)))
	return ImpactAnalysis.contactMass(mass, inertia, arm, direction)
end

--[[
	push: unit direction in which the car was pushed. before: motion of other cars before the
	physics step (their current velocity already contains the collision).
]]
function ContactProbe.find(car: Model, point: vector, push: vector, radius: number, before: Motions?): Obstacle
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { car }
	params.RespectCanCollide = true
	params.MaxParts = 30
	local center = Convert.studs(point)
	local reach = radius * Units.STUDS_PER_METER
	local upright = push.y > 0.7
	local best: BasePart?, bestScore = nil, math.huge
	for _, part in workspace:GetPartBoundsInRadius(center, reach, params) do
		if not part:IsA("Terrain") then
			local distance = (part:GetClosestPointOnSurface(center) - center).Magnitude
			-- A horizontal push cannot come from the road below, and vice versa.
			local material = if part.Anchored then SurfaceTags.damageMaterial(part) else ""
			if (material == "ground" and not upright) or (upright and part.Anchored and material ~= "ground") then
				distance += if material == "kerb" then 0 else 10
			end
			if distance < bestScore then
				best, bestScore = part, distance
			end
		end
	end
	if not best then
		local material: DamageTypes.Material = if upright then "ground" else "wall"
		return {
			material = material,
			mass = math.huge,
			normal = push,
			velocity = vector.zero,
			id = idOfMaterial(material),
			measured = false,
		}
	end
	local surface = surfaceNormal(best, center, Convert.toVector3(push), reach)
	local normal = surface or push
	local material = SurfaceTags.damageMaterial(best)
	if best.Anchored then
		local shared = material == "ground" or material == "kerb" or material == "guardrail"
		return {
			material = material,
			mass = math.huge,
			normal = normal,
			velocity = vector.zero,
			id = if shared then idOfMaterial(material) else idOf(best),
			measured = surface ~= nil,
		}
	end
	local root = best.AssemblyRootPart or best
	local isCar = root.Parent ~= nil and root.Parent:GetAttribute(Protocol.ATTRIBUTE_VEHICLE) ~= nil
	local motion = before and before[root]
	local contact = best:GetClosestPointOnSurface(center)
	return {
		material = if isCar then "vehicle" else material,
		mass = effectiveMass(root, contact, normal),
		normal = normal,
		velocity = if motion
			then motion.velocity + vector.cross(motion.spin, Convert.meters(contact) - motion.position)
			else Convert.meters(best:GetVelocityAtPosition(contact)),
		id = idOf(root),
		measured = surface ~= nil,
	}
end

return table.freeze(ContactProbe)
