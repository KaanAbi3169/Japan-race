--!strict
--[[
	Turns a stock spec plus a set-up { parts, settings } into a new spec. The base is never
	modified. Consequences are not scripted: an overloaded clutch slips and an undercooled engine
	loses power because the simulation says so; `warnings` only tells the player in advance.
]]
local SpecAnalysis = require("./SpecAnalysis")
local TireCompounds = require("./TireCompounds")
local TuningParts = require("./TuningParts")
local Types = require("../physics/Types")

type VehicleSpec = Types.VehicleSpec
export type Part = TuningParts.Part
export type Setup = { parts: { string }, settings: { [string]: number }? }

export type Setting = {
	key: string,
	min: number,
	max: number,
	neutral: number, -- leaves the installed parts as delivered; -1 = depends on the part, omit the setting
	unit: "factor" | "deg" | "m" | "share",
}

export type Result = {
	ok: boolean,
	spec: VehicleSpec?, -- present when ok
	errors: { SpecAnalysis.Finding }, -- the set-up cannot be built
	warnings: { SpecAnalysis.Finding }, -- it can, but expect consequences
	partsValue: number, -- yen, list price of all parts
	streetLegal: boolean,
}

local Tuning = {}

local MAX_PARTS = 48

local partById: { [string]: Part } = {}
local orderOf: { [string]: number } = {}
for i, part in TuningParts.list do
	partById[part.id] = part
	orderOf[part.id] = i
end

local function setting(key: string, min: number, max: number, neutral: number, unit: any): Setting
	return { key = key, min = min, max = max, neutral = neutral, unit = unit }
end
local settings: { Setting } = {
	setting("boost", 0.6, 1.1, 1, "factor"),
	setting("finalDrive", 0.8, 1.25, 1, "factor"),
	setting("diffPower", 0, 0.95, -1, "share"),
	setting("diffCoast", 0, 0.95, -1, "share"),
	setting("centerSplit", 0.1, 0.6, -1, "share"),
	setting("springFront", 0.75, 1.4, 1, "factor"),
	setting("springRear", 0.75, 1.4, 1, "factor"),
	setting("damperFront", 0.7, 1.4, 1, "factor"),
	setting("damperRear", 0.7, 1.4, 1, "factor"),
	setting("rideHeight", -0.02, 0.03, 0, "m"),
	setting("antiRollFront", 0.4, 2, 1, "factor"),
	setting("antiRollRear", 0.4, 2.5, 1, "factor"),
	setting("camberFront", -4, 1, 0, "deg"),
	setting("camberRear", -3.5, 1, 0, "deg"),
	setting("toeFront", -0.4, 0.4, 0, "deg"),
	setting("toeRear", -0.2, 0.5, 0, "deg"),
	setting("brakeBias", -0.1, 0.1, 0, "share"),
	setting("wingAngle", 0.4, 1.5, 1, "factor"),
}
local settingByKey: { [string]: Setting } = {}
for _, s in settings do
	settingByKey[s.key] = s
end

-- Settings that simply scale / replace / offset fields. The rest is handled in applySetting.
local SETTING_PATHS: { [string]: { op: "mul" | "set" | "rad", paths: { string } } } = {
	boost = { op = "mul", paths = { "engine.maxBoost" } },
	finalDrive = { op = "mul", paths = { "gearbox.finalDrive" } },
	diffPower = { op = "set", paths = { "drivetrain.rear.powerLock" } },
	diffCoast = { op = "set", paths = { "drivetrain.rear.coastLock" } },
	centerSplit = { op = "set", paths = { "drivetrain.frontTorqueShare" } },
	springFront = { op = "mul", paths = { "frontSuspension.springRate" } },
	springRear = { op = "mul", paths = { "rearSuspension.springRate" } },
	damperFront = { op = "mul", paths = { "frontSuspension.dampingBump", "frontSuspension.dampingRebound" } },
	damperRear = { op = "mul", paths = { "rearSuspension.dampingBump", "rearSuspension.dampingRebound" } },
	antiRollFront = { op = "mul", paths = { "frontSuspension.antiRollRate" } },
	antiRollRear = { op = "mul", paths = { "rearSuspension.antiRollRate" } },
	camberFront = { op = "rad", paths = { "frontSuspension.camber" } },
	camberRear = { op = "rad", paths = { "rearSuspension.camber" } },
	toeFront = { op = "rad", paths = { "frontSuspension.toe" } },
	toeRear = { op = "rad", paths = { "rearSuspension.toe" } },
}

local function deepClone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result: any = {}
	for key, child in value do
		result[key] = deepClone(child)
	end
	return result
end

