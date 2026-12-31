--!strict
--[[
	Every tuning part must change the behaviour of the simulated car in the promised direction.
	Each proof names the car, the supporting parts present in BOTH runs, one metric and the sign.
	A part without a proof fails the test, so nobody can add a decorative "performance" part.
]]
local Catalog = require("../src/vehicles/Catalog")
local ProvingGround = require("../src/vehicles/ProvingGround")
local SpecJson = require("../src/vehicles/SpecJson")
local T = require("./support/T")
local Tuning = require("../src/vehicles/Tuning")
local Types = require("../src/physics/Types")
local Vehicle = require("../src/physics/Vehicle")

type Spec = Types.VehicleSpec

local HERO = "tsurugane_yoiyami_rs"
local OFF = { abs = 0, tractionControl = 0, stabilityControl = 0 }

local metrics: { [string]: (Spec) -> number } = {}

function metrics.to100(spec)
	return ProvingGround.acceleration(spec, nil, 25).to100 or 60
end

function metrics.quarterMileSpeed(spec)
	return ProvingGround.acceleration(spec, nil, 25).quarterMileSpeed or 0
end

function metrics.braking(spec)
	return ProvingGround.braking(spec, 100 / 3.6).distance
end

-- 250-0 km/h: downforce counts
function metrics.brakingFast(spec)
	return ProvingGround.braking(spec, 250 / 3.6).distance
end

-- Last of six stops from 150 km/h with almost no time to cool.
function metrics.brakingHot(spec)
	local world = ProvingGround.new(spec, { speed = 42 })
	local travelled = 0
	for _ = 1, 6 do
		world.body.velocity = -world.body.back * 42
		Vehicle.setRollingSpeed(world.sim, 42)
		local origin = world.body.position
		world.controls.brake = 1
		ProvingGround.run(world, 20, function(w)
			return ProvingGround.speed(w) < 1
		end)
		travelled = vector.magnitude(world.body.position - origin)
	end
	return travelled
end

function metrics.lateral(spec)
	return ProvingGround.skidpad(spec, 50).lateralAccel
end

function metrics.lateralWet(spec)
	return ProvingGround.skidpad(spec, 50, { waterDepth = 0.5 }).lateralAccel
end

-- Body roll (rad) in a steady 0.5 g corner
function metrics.roll(spec)
	local speed = math.sqrt(0.5 * 9.81 * 60)
	local world = ProvingGround.new(spec, { speed = speed })
	local sum, count = 0, 0
	ProvingGround.run(world, 6, function(w)
		w.controls.throttle = math.clamp((speed - ProvingGround.speed(w)) * 1.5 + 0.1, 0, 1)
		local lateral = -w.sim.telemetry.yawRate * ProvingGround.speed(w)
		w.controls.steer = math.clamp(w.controls.steer + (0.5 * 9.81 - lateral) * 0.02 * w.dt * 10, 0, 1)
		if w.time > 4 then
			sum += math.abs(math.asin(w.body.right.y))
			count += 1
		end
		return nil
	end)
	return sum / count
end

-- Speed gained in 6 s of full throttle in a fixed gear from 80 km/h
function metrics.pull(spec)
	local world = ProvingGround.new(spec, { speed = 80 / 3.6, assists = { autoShift = false } })
	world.sim.drivetrain.gear = 4
	world.sim.drivetrain.targetGear = 4
	world.controls.throttle = 1
	ProvingGround.run(world, 6)
	return ProvingGround.speed(world)
end

-- Full throttle out of a tight corner without assists (differential test)
local function cornerExit(spec: Spec, surface: Types.SurfaceId, steer: number): ProvingGround.World
	local world = ProvingGround.new(spec, { speed = 10, assists = OFF, surface = surface })
	world.controls.steer = steer
	ProvingGround.run(world, 1)
	world.controls.throttle = 1
	ProvingGround.run(world, 2.5)
	return world
end

function metrics.exitSpeedGravel(spec)
	return vector.magnitude(cornerExit(spec, "gravel", 0.22).body.velocity)
end

function metrics.exitSpeed(spec)
	return vector.magnitude(cornerExit(spec, "asphalt", 0.3).body.velocity)
end

-- Yaw rate under power: more = less power understeer
function metrics.exitYaw(spec)
	return -cornerExit(spec, "asphalt", 0.3).sim.telemetry.yawRate
end

-- Understeer gradient (deg/g): higher = calmer, more stable car
function metrics.understeer(spec)
	return ProvingGround.skidpad(spec, 50).understeer
end

