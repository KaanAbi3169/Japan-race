--!strict
--[[
	Tuning catalogue: pure data, interpreted by Tuning.luau. Parts are applied in list order,
	independent of the order in which the player installed them. One part per slot.
	Values are game-calibration data; prices in yen.
	Every part that is not cosmetic also makes something worse (tests/vehicles_tuning_parts.spec.luau).
]]
export type Effect =
	{ op: "mul" | "add" | "set", path: string, value: any }
	| { op: "ratio", path: string, of: string, value: number } -- path = spec[of] * value
	| { op: "curve", points: { { number } } } -- torque multiplier over rpm / redline
	| { op: "gears", value: number } -- < 1 closes the gaps, top gear unchanged
	| { op: "lower", value: number } -- m of ride height removed
	| { op: "compound", value: string }
	| { op: "widen", value: number } -- m on all four tires
	| { op: "mass", value: number } -- kg
	| { op: "massScale", value: number }

export type Part = {
	id: string,
	slot: string,
	nameKey: string,
	price: number,
	effects: { Effect },
	cosmetic: boolean, -- true = no effect on the simulation, by design
	streetLegal: boolean,
	requires: { { string } }, -- every group needs at least one installed part
	conflicts: { string },
	aspirations: { string }?, -- stock engine must be one of these
	layouts: { string }?,
	gearboxes: { string }?,
	unlocks: { string }, -- keys of TuningSettings
}

local function mul(path: string, value: number): Effect
	return { op = "mul", path = path, value = value }
end
local function add(path: string, value: number): Effect
	return { op = "add", path = path, value = value }
end
local function set(path: string, value: any): Effect
	return { op = "set", path = path, value = value }
end
local function ratio(path: string, of: string, value: number): Effect
	return { op = "ratio", path = path, of = of, value = value }
end
local function mass(value: number): Effect
	return { op = "mass", value = value }
end
local function curve(...: { number }): Effect
	return { op = "curve", points = { ... } }
end

-- Springs, dampers and ride height of a complete suspension kit.
local function suspension(spring: number, damper: number, lower: number): { Effect }
	local effects: { Effect } = { { op = "lower", value = lower } }
	for _, axle in { "frontSuspension.", "rearSuspension." } do
		table.insert(effects, mul(axle .. "springRate", spring))
		table.insert(effects, mul(axle .. "dampingBump", damper))
		table.insert(effects, mul(axle .. "dampingRebound", damper))
		table.insert(effects, mul(axle .. "bumpStopRate", spring))
	end
	return effects
end

type Options = {
	requires: { { string } }?,
	conflicts: { string }?,
	aspirations: { string }?,
	layouts: { string }?,
	gearboxes: { string }?,
	unlocks: { string }?,
	raceOnly: boolean?,
	cosmetic: boolean?,
}

local list: { Part } = {}

local function part(slot: string, id: string, price: number, effects: { Effect }, options: Options?)
	local o: Options = options or {}
	local item: Part = {
		id = id,
		slot = slot,
		nameKey = `part.{id}.name`,
		price = price,
		effects = effects,
		cosmetic = o.cosmetic == true,
		streetLegal = not o.raceOnly,
		requires = o.requires or {},
		conflicts = o.conflicts or {},
		aspirations = o.aspirations,
		layouts = o.layouts,
		gearboxes = o.gearboxes,
		unlocks = o.unlocks or {},
	}
	table.insert(list, item)
end

local COMBUSTION = { "na", "turbo", "supercharged" }
local INTAKES = { "intake_sport", "intake_race" }
local EXHAUSTS = { "exhaust_sport", "exhaust_race" }