local function resolve(spec: any, path: string): (any, string)
	local keys = string.split(path, ".")
	local node = spec
	for i = 1, #keys - 1 do
		node = node[keys[i]]
	end
	local last = keys[#keys]
	if type(node) ~= "table" or node[last] == nil then
		error(`tuning data refers to unknown spec field "{path}"`, 0)
	end
	return node, last
end

local function scaleMass(spec: VehicleSpec, factor: number)
	spec.mass *= factor
	spec.inertia *= factor
end

--[[
	Lowers the body by `drop`: less bump travel, lower centre of mass and roll centres. Aero
	quotes lift at the static height, so lift and ground effect are re-referenced exactly:
	lift(h) = A * (1 + k * (1 - h / r)) stays the same function of the true height h.
]]
local function lower(spec: VehicleSpec, drop: number)
	spec.cgHeight -= drop
	for _, s in { spec.frontSuspension, spec.rearSuspension } do
		s.freeLength -= drop
		s.travel -= drop
		s.rollCenterHeight = math.max(s.rollCenterHeight - 1.2 * drop, -0.02)
	end
	local aero = spec.aero
	local newHeight = math.max(aero.referenceHeight - drop, 0.03)
	local gain = 1 + aero.groundEffect * (1 - newHeight / aero.referenceHeight)
	aero.liftAreaFront *= gain
	aero.liftAreaRear *= gain
	aero.groundEffect *= newHeight / aero.referenceHeight / gain
	aero.referenceHeight = newHeight
end

local function refit(tire: Types.TireSpec, compound: string, width: number): Types.TireSpec
	return TireCompounds.fit(compound, tire.radius, width, tire.optimalPressure)
end

local function shape(points: { { number } }, x: number): number
	if x <= points[1][1] then
		return points[1][2]
	end
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		if x <= b[1] then
			return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1])
		end
	end
	return points[#points][2]
end

local function applyEffect(spec: VehicleSpec, effect: any, curveGain: number)
	local op = effect.op
	if op == "mul" or op == "add" or op == "set" or op == "ratio" then
		local node, key = resolve(spec, effect.path)
		if op == "mul" then
			node[key] *= effect.value
		elseif op == "add" then
			node[key] += effect.value
		elseif op == "set" then
			node[key] = effect.value
		else
			local source, sourceKey = resolve(spec, effect.of)
			node[key] = source[sourceKey] * effect.value
		end
	elseif op == "curve" then
		for _, point in spec.engine.torqueCurve do
			local factor = shape(effect.points, point[1] / spec.engine.redlineRpm)
			point[2] *= if factor > 1 then 1 + (factor - 1) * curveGain else factor
		end
	elseif op == "gears" then
		local ratios = spec.gearbox.ratios
		local top = ratios[#ratios]
		for i, value in ratios do
			ratios[i] = top * (value / top) ^ effect.value
		end
	elseif op == "lower" then
		lower(spec, effect.value)
	elseif op == "compound" then
		spec.frontTire = refit(spec.frontTire, effect.value, spec.frontTire.width)
		spec.rearTire = refit(spec.rearTire, effect.value, spec.rearTire.width)
	elseif op == "widen" then
		spec.frontTire = refit(spec.frontTire, spec.frontTire.compound, spec.frontTire.width + effect.value)
		spec.rearTire = refit(spec.rearTire, spec.rearTire.compound, spec.rearTire.width + effect.value)
	elseif op == "mass" then
		scaleMass(spec, 1 + effect.value / spec.mass)
	elseif op == "massScale" then
		scaleMass(spec, effect.value)
	else
		error(`unknown tuning operation "{op}"`, 0)
	end
end

local function applySetting(spec: VehicleSpec, key: string, value: number)
	if key == "rideHeight" then
		lower(spec, -value)
	elseif key == "brakeBias" then
		spec.brakes.maxTorqueFront *= 1 + value
		spec.brakes.maxTorqueRear *= 1 - value
	elseif key == "wingAngle" then
		-- Drag grows with the square of the lift coefficient.
		for _, effect in partById.aero_rear_wing.effects :: { any } do
			if effect.path == "aero.liftAreaRear" then
				spec.aero.liftAreaRear += effect.value * (value - 1)
			elseif effect.path == "aero.dragArea" then
				spec.aero.dragArea += effect.value * (value * value - 1)
			end
		end
	else
		local rule = SETTING_PATHS[key]
		for _, path in rule.paths do
			local node, field = resolve(spec, path)
			if rule.op == "mul" then
				node[field] *= value
			elseif rule.op == "set" then
				node[field] = value
			else
				node[field] += math.rad(value)
			end
		end
	end
end

--[[
	Good road engines without boost reach 12 to 14 bar mean effective pressure at peak torque, racing engines about
	15. The closer the stock engine is to that, the less camshaft, intake, exhaust and mapping can add.
	Returns the usable share of their gain. Boosted engines keep all of it, their base curve is far below the limit.
]]
local MAX_PRESSURE = 15 -- bar
local FULL_GAIN = 0.24 -- all bolt-on parts together at peak torque

local function headroom(spec: VehicleSpec): number
	local displacement = spec.engine.displacement
	if not displacement then
		return 1
	end
	local peak = 0
	for _, point in spec.engine.torqueCurve do
		peak = math.max(peak, point[2])
	end
	local pressure = 4 * math.pi * peak / (displacement * 1e-3) / 1e5
	return math.clamp((MAX_PRESSURE / pressure - 1) / FULL_GAIN, 0.1, 1)
end

function Tuning.parts(): { Part }
	return table.clone(TuningParts.list) :: { Part }
end

function Tuning.getPart(id: string): Part?
	return partById[id]
end

function Tuning.settings(): { Setting }
	return table.clone(settings)
end

-- Can this part be fitted to the stock car at all (engine, layout, gearbox)?
function Tuning.fits(base: VehicleSpec, part: Part): (boolean, string?)
	if part.aspirations and not table.find(part.aspirations, base.engine.aspiration) then
		return false, `not made for {base.engine.aspiration} engines`
	elseif part.layouts and not table.find(part.layouts, base.drivetrain.layout) then
		return false, `not made for {base.drivetrain.layout} cars`
	elseif part.gearboxes and not table.find(part.gearboxes, base.gearbox.kind) then
		return false, `not made for {base.gearbox.kind} gearboxes`
	end
	return true, nil
end

-- `setup` may come straight from a client: ids, types and ranges are all checked here.
function Tuning.apply(base: VehicleSpec, setup: Setup): Result
	local result: Result = { ok = false, errors = {}, warnings = {}, partsValue = 0, streetLegal = true }
	local function fail(code: string, message: string)
		table.insert(result.errors, { code = code, message = message })
	end
	if type(setup) ~= "table" or type(setup.parts) ~= "table" or #setup.parts > MAX_PARTS then
		fail("malformed", "setup needs a short list of parts")
		return result
	end

	for key in setup.parts :: { [any]: any } do
		if type(key) ~= "number" then
			fail("malformed", "parts must be a list")
			return result
		end
	end

	local installed: { [string]: boolean } = {}
	local slots: { [string]: string } = {}
	local unlocked: { [string]: boolean } = {}
	local chosen: { Part } = {}
	for _, id in setup.parts do
		local part = if type(id) == "string" then partById[id] else nil
		if not part then
			fail("unknown_part", `unknown part "{tostring(id)}"`)
			continue
		elseif installed[id] then
			fail("duplicate_part", `{id} is listed twice`)
			continue
		end
		installed[id] = true
		table.insert(chosen, part)
		local fits, reason = Tuning.fits(base, part)
		if not fits then
			fail("incompatible", `{id}: {reason}`)
		end
		if slots[part.slot] then
			fail("slot_taken", `{id} and {slots[part.slot]} both need the {part.slot} slot`)
		end
		slots[part.slot] = id
		result.partsValue += part.price
		result.streetLegal = result.streetLegal and part.streetLegal
		for _, key in part.unlocks do
			unlocked[key] = true
		end
	end
	for _, part in chosen do
		for _, group in part.requires do
			local satisfied = false
			for _, id in group do
				satisfied = satisfied or installed[id] == true
			end
			if not satisfied then
				fail("missing_prerequisite", `{part.id} requires {table.concat(group, " or ")}`)
			end
		end
		for _, id in part.conflicts do
			if installed[id] then
				fail("conflict", `{part.id} conflicts with {id}`)
			end
		end
	end

	local values: { [string]: number } = setup.settings or {}
	if type(values) ~= "table" then
		fail("malformed", "settings must be a map")
		values = {}
	end
	for key, value in values do
		local definition = settingByKey[key]
		if not definition then
			fail("unknown_setting", `unknown setting "{tostring(key)}"`)
		elseif not unlocked[key] then
			fail("setting_locked", `no installed part makes {key} adjustable`)
		elseif type(value) ~= "number" or not (value >= definition.min and value <= definition.max) then
			fail("setting_range", `{key} must be within {definition.min}..{definition.max}`)
		end
	end
	if #result.errors > 0 then
		return result
	end

	table.sort(chosen, function(a, b)
		return orderOf[a.id] < orderOf[b.id]
	end)
	local spec: VehicleSpec = deepClone(base)
	local curveGain = headroom(base)
	for _, part in chosen do
		for _, effect in part.effects do
			applyEffect(spec, effect, curveGain)
		end
	end
	-- Fixed order again: a map has none.
	for _, definition in settings do
		local value = values[definition.key]
		if value then
			applySetting(spec, definition.key, value)
		end
	end
	-- A raised limiter may leave the measured curve; continue it with the natural fall-off.
	local curve = spec.engine.torqueCurve
	local last = curve[#curve]
	if last[1] < spec.engine.limiterRpm + 100 then
		table.insert(curve, { spec.engine.limiterRpm + 300, last[2] * 0.8 })
	end

	local findings = SpecAnalysis.check(spec, true)
	result.errors, result.warnings = findings.errors, findings.warnings
	if #result.errors == 0 then
		result.ok = true
		result.spec = spec
	end
	return result
end

return table.freeze(Tuning)
