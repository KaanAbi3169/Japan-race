--!strict
-- Rules of the tuning system: prerequisites, conflicts, settings, purity and simulated consequences.
local Aero = require("../src/physics/Aero")
local Catalog = require("../src/vehicles/Catalog")
local Performance = require("../src/vehicles/Performance")
local ProvingGround = require("../src/vehicles/ProvingGround")
local SpecAnalysis = require("../src/vehicles/SpecAnalysis")
local SpecJson = require("../src/vehicles/SpecJson")
local T = require("./support/T")
local Tuning = require("../src/vehicles/Tuning")
local Types = require("../src/physics/Types")
local Vehicle = require("../src/physics/Vehicle")

local function spec(id: string): Types.VehicleSpec
	return (Catalog.get(id) :: Catalog.Entry).spec
end
local hero, tomari, saltpan = spec("tsurugane_yoiyami_rs"), spec("kobune_tomari"), spec("ridgemark_saltpan_70")

local function has(findings: { SpecAnalysis.Finding }, code: string): boolean
	for _, finding in findings do
		if finding.code == code then
			return true
		end
	end
	return false
end

local function build(base: Types.VehicleSpec, parts: { string }, settings: { [string]: number }?): Types.VehicleSpec
	local result = Tuning.apply(base, { parts = parts, settings = settings })
	if not result.spec then
		error(result.errors[1].message, 2)
	end
	return result.spec
end

local function rejected(base: Types.VehicleSpec, setup: any, code: string)
	local result = Tuning.apply(base, setup)
	T.equal(result.ok, false, `{code} accepted`)
	T.equal(result.spec, nil)
	T.truthy(has(result.errors, code), `expected {code}, got {result.errors[1] and result.errors[1].code}`)
end

T.test("no parts: same data, different table", function()
	local built = build(hero, {})
	T.equal(SpecJson.encode(built), SpecJson.encode(hero))
	T.truthy(built ~= hero and built.engine ~= hero.engine and built.frontTire ~= hero.frontTire)
end)

T.test("a full build never touches the base spec", function()
	local before = SpecJson.encode(hero)
	local built = build(hero, {
		"intake_race",
		"exhaust_race",
		"engine_forged",
		"ecu_stage3",
		"turbo_big",
		"cooling_race",
		"clutch_race",
		"gearbox_sequential",
		"diff_rear_2way",
		"suspension_race",
		"alignment_kit",
		"tires_slick",
		"tire_width_40",
		"aero_rear_wing",
		"aero_front_splitter",
		"underbody_flat",
		"weight_race_shell",
	}, { rideHeight = 0.01, camberFront = -2, finalDrive = 1.1, wingAngle = 1.3 })
	T.truthy(SpecJson.encode(built) ~= before)
	T.equal(SpecJson.encode(hero), before)
end)

T.test("installation order does not matter", function()
	local parts =
		{ "ecu_stage2", "intake_sport", "turbo_hybrid", "exhaust_sport", "weight_panels", "suspension_coilover" }
	local reversed = {}
	for i = #parts, 1, -1 do
		table.insert(reversed, parts[i])
	end
	T.equal(SpecJson.encode(build(hero, parts)), SpecJson.encode(build(hero, reversed)))
end)

T.test("prerequisites, slots, compatibility and duplicates", function()
	rejected(hero, { parts = { "ecu_stage2" } }, "missing_prerequisite")
	rejected(hero, { parts = { "ecu_stage2", "intake_sport" } }, "missing_prerequisite")
	rejected(hero, { parts = { "turbo_big", "ecu_stage2", "intake_sport", "exhaust_sport" } }, "missing_prerequisite")
	rejected(hero, { parts = { "tires_sport", "tires_slick" } }, "slot_taken")
	rejected(hero, { parts = { "tires_sport", "tires_sport" } }, "duplicate_part")
	rejected(tomari, { parts = { "turbo_hybrid" } }, "incompatible")
	rejected(tomari, { parts = { "diff_rear_lsd" } }, "incompatible")
	rejected(hero, { parts = { "diff_front_lsd" } }, "incompatible")
end)

