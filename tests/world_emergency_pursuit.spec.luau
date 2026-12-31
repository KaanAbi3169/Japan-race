--!strict
-- The five tests POLICE_SYSTEM.md asks for, on whole pursuits through the district, and what else holds for all of them.
local Cases = require("../src/world/emergency/Cases")
local Dispatcher = require("../src/world/emergency/Dispatcher")
local EmergencyConfig = require("../src/world/emergency/EmergencyConfig")
local EmergencyTypes = require("../src/world/emergency/EmergencyTypes")
local LaneDriver = require("../src/world/emergency/LaneDriver")
local Perception = require("../src/world/emergency/Perception")
local Plots = require("../src/world/buildings/Plots")
local Roadblock = require("../src/world/emergency/Roadblock")
local Search = require("../src/world/emergency/Search")
local Sightlines = require("../src/world/emergency/Sightlines")
local Sim = require("./world_emergency_sim")
local Streets = require("../src/world/emergency/Streets")
local T = require("./support/T")

local streets = Sim.streets
local EASE_PER_STEP = 0.4 -- m, sideways into another lane
local ELSEWHERE = { vector.create(5000, 0, 5000), vector.create(-4000, 200, 100), vector.create(0, -500, 0) }

-- A start on a long enough street, spread over the map
local function startAt(i: number): EmergencyTypes.Spot
	local list = streets.list
	local k = i * 37 % #list + 1
	while list[k].length < 70 do
		k = k * 7 % #list + 1
	end
	return { way = list[k].index, along = 45 }
end

local function goalsOf(sim: Sim.Sim): string
	local parts = {}
	for _, goal in sim.world.goals do
		table.insert(
			parts,
			`{goal.unit} {goal.behaviour} {goal.place} {goal.spot.way} {goal.spot.along} {goal.speed} {goal.arrive} {goal.gap} {goal.signal}`
		)
	end
	for _, enter in sim.world.enters do
		table.insert(parts, `enter {enter.unit} {enter.position}`)
	end
	for id, block in sim.world.blocks do
		table.insert(parts, `block {id} {block.place} {block.ready}`)
	end
	return table.concat(parts, "\n")
end

-- A chase with every decision written down, from the moment `from` on with a wrong true position for the police
type Log = { goals: { string }, news: { boolean }, lost: { number } }
local function logged(kind: Sim.Kind, level: number, i: number, from: number, wrong: vector?): Log
	local sim = Sim.new(i)
	local start = startAt(i)
	Sim.addSuspect(sim, kind, start, i, 12)
	Sim.placeUnit(sim, 1, { way = start.way, along = 10 }, 12)
	Sim.placeUnit(sim, 2, startAt(i + 5), 5)
	Sim.step(sim)
	table.clear(sim.world.cases.list)
	Cases.stage(sim.world.cases, sim.observations.sightings[1], level)
	sim.suspects[1].asked = true
	local log: Log = { goals = {}, news = {}, lost = {} }
	sim.disguise = function(_, suspect): Perception.Truth
		if wrong and #log.goals + 1 >= from then
			local truth = table.clone(suspect.truth)
			truth.position = wrong
			return truth
		end
		return suspect.truth
	end
	for step = 1, 1500 do
		Sim.step(sim)
		log.goals[step] = goalsOf(sim)
		log.news[step] = #sim.observations.sightings + #sim.observations.reports > 0
		if step > 1 and log.news[step - 1] and not log.news[step] then
			table.insert(log.lost, step)
		end
	end
	return log
end

