--!strict
--[[
	One case for one car, one bill for one drive, and nobody pays for somebody else: the law side on its own, fed with
	sightings written by hand. Findings of the first review (H1 to H5, M1 to M7) are named at their tests.
]]
local Cases = require("../src/world/emergency/Cases")
local Config = require("../src/world/emergency/EmergencyConfig")
local Consequences = require("../src/world/emergency/Consequences")
local EmergencyTypes = require("../src/world/emergency/EmergencyTypes")
local Offences = require("../src/world/emergency/Offences")
local Perception = require("../src/world/emergency/Perception")
local Sim = require("./world_emergency_sim")
local Signals = require("../src/world/traffic/Signals")
local Streets = require("../src/world/emergency/Streets")
local T = require("./support/T")

local streets = Sim.streets
type Sighting = EmergencyTypes.Sighting

local way = streets.list[1]
for _, item in streets.list do
	way = if item.length > way.length then item else way
end
local FAST = way.limit * Config.RECKLESS.factor + Config.RECKLESS.extra + 2 -- reckless
local BRISK = way.limit * Config.SPEEDING.factor + Config.SPEEDING.extra + 1 -- speeding

local function car(track: number, along: number, speed: number, plate: string?, on: Streets.Way?): Sighting
	local position, heading = Streets.place(streets, { way = (on or way).index, along = along })
	return {
		track = track,
		unit = 1,
		time = 0,
		position = position,
		heading = heading,
		speed = speed,
		description = { body = "coupe", colour = "white", plate = plate },
		permit = false,
		impact = 0,
		bystanders = 0,
	}
end

type Desk = {
	time: number,
	cases: Cases.Cases,
	closed: { Cases.Event },
	opened: number,
	found: number,
	asked: number,
}
local function desk(): Desk
	return { time = 1000, cases = Cases.new(streets, Sim.program), closed = {}, opened = 0, found = 0, asked = 0 }
end

-- away: m from the car to the only unit
local function step(d: Desk, seen: { Sighting }, away: number?, more: any?)
	d.time += 0.1
	for _, item in seen do
		item.time = d.time
	end
	local teams: { [number]: { [number]: EmergencyTypes.Pose } } = {}
	for _, case in d.cases.list do
		teams[case.id] = if away and seen[1]
			then { [1] = { position = seen[1].position + vector.create(away, 0, 0), heading = 0, speed = 0 } }
			else {}
	end
	local observations: EmergencyTypes.Observations = { time = d.time, sightings = seen, reports = {} }
	for key, value in more or {} do
		(observations :: any)[key] = value
	end
	Cases.step(d.cases, d.time, 0.1, observations, teams)
	for _, event in d.cases.events do
		if event.kind == "closed" then
			table.insert(d.closed, event)
		elseif event.kind == "opened" then
			d.opened += 1
		elseif event.kind == "found" then
			d.found += 1
		elseif event.kind == "stop_request" then
			d.asked += 1
		end
	end
end

local function wait(d: Desk, seconds: number)
	for _ = 1, seconds * 10 do
		step(d, {})
	end
end

local function fugitive(level: number, plate: string?): (Desk, Cases.Case)
	local d = desk()
	local seen = car(1, 50, FAST, plate)
	seen.time = d.time
	local case = Cases.stage(d.cases, seen, level)
	step(d, { seen })
	return d, case
end

local function outcomes(d: Desk): string
	local parts = {}
	for _, event in d.closed do
		table.insert(parts, `{event.outcome} L{event.level}`)
	end
	return table.concat(parts, ", ")
end

local function stop(d: Desk, track: number, plate: string?, seconds: number?, along: number?)
	for _ = 1, (seconds or 10) * 10 do
		step(d, { car(track, along or 600, 0, plate) }, 5)
	end
end