-- Energy burnt in the clutch (J) during a full-throttle run
function metrics.clutchEnergy(spec)
	local world = ProvingGround.new(spec)
	world.controls.throttle = 1
	local energy = 0
	ProvingGround.run(world, 12, function(w)
		energy += w.sim.drivetrain.clutchHeat * w.dt
		return nil
	end)
	return energy
end

-- Coolant temperature after 100 s at full power
function metrics.coolant(spec)
	local world = ProvingGround.new(spec)
	world.controls.throttle = 1
	ProvingGround.run(world, 100)
	return world.sim.telemetry.engineTemperature
end

type Proof = { metric: string, better: "higher" | "lower", car: string?, with: { string }? }

local BREATHING = { "intake_sport", "exhaust_sport" }
local STAGE3 = { "intake_sport", "exhaust_sport", "engine_forged", "ecu_stage3" }
local POWER = { "intake_sport", "exhaust_sport", "engine_forged", "ecu_stage3", "turbo_big" }

local proofs: { [string]: Proof } = {
	engine_blueprint = { metric = "quarterMileSpeed", better = "higher" },
	engine_forged = { metric = "quarterMileSpeed", better = "higher" },
	camshaft_sport = { metric = "quarterMileSpeed", better = "higher", car = "kobune_tomari" },
	turbo_hybrid = { metric = "quarterMileSpeed", better = "higher" },
	turbo_big = { metric = "quarterMileSpeed", better = "higher", with = STAGE3 },
	turbo_conversion = {
		metric = "quarterMileSpeed",
		better = "higher",
		car = "kobune_tomari",
		with = { "intake_sport", "exhaust_sport", "ecu_stage2", "engine_forged" },
	},
	supercharger_kit = {
		metric = "quarterMileSpeed",
		better = "higher",
		car = "ridgemark_saltpan_70",
		with = { "intake_sport", "exhaust_sport", "ecu_stage2", "engine_forged" },
	},
	intake_sport = { metric = "quarterMileSpeed", better = "higher" },
	intake_race = { metric = "quarterMileSpeed", better = "higher" },
	exhaust_sport = { metric = "quarterMileSpeed", better = "higher" },
	exhaust_race = { metric = "quarterMileSpeed", better = "higher" },
	ecu_stage1 = { metric = "quarterMileSpeed", better = "higher" },
	ecu_stage2 = { metric = "quarterMileSpeed", better = "higher", with = BREATHING },
	ecu_stage3 = {
		metric = "quarterMileSpeed",
		better = "higher",
		with = { "intake_sport", "exhaust_sport", "engine_forged" },
	},
	cooling_sport = { metric = "coolant", better = "lower", car = "ridgemark_saltpan_70" },
	cooling_race = { metric = "coolant", better = "lower", car = "ridgemark_saltpan_70" },
	flywheel_light = { metric = "to100", better = "lower", car = "kobune_tomari" },
	clutch_sport = { metric = "clutchEnergy", better = "lower", with = POWER },
	clutch_race = { metric = "clutchEnergy", better = "lower", with = POWER },
	gearbox_close = { metric = "quarterMileSpeed", better = "higher", car = "kobune_tomari" },
	gearbox_sequential = { metric = "to100", better = "lower", with = { "clutch_sport" } },
	final_drive_short = { metric = "pull", better = "higher" },
	final_drive_long = { metric = "pull", better = "lower" },
	final_drive_adjustable = { metric = "pull", better = "higher" },
	diff_front_lsd = { metric = "exitSpeed", better = "higher", car = "kobune_tomari" },
	diff_rear_lsd = { metric = "exitSpeedGravel", better = "higher", car = "kobune_hiyori_1600" },
	diff_rear_2way = { metric = "exitSpeedGravel", better = "higher", car = "kobune_hiyori_1600" },
	diff_center_active = { metric = "exitYaw", better = "higher", car = "kaltenrode_markgraf_v8" },
	suspension_sport = { metric = "roll", better = "lower" },
	suspension_coilover = { metric = "roll", better = "lower" },
	suspension_race = { metric = "roll", better = "lower" },
	anti_roll_sport = { metric = "roll", better = "lower" },
	alignment_kit = { metric = "understeer", better = "higher" },
	brake_pads_sport = { metric = "brakingHot", better = "lower", car = "kobune_hiyori_1600" },
	brakes_big = { metric = "brakingHot", better = "lower", car = "kobune_hiyori_1600" },
	tires_economy = { metric = "braking", better = "higher" },
	tires_touring = { metric = "braking", better = "lower", car = "kobune_hiyori_1600" },
	tires_sport = { metric = "lateral", better = "higher", car = "kobune_tomari" },
	tires_semi_slick = { metric = "lateral", better = "higher" },
	tires_slick = { metric = "lateral", better = "higher" },
	tires_rain = { metric = "lateralWet", better = "higher" },
	wheels_forged = { metric = "to100", better = "lower", car = "kobune_tomari" },
	tire_width_20 = { metric = "lateral", better = "higher" },
	tire_width_40 = { metric = "lateral", better = "higher" },
	aero_front_lip = { metric = "brakingFast", better = "lower" },
	aero_front_splitter = { metric = "brakingFast", better = "lower", with = { "aero_rear_wing" } },
	aero_rear_ducktail = { metric = "brakingFast", better = "lower" },
	aero_rear_wing = { metric = "brakingFast", better = "lower" },
	underbody_flat = { metric = "brakingFast", better = "lower" },
	weight_interior = { metric = "to100", better = "lower", car = "kobune_tomari" },
	weight_panels = { metric = "to100", better = "lower", car = "kobune_tomari" },
	weight_race_shell = { metric = "to100", better = "lower", car = "kobune_tomari" },
}

