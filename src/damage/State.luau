--!strict
-- Creation, copying, validation of DamageState and the bridge into the vehicle simulation.
local DamageTypes = require("./Types")
local PhysicsTypes = require("../physics/Types")
local Settings = require("./Settings")

type DamageState = DamageTypes.DamageState

local State = {}

local function filled(count: number, value: number): { number }
	return table.create(count, value)
end

function State.new(): DamageState
	local wheels: { DamageTypes.WheelDamage } = {}
	for i = 1, 4 do
		wheels[i] = { toe = 0, camber = 0, brake = 1, damper = 1, inflation = 1, leak = 0, attached = 1 }
	end
	return {
		version = DamageTypes.VERSION,
		zones = filled(#DamageTypes.ZONES, 0),
		glass = filled(#DamageTypes.GLASS, 0),
		lights = filled(#DamageTypes.LIGHTS, 0),
		mirrors = filled(#DamageTypes.MIRRORS, 0),
		parts = filled(#DamageTypes.PARTS, 0),
		scratches = filled(#DamageTypes.FACES, 0),
		health = filled(#DamageTypes.COMPONENTS, 1),
		wheels = wheels,
		coolant = 1,
		frame = 0,
		frameHistory = 0,
		dents = {},
	}
end

function State.clone(state: DamageState): DamageState
	local copy = table.clone(state)
	copy.zones = table.clone(state.zones)
	copy.glass = table.clone(state.glass)
	copy.lights = table.clone(state.lights)
	copy.mirrors = table.clone(state.mirrors)
	copy.parts = table.clone(state.parts)
	copy.scratches = table.clone(state.scratches)
	copy.health = table.clone(state.health)
	copy.wheels = {}
	for i, wheel in state.wheels do
		copy.wheels[i] = table.clone(wheel)
	end
	copy.dents = {}
	for i, dent in state.dents do
		copy.dents[i] = table.clone(dent)
	end
	return copy
end

--[[
	Builds a valid state from anything (old save, JSON, hostile input). Missing, wrongly typed or
	NaN fields take their undamaged default, the rest is clamped into range. Never errors.
]]
function State.sanitize(input: any): DamageState
	local state = State.new()
	if type(input) ~= "table" then
		return state
	end
	local function number(value: any, lo: number, hi: number, default: number): number
		if type(value) ~= "number" or value ~= value then
			return default
		end
		return math.clamp(value, lo, hi)
	end
	local function list(name: string, target: { number }, hi: number)
		local source = input[name]
		if type(source) == "table" then
			for i, default in target do
				target[i] = number(source[i], 0, hi, default)
			end
		end
	end
	list("zones", state.zones, DamageTypes.MAX_CRUSH)
	list("glass", state.glass, 1)
	list("lights", state.lights, 1)
	list("mirrors", state.mirrors, 1)
	list("parts", state.parts, 1)
	list("scratches", state.scratches, 1)
	list("health", state.health, 1)
	state.coolant = number(input.coolant, 0, 1, 1)
	state.frame = number(input.frame, 0, 1, 0)
	state.frameHistory = math.max(number(input.frameHistory, 0, 1, 0), state.frame)
	if type(input.wheels) == "table" then
		for i, wheel in state.wheels do
			local source = input.wheels[i]
			if type(source) == "table" then
				wheel.toe = number(source.toe, -DamageTypes.MAX_TOE, DamageTypes.MAX_TOE, 0)
				wheel.camber = number(source.camber, -DamageTypes.MAX_CAMBER, DamageTypes.MAX_CAMBER, 0)
				wheel.brake = number(source.brake, 0, 1, 1)
				wheel.damper = number(source.damper, 0, 1, 1)
				wheel.inflation = number(source.inflation, 0, 1, 1)
				wheel.leak = number(source.leak, 0, DamageTypes.MAX_LEAK, 0)
				wheel.attached = if number(source.attached, 0, 1, 1) >= 0.5 then 1 else 0
			end
		end
	end
	if type(input.dents) == "table" then
		local limit = DamageTypes.DENT_POSITION_LIMIT
		for i = 1, DamageTypes.MAX_DENTS do
			local source = input.dents[i]
			if type(source) ~= "table" then
				break
			end
			local depth = number(source.depth, 0, DamageTypes.MAX_CRUSH, 0)
			local radius = number(source.radius, 0, DamageTypes.MAX_DENT_RADIUS, 0)
			-- The codec would round these to zero, which its decoder rejects.
			local unit = DamageTypes.DENT_LENGTH_UNIT
			if math.round(depth / unit) >= 1 and math.round(radius / unit) >= 1 then
				table.insert(state.dents, {
					x = number(source.x, -limit, limit, 0),
					y = number(source.y, -limit, limit, 0),
					z = number(source.z, -limit, limit, 0),
					dx = number(source.dx, -1, 1, 0),
					dy = number(source.dy, -1, 1, 0),
					dz = number(source.dz, -1, 1, 0),
					depth = depth,
					radius = radius,
				})
			end
		end
	end
	return state
end

local function clear(value: number): number
	return 1 - value
end

--[[
	Aerodynamic efficiency is derived from the body, not stored: repairing the panels is what
	restores it. A missing front bumper / wing costs most.
]]
function State.aero(state: DamageState): number
	local P, Z = DamageTypes.Part, DamageTypes.Zone
	local parts, zones = state.parts, state.zones
	local function crush(zone: number, full: number): number
		return math.min(zones[zone] / full, 1)
	end
	return clear(0.18 * parts[P.bumperFront])
		* clear(0.10 * parts[P.bumperRear])
		* clear(0.10 * parts[P.hood])
		* clear(0.05 * parts[P.trunk])
		* clear(0.22 * parts[P.rearWing])
		* clear(0.05 * math.max(parts[P.doorLeft], parts[P.doorRight]))
		* clear(0.15 * crush(Z.bumperFront, 0.4))
		* clear(0.08 * crush(Z.bumperRear, 0.4))
		* clear(0.10 * crush(Z.hood, 0.4))
		* clear(0.10 * crush(Z.underbody, 0.15))
end

-- Writes the state into the physics contract. In modes without mechanical damage the car drives as new.
function State.toCondition(state: DamageState, out: PhysicsTypes.Condition, settings: Settings.Settings?)
	local mode = settings or Settings.DEFAULT
	local mechanical = mode.mechanical > 0
	local C, health = DamageTypes.Component, state.health
	local function value(x: number): number
		return if mechanical then x else 1
	end
	out.engine = value(health[C.engine])
	out.turbo = value(health[C.turbo])
	out.radiator = value(health[C.radiator] * state.coolant)
	out.gearbox = value(health[C.gearbox])
	out.clutch = value(health[C.clutch])
	out.steering = value(health[C.steering])
	out.electronics = value(health[C.electronics])
	-- Component health was scaled when it was damaged; aero is derived, so it is scaled here.
	out.aero = 1 - (1 - State.aero(state)) * mode.mechanical
	for i, wheel in state.wheels do
		local target = out.wheels[i]
		target.inflation = value(wheel.inflation)
		target.brake = value(wheel.brake)
		target.damper = value(wheel.damper)
		target.toeOffset = if mechanical then wheel.toe else 0
		target.camberOffset = if mechanical then wheel.camber else 0
		target.attached = not mechanical or wheel.attached >= 0.5
	end
end

return table.freeze(State)