-- Engine ------------------------------------------------------------------------------------------
part("engine", "engine_blueprint", 380000, {
	curve({ 0, 1.02 }, { 1, 1.03 }),
	mul("engine.frictionTorque", 0.92),
	mul("engine.bsfc", 0.97),
	add("engine.overheatTemperature", -3), -- higher compression
}, { aspirations = COMBUSTION })
part("engine", "engine_forged", 1450000, {
	curve({ 0, 1.02 }, { 0.7, 1.04 }, { 1, 1.06 }),
	mul("engine.redlineRpm", 1.05),
	mul("engine.limiterRpm", 1.05),
	mul("gearbox.upshiftRpm", 1.05),
	mul("engine.inertia", 0.92),
	mul("engine.frictionTorque", 1.08), -- wider piston clearance
}, { aspirations = COMBUSTION })
part("camshaft", "camshaft_sport", 260000, {
	curve({ 0, 0.95 }, { 0.4, 0.96 }, { 0.65, 1.02 }, { 0.9, 1.09 }, { 1.1, 1.14 }),
	mul("engine.idleRpm", 1.08),
}, { aspirations = COMBUSTION })
part("turbo", "turbo_hybrid", 420000, {
	mul("engine.maxBoost", 1.2),
	mul("engine.boostThresholdRpm", 1.07),
	mul("engine.boostFullRpm", 1.07),
	mul("engine.spoolRate", 0.92),
}, { aspirations = { "turbo" } })
part("turbo", "turbo_big", 980000, {
	mul("engine.maxBoost", 1.55),
	mul("engine.boostThresholdRpm", 1.3),
	mul("engine.boostFullRpm", 1.28),
	mul("engine.spoolRate", 0.62),
	mass(5),
}, { aspirations = { "turbo" }, requires = { { "ecu_stage2", "ecu_stage3" }, { "engine_forged" } } })
part("turbo", "turbo_conversion", 1350000, {
	set("engine.aspiration", "turbo"),
	set("engine.maxBoost", 0.55),
	set("engine.boostGain", 0.78),
	ratio("engine.boostThresholdRpm", "engine.redlineRpm", 0.30),
	ratio("engine.boostFullRpm", "engine.redlineRpm", 0.55),
	set("engine.spoolRate", 3),
	mul("engine.bsfc", 1.05),
	mass(24),
}, { aspirations = { "na" }, requires = { { "ecu_stage2", "ecu_stage3" }, EXHAUSTS, { "engine_forged" } } })
part("turbo", "supercharger_kit", 1180000, {
	set("engine.aspiration", "supercharged"),
	set("engine.maxBoost", 0.45),
	set("engine.boostGain", 0.72),
	ratio("engine.boostFullRpm", "engine.redlineRpm", 0.5),
	add("engine.frictionPerRads", 0.02),
	mass(32),
}, { aspirations = { "na" }, requires = { { "ecu_stage2", "ecu_stage3" }, { "engine_forged" } } })
part("intake", "intake_sport", 65000, {
	curve({ 0, 0.975 }, { 0.5, 1.01 }, { 1, 1.025 }),
	mul("engine.throttleResponse", 1.1),
}, { aspirations = COMBUSTION })
part("intake", "intake_race", 210000, {
	curve({ 0, 0.98 }, { 0.45, 1.0 }, { 1, 1.05 }),
	mul("engine.throttleResponse", 1.35),
	mass(-2),
}, { aspirations = COMBUSTION })
part("exhaust", "exhaust_sport", 120000, {
	curve({ 0, 0.97 }, { 0.5, 1.015 }, { 1, 1.03 }),
	mul("engine.spoolRate", 1.08),
	mass(-6),
}, { aspirations = COMBUSTION })
part("exhaust", "exhaust_race", 340000, {
	curve({ 0, 0.98 }, { 0.5, 1.02 }, { 1, 1.055 }),
	mul("engine.spoolRate", 1.2),
	mass(-14),
}, { aspirations = COMBUSTION, raceOnly = true })
part("ecu", "ecu_stage1", 95000, {
	curve({ 0, 1.02 }, { 1, 1.03 }),
	mul("engine.maxBoost", 1.08),
	add("engine.overheatTemperature", -3), -- less ignition margin
})
part("ecu", "ecu_stage2", 220000, {
	curve({ 0, 1.03 }, { 1, 1.045 }),
	mul("engine.maxBoost", 1.15),
	add("engine.overheatTemperature", -5),
}, { requires = { INTAKES, EXHAUSTS }, aspirations = COMBUSTION, unlocks = { "boost" } })
part("ecu", "ecu_stage3", 480000, {
	curve({ 0, 1.04 }, { 1, 1.065 }),
	mul("engine.maxBoost", 1.28),
	add("engine.overheatTemperature", -7),
	mul("engine.limiterRpm", 1.02),
}, {
	requires = { INTAKES, EXHAUSTS, { "engine_forged" } },
	aspirations = COMBUSTION,
	unlocks = { "boost" },
	raceOnly = true,
})
part("cooling", "cooling_sport", 88000, { mul("engine.coolingCapacity", 1.35), mass(3) })
part("cooling", "cooling_race", 260000, {
	mul("engine.coolingCapacity", 1.85),
	mul("engine.thermalMass", 1.15),
	add("aero.dragArea", 0.015),
	mass(7),
})