T.test("1. a car behind a building is approached by the routine of the search only", function()
	-- Behind houses, where no street within sight looks at
	local up = vector.create(0, 1, 0)
	local function visible(place: vector): boolean
		for _, way in streets.list do
			for along = 0, way.length, 4 do
				local p = Streets.place(streets, { way = way.index, along = along })
				if vector.magnitude(p - place) < 190 and Sightlines.clear(Sim.lines, p + up * 1.2, place + up) then
					return true
				end
			end
		end
		return false
	end
	local tried = 0
	for i, building in Sim.town.buildings do
		if tried >= 6 then
			continue
		end
		local behind = building.plot.front - building.plot.facing * (building.plot.depth + 3)
		local place = vector.create(behind.x, Sim.height(behind.x, behind.z), behind.z)
		local spot = Streets.locate(streets, building.plot.front, 0)
		if not spot or visible(place) then
			continue
		end
		tried += 1
		local function run(hidden: vector): ({ string }, number, { number })
			local sim = Sim.new(i)
			local suspect = Sim.addSuspect(sim, "stubborn", { way = spot.way, along = spot.along }, i, 8)
			Sim.placeUnit(sim, 1, { way = spot.way, along = math.max(spot.along - 18, 0) }, 8)
			Sim.placeUnit(sim, 2, startAt(i), 5)
			Sim.step(sim)
			T.truthy(sim.observations.sightings[1], "seen at first")
			table.clear(sim.world.cases.list)
			Cases.stage(sim.world.cases, sim.observations.sightings[1], 3)
			sim.disguise = function(): Perception.Truth
				local truth = table.clone(suspect.truth)
				truth.position, truth.velocity = hidden, vector.zero
				return truth
			end
			local goals, seenAt, near = {}, math.huge, {}
			for step = 1, 1300 do
				Sim.step(sim)
				goals[step] = goalsOf(sim)
				if #sim.observations.sightings > 0 then
					seenAt = math.min(seenAt, step)
				end
				if #sim.world.cases.list == 0 then
					break
				end
				local best = math.huge
				for _, car in sim.units do
					best = math.min(best, vector.magnitude(car.position - place))
				end
				near[step] = best
			end
			return goals, seenAt, near
		end
		local with, seenAt, nearWith = run(place)
		local without, never, nearWithout = run(ELSEWHERE[1])
		T.equal(never, math.huge)
		T.equal(seenAt, math.huge)
		T.equal(#with, #without)
		for step = 1, #with do
			T.equal(with[step], without[step], `building {i}, step {step}`)
			T.equal(nearWith[step], nearWithout[step])
		end
	end
	T.equal(tried, 6)
end)

T.test("2. a wrong true position changes no decision while he is out of sight", function()
	local compared, episodes, resumed = 0, 0, 0
	for i, kind in { "fast", "turner", "hider", "turner", "stubborn", "hider" } :: { Sim.Kind } do
		local level = (i - 1) % 4 + 1
		local real = logged(kind, level, i, math.huge)
		-- The two longest times out of sight
		local function length(from: number): number
			local step = from
			while step < #real.news and not real.news[step] do
				step += 1
			end
			return step - from
		end
		table.sort(real.lost, function(a, b)
			return length(a) > length(b)
		end)
		for n = 1, math.min(#real.lost, 2) do
			local lost = real.lost[n]
			local fake = logged(kind, level, i, lost, ELSEWHERE[(i + n) % 3 + 1])
			episodes += 1
			local step = lost
			while step <= #real.goals and not real.news[step] and not fake.news[step] do
				T.equal(fake.goals[step], real.goals[step], `{kind} {i}, step {step}`)
				compared += 1
				step += 1
			end
			resumed += if real.news[step] then 1 else 0
		end
	end
	T.truthy(episodes >= 8 and compared > 2000, `{episodes} episodes, {compared} steps`)
	T.truthy(resumed >= 1, "the position does matter again once he is seen")
end)

T.test("2b. nothing the control room holds lies near an unseen car", function()
	local sim = Sim.new(4)
	local start = startAt(4)
	local suspect = Sim.addSuspect(sim, "fast", start, 4, 12)
	Sim.placeUnit(sim, 1, { way = start.way, along = 10 }, 12)
	local checked = 0
	local function walk(value: any, seen: { [any]: boolean }, position: vector)
		if type(value) == "vector" then
			T.truthy(vector.magnitude(value - position) > 0.01, "the true position is in the state")
		elseif type(value) == "table" and not seen[value] and value ~= streets and value ~= Sim.program then
			seen[value] = true
			T.truthy(value ~= suspect.truth, "the true car is in the state")
			for _, v in value do
				walk(v, seen, position)
			end
		end
	end
	for step = 1, 1200 do
		Sim.step(sim)
		if #sim.observations.sightings == 0 and step % 5 == 0 and suspect.car.speed > 1 then
			checked += 1
			walk(sim.world, {}, suspect.truth.position)
		end
	end
	T.truthy(checked > 50, `{checked}`)
end)

T.test("3. units enter the road out of everybody's view, and a watcher only delays them", function()
	-- Checked against the walls themselves, not through Perception
	local boxes = Sightlines.boxes(Sim.town.primitives)
	local entered = 0
	for seed = 1, 4 do
		local sim = Sim.new(seed)
		for k = 1, 8 do
			Sim.addSuspect(sim, "stubborn", startAt(seed * 11 + k * 3), seed * 100 + k, 10)
		end
		for _ = 1, 1200 do
			local before = #sim.admitted
			Sim.step(sim)
			for n = before + 1, #sim.admitted do
				entered += 1
				local place = sim.admitted[n]
				for _, suspect in sim.suspects do
					local from = suspect.truth.position
					local distance = vector.magnitude(from - place)
					T.truthy(distance >= 120, `{distance} m`)
					local free = true
					for i = 1, 199 do
						local p = from + (place - from) * (i / 200) + vector.create(0, 1.5, 0)
						free = free and Sim.height(p.x, p.z) < p.y
						for _, box in boxes do
							local x, z = p.x - box.x, p.z - box.z
							local inside = math.abs(x * box.rx + z * box.rz) < box.halfWidth + 0.5
								and math.abs(z * box.rx - x * box.rz) < box.halfDepth + 0.5
							free = free and not (inside and p.y > box.low - 0.5 and p.y < box.high + 0.5)
						end
					end
					T.truthy(distance >= 450 or not free, `in view at {distance} m`)
				end
			end
		end
		local count = 0
		for _ in sim.units do
			count += 1
		end
		T.truthy(count <= 6)
	end
	T.truthy(entered >= 8, `{entered}`)

	-- Somebody stands at the first station: that unit waits, then comes from another one
	local sim = Sim.new(1)
	local first = sim.world._stations[1].station.position
	local watcher = Sim.addSuspect(sim, "complies", sim.world._stations[1].spot, 1, 0)
	watcher.brake = true
	for _ = 1, 300 do
		Sim.step(sim)
	end
	T.equal(#sim.admitted, 2)
	for _, place in sim.admitted do
		T.truthy(vector.magnitude(place - first) > 100)
	end
end)

T.test("4. from every start and at every level a way to escape exists, found by search", function()
	local plans: { Sim.Kind } = { "turner", "fast", "hider" }
	for level = 1, 4 do
		for i = 1, 8 do
			local escaped, tries = false, 0
			while not escaped and tries < 9 do
				local kind = plans[tries % 3 + 1]
				tries += 1
				local outcome =
					Sim.chase({ kind = kind, level = level, start = startAt(i), seed = i * 50 + tries }, 500)
				escaped = outcome == "escaped" or outcome == "escaped_known"
			end
			T.truthy(escaped, `level {level}, start {i}: no escape in {tries} plans`)
		end
	end
end)

T.test("4b. without sight every search ends in time, whatever cameras and callers say", function()
	for level = 1, 4 do
		local sim = Sim.new(level)
		local start = startAt(level)
		Sim.addSuspect(sim, "stubborn", start, 1, 10)
		Sim.placeUnit(sim, 1, { way = start.way, along = 15 }, 10)
		Sim.step(sim)
		local seen = sim.observations.sightings[1]
		table.clear(sim.world.cases.list)
		Cases.stage(sim.world.cases, seen, level)
		local ended: number? = nil
		local time = sim.time
		for step = 1, 2000 do
			time += 0.1
			local reports: { EmergencyTypes.Report } = {}
			if step % 70 == 0 then
				local report: EmergencyTypes.Report = {
					source = if step % 140 == 0 then "camera" else "witness",
					observedAt = time - 5,
					position = seen.position + vector.create(step % 90, 0, 0),
					heading = 0,
					speed = 20,
					description = {
						body = "coupe",
						colour = "white",
						plate = if step % 140 == 0 then "TEST 1" else nil,
					},
					offence = "speeding",
				}
				table.insert(reports, report)
			end
			Dispatcher.step(sim.world, time, 0.1, { time = time, sightings = {}, reports = reports }, sim.poses)
			for _, event in sim.world.cases.events do
				if event.kind == "closed" and not ended then
					T.equal(event.outcome, if level >= 2 then "escaped_known" else "escaped")
					ended = time - seen.time
				end
			end
			if ended then
				break
			end
		end
		T.near(ended or 0, Search.TIME[level] + EmergencyConfig.REACTION, 0.15, `level {level}`)
	end
end)

local function footprint(car: LaneDriver.Car, margin: number): Plots.Rect
	return {
		x = car.position.x,
		z = car.position.z,
		rx = math.cos(car.heading),
		rz = -math.sin(car.heading),
		halfWidth = 0.95 + margin,
		halfDepth = 2.35 + margin,
	}
end

T.test("5. whoever stops is never touched, however hard he brakes and whoever comes from ahead", function()
	local stops = 0
	for level = 1, 4 do
		for i = 1, 10 do
			local sim = Sim.new(i)
			local start = startAt(i + level)
			local suspect = Sim.addSuspect(sim, "stubborn", start, i, 11)
			suspect.car.figures = { accel = 5, top = 60, brake = 10, lateral = 6 }
			Sim.placeUnit(sim, 1, { way = start.way, along = 15 }, 11)
			-- The others wait ahead of him
			for id = 2, 4 do
				Sim.placeUnit(sim, id, startAt(i + level + id), 5)
			end
			local way = streets.ways[start.way]
			if way.opposite and way.length > 150 then
				Sim.placeUnit(sim, 2, { way = way.opposite, along = way.length - 130 }, 10)
			end
			Sim.step(sim)
			table.clear(sim.world.cases.list)
			local case = Cases.stage(sim.world.cases, sim.observations.sightings[1], level)
			local ended = false
			for step = 1, 900 do
				suspect.brake = suspect.brake or step > 20 + i * 12
				Sim.step(sim)
				if ended then
					break
				end
				for id, car in sim.units do
					if suspect.brake and suspect.car.speed < 0.1 and car.link == 0 and car.turning == 0 then
						local apart = not Plots.overlap(footprint(car, 0.3), footprint(suspect.car, 0), 0)
						T.truthy(apart, `level {level}, start {i}: unit {id} at him after {step} steps`)
					end
				end
				for _, event in sim.world.cases.events do
					if event.kind == "closed" and event.case == case.id then
						ended = true
						stops += if event.outcome == "complied" or event.outcome == "stopped" then 1 else 0
					end
				end
			end
		end
	end
	T.truthy(stops >= 30, `{stops} of 40 stops`)
end)

-- One suspect with a unit behind him, a case from the first step on, others where they patrol
local function scene(
	way: Streets.Way,
	kind: Sim.Kind,
	level: number,
	brake: number
): (Sim.Sim, Sim.Suspect, Cases.Case?)
	local sim = Sim.new(level)
	local suspect = Sim.addSuspect(sim, kind, { way = way.index, along = 50 }, level, 15)
	suspect.car.figures = { accel = 4.2, top = 60, brake = brake, lateral = 6 }
	Sim.placeUnit(sim, 1, { way = way.index, along = 25 }, 15)
	Sim.step(sim)
	local seen = sim.observations.sightings[1]
	table.clear(sim.world.cases.list)
	return sim, suspect, if seen then Cases.stage(sim.world.cases, seen, level) else nil
end

T.test("H2, M8: no unit of any role drives through a car, before, during or after its case", function()
	local runs, passed = 0, 0
	for i, way in streets.list do
		if way.length < 250 then
			continue
		end
		local level, at = 2 + i % 3, 50 + i * 37 % 170
		-- 12.8 m/s2: the best brakes in the catalogue
		local sim, suspect, case = scene(way, if i % 2 == 0 then "fast" else "stubborn", level, 7 + i % 2 * 5.8)
		if not case then
			continue
		end
		runs += 1
		local over = false
		for step = 1, at + 450 do
			suspect.brake = step >= at
			Sim.step(sim)
			over = over or not table.find(sim.world.cases.list, case)
			for id, car in sim.units do
				if car.speed > 0.5 and suspect.brake then
					T.truthy(
						not Plots.overlap(footprint(car, 0), footprint(suspect.car, 0), 0),
						`way {way.index}, level {level}: unit {id} drives through him`
					)
				end
			end
			for _, goal in sim.world.goals do
				if goal.ahead and goal.ahead.aside and over then
					passed += 1
				end
			end
		end
	end
	T.truthy(runs >= 25, `{runs}`)
	T.truthy(passed > 200, `{passed} steps past a parked car`)
end)

T.test("H2: only a unit that need not get past him becomes a post or a roadblock", function()
	local posts = 0
	for i, way in streets.list do
		if way.length < 250 or i % 3 ~= 0 then
			continue
		end
		local sim, _, case = scene(way, "fast", 3 + i // 3 % 2, 10)
		-- The whole team comes from behind
		for id = 2, 4 do
			Sim.placeUnit(sim, id, { way = way.index, along = math.max(25 - id * 7, 1) }, 15)
		end
		local before: { [number]: string } = {}
		for _ = 1, 600 do
			Sim.step(sim)
			local spot = case and case.record.spot
			for id, unit in sim.world.units do
				local role = unit.role
				if unit.case == case and spot and role ~= before[id] and (role == "post" or role == "block") then
					posts += 1
					T.equal(Streets.behind(streets, unit.spot, spot, 160), nil, `way {way.index}: unit {id}, {role}`)
				end
				before[id] = role
			end
		end
	end
	T.truthy(posts >= 5, `{posts}`)
end)

T.test("a unit reacts 0.5 to 0.8 s after he brakes", function()
	local way = streets.list[1]
	for _, item in streets.list do
		way = if item.length > way.length then item else way
	end
	local sim, suspect = scene(way, "stubborn", 2, 10)
	for _ = 1, 80 do
		Sim.step(sim)
	end
	suspect.brake = true
	local delay, speed = 0, sim.units[1].speed
	while sim.units[1].speed >= speed - 0.05 and delay < 3 do
		speed = sim.units[1].speed
		Sim.step(sim)
		delay += Sim.DT
	end
	T.between(delay, 0.5, 0.85)
end)

T.test("balance: at 1.4 times the limit at most two stops an hour, at the limit about one", function()
	local function stops(factor: number): number
		local count, hours = 0, 0
		for seed = 1, 3 do
			local sim = Sim.new(seed)
			for k = 1, 4 do
				local suspect = Sim.addSuspect(sim, "turner", startAt(seed * 7 + k * 5), seed * 10 + k, 5)
				suspect.factor = factor
				suspect.truth.body = `body {k}`
			end
			for _ = 1, 36000 do
				Sim.step(sim)
			end
			hours += 4
			for _, item in sim.events do
				count += if item.event.kind == "stop_request" then 1 else 0
			end
		end
		return count / hours
	end
	local calm, brisk = stops(1), stops(1.4)
	print(string.format("        stops per hour: %.2f at the limit, %.2f at 1.4 times", calm, brisk))
	-- 12 hours are a small sample: 64 gave 1.0 and 1.2
	T.truthy(calm <= 1.25 and brisk <= 2, `{calm}, {brisk}`)
end)

T.test("a car that pulls over when asked pays the small fine within half a minute", function()
	for i = 1, 8 do
		local outcome, length = Sim.chase({ kind = "complies", level = 1, start = startAt(i), seed = i }, 60)
		T.equal(outcome, "complied")
		T.truthy(length < 30, `{length}`)
	end
end)

T.test("an offence on the road leads to a stop without any staging", function()
	local outcomes: { [string]: number } = {}
	for seed = 1, 3 do
		local sim = Sim.new(seed)
		for k = 1, 12 do
			Sim.addSuspect(sim, if k % 2 == 0 then "complies" else "turner", startAt(k * 5 + seed), seed * 100 + k, 10)
		end
		for _ = 1, 3000 do
			Sim.step(sim)
		end
		for _, item in sim.events do
			local key = item.event.outcome or item.event.kind
			outcomes[key] = (outcomes[key] or 0) + 1
		end
	end
	T.truthy((outcomes.opened or 0) >= 6, `{outcomes.opened} cases`)
	T.truthy((outcomes.stop_request or 0) >= 3, `{outcomes.stop_request} requests`)
	T.truthy((outcomes.complied or 0) >= 1, `{outcomes.complied} complied`)
end)

T.test("every decision about a car names a sighting, camera or call that was really received", function()
	local traced = 0
	for i = 1, 6 do
		local sim = Sim.new(i)
		local start = startAt(i)
		Sim.addSuspect(sim, "turner", start, i, 12)
		Sim.addSuspect(sim, "fast", startAt(i + 3), i, 12)
		Sim.placeUnit(sim, 1, { way = start.way, along = 10 }, 12)
		sim.witnesses = { (Streets.place(streets, startAt(i + 1))), (Streets.place(streets, startAt(i + 2))) }
		local received: { [string]: boolean } = {}
		for _ = 1, 1500 do
			Sim.step(sim)
			for _, seen in sim.observations.sightings do
				received[`unit {seen.time} {seen.unit}`] = true
			end
			for _, report in sim.observations.reports do
				received[`{report.source} {report.observedAt} nil`] = true
			end
			for _, goal in sim.world.goals do
				local evidence = goal.evidence
				T.equal(evidence ~= nil, goal.case ~= nil)
				if evidence then
					traced += 1
					T.truthy(received[`{evidence.source} {evidence.observedAt} {evidence.unit}`], `{evidence.source}`)
				end
			end
		end
	end
	T.truthy(traced > 2000, `{traced}`)
end)

T.test("a car that looks like the wanted one is let go when its plate is read, and never pays for him", function()
	local sim = Sim.new(1)
	local start = startAt(3)
	local seen: EmergencyTypes.Sighting = {
		track = 1,
		unit = 1,
		time = sim.time,
		position = (Streets.place(streets, start)),
		heading = select(2, Streets.place(streets, start)),
		speed = 9,
		description = { body = "coupe", colour = "white", plate = "WANTED" },
		permit = false,
		impact = 0,
		bystanders = 0,
	}
	local cases = Cases.new(streets, Sim.program)
	Cases.stage(cases, seen, 2)
	local poses = { { [1] = { position = seen.position, heading = 0, speed = 0 } } }
	local function step(time: number, sightings: { EmergencyTypes.Sighting })
		Cases.step(cases, sim.time + time, 0.1, { time = sim.time + time, sightings = sightings, reports = {} }, poses)
	end
	step(5, {})
	T.equal(cases.list[1].phase, "search")
	local other = table.clone(seen)
	other.track, other.time, other.speed = 2, sim.time + 8, 0
	other.description = { body = "coupe", colour = "white" }
	step(8, { other })
	T.equal(cases.list[1].phase, "notice", "followed")
	T.truthy(cases.list[1].wanted, "in doubt")
	other.time += 0.1
	other.description = { body = "coupe", colour = "white", plate = "OTHER" }
	step(8.1, { other })
	T.equal(cases.list[1].phase, "search", "let go")
	T.equal(cases.list[1].record.seenAt, seen.time, "and no time was gained by it")
	-- Stopped before anybody could read the plate
	for i = 0, 160 do
		other.track, other.time = 3, sim.time + 12 + i * 0.1
		other.description = { body = "coupe", colour = "white" }
		step(12 + i * 0.1, { other })
		for _, event in cases.events do
			if event.kind == "closed" then
				T.equal(event.outcome, "released")
				T.equal(#cases.list, 1, "the wanted one is still wanted")
				return
			end
		end
	end
	error("never let go")
end)

T.test("roadblocks stand 6 s before he can be there, or not at all", function()
	local stood = 0
	for i = 1, 14 do
		local sim = select(3, Sim.chase({ kind = "stubborn", level = 4, start = startAt(i), seed = i }, 1)) :: Sim.Sim
		local ready: { [any]: number } = {}
		for _ = 1, 2500 do
			Sim.step(sim)
			local suspect = sim.suspects[1].car
			for _, block in sim.world.blocks do
				if block.ready and not ready[block] then
					ready[block] = sim.time
					stood += 1
				elseif block.ready and vector.magnitude(suspect.position - block.place) < 10 then
					T.truthy(sim.time - ready[block] >= Roadblock.NOTICE, `{sim.time - ready[block]} s`)
				end
			end
		end
	end
	T.truthy(stood >= 3, `{stood}`)
end)

T.test("a roadblock that would come too late is given up", function()
	local way = streets.ways[1]
	for _, item in streets.list do
		way = if item.length > way.length and Roadblock.section(streets, item.index) then item else way
	end
	-- He is `away` s off when the unit has just stopped at its place
	local function stands(away: number): boolean
		local sim = Sim.new(1)
		local world = sim.world
		local spot = { way = way.index, along = way.length - 60 }
		local block = assert(Roadblock.at(streets, 2, spot, 0), "a wide road")
		local start = spot.along - away * 25
		local function seenAt(i: number): EmergencyTypes.Sighting
			local position, heading = Streets.place(streets, { way = way.index, along = start + i * 2.5 })
			return {
				track = 1,
				unit = 1,
				time = sim.time + i * 0.1,
				position = position,
				heading = heading,
				speed = 25,
				description = { body = "coupe", colour = "white", plate = "TEST 1" },
				permit = false,
				impact = 0,
				bystanders = 0,
			}
		end
		local case = Cases.stage(world.cases, seenAt(0), 4)
		world.units[2].state, world.units[2].case, world.units[2].role = "duty", case, "block"
		world.blocks[2] = block
		for i = 1, 60 do
			local seen = seenAt(i)
			local poses = {
				[1] = {
					position = (Streets.place(streets, { way = way.index, along = start })),
					heading = seen.heading,
					speed = 25,
				},
				[2] = { position = block.place, heading = block.heading, speed = 0 },
			}
			world.units[1].state = "duty"
			Dispatcher.step(world, seen.time, 0.1, { time = seen.time, sightings = { seen }, reports = {} }, poses)
			if world.blocks[2] == block and block.ready then
				return true
			end
		end
		return false
	end
	T.equal(stands(30), true)
	T.equal(stands(8), false)
end)

T.test("bystanders at risk: more distance, less speed, no roadblock", function()
	local function run(people: boolean): (number, number, number)
		local start = { way = startAt(2).way, along = 45 }
		local sim = select(3, Sim.chase({ kind = "fast", level = 4, start = start, seed = 3 }, 0.1)) :: Sim.Sim
		local gap, share, count, blocks = 0, 0, 0, 0
		for _ = 1, 150 do
			local p = sim.suspects[1].truth.position
			sim.witnesses = if people then { p, p, p } else {}
			Sim.step(sim)
			for _, goal in sim.world.goals do
				if
					goal.behaviour == "pursue"
					and #sim.observations.sightings > 0
					and sim.observations.sightings[1].speed > 20
				then
					local unit = Streets.locate(streets, sim.poses[goal.unit].position, sim.poses[goal.unit].heading)
					gap, count = gap + goal.gap, count + 1
					share += goal.speed / streets.ways[(unit :: EmergencyTypes.Spot).way].limit
				end
			end
			for _ in sim.world.blocks do
				blocks += 1
			end
		end
		return gap / count, share / count, blocks
	end
	local gap, share = run(false)
	local careGap, careShare, blocks = run(true)
	T.truthy(careGap > gap + 40, `{gap} m, {careGap} m`)
	T.truthy(careShare < share * 0.8, `{share}, {careShare}`)
	T.equal(blocks, 0)
end)

T.test("one car is one case, however often it comes and goes", function()
	for i, kind in { "turner", "fast", "hider", "stubborn" } :: { Sim.Kind } do
		local sim = Sim.new(i)
		local start = startAt(i)
		Sim.addSuspect(sim, kind, start, i, 12)
		Sim.placeUnit(sim, 1, { way = start.way, along = 15 }, 12)
		for w = 1, 3 do
			table.insert(sim.witnesses, (Streets.place(streets, startAt(w * 7 + i))))
		end
		for _ = 1, 6000 do
			Sim.step(sim)
			T.truthy(#sim.world.cases.list <= 1, `{kind}: {#sim.world.cases.list} cases`)
		end
	end
end)

-- A case with nobody in view, last seen at that place
local function reported(sim: Sim.Sim, spot: EmergencyTypes.Spot, level: number, track: number): Cases.Case
	local position, heading = Streets.place(streets, spot)
	return Cases.stage(sim.world.cases, {
		track = track,
		unit = 1,
		time = sim.time,
		position = position,
		heading = heading,
		speed = 10,
		description = { body = `body {track}`, colour = "white", plate = `P {track}` },
		permit = false,
		impact = 0,
		bystanders = 0,
	}, level)
end

T.test("N2: in the worst weather the unit comes near enough to read the plate of a standing car", function()
	local runs = 0
	for i, way in streets.list do
		if way.length < 250 or i % 4 ~= 0 then
			continue
		end
		local sim = Sim.new(i)
		sim.weather = { daylight = 0, rain = 10, fog = 1 }
		local suspect = Sim.addSuspect(sim, "stubborn", { way = way.index, along = 100 }, i, 0)
		suspect.brake = true
		reported(sim, { way = way.index, along = 90 }, 4, 101)
		local case = sim.world.cases.list[1]
		case.record.description = { body = "coupe", colour = "white", plate = suspect.truth.plate }
		Sim.placeUnit(sim, 1, { way = way.index, along = 65 }, 8)
		local outcome
		for _ = 1, 400 do
			Sim.step(sim)
			for id, car in sim.units do
				T.truthy(not Plots.overlap(footprint(car, 0), footprint(suspect.car, 0), 0), `unit {id}`)
			end
			for _, event in sim.world.cases.events do
				outcome = outcome or (event.kind == "closed" and `{event.outcome} L{event.level}`)
			end
		end
		runs += 1
		T.equal(outcome, "stopped L4", `way {way.index}`)
	end
	T.truthy(runs >= 5, `{runs}`)
end)

T.test("a step at the same time is no new one, but nothing said in it is lost", function()
	local sim = Sim.new(1)
	local case = reported(sim, startAt(3), 3, 101)
	for i = 1, 50 do
		Dispatcher.step(sim.world, sim.time, 0, {
			time = sim.time,
			sightings = {},
			reports = {},
			departures = if i == 30 then { { tracks = { 101 }, forced = false } } else nil,
		}, {})
	end
	T.equal(#sim.world._queue, 1)
	T.equal(#sim.world.cases.list, 1)
	sim.time += EmergencyConfig.REACTION + 0.1
	Sim.step(sim)
	T.equal(table.find(sim.world.cases.list, case), nil, "the departure")
end)

T.test("units are shared by level, but every case gets one before any gets a second", function()
	for seed = 1, 6 do
		local sim = Sim.new(seed, 1)
		Sim.placeUnit(sim, 1, startAt(seed), 10)
		local minor = reported(sim, startAt(seed), 1, 101)
		local major = reported(sim, startAt(seed + 9), 3, 102)
		Sim.step(sim)
		T.equal(sim.world.units[1].case, major, "one unit, the higher level first")

		sim = Sim.new(seed, 2)
		minor = reported(sim, startAt(seed + 9), 1, 101)
		major = reported(sim, startAt(seed), 4, 102)
		-- Both are nearer to the major one
		Sim.placeUnit(sim, 1, startAt(seed), 10)
		Sim.placeUnit(sim, 2, startAt(seed), 10)
		Sim.step(sim)
		local got: { [Cases.Case]: number } = {}
		for _, unit in sim.world.units do
			if unit.case then
				got[unit.case] = (got[unit.case] or 0) + 1
			end
		end
		T.equal(got[major], 1)
		T.equal(got[minor], 1)
	end
end)

T.test("a unit called to a case comes on duty at least 20 s by road from the last known place", function()
	local stations = Sim.new(1).world._stations
	for _, item in stations do
		local sim = Sim.new(1, 1)
		-- Just ahead of the station: 0 s away
		local last = { way = item.spot.way, along = item.spot.along + 5 }
		reported(sim, last, 2, 101)
		Sim.step(sim)
		local unit = sim.world.units[1]
		T.equal(unit.state, "entering")
		local away = Streets.travel(streets, stations[unit.station].spot, last)
		T.truthy(away >= 20, `{away} s`)
	end
end)

T.test("twelve players: one limit for all, tires for all, same seed same night, little work", function()
	local function run(): (string, Sim.Sim)
		local sim = Sim.new(9)
		local kinds: { Sim.Kind } = { "turner", "fast", "stubborn", "careless" }
		for k = 1, 12 do
			Sim.addSuspect(sim, kinds[k % 4 + 1], startAt(k * 3), k, 10)
			table.insert(sim.witnesses, (Streets.place(streets, startAt(k * 7))))
		end
		local log = {}
		local figures = LaneDriver.FIGURES
		local most, busiest = 0, 0
		local old: { [number]: { speed: number, position: vector, heading: number, way: number, car: any } } = {}
		for step = 1, 3000 do
			Sim.step(sim)
			local count = 0
			for id, car in sim.units do
				count += 1
				local before = old[id]
				local turned = before and streets.ways[before.way].opposite == car.way
				if before and before.car == car and not turned and before.position ~= car.position then
					T.truthy(car.speed - before.speed <= figures.accel * Sim.DT + 1e-6)
					T.truthy(before.speed - car.speed <= figures.brake * Sim.DT + 1e-6)
					local moved = vector.magnitude(car.position - before.position)
					T.truthy(moved < 5 or car.along < 5, `moved {moved} m`)
					if car.along > 5 and car.link == 0 and car.way == before.way then
						T.truthy(moved <= math.max(car.speed, before.speed) * Sim.DT * 1.15 + EASE_PER_STEP, `{moved}`)
						local turn = math.abs((car.heading - before.heading + math.pi) % (2 * math.pi) - math.pi)
						T.truthy(turn / Sim.DT * car.speed < 9.1, `{turn / Sim.DT * car.speed} m/s2 sideways`)
					end
				end
				old[id] =
					{ speed = car.speed, position = car.position, heading = car.heading, way = car.way, car = car }
			end
			most = math.max(most, count)
			busiest = math.max(busiest, #sim.world.cases.list)
			if step % 50 == 0 then
				table.insert(log, goalsOf(sim))
			end
		end
		T.truthy(most <= 6 and most >= 5, `{most} units`)
		T.truthy(busiest >= 3, `{busiest} cases at once`)
		return table.concat(log, "\n"), sim
	end
	local a, sim = run()
	local b = run()
	T.equal(a, b, "deterministic")
	local each = sim.police / sim.steps * 1e6
	print(
		string.format(
			"        %.0f us per step, at most %.0f, here with 12 players and up to 6 units",
			each,
			sim.worst * 1e6
		)
	)
	T.truthy(each < 3000, `{each} us`)
end)

T.finish()