T.test("H1: back in view after a corner he is the same case, pays once and as one who fled", function()
	for _, gap in { 1.5, 2, 3, 3.9, 8 } do
		for _, speed in { FAST, way.limit } do
			local d = fugitive(3, "AAA")
			wait(d, gap)
			for i = 1, 60 do
				step(d, { car(2, 100 + i * 0.1 * speed, speed) }) -- too far to read
			end
			T.equal(#d.cases.list, 1, `{gap} s`)
			stop(d, 2, "AAA")
			T.equal(outcomes(d), "stopped L3", `{gap} s out of view, then {speed} m/s`)
			T.equal(#d.cases.list, 0)
		end
	end
end)

T.test("H3: a lookalike never lends his plate to a case and never pays for it", function()
	local d, case = fugitive(4, nil)
	wait(d, 5)
	for i = 1, 20 do
		step(d, { car(2, 100 + i, way.limit, "INNOCENT") })
	end
	wait(d, 5)
	T.equal(case.record.description.plate, nil, "forgotten with him")
	stop(d, 3, "INNOCENT")
	T.equal(outcomes(d), "released L1")

	-- A photo
	d, case = fugitive(3, nil)
	wait(d, 6)
	local other = car(9, 300, BRISK, "OTHER")
	step(d, {}, nil, {
		reports = {
			{
				source = "camera",
				observedAt = d.time - 2,
				position = other.position,
				heading = other.heading,
				speed = other.speed,
				description = other.description,
				offence = "speeding",
			},
		},
	})
	T.equal(case.record.description.plate, nil)
	stop(d, 3, "OTHER")
	T.equal(outcomes(d), "released L1")

	-- His plate is known, the other one's is read: let go at once
	d, case = fugitive(3, "AAA")
	wait(d, 5)
	step(d, { car(2, 100, 10) })
	T.truthy(case.wanted, "in doubt")
	step(d, { car(2, 100, 10, "BBB") })
	T.equal(case.phase, "search")
	T.equal(case.record.description.plate, "AAA")
	T.equal(case.level, 3)
end)

T.test("M2: a plate once read clears that car for as long as it is in view", function()
	local d = fugitive(4, "AAA")
	wait(d, 5)
	for round = 1, 4 do
		for i = 1, 10 do
			step(d, { car(2, 100 + i, 10, if i == 1 and round == 1 then "BBB" else nil) }, 30)
		end
	end
	T.equal(d.found, 0)
	T.equal(d.asked, 0)
end)

T.test("H4: a pursuit nobody can end is broken off, and that is the end of it for a while", function()
	local d = desk()
	local last, shortest = nil :: number?, math.huge
	for i = 1, 12000 do
		local before = d.opened
		step(d, { car(1, 50 + i * 0.5 % 800, FAST, "AAA") }, 25)
		if d.opened > before and last then
			shortest = math.min(shortest, d.time - last)
		end
		if d.cases.events[1] and #d.closed > 0 and d.cases.events[#d.cases.events].kind == "closed" then
			last = d.time
		end
	end
	T.between(#d.closed, 3, 5, "20 minutes in view, dangerous all the time")
	for _, event in d.closed do
		T.equal(event.outcome, "recorded")
	end
	T.truthy(shortest >= Config.PAUSE_DANGEROUS, `{shortest} s`)
	-- Behind the next corner he has a new track; until the plate is read he is left alone, too
	d = desk()
	for i = 1, 2700 do
		step(d, { car(1, 50 + i * 0.5 % 800, FAST, "AAA") }, 25)
	end
	T.equal(outcomes(d), "recorded L3")
	wait(d, 3)
	for i = 1, 100 do
		step(d, { car(2, 100 + i, FAST, if i > 50 then "AAA" else nil) }, 25)
	end
	T.equal(d.opened, 1)
end)

T.test("H5: a call about a drive that is dealt with opens nothing", function()
	for _, plate in { "AAA", "" } do
		local d = desk()
		for i = 1, 60 do
			step(d, { car(1, 50 + i, FAST, "AAA") }, 60)
		end
		stop(d, 1, "AAA", 6, 200)
		T.equal(outcomes(d), "complied L3")
		local scene = car(1, 60, FAST)
		for _, ago in { 6, 12, 1 } do
			step(d, { car(1, 200, 0, "AAA") }, 5, {
				reports = {
					{
						source = "witness",
						observedAt = d.time - ago,
						position = scene.position,
						heading = 0,
						speed = 0,
						description = { body = "coupe", colour = "white", plate = if plate ~= "" then plate else nil },
						offence = "dangerous",
					},
				},
			})
		end
		for i = 1, 300 do
			step(d, { car(1, 200 + i * 0.1 * way.limit, way.limit, "AAA") }, 5)
		end
		T.equal(d.opened, 1)
		T.equal(#d.cases.list, 0)
	end
end)

T.test("M1: every case ends, also when no unit gets near and when he keeps coming and going", function()
	for _, away in { 60, 25 } do
		local d = desk()
		for i = 1, 40 do
			step(d, { car(1, 50 + i, BRISK, "AAA") })
		end
		T.equal(d.opened, 1)
		for _ = 1, 1200 do
			step(d, { car(1, 100, 0, "AAA") }, away)
		end
		T.equal(outcomes(d), if away == 60 then "released L1" else "complied L1", `unit at {away} m`)
	end
	local d = fugitive(4, "AAA")
	local track, first = 1, d.time
	while #d.closed == 0 and d.time - first < 2000 do
		wait(d, 30)
		track += 1
		for i = 1, 20 do
			step(d, { car(track, 100 + i, FAST, "AAA") }, 60)
		end
	end
	T.truthy(d.time - first <= Config.LONGEST + 40, `{d.time - first} s`)
end)

T.test("M5: a reset ends the case at the price of a stop, not cheaper; forced ones at the small fine", function()
	local function away(level: number, forced: boolean, tracks: { number }): Desk
		local d = fugitive(level, "AAA")
		step(d, {}, nil, { departures = { { tracks = tracks, forced = forced } } })
		return d
	end
	T.equal(outcomes(away(3, false, { 1 })), "abandoned L3")
	T.equal(outcomes(away(2, true, { 1 })), "excused L2")
	T.equal(outcomes(away(1, false, { 1 })), "released L1", "nobody had asked him yet")
	T.equal(outcomes(away(3, false, { 7 })), "", "somebody else")
	-- Out of view as well
	local d = fugitive(3, "AAA")
	wait(d, 20)
	step(d, {}, nil, { departures = { { tracks = { 1 }, forced = false } } })
	T.equal(outcomes(d), "abandoned L3")
	T.equal(d.closed[1].track, 1, "the host can tell whom to charge")

	-- The senses: a new number, the old ones named once, and no photo of the leap
	local p = Perception.new(streets, Sim.lines, {}, 1)
	local position, heading = Streets.place(streets, { way = way.index, along = 40 })
	local eye = { id = 1, position = (Streets.place(streets, { way = way.index, along = 20 })), heading = heading }
	local truth: Perception.Truth = {
		id = 5,
		position = position,
		velocity = vector.zero,
		heading = heading,
		body = "coupe",
		colour = "white",
		plate = "AAA",
		lamps = true,
	}
	local function look(time: number, here: boolean): EmergencyTypes.Observations
		return Perception.observe(p, time, if here then { truth } else {}, { eye }, {}, Sim.DAY)
	end
	T.equal(look(0, true).sightings[1].track, 1)
	Perception.reset(p, 5, true)
	local after = look(0.1, true)
	T.equal(after.sightings[1].track, 2)
	local departures = after.departures or {}
	T.equal(#departures, 1)
	T.equal(departures[1].tracks[1], 1)
	T.equal(departures[1].forced, true)
	T.equal(#(look(0.2, true).departures or {}), 0)
	-- However often he was found again: every number is named
	local time = 0.2
	for _ = 1, 40 do
		time += 1.5
		look(time, true)
	end
	Perception.reset(p, 5, true)
	time += 0.1
	local many = (look(time, true).departures or {})[1].tracks
	T.truthy(table.find(many, 2) and #many == 41, `{#many} numbers`)
	-- Left the server
	departures = look(time + 0.1, false).departures or {}
	T.equal(departures[1].tracks[1], 43)
	T.equal(Perception.owner(p, 43), 5, "still known for the bill")
end)

T.test("M5: a leap the host did not announce counts as one of its own, a hitch of the server does not", function()
	local p = Perception.new(streets, Sim.lines, {}, 1)
	local position, heading = Streets.place(streets, { way = way.index, along = 40 })
	local function look(time: number, at: vector): { EmergencyTypes.Departure }
		local eye = { id = 1, position = at + vector.create(8, 0, 0), heading = heading }
		return Perception.observe(p, time, {
			{
				id = 5,
				position = at,
				velocity = vector.zero,
				heading = heading,
				body = "coupe",
				colour = "white",
				plate = "AAA",
				lamps = true,
			},
		}, { eye }, {}, Sim.DAY).departures or {}
	end
	look(0, position)
	T.equal(#look(0.9, position + vector.create(60, 0, 0)), 0, "60 m in 0.9 s")
	local departures = look(1, position + vector.create(500, 0, 0))
	T.equal(#departures, 1)
	T.equal(departures[1].forced, true)
	T.equal(#departures[1].tracks, 1)
	T.equal(Perception.owner(p, 1), 5)
	T.equal(Perception.owner(p, 2), 5)
end)

-- A wanted car of level 4 with a known plate, 5 s out of view, then one that looks like it, plate unread
local function doubt(offends: boolean): (Desk, Cases.Case)
	local d, case = fugitive(4, "AAA")
	wait(d, 5)
	for i = 1, 40 do
		step(d, { car(2, 100 + i * 2, if offends then BRISK else 10) }, 60)
	end
	T.truthy(case.wanted, "in doubt")
	T.equal(case.level, if offends then 1 else 0)
	return d, case
end
local function depart(d: Desk, tracks: { number })
	step(d, {}, nil, { departures = { { tracks = tracks, forced = false } } })
end

T.test("N1: whoever leaves in doubt answers for the account that is his", function()
	for _, offends in { false, true } do
		-- He is both, and the host knows it
		local d = doubt(offends)
		depart(d, { 1, 2 })
		T.equal(outcomes(d), "abandoned L4")
		T.equal(#d.cases.list, 0)
		-- Only the lookalike left
		local case
		d, case = doubt(offends)
		depart(d, { 2 })
		T.equal(outcomes(d), if offends then "released L1" else "")
		T.equal(#d.cases.list, 1)
		T.equal(case.phase, "search")
		T.equal(case.level, 4)
		T.equal(case.record.description.plate, "AAA")
		-- Only the wanted one left; the other answers for himself
		d, case = doubt(offends)
		depart(d, { 1 })
		T.equal(outcomes(d), "abandoned L4")
		T.equal(d.closed[1].track, 1)
		T.equal(#d.cases.list, if offends then 1 else 0)
		if offends then
			T.equal(d.cases.list[1].level, 1)
			T.equal(d.cases.list[1].track, 2)
		end
	end
end)

T.test("a wanted car in a race closes its own account, not that of the car in doubt", function()
	for _, offends in { false, true } do
		local d = doubt(offends)
		local racer = car(3, 60, 10, "AAA")
		racer.permit = true
		step(d, { car(2, 182, if offends then BRISK else 10), racer })
		T.equal(outcomes(d), "abandoned L4")
		T.equal(d.closed[1].track, 3)
		T.equal(#d.cases.list, if offends then 1 else 0)
		if offends then
			T.equal(d.cases.list[1].level, 1)
			T.equal(d.cases.list[1].track, 2)
		end
	end
end)

T.test("N2: a stop in doubt ends the account of that car alone", function()
	for _, offends in { false, true } do
		local d, case = doubt(offends)
		stop(d, 2, nil, 20)
		T.equal(outcomes(d), if offends then "complied L1" else "released L1")
		T.equal(d.closed[1].track, 2)
		T.equal(#d.cases.list, 1)
		T.equal(case.phase, "search")
		T.equal(case.level, 4)
		-- It was him after all
		for i = 1, 20 do
			step(d, { car(2, 600 + i, 10, "AAA") }, 20)
		end
		T.equal(case.phase, "pursuit")
	end
	-- No unit gets near it, and the longest time: the one in view never pays for the wanted one
	local d, case = doubt(false)
	for _ = 1, Config.NOTICE * 10 do
		step(d, { car(2, 600, 0) }, 60)
	end
	T.equal(outcomes(d), "released L1")
	T.equal(case.phase, "search")
	d, case = doubt(false)
	case.age = Config.LONGEST
	step(d, { car(2, 190, 10) }, 60)
	T.equal(outcomes(d), "escaped_known L4")
	T.equal(d.closed[1].track, 1)
	d, case = doubt(true)
	case.age = Config.LONGEST
	step(d, { car(2, 190, BRISK) }, 60)
	T.equal(outcomes(d), "released L1, escaped_known L4")
	T.equal(d.closed[1].track, 2)
	T.equal(d.closed[2].track, 1)
end)

T.test("N3: the pause covers small offences; danger counts again after 45 s, a departure gives none", function()
	local function again(speed: number, after: number): number
		local d = desk()
		for i = 1, 40 do
			step(d, { car(1, 50 + i, BRISK, "AAA") }, 30)
		end
		stop(d, 1, "AAA", 6)
		T.equal(outcomes(d), "complied L1")
		wait(d, after)
		for i = 1, 40 do
			step(d, { car(2, 100 + i, speed, "AAA") }, 30)
		end
		return d.opened - 1
	end
	T.equal(again(FAST, 30), 0)
	T.equal(again(FAST, 60), 1)
	T.equal(again(BRISK, 60), 0)
	T.equal(again(BRISK, 280), 0)
	T.equal(again(BRISK, 310), 1)
	local d = fugitive(1, "AAA")
	depart(d, { 1 })
	T.equal(outcomes(d), "released L1")
	for i = 1, 40 do
		step(d, { car(2, 100 + i, BRISK, "AAA") }, 30)
	end
	T.equal(d.opened, 1, "at once; the first was staged")
end)

T.test("a clock that is set back does not leave paid drivers alone for ever", function()
	local d = desk()
	for i = 1, 40 do
		step(d, { car(1, 50 + i, BRISK, "AAA") }, 30)
	end
	stop(d, 1, "AAA", 6)
	d.time -= 900
	for i = 1, 40 do
		step(d, { car(5, 100 + i, BRISK, "AAA") }, 30)
	end
	T.equal(d.opened, 2)
end)

T.test("M6: a race of his own ends the case, is no way out of it, and takes nobody else's", function()
	local function race(d: Desk, track: number, plate: string?)
		for i = 1, 30 do
			local seen = car(track, 50 + i, FAST, plate)
			seen.permit = true
			step(d, { seen }, 5)
		end
	end
	local d = fugitive(3, "AAA")
	race(d, 1, "AAA")
	T.equal(outcomes(d), "abandoned L3")
	T.equal(#d.cases.list, 0)
	d = desk()
	race(d, 1, "AAA")
	T.equal(d.opened, 0)
	d = fugitive(3, "AAA")
	wait(d, 5)
	race(d, 2, nil)
	T.equal(d.found, 0, "a racer who looks like him")
	T.equal(d.cases.list[1].phase, "search")
end)

T.test("M7: what a car does under the eyes of a unit counts for that car, whoever it was before", function()
	local d = desk()
	local scene = car(1, 60, FAST)
	step(d, {}, nil, {
		reports = {
			{
				source = "witness",
				observedAt = d.time - 10,
				position = scene.position,
				heading = 0,
				speed = 0,
				description = scene.description,
				offence = "dangerous",
			},
		},
	})
	for i = 1, 300 do
		step(d, { car(1, 50 + i * 0.1 * FAST % 900, FAST, "AAA") }, 20)
	end
	stop(d, 1, "AAA")
	T.equal(outcomes(d), "stopped L3")
	-- A lookalike with an offence of his own: his bill has his own level, the wanted one stays wanted
	d = fugitive(4, "AAA")
	wait(d, 5)
	for i = 1, 40 do
		step(d, { car(2, 100 + i, BRISK) }, 60)
	end
	step(d, { car(2, 150, BRISK, "BBB") }, 60)
	T.equal(#d.cases.list, 2)
	stop(d, 2, "BBB", 5)
	T.equal(outcomes(d), "complied L1")
	T.equal(d.cases.list[1].level, 4)
	T.equal(d.cases.list[1].phase, "search")
end)

T.test("a plate that got away is known to flee: the next offence starts at level 2", function()
	for later, level in { [100] = 2, [400] = 1 } do
		local d = fugitive(2, "AAA")
		wait(d, 95)
		T.equal(outcomes(d), "escaped_known L2")
		wait(d, later)
		for i = 1, 30 do
			step(d, { car(5, 100 + i, way.limit, "AAA") }, 60)
		end
		T.equal(#d.cases.list, 0, "driving on is no offence")
		for i = 1, 90 do
			step(d, { car(5, 130 + i, BRISK, "AAA") }, 60)
		end
		T.equal(#d.cases.list, 1)
		T.equal(d.cases.list[1].level, level)
	end
end)

T.test("nobody is asked to stop on a level crossing or in a tunnel, and a stop there waits", function()
	local net = streets.graph.net
	local places = 0
	for _, item in streets.list do
		for _, zone in item.noStop do
			local middle = math.clamp((zone.from + zone.to) / 2, 1, item.length - 1)
			if streets.graph.net.nodes[item.node].control == "level_crossing" or zone.from > 20 then
				places += 1
				local d = desk()
				local seen = car(1, middle, 1.5, "AAA", item)
				seen.time = d.time
				Cases.stage(d.cases, seen, 1)
				for _ = 1, 100 do
					step(d, { car(1, middle, 1.5, "AAA", item) }, 10)
				end
				T.equal(d.asked, 0)
				local clear = if zone.from > 30 then zone.from - 20 else zone.to + 20
				if clear > 0 and clear < item.length then
					step(d, { car(1, clear, 1.5, "AAA", item) }, 10)
					T.equal(d.asked, 1, "a little further")
					for _ = 1, 100 do
						step(d, { car(1, middle, 0, "AAA", item) }, 10)
					end
					T.equal(#d.closed, 0, "he may roll on")
				end
			end
		end
	end
	T.truthy(places >= 5, `{places} of {#net.edges} streets`)
end)

T.test("M3: whoever was struck is excused for some seconds, reported or not", function()
	-- before: his speed until then. From 1 s on he speeds up, at once or as fast as an engine may.
	local function run(struck: boolean?, jump: boolean, before: number?): any
		local watch, found = Offences.new(), {} :: { [string]: boolean }
		for i = 0, 100 do
			local time = i * 0.1
			local speed = if time < 1
				then before or 0
				elseif jump then FAST
				else math.min((before or 0) + (time - 1) * 24, FAST)
			local seen = car(1, 100 + math.max(time - 1, 0) * FAST, speed)
			seen.time = time
			seen.struck = if struck and i == 10 then true else nil
			local offence = Offences.watch(watch, streets, Sim.program, seen)
			if offence and time < 1 + Config.STRUCK_TIME then
				found[offence] = true
			end
		end
		return found
	end
	T.truthy(run(nil, false).dangerous, "without a blow it counts")
	T.equal(next(run(true, false)), nil)
	T.equal(next(run(nil, true)), nil, "from 0 to that speed in a tenth of a second")
	T.truthy(run(true, false, FAST).dangerous, "whoever drove like that before the blow goes on answering for it")
end)

T.test("a push excuses what it causes, never his own speed", function()
	local function run(pushed: boolean, speed: number, impact: number): any
		local watch, found = Offences.new(), {} :: { [string]: boolean }
		for i = 0, 60 do
			local seen = car(1, 60 + i * 0.1 * speed, speed)
			seen.time, seen.pushed, seen.impact = i * 0.1, pushed, if i == 30 then impact else 0
			local offence = Offences.watch(watch, streets, Sim.program, seen)
			if offence then
				found[offence] = true
			end
		end
		return found
	end
	T.truthy(run(true, FAST, 0).dangerous, "two friends bumper to bumper")
	T.truthy(run(true, BRISK, 0).speeding)

	-- One blow every 5 s, while he drives as he likes and rams somebody now and then
	local chain, chained = Offences.new(), {} :: { [string]: boolean }
	for i = 0, 600 do
		local speed = math.min(8 + math.max(i - 5, 0) * 0.4, FAST)
		local seen = car(1, 60 + (i * speed * 0.1) % 60, speed)
		seen.time, seen.struck = i * 0.1, if i % 50 == 4 then true else nil
		seen.impact = if i % 100 == 99 then 12 else 0
		local offence = Offences.watch(chain, streets, Sim.program, seen)
		if offence then
			chained[offence] = true
		end
	end
	T.truthy(chained.dangerous and chained.collision, "a chain of blows is no free pass")

	-- Struck and pushed into a unit in one and the same look
	local watch = Offences.new()
	local seen = car(1, 60, 5)
	seen.time = 0
	Offences.watch(watch, streets, Sim.program, seen)
	seen = car(1, 60.5, 5)
	seen.time, seen.struck, seen.impact = 0.1, true, 11
	T.equal(Offences.watch(watch, streets, Sim.program, seen), nil)
	seen = car(1, 61, 5)
	seen.time, seen.impact = Config.STRUCK_TIME + 1, 11
	T.equal(Offences.watch(watch, streets, Sim.program, seen), "collision", "later it is his")

	-- Over a red light, pushed and on his own
	local ways = {}
	for _, item in streets.list do
		if streets.graph.net.nodes[item.node].control == "signal" and item.length > 60 then
			table.insert(ways, item)
		end
	end
	for _, item in ways do
		for _, pushed in { false, true } do
			local light, run2 = Offences.new(), nil :: string?
			local start = 0
			while Signals.aspect(Sim.program, item.node, item.group, start) ~= "red" do
				start += 1
			end
			start += 3
			for i = 0, 20 do
				local at = car(1, math.min(item.stop - 8 + i, item.length), 10, nil, item)
				at.time, at.pushed = start + i * 0.1, pushed
				run2 = run2 or Offences.watch(light, streets, Sim.program, at)
			end
			if
				Signals.aspect(Sim.program, item.node, item.group, start + 2) == "red"
				and item.length - item.stop > 2
			then
				T.equal(run2, if pushed then nil else "red_light")
			end
		end
	end

	-- What Perception makes of it: neither the officer nor a caller
	local position, heading = Streets.place(streets, { way = way.index, along = 60 })
	local eye = { id = 1, position = (Streets.place(streets, { way = way.index, along = 40 })), heading = heading }
	for own, blamed in { [11] = false, [20] = true } do
		local p = Perception.new(streets, Sim.lines, {}, 1)
		local calls = 0
		for i = 0, 400 do
			local result = Perception.observe(p, i * 0.1, {
				{
					id = 1,
					position = position,
					velocity = vector.zero,
					heading = heading,
					body = "coupe",
					colour = "white",
					plate = "AAA",
					lamps = true,
					pushed = 10,
					contact = if i == 0
						then {
							with = "unit" :: "unit",
							toward = vector.create(0, 0, -1),
							own = vector.create(0, 0, -own),
							other = vector.zero,
						}
						else nil,
				},
			}, { eye }, { position + vector.create(3, 0, 3) }, { daylight = 1, rain = 0, fog = 0 })
			calls += #result.reports
			if i == 0 then
				T.equal(result.sightings[1].impact > 0, blamed, `{own} m/s with a push of 10`)
			end
		end
		T.equal(calls > 0, blamed, "the caller")
	end
end)

T.test("M4: only cars and people count, and the one who drives into the other", function()
	local position, heading = Streets.place(streets, { way = way.index, along = 60 })
	local eye = { id = 1, position = (Streets.place(streets, { way = way.index, along = 40 })), heading = heading }
	local ahead = vector.create(0, 0, -4)
	local function hit(with: any, own: number, other: number, toward: vector?): (number, boolean)
		local p = Perception.new(streets, Sim.lines, {}, 1)
		local seen = Perception.observe(p, 0, {
			{
				id = 1,
				position = position,
				velocity = vector.zero,
				heading = heading,
				body = "coupe",
				colour = "white",
				plate = "AAA",
				lamps = true,
				contact = {
					with = with,
					toward = toward or ahead,
					own = vector.create(0, 0, -own),
					other = vector.create(0, 0, -other),
				},
			},
		}, { eye }, {}, Sim.DAY).sightings[1]
		return seen.impact, seen.struck == true
	end
	local function expect(name: string, impact: number, struck: boolean, a: number, b: boolean)
		T.near(a, impact, 1e-4, name)
		T.equal(b, struck, name)
	end
	expect("into a slower car", 8, false, hit("vehicle", 20, 12))
	expect("into a standing unit", 9, false, hit("unit", 9, 0))
	expect("a person", 6, false, hit("person", 6, 0))
	expect("a wall", 0, false, hit("object", 30, 0))
	expect("struck from behind", 0, true, hit("vehicle", 3, 12, -ahead))
	expect("struck while standing", 0, true, hit("vehicle", 0, -10))
	expect("another player who braked before him", 0, false, hit("player", 20, 5))
	expect("struck by a player", 0, true, hit("player", 0, 9, -ahead))
	-- Side by side at 30 against 20 m/s, the other half a car ahead: the normal says how hard, not the middles
	expect("a scrape", 0, false, hit("vehicle", 30, 20, vector.create(1, 0, 0)))
	expect("driving apart", 0, false, hit("vehicle", 5, 9))
	expect("nonsense", 0, false, hit("vehicle", 0 / 0, 0))
	expect("no direction", 0, false, hit("vehicle", 20, 0, vector.zero))
end)

T.test("whoever is known never gets off cheaper than by pulling over", function()
	local function price(outcome: Consequences.Outcome, level: number, cash: number): number
		return Consequences.of(outcome, level, cash).fine
	end
	for _, cash in { 1000, 100000, 1e7 } do
		local least = price("complied", 1, cash)
		for level = 1, 4 do
			for _, outcome in { "stopped", "recorded", "abandoned", "escaped_known" } :: { Consequences.Outcome } do
				T.truthy(price(outcome, level, cash) > least, `{outcome} {level}`)
			end
			T.equal(price("excused", level, cash), least)
		end
	end
	-- Flat out from the first second on, plate read once: out of view for good
	local d = desk()
	for i = 1, 60 do
		step(d, { car(1, 50 + i * 3, FAST, if i < 5 then "AAA" else nil) }, 60)
	end
	wait(d, 200)
	T.equal(outcomes(d), "escaped_known L3")
	-- Asked, then gone
	d = desk()
	for i = 1, 90 do
		step(d, { car(1, 50 + i * 2, BRISK, "AAA") }, 30)
	end
	wait(d, 200)
	T.equal(outcomes(d), "escaped_known L2")
end)

T.finish()