-- 1 = more is better, -1 = less is better. Paths that depend on taste are left out.
local GOOD: { [string]: number } = {
	["engine.frictionTorque"] = -1,
	["engine.frictionPerRads"] = -1,
	["engine.bsfc"] = -1,
	["engine.idleRpm"] = -1,
	["engine.spoolRate"] = 1,
	["engine.boostThresholdRpm"] = -1,
	["engine.boostFullRpm"] = -1,
	["engine.overheatTemperature"] = 1,
	["engine.coolingCapacity"] = 1,
	["engine.inertia"] = -1,
	["gearbox.shiftTime"] = -1,
	["gearbox.efficiency"] = 1,
	["brakes.coolingRate"] = 1,
	["wheelInertiaFront"] = -1,
	["wheelInertiaRear"] = -1,
	["aero.dragArea"] = -1,
	["cgHeight"] = -1,
}
-- Their gain is the loss: top speed against pull, comfort against roll, traction against turning.
local BY_NATURE = {
	"gearbox",
	"final_drive",
	"diff_front",
	"diff_rear",
	"diff_center",
	"suspension",
	"anti_roll",
	"alignment",
	"tires",
}

T.test("every part with an effect also makes something worse", function()
	for _, part in Tuning.parts() do
		local worse = part.cosmetic or table.find(BY_NATURE, part.slot) ~= nil
		for _, effect in part.effects :: { any } do
			if effect.op == "mass" then
				worse = worse or effect.value > 0
			elseif effect.op == "curve" then
				worse = worse or effect.points[1][2] < 1
			elseif effect.op == "mul" or effect.op == "add" then
				local change = if effect.op == "mul" then effect.value - 1 else effect.value
				worse = worse or change * (GOOD[effect.path] or 0) < 0
			end
		end
		T.truthy(worse, part.id)
	end
end)

local MIN_CHANGE = 0.002 -- relative; the simulation itself is deterministic

local cache: { [string]: number } = {}
local function measure(car: string, parts: { string }, metric: string): number
	local key = `{car}|{table.concat(parts, ",")}|{metric}`
	if not cache[key] then
		local entry = Catalog.get(car)
		assert(entry, car)
		local built = Tuning.apply(entry.spec, { parts = parts })
		if not built.spec then
			error(`{key}: {built.errors[1].message}`)
		end
		cache[key] = metrics[metric](built.spec)
	end
	return cache[key]
end

for _, part in Tuning.parts() do
	local proof = proofs[part.id]
	if part.cosmetic then
		T.test(`{part.id} is cosmetic and leaves the spec untouched`, function()
			T.equal(proof, nil, "cosmetic part with a performance proof")
			for _, entry in Catalog.list() do
				local built = Tuning.apply(entry.spec, { parts = { part.id } })
				T.truthy(built.spec, entry.id)
				T.equal(SpecJson.encode(built.spec), SpecJson.encode(entry.spec))
			end
		end)
		continue
	end
	T.test(`{part.id} changes {if proof then proof.metric else "?"}`, function()
		T.truthy(proof, "no proof defined")
		local car, base = proof.car or HERO, proof.with or {}
		local with = table.clone(base)
		table.insert(with, part.id)
		local before, after = measure(car, base, proof.metric), measure(car, with, proof.metric)
		local change = (after - before) / before
		print(
			string.format(
				"        %-24s %-17s %10.3f -> %10.3f (%+.1f %%)",
				car,
				proof.metric,
				before,
				after,
				change * 100
			)
		)
		if proof.better == "lower" then
			change = -change
		end
		T.truthy(change > MIN_CHANGE, `expected {proof.metric} to get {proof.better}: {before} -> {after}`)
	end)
end

T.finish()