T.test("hostile input gives errors instead of exceptions", function()
	rejected(hero, { parts = { "no_such_part" } }, "unknown_part")
	rejected(hero, { parts = { 42 } }, "unknown_part")
	rejected(hero, { parts = "turbo_big" }, "malformed")
	rejected(hero, {}, "malformed")
	rejected(hero, nil, "malformed")
	rejected(hero, { parts = table.create(1000, "paint_custom") }, "malformed")
	rejected(hero, { parts = {}, settings = "x" }, "malformed")
	rejected(hero, { parts = {}, settings = { __index = 1 } }, "unknown_setting")
	rejected(hero, { parts = {}, settings = { camberFront = -1 } }, "setting_locked")
	for _, value in { 0 / 0, math.huge, -90, "3" } :: { any } do
		rejected(hero, { parts = { "alignment_kit" }, settings = { camberFront = value } }, "setting_range")
	end
end)

T.test("every reference in the parts data exists and prices are positive integers", function()
	local known: { [string]: boolean } = {}
	for _, setting in Tuning.settings() do
		known[setting.key] = false
	end
	local seen: { [string]: boolean } = {}
	for _, part in Tuning.parts() do
		T.truthy(not seen[part.id], `duplicate {part.id}`)
		seen[part.id] = true
		T.truthy(part.price > 0 and part.price % 1 == 0, part.id)
		T.equal(part.cosmetic, #part.effects == 0, `{part.id}: cosmetic flag`)
	end
	for _, part in Tuning.parts() do
		for _, group in part.requires do
			for _, id in group do
				T.truthy(seen[id], `{part.id} requires unknown {id}`)
			end
		end
		for _, id in part.conflicts do
			T.truthy(seen[id], `{part.id} conflicts with unknown {id}`)
		end
		for _, key in part.unlocks do
			T.truthy(known[key] ~= nil, `{part.id} unlocks unknown {key}`)
			known[key] = true
		end
	end
	for key, reachable in known do
		T.truthy(reachable, `no part unlocks {key}`)
	end
end)

-- Adds the first option of every open prerequisite.
local function complete(id: string): { string }
	local parts = { id }
	local index = 1
	while index <= #parts do
		for _, group in (Tuning.getPart(parts[index]) :: Tuning.Part).requires do
			local satisfied = false
			for _, option in group do
				satisfied = satisfied or table.find(parts, option) ~= nil
			end
			if not satisfied then
				table.insert(parts, group[1])
			end
		end
		index += 1
	end
	return parts
end

T.test("every fitting part can be installed on every car", function()
	local builds = 0
	for _, entry in Catalog.list() do
		for _, part in Tuning.parts() do
			if Tuning.fits(entry.spec, part) then
				local result = Tuning.apply(entry.spec, { parts = complete(part.id) })
				T.truthy(result.ok, `{entry.id} + {part.id}: {result.errors[1] and result.errors[1].message}`)
				builds += 1
			end
		end
	end
	T.truthy(builds > 250, `only {builds} combinations`)
end)

T.test("every setting changes the spec at both ends, the neutral value does not", function()
	local markgraf = spec("kaltenrode_markgraf_v8")
	for _, setting in Tuning.settings() do
		local owner: Tuning.Part?
		for _, part in Tuning.parts() do
			if table.find(part.unlocks, setting.key) and Tuning.fits(markgraf, part) then
				owner = part
				break
			end
		end
		assert(owner, setting.key)
		local parts = complete(owner.id)
		local delivered = SpecJson.encode(build(markgraf, parts))
		for _, value in { setting.min, setting.max } do
			T.truthy(
				SpecJson.encode(build(markgraf, parts, { [setting.key] = value })) ~= delivered,
				`{setting.key} = {value} has no effect`
			)
		end
	end
end)

T.test("ride height: aero force at the same true height is unchanged", function()
	local base = spec("veltrani_falcetta")
	local low = build(base, { "suspension_coilover" }, { rideHeight = 0 })
	T.near(base.cgHeight - low.cgHeight, base.aero.referenceHeight - low.aero.referenceHeight, 1e-9)
	T.truthy(low.cgHeight < base.cgHeight - 0.01, "coilovers must lower the car")
	local forward, right = vector.create(0, 0, -1), vector.create(1, 0, 0)
	for _, height in { 0.05, 0.075, 0.1 } do
		local _, a = Aero.evaluate(base.aero, 1, 1.2, forward * 50, right, forward, height, height)
		local _, b = Aero.evaluate(low.aero, 1, 1.2, forward * 50, right, forward, height, height)
		T.near(b / a, 1, 1e-6, `height {height}`)
	end
end)

T.test("weight reduction scales mass and inertia together", function()
	local light = build(tomari, { "weight_panels" })
	T.truthy(light.mass < tomari.mass)
	T.near(light.inertia.y / light.mass, tomari.inertia.y / tomari.mass, 1e-4)
end)

T.test("parts value and street legality are reported", function()
	local a = Tuning.apply(hero, { parts = { "intake_sport", "exhaust_sport" } })
	local intake, exhaust = Tuning.getPart("intake_sport"), Tuning.getPart("exhaust_sport")
	assert(intake and exhaust, "missing part")
	T.equal(a.partsValue, intake.price + exhaust.price)
	T.equal(a.streetLegal, true)
	T.equal(Tuning.apply(hero, { parts = { "tires_slick" } }).streetLegal, false)
end)

-- Simulated consequences ---------------------------------------------------------------------------

local BLOWER = { "intake_sport", "exhaust_sport", "ecu_stage2", "engine_forged", "supercharger_kit" }
local function plus(parts: { string }, id: string): { string }
	local result = table.clone(parts)
	table.insert(result, id)
	return result
end

T.test("more torque than the clutch holds: warning, and it really slips", function()
	local weak = Tuning.apply(saltpan, { parts = BLOWER })
	T.truthy(has(weak.warnings, "clutch_overload"), "no warning")
	local strong = Tuning.apply(saltpan, { parts = plus(BLOWER, "clutch_race") })
	T.truthy(not has(strong.warnings, "clutch_overload"), "warning in spite of the clutch upgrade")
	-- 4th gear, full load, engaged clutch: a holding clutch has no slip at all.
	local function slip(s: Types.VehicleSpec): number
		local world = ProvingGround.new(s, { speed = 38, assists = { autoShift = false } })
		world.sim.drivetrain.gear, world.sim.drivetrain.targetGear = 4, 4
		world.controls.throttle = 1
		local worst = 0
		ProvingGround.run(world, 5, function(w)
			if w.time > 1.5 then
				worst = math.max(worst, w.sim.drivetrain.clutchSlip)
			end
			return nil
		end)
		return worst
	end
	local weakSlip, strongSlip = slip(assert(weak.spec, "no spec")), slip(assert(strong.spec, "no spec"))
	print(string.format("        slip %.0f rad/s, with race clutch %.1f rad/s", weakSlip, strongSlip))
	T.truthy(weakSlip > 20, `overloaded clutch slips only {weakSlip} rad/s`)
	T.truthy(strongSlip < 2, `upgraded clutch slips {strongSlip} rad/s`)
end)

T.test("more power than the radiator handles: warning, heat, and cooling fixes it", function()
	local parts = plus(BLOWER, "clutch_race")
	local hot = Tuning.apply(saltpan, { parts = parts })
	T.truthy(has(hot.warnings, "cooling_deficit"), "no warning")
	local cool = Tuning.apply(saltpan, { parts = plus(parts, "cooling_race") })
	T.truthy(not has(cool.warnings, "cooling_deficit"), "warning in spite of the radiator")
	-- Long full-load climb on a 35 degC summer day
	local summer = Vehicle.defaultEnvironment()
	summer.airTemperature = 35
	local function climb(s: Types.VehicleSpec): number
		local world = ProvingGround.new(s, { speed = 28, slope = math.rad(18), env = summer })
		world.controls.throttle = 1
		ProvingGround.run(world, 100)
		return world.sim.telemetry.engineTemperature
	end
	local stock, hotEngine, coolEngine =
		climb(saltpan), climb(assert(hot.spec, "no spec")), climb(assert(cool.spec, "no spec"))
	local limit = saltpan.engine.overheatTemperature
	print(
		string.format(
			"        limit %.0f C: stock %.0f, blower %.0f, + radiator %.0f",
			limit,
			stock,
			hotEngine,
			coolEngine
		)
	)
	T.truthy(hotEngine > limit, `blower only reaches {hotEngine}`)
	T.truthy(coolEngine < limit and stock < limit, "cooled car overheats")
end)

T.test("a sensible road build beats the stock car by a clear margin", function()
	local tunedSpec = build(hero, {
		"intake_sport",
		"exhaust_sport",
		"ecu_stage2",
		"clutch_sport",
		"cooling_sport",
		"suspension_coilover",
		"diff_rear_lsd",
		"brake_pads_sport",
		"tires_semi_slick",
		"tire_width_20",
		"weight_interior",
	})
	local stock = Performance.index(Performance.measure(hero))
	local tuned = Performance.index(Performance.measure(tunedSpec))
	print(`        PI {stock} -> {tuned}`)
	T.truthy(tuned >= stock + 40, `{stock} -> {tuned}`)
end)

T.test("downforce raises the index", function()
	local stock = Performance.index(Performance.measure(hero))
	for _, wing in { 1, 1.5 } do
		local result = Tuning.apply(hero, {
			parts = { "aero_rear_wing", "aero_front_splitter" },
			settings = { wingAngle = wing },
		})
		local index = Performance.index(Performance.measure((assert(result.spec))))
		print(`        stock {stock}, wing angle {wing}: {index}`)
		T.truthy(index > stock)
	end
end)

T.test("no road engine without boost beats a racing engine", function()
	for _, entry in Catalog.list() do
		local base = entry.spec
		local displacement = assert(base.engine.displacement, entry.id)
		if base.engine.aspiration ~= "na" then
			continue
		end
		local result = Tuning.apply(base, {
			parts = { "engine_forged", "camshaft_sport", "intake_race", "exhaust_race", "ecu_stage3" },
		})
		local spec = assert(result.spec, `{entry.id}: no spec`)
		local peak = SpecAnalysis.figures(spec).peakTorque
		local pressure = 4 * math.pi * peak / (displacement * 1e-3) / 1e5
		T.between(pressure, 9, 15.5, `{entry.id}: mean effective pressure in bar`)
		T.truthy(peak > SpecAnalysis.figures(base).peakTorque * 1.005, "tuning must still help")
	end
end)

T.test("a tall car on slicks warns that it can roll over", function()
	local hiyori = assert(Catalog.get("kobune_hiyori_1600")).spec
	T.truthy(has(Tuning.apply(hiyori, { parts = { "tires_slick" } }).warnings, "rollover_risk"))
	for _, entry in Catalog.list() do
		T.truthy(not has(Tuning.apply(entry.spec, { parts = {} }).warnings, "rollover_risk"), entry.id)
	end
end)

T.test("a stronger clutch does not make the launch slower", function()
	local function to100(parts: { string }): number
		return ProvingGround.acceleration(assert(Tuning.apply(hero, { parts = parts }).spec), nil, 15).to100 :: number
	end
	local stock = to100({})
	T.truthy(to100({ "clutch_sport" }) < stock + 0.03)
	T.truthy(to100({ "clutch_race" }) < stock + 0.03)
end)

T.finish()