-- Drivetrain ----------------------------------------------------------------------------------------
part("flywheel", "flywheel_light", 78000, {
	mul("engine.inertia", 0.68),
	mul("engine.idleRpm", 1.12), -- would stall otherwise
	mass(-4),
}, { aspirations = COMBUSTION })
part("clutch", "clutch_sport", 92000, {
	mul("gearbox.clutchCapacity", 1.45),
	mul("gearbox.shiftTime", 1.02), -- heavier pressure plate
})
part("clutch", "clutch_race", 240000, {
	mul("gearbox.clutchCapacity", 2.3),
	mul("gearbox.shiftTime", 1.02),
	mass(-2),
})
part("gearbox", "gearbox_close", 520000, { { op = "gears", value = 0.86 }, mul("gearbox.shiftTime", 0.82) })
part("gearbox", "gearbox_sequential", 1650000, {
	{ op = "gears", value = 0.9 },
	set("gearbox.kind", "dct"),
	set("gearbox.shiftTime", 0.07),
	add("gearbox.efficiency", 0.01),
	mass(-6),
}, {
	gearboxes = { "manual" },
	requires = { { "clutch_sport", "clutch_race" } },
	raceOnly = true,
	unlocks = { "finalDrive" },
})
part("final_drive", "final_drive_short", 84000, { mul("gearbox.finalDrive", 1.1) })
part("final_drive", "final_drive_long", 84000, { mul("gearbox.finalDrive", 0.9) })
part("final_drive", "final_drive_adjustable", 190000, {
	mul("gearbox.finalDrive", 1.05),
	add("gearbox.efficiency", 0.005),
}, { unlocks = { "finalDrive" } })
part("diff_front", "diff_front_lsd", 165000, {
	set("drivetrain.front.preload", 45),
	set("drivetrain.front.powerLock", 0.32),
	set("drivetrain.front.coastLock", 0.12),
	mass(3),
}, { layouts = { "fwd", "awd" } })
part("diff_rear", "diff_rear_lsd", 150000, {
	set("drivetrain.rear.preload", 90),
	set("drivetrain.rear.powerLock", 0.5),
	set("drivetrain.rear.coastLock", 0.28),
	mass(3),
}, { layouts = { "rwd", "awd" }, unlocks = { "diffPower", "diffCoast" } })
part("diff_rear", "diff_rear_2way", 230000, {
	set("drivetrain.rear.preload", 150),
	set("drivetrain.rear.powerLock", 0.75),
	set("drivetrain.rear.coastLock", 0.7),
	mass(4),
}, { layouts = { "rwd", "awd" }, unlocks = { "diffPower", "diffCoast" } })
part("diff_center", "diff_center_active", 290000, {
	set("drivetrain.frontTorqueShare", 0.34),
	set("drivetrain.center.preload", 90),
	set("drivetrain.center.powerLock", 0.45),
}, { layouts = { "awd" }, unlocks = { "centerSplit" } })

-- Chassis ---------------------------------------------------------------------------------------------
part("suspension", "suspension_sport", 110000, suspension(1.25, 1.22, 0.015))
part("suspension", "suspension_coilover", 290000, suspension(1.5, 1.42, 0.025), {
	unlocks = { "springFront", "springRear", "damperFront", "damperRear", "rideHeight" },
})
part("suspension", "suspension_race", 780000, suspension(1.8, 1.65, 0.035), {
	unlocks = { "springFront", "springRear", "damperFront", "damperRear", "rideHeight" },
	raceOnly = true,
})
part("anti_roll", "anti_roll_sport", 72000, {
	mul("frontSuspension.antiRollRate", 1.35),
	mul("rearSuspension.antiRollRate", 1.7),
}, { unlocks = { "antiRollFront", "antiRollRear" } })
part("alignment", "alignment_kit", 48000, {
	-- Delivered with a stable fast-road setting; everything else is up to the player.
	add("rearSuspension.toe", math.rad(0.15)),
	add("rearSuspension.camber", math.rad(-0.3)),
}, { unlocks = { "camberFront", "camberRear", "toeFront", "toeRear" } })
part("brake_pads", "brake_pads_sport", 38000, {
	mul("brakes.maxTorqueFront", 1.08),
	mul("brakes.maxTorqueRear", 1.08),
	add("brakes.fadeStart", 120),
	add("brakes.fadeEnd", 140),
	mul("brakes.coolingRate", 0.92), -- metallic pads heat the discs more
})
part("brakes", "brakes_big", 360000, {
	mul("brakes.maxTorqueFront", 1.3),
	mul("brakes.maxTorqueRear", 1.2),
	mul("brakes.discMassFront", 1.45),
	mul("brakes.discMassRear", 1.35),
	mul("brakes.coolingRate", 1.3),
	mul("wheelInertiaFront", 1.05),
	mul("wheelInertiaRear", 1.04),
	mass(9),
}, { unlocks = { "brakeBias" } })

