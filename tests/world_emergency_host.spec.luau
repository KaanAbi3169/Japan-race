--!strict
-- What the host of the police takes from pure modules: lamps, texts, and how a case ends when its driver is moved.
local Beacon = require("../src/world/emergency/Beacon")
local Cases = require("../src/world/emergency/Cases")
local Consequences = require("../src/world/emergency/Consequences")
local EmergencyTypes = require("../src/world/emergency/EmergencyTypes")
local LaneDriver = require("../src/world/emergency/LaneDriver")
local Perception = require("../src/world/emergency/Perception")
local Police = require("../src/shared/localization/Police")
local Sim = require("./world_emergency_sim")
local Streets = require("../src/world/emergency/Streets")
local T = require("./support/T")
local VehicleKinds = require("../src/world/traffic/VehicleKinds")

T.test("the lamps stay below three flashes a second, and stand still with reduced motion", function()
	for _, from in { 0, 0.3, 1_700_000_000.27 } do
		local flashes, before = 0, nil :: { number }?
		for i = 0, 999 do
			local left, right = Beacon.at(from + i / 100, false)
			T.truthy(left + right == 1, "never both, never none")
			if before and (left > before[1] or right > before[2]) then
				flashes += 1
			end
			before = { left, right }
		end
		T.between(flashes / 10, 1, 2.2, "flashes a second of both lamps together")
	end
	local left, right = Beacon.at(0, true)
	for i = 0, 200 do
		local a, b = Beacon.at(i / 50, true)
		T.truthy(a == left and b == right and a > 0 and a < 0.6)
	end
end)

T.test("every message of the rules has a text", function()
	local outcomes: { Consequences.Outcome } =
		{ "complied", "stopped", "recorded", "abandoned", "excused", "released", "escaped", "escaped_known" }
	for _, outcome in outcomes do
		T.truthy(Police[Consequences.of(outcome, 1, 1000).message], outcome)
	end
	for _, key in { "stop_request", "lost", "found", "level.2", "level.3", "level.4" } do
		T.truthy(Police[`police.{key}`], key)
	end
end)

T.test("the traffic never drives a car of the police", function()
	T.equal(VehicleKinds.KINDS[VehicleKinds.POLICE].id, "police_car")
	T.equal(VehicleKinds.KINDS[VehicleKinds.POLICE].share, 0)
end)

-- One suspect with a unit behind him and a case at a level
local function scene(level: number, asked: boolean): (Sim.Sim, Cases.Case)
	local sim = Sim.new(3)
	Sim.addSuspect(sim, "stubborn", { way = 7, along = 80 }, 3, 12)
	Sim.placeUnit(sim, 1, { way = 7, along = if asked then 50 else 20 }, 12) -- 60 m: too far to ask him meanwhile
	Sim.step(sim)
	local seen = assert(sim.observations.sightings[1])
	local case = Cases.stage(sim.world.cases, seen, level)
	case.asked = asked
	return sim, case
end

T.test("a preview says what the rules decide a moment later, and changes nothing", function()
	local expected: { { any } } = {
		{ 1, true, false, "abandoned" },
		{ 1, true, true, "excused" },
		{ 1, false, false, "released" },
		{ 3, false, false, "abandoned" },
	}
	for _, row in expected do
		local sim, case = scene(row[1], row[2])
		local cases = sim.world.cases
		local tracks = Perception.tracks(sim.perception, 1)
		T.equal(#tracks, 1)
		local departure: EmergencyTypes.Departure = { tracks = tracks, forced = row[3] }
		local events = Cases.preview(cases, departure, sim.time)
		T.equal(#events, 1)
		T.equal(events[1].outcome, row[4])
		T.equal(events[1].case, case.id)
		T.truthy(#cases.list == 1 and cases.list[1] == case and #cases._settled == 0, "still open")
		table.clear(sim.events)
		Perception.reset(sim.perception, 1, row[3])
		T.equal(#Perception.tracks(sim.perception, 1), 0)
		for _ = 1, 10 do
			Sim.step(sim)
		end
		local real
		for _, item in sim.events do
			real = if item.event.kind == "closed" and item.event.case == case.id then item.event.outcome else real
		end
		T.equal(real, row[4], "the rules agree")
	end
	T.equal(#Cases.preview(scene(1, true).world.cases, { tracks = { 99 }, forced = false }, 0), 0)
end)

T.test("a unit stops at the barrier of a race and finds its way round it", function()
	local streets = Streets.new(Sim.streets.graph)
	local tried, detours = 0, 0
	for _, way in streets.list do
		local exit = way.exits[1]
		local into = if exit then streets.ways[exit.way] else nil
		if not exit or not into or into.edge == way.edge or way.length < 80 or tried >= 12 then
			continue
		end
		tried += 1
		Streets.close(streets, { [into.edge] = true }, {})
		Streets.refresh(streets, #streets.list)
		T.equal(streets.stale, 0)
		local open = streets.list[(tried * 11) % #streets.list + 1]
		if open.edge ~= into.edge and open.edge ~= way.edge then
			local time = Streets.travel(streets, { way = way.index, along = 0 }, { way = open.index, along = 5 })
			detours += if time < Streets.SHUT then 1 else 0
		end
		-- The one it follows is in the closed street
		local driver = LaneDriver.new(streets, { way = way.index, along = way.stop - 70 }, 12)
		for i = 1, 400 do
			LaneDriver.follow(driver, streets, {
				unit = 1,
				behaviour = "pursue",
				place = vector.zero,
				heading = 0,
				spot = { way = into.index, along = into.length / 2 },
				gap = 0,
				speed = 20,
				arrive = 10,
				ahead = nil,
				turn = false,
				signal = "siren",
				case = 1,
				evidence = nil,
			}, 0.1)
			T.truthy(streets.ways[driver.way].edge ~= into.edge, `way {way.index}, {i / 10} s: drives into the race`)
		end
		Streets.close(streets, {}, {})
		Streets.refresh(streets, #streets.list)
	end
	T.truthy(tried >= 8 and detours >= 8, `{tried} ways, {detours} detours`)
end)

T.finish()
