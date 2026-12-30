--!strict
--[[
	Physical car (server side). One invisible root box carries the complete mass and inertia and
	collides with nothing; massless shell boxes provide the contacts. The root is centred on the
	centre of mass, so `root.CFrame` IS the simulation's body frame.
]]
local Convert = require("./Convert")
local InertiaBox = require("./InertiaBox")
local PhysicsTypes = require("../physics/Types")
local Units = require("../shared/Units")

local ChassisBuilder = {}

export type ShellBox = { name: string, center: vector, size: vector, friction: number }

ChassisBuilder.ROOT = "Root"
ChassisBuilder.FORCE = "DriveForce"
ChassisBuilder.TORQUE = "DriveTorque"

-- Contact boxes in the body frame (m). The underside keeps clear of the road at full bump.
function ChassisBuilder.shell(spec: PhysicsTypes.VehicleSpec): { ShellBox }
	local ground = -spec.cgHeight
	local toFront = spec.wheelbase * (1 - spec.frontWeight)
	local toRear = spec.wheelbase * spec.frontWeight
	local middle = (toRear - toFront) / 2
	local half = spec.length / 2
	local clearance = math.clamp(spec.aero.referenceHeight, 0.08, 0.35)
	local belt = spec.height * 0.56
	local belly = spec.wheelbase * 0.62
	local w = spec.width * 0.97
	local track = math.min(spec.trackFront, spec.trackRear)

	local function box(
		name: string,
		width: number,
		y0: number,
		y1: number,
		z0: number,
		z1: number,
		friction: number
	): ShellBox
		return {
			name = name,
			center = vector.create(0, ground + (y0 + y1) / 2, (z0 + z1) / 2),
			size = vector.create(width, y1 - y0, z1 - z0),
			friction = friction,
		}
	end
	-- Nose and tail are higher so that ramps and kerbs reach the wheels first.
	local overhang = clearance + 0.1
	return {
		-- Between the wheels: a kerb has to reach the wheels before the underside, or the car snags on every joint of it.
		box("Floor", track - 0.12, clearance, overhang, middle - belly / 2, middle + belly / 2, 0.1),
		box("Belly", w, overhang, belt, middle - belly / 2, middle + belly / 2, 0.1),
		box("Nose", w * 0.96, overhang, belt, middle - half, middle - belly / 2, 0.1),
		box("Tail", w * 0.96, overhang, belt, middle + belly / 2, middle + half, 0.1),
		box("Cabin", spec.width * 0.76, belt, spec.height, middle - half * 0.35, middle + half * 0.6, 0.35),
	}
end

function ChassisBuilder.build(spec: PhysicsTypes.VehicleSpec): Model
	local size, density = InertiaBox.solve(spec.mass, spec.inertia)
	local model = Instance.new("Model")
	model.Name = spec.id

	local root = Instance.new("Part")
	root.Name = ChassisBuilder.ROOT
	root.Size = Convert.studs(size)
	-- kg/m^3 -> RMU/stud^3
	local rmuDensity = Units.kgToRmu(density) * Units.METERS_PER_STUD ^ 3
	root.CustomPhysicalProperties = PhysicalProperties.new(rmuDensity, 0, 0, 100, 100)
	root.RootPriority = 127
	root.Transparency = 1
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CastShadow = false
	root.EnableFluidForces = false
	root.Anchored = true
	root.Parent = model
	model.PrimaryPart = root

	local attachment = Instance.new("Attachment")
	attachment.Name = "CentreOfMass"
	attachment.Parent = root

	local force = Instance.new("VectorForce")
	force.Name = ChassisBuilder.FORCE
	force.Attachment0 = attachment
	force.ApplyAtCenterOfMass = true
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.Force = Vector3.zero
	force.Parent = root

	local torque = Instance.new("Torque")
	torque.Name = ChassisBuilder.TORQUE
	torque.Attachment0 = attachment
	torque.RelativeTo = Enum.ActuatorRelativeTo.World
	torque.Torque = Vector3.zero
	torque.Parent = root

	for _, box in ChassisBuilder.shell(spec) do
		local part = Instance.new("Part")
		part.Name = box.name
		part.Size = Convert.studs(box.size)
		part.CFrame = root.CFrame * CFrame.new(Convert.studs(box.center))
		-- frictionWeight 100: the slippery shell decides, whatever it touches.
		part.CustomPhysicalProperties = PhysicalProperties.new(0.01, box.friction, 0.05, 100, 1)
		part.Massless = true
		part.Transparency = 1
		part.CastShadow = false
		part.EnableFluidForces = false
		part.CanTouch = false
		part.Parent = model
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = part
		weld.Parent = part
	end
	return model
end

-- Deviations of the engine's mass properties from the spec, for the Studio self check.
function ChassisBuilder.verify(model: Model, spec: PhysicsTypes.VehicleSpec): { string }
	local problems = {}
	local root = model.PrimaryPart
	if not root then
		return { "no root part" }
	end
	local mass = root.AssemblyMass * Units.KG_PER_RMU
	if math.abs(mass - spec.mass) > spec.mass * 0.002 then
		table.insert(problems, `assembly mass {mass} kg, spec {spec.mass} kg`)
	end
	local offset = (root.AssemblyCenterOfMass - root.Position).Magnitude * Units.METERS_PER_STUD
	if offset > 0.002 then
		table.insert(problems, `centre of mass is {offset} m off the root`)
	end
	if root.AssemblyRootPart ~= root then
		table.insert(problems, "root part is not the assembly root")
	end
	if math.abs(workspace.Gravity - Units.ROBLOX_GRAVITY) > 0.01 then
		table.insert(problems, `workspace.Gravity is {workspace.Gravity}, expected {Units.ROBLOX_GRAVITY}`)
	end
	return problems
end

-- Root frame of a car standing on a level ground point.
function ChassisBuilder.restFrame(
	spec: PhysicsTypes.VehicleSpec,
	position: vector,
	heading: number,
	normal: vector?
): CFrame
	local up = normal or vector.create(0, 1, 0)
	local forward = vector.create(-math.sin(heading), 0, -math.cos(heading))
	local right = vector.normalize(vector.cross(forward, up))
	return Convert.frame(position + up * (spec.cgHeight + 0.02), right, up, vector.cross(right, up))
end

-- Corners of the shell in the frame of the body (centre of mass), m
function ChassisBuilder.extents(spec: PhysicsTypes.VehicleSpec): (vector, vector)
	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, box in ChassisBuilder.shell(spec) do
		low = vector.min(low, box.center - box.size / 2)
		high = vector.max(high, box.center + box.size / 2)
	end
	return low, high
end

return table.freeze(ChassisBuilder)