-- Wheels and tires ------------------------------------------------------------------------------------
for _, item in
	{
		{ "economy", 28000 },
		{ "touring", 46000 },
		{ "sport", 92000 },
		{ "semi_slick", 178000 },
		{ "slick", 260000 },
		{ "rain", 210000 },
	}
do
	local compound = item[1] :: string
	part(
		"tires",
		`tires_{compound}`,
		item[2] :: number,
		{ { op = "compound", value = compound } },
		{ raceOnly = compound == "slick" or compound == "rain" }
	)
end
part("wheels", "wheels_forged", 320000, {
	mul("wheelInertiaFront", 0.8),
	mul("wheelInertiaRear", 0.8),
	mass(-9),
	add("aero.dragArea", 0.006), -- open spokes
})
part("tire_width", "tire_width_20", 64000, {
	{ op = "widen", value = 0.02 },
	mul("wheelInertiaFront", 1.06),
	mul("wheelInertiaRear", 1.06),
	add("aero.dragArea", 0.006),
	mass(4),
})
part("tire_width", "tire_width_40", 138000, {
	{ op = "widen", value = 0.04 },
	mul("wheelInertiaFront", 1.12),
	mul("wheelInertiaRear", 1.12),
	add("aero.dragArea", 0.014),
	mass(9),
})

-- Body --------------------------------------------------------------------------------------------------
part("aero_front", "aero_front_lip", 58000, { add("aero.liftAreaFront", 0.09), add("aero.dragArea", 0.004) })
part("aero_front", "aero_front_splitter", 240000, {
	add("aero.liftAreaFront", 0.26),
	add("aero.dragArea", 0.025),
	mass(4),
}, { requires = { { "aero_rear_wing" } } })
part("aero_rear", "aero_rear_ducktail", 64000, { add("aero.liftAreaRear", 0.11), add("aero.dragArea", 0.006) })
part("aero_rear", "aero_rear_wing", 280000, {
	add("aero.liftAreaRear", 0.38),
	add("aero.dragArea", 0.07),
	mass(6),
}, { unlocks = { "wingAngle" } })
part("underbody", "underbody_flat", 310000, {
	add("aero.liftAreaFront", 0.08),
	add("aero.liftAreaRear", 0.12),
	add("aero.groundEffect", 0.25),
	mul("aero.dragArea", 0.97),
	mass(6),
})
part("weight", "weight_interior", 45000, {
	{ op = "massScale", value = 0.965 },
	mul("cgHeight", 1.008), -- carpets and insulation sat low in the car
})
part(
	"weight",
	"weight_panels",
	540000,
	{ { op = "massScale", value = 0.925 }, mul("cgHeight", 0.985), add("aero.dragArea", 0.01) }
)
part("weight", "weight_race_shell", 1650000, {
	{ op = "massScale", value = 0.86 },
	mul("cgHeight", 0.96),
	add("aero.dragArea", 0.012),
}, { raceOnly = true })

-- Cosmetic: no effect on the simulation, by design -----------------------------------------------------
for _, item in
	{
		{ "paint", "paint_custom", 80000 },
		{ "livery", "livery_team", 60000 },
		{ "tint", "window_tint", 25000 },
		{ "underglow", "underglow_led", 42000 },
		{ "seat_trim", "seat_trim_fabric", 38000 },
	}
do
	part(item[1] :: string, item[2] :: string, item[3] :: number, {}, { cosmetic = true })
end

return table.freeze({ list = table.freeze(list) })
