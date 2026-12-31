--!strict
--[[
	Everything the damage model needs to know about a car, derived once from its VehicleSpec:
	mass properties, zone boxes in the body frame, wheel positions and engine limits.
	VehicleSpec has no body origin, so overhangs are assumed equal front and rear.
]]
local DamageTypes = require("./Types")
local Mathx = require("../physics/Mathx")
local PhysicsTypes = require("../physics/Types")

export type EngineBay = "front" | "mid" | "rear"
export type Options = { engineBay: EngineBay? } -- overrides spec.enginePosition

export type Box = { center: vector, half: vector }

export type Profile = {
	mass: number,
	inertia: vector,
	halfWidth: number,
	halfLength: number,
	centerZ: number, -- body-frame z of the middle of the car
	groundY: number,
	height: number,
	zones: { Box }, -- indexed like DamageTypes.ZONES
	wheels: { Box },
	engineBay: EngineBay,
	forcedInduction: boolean,
	electric: boolean,
	overheatTemperature: number,
	limiterRpm: number,
	-- Origin of the mesh frame (ground, midway between the axles) expressed in the body frame:
	-- bodyPoint = meshPoint + meshOrigin
	meshOrigin: vector,
}

local Profile = {}

local function box(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number): Box
	return {
		center = vector.create((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2),
		half = vector.create((x1 - x0) / 2, (y1 - y0) / 2, (z1 - z0) / 2),
	}
end

function Profile.fromSpec(spec: PhysicsTypes.VehicleSpec, options: Options?): Profile
	for name, value in
		{
			mass = spec.mass,
			length = spec.length,
			width = spec.width,
			height = spec.height,
			wheelbase = spec.wheelbase,
			inertiaX = spec.inertia.x,
			inertiaY = spec.inertia.y,
			inertiaZ = spec.inertia.z,
		} :: { [string]: number }
	do
		if not (value > 0 and Mathx.finite(value)) then
			error(`vehicle "{spec.id}": {name} must be positive for a damage profile`, 2)
		end
	end
	local toFront = spec.wheelbase * (1 - spec.frontWeight)
	local toRear = spec.wheelbase * spec.frontWeight
	local middle = (toRear - toFront) / 2
	local w, h, l = spec.width / 2, spec.height, spec.length
	local g = -spec.cgHeight
	local front, rear = middle - l / 2, middle + l / 2

	local low, belt = g + 0.12 * h, g + 0.58 * h -- load-carrying structure
	local third = w / 3
	local cabinFront, cabinRear = front + 0.25 * l, rear - 0.22 * l
	local Z = DamageTypes.Zone
	local zones: { Box } = {}
	zones[Z.frontLeft] = box(-w, -third, low, belt, front, cabinFront)
	zones[Z.frontCenter] = box(-third, third, low, belt, front, cabinFront)
	zones[Z.frontRight] = box(third, w, low, belt, front, cabinFront)
	zones[Z.rearLeft] = box(-w, -third, low, belt, cabinRear, rear)
	zones[Z.rearCenter] = box(-third, third, low, belt, cabinRear, rear)
	zones[Z.rearRight] = box(third, w, low, belt, cabinRear, rear)
	zones[Z.sideLeft] = box(-w, -0.6 * w, low, belt, cabinFront, cabinRear)
	zones[Z.sideRight] = box(0.6 * w, w, low, belt, cabinFront, cabinRear)
	zones[Z.roof] = box(-0.75 * w, 0.75 * w, g + 0.85 * h, g + h, middle - 0.12 * l, middle + 0.22 * l)
	zones[Z.hood] = box(-0.8 * w, 0.8 * w, g + 0.5 * h, g + 0.7 * h, front + 0.03 * l, front + 0.3 * l)
	zones[Z.trunk] = box(-0.8 * w, 0.8 * w, g + 0.55 * h, g + 0.75 * h, rear - 0.2 * l, rear)
	zones[Z.doorLeft] = box(-w, -0.8 * w, low, g + 0.7 * h, front + 0.32 * l, front + 0.62 * l)
	zones[Z.doorRight] = box(0.8 * w, w, low, g + 0.7 * h, front + 0.32 * l, front + 0.62 * l)
	zones[Z.fenderFrontLeft] = box(-w, -0.8 * w, g + 0.2 * h, g + 0.65 * h, front + 0.03 * l, front + 0.32 * l)
	zones[Z.fenderFrontRight] = box(0.8 * w, w, g + 0.2 * h, g + 0.65 * h, front + 0.03 * l, front + 0.32 * l)
	zones[Z.fenderRearLeft] = box(-w, -0.8 * w, g + 0.2 * h, g + 0.7 * h, rear - 0.36 * l, rear - 0.03 * l)
	zones[Z.fenderRearRight] = box(0.8 * w, w, g + 0.2 * h, g + 0.7 * h, rear - 0.36 * l, rear - 0.03 * l)
	zones[Z.bumperFront] = box(-w, w, low, g + 0.45 * h, front, front + 0.06 * l)
	zones[Z.bumperRear] = box(-w, w, low, g + 0.5 * h, rear - 0.06 * l, rear)
	zones[Z.underbody] = box(-0.9 * w, 0.9 * w, g + 0.08 * h, g + 0.18 * h, front, rear)

	local wheels: { Box } = {}
	for i = 1, 4 do
		local isFront = i <= 2
		local tire = if isFront then spec.frontTire else spec.rearTire
		local track = if isFront then spec.trackFront else spec.trackRear
		wheels[i] = {
			center = vector.create(
				(if i % 2 == 1 then -1 else 1) * track / 2,
				g + tire.radius,
				if isFront then -toFront else toRear
			),
			half = vector.create(tire.width / 2, tire.radius, tire.radius),
		}
	end

	return {
		mass = spec.mass,
		inertia = spec.inertia,
		halfWidth = w,
		halfLength = l / 2,
		centerZ = middle,
		groundY = g,
		height = h,
		zones = zones,
		wheels = wheels,
		engineBay = if options and options.engineBay then options.engineBay else spec.enginePosition or "front",
		forcedInduction = spec.engine.aspiration == "turbo" or spec.engine.aspiration == "supercharged",
		electric = spec.engine.aspiration == "electric",
		overheatTemperature = spec.engine.overheatTemperature,
		limiterRpm = spec.engine.limiterRpm,
		meshOrigin = vector.create(0, g, middle),
	}
end

return table.freeze(Profile)
