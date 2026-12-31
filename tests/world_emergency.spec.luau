--!strict
-- Senses, law and geometry of the emergency package, each part on its own. Whole pursuits: world_emergency_pursuit.spec
local Consequences = require("../src/world/emergency/Consequences")
local EmergencyTypes = require("../src/world/emergency/EmergencyTypes")
local FirstDistrictPosts = require("../src/world/emergency/FirstDistrictPosts")
local Knowledge = require("../src/world/emergency/Knowledge")
local LaneDriver = require("../src/world/emergency/LaneDriver")
local LaneGraph = require("../src/world/traffic/LaneGraph")
local Offences = require("../src/world/emergency/Offences")
local Perception = require("../src/world/emergency/Perception")
local PerformanceData = require("../src/vehicles/PerformanceData")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local Roadblock = require("../src/world/emergency/Roadblock")
local Search = require("../src/world/emergency/Search")
local Sightlines = require("../src/world/emergency/Sightlines")
local Signals = require("../src/world/traffic/Signals")
local Sim = require("./world_emergency_sim")
local Streets = require("../src/world/emergency/Streets")
local T = require("./support/T")

local streets, net = Sim.streets, Sim.net
local WALL: Sightlines.Box = { x = 0, z = -50, rx = 1, rz = 0, halfWidth = 10, halfDepth = 2, low = 0, high = 6 }

local function truthAt(position: vector, speed: number?, heading: number?): Perception.Truth
	local h = heading or 0
	return {
		id = 1,
		position = position,
		velocity = vector.create(-math.sin(h), 0, -math.cos(h)) * (speed or 0),
		heading = h,
		body = "coupe",
		colour = "white",
		plate = "TEST 1",
		lamps = true,
	}
end

local function wayBetween(from: string, to: string): Streets.Way
	for _, way in streets.list do
		local edge = net.edges[way.edge]
		local start = if way.index % 2 == 0 then edge.from else edge.to
		if net.nodes[start].id == from and net.nodes[way.node].id == to then
			return way
		end
	end
	error(`{from} - {to}`)
end

local function senses(boxes: { Sightlines.Box }, height: Sightlines.Height?): Perception.Perception
	return Perception.new(streets, Sightlines.new(boxes, height), {}, 1)
end

local function seesAt(p: Perception.Perception, position: vector, weather: any?, lamps: boolean?): boolean
	local truth = truthAt(position)
	truth.lamps = lamps ~= false
	local eye = { id = 1, position = vector.zero, heading = 0 } -- looks to -Z
	return #Perception.observe(p, 0, { truth }, { eye }, {}, weather or Sim.DAY).sightings == 1
end

T.test("a unit sees ahead, in its mirrors, and not behind a wall or a hill", function()
	local open = senses({})
	T.truthy(seesAt(open, vector.create(0, 0, -100)), "ahead")
	T.truthy(seesAt(open, vector.create(80, 0, -50)), "58 degrees to the side")
	T.truthy(not seesAt(open, vector.create(80, 0, -40)), "63 degrees to the side")
	T.truthy(not seesAt(open, vector.create(0, 0, 100)), "behind, far")
	T.truthy(seesAt(open, vector.create(0, 0, 15)), "behind, near")
	T.truthy(not seesAt(open, vector.create(0, 0, -200)), "too far")
	local walled = senses({ WALL })
	T.truthy(not seesAt(walled, vector.create(0, 0, -100)), "behind the wall")
	T.truthy(seesAt(walled, vector.create(0, 0, -40)), "before the wall")
	T.truthy(seesAt(walled, vector.create(30, 0, -100)), "past the wall")
	T.truthy(seesAt(walled, vector.create(0, 14, -60)), "on a bridge above it")
	local hilly = senses({}, function(_, z)
		return if z < -45 and z > -75 then 3 else -0.1
	end)
	T.truthy(not seesAt(hilly, vector.create(0, 0, -100)), "behind the hill")
end)

T.test("sight lines agree with a brute-force check against every wall of the town", function()
	local boxes = Sightlines.boxes(Sim.town.primitives)
	local flat = Sightlines.new(boxes)
	local rng = require("../src/core/Rng").new(5)
	local blocked, compared = 0, 0
	for _ = 1, 600 do
		local a = vector.create(rng:range(-330, 330), 11, rng:range(-300, 360))
		local b = a + vector.create(rng:range(-120, 120), rng:range(-1, 1), rng:range(-120, 120))
		local inside, near = false, false
		for i = 0, 1200 do
			local p = a + (b - a) * (i / 1200)
			for _, box in boxes do
				local x, z = p.x - box.x, p.z - box.z
				if math.abs(x) + math.abs(z) > 60 then
					continue
				end
				local deep = math.max(
					math.abs(x * box.rx + z * box.rz) - box.halfWidth,
					math.abs(z * box.rx - x * box.rz) - box.halfDepth,
					box.low - p.y,
					p.y - box.high
				)
				inside = inside or deep < -0.12
				near = near or deep < 0.12
			end
			if inside then
				break
			end
		end
		if inside or not near then
			compared += 1
			blocked += if inside then 1 else 0
			T.equal(Sightlines.clear(flat, a, b), not inside, `{a} to {b}`)
		end
	end
	T.truthy(compared > 400 and blocked > 100, `{compared} lines, {blocked} blocked`)
end)

T.test("range falls at night, in rain and fog; lamps give a car away at night", function()
	local day = Perception.range(Sim.DAY, true)
	local night = { daylight = 0, rain = 0, fog = 0 }
	T.truthy(Perception.range(night, true) < day)
	T.truthy(Perception.range(night, false) < Perception.range(night, true))
	T.equal(Perception.range(Sim.DAY, false), day)
	T.truthy(Perception.range({ daylight = 1, rain = 12, fog = 0 }, true) < 0.7 * day)
	T.truthy(Perception.range({ daylight = 1, rain = 0, fog = 0.85 }, true) < 0.6 * day)
	local p = senses({})
	T.truthy(seesAt(p, vector.create(0, 0, -100), night, true))
	T.truthy(not seesAt(p, vector.create(0, 0, -100), night, false))
end)

T.test("a track lasts while any unit has him in view; found again he is a stranger", function()
	local p = senses({ WALL })
	local near = { id = 1, position = vector.zero, heading = 0 }
	local far = { id = 2, position = vector.create(0, 0, -140), heading = math.pi }
	local function look(time: number, z: number, eyes: { Perception.Eye }): EmergencyTypes.Sighting?
		return Perception.observe(p, time, { truthAt(vector.create(0, 0, z)) }, eyes, {}, Sim.DAY).sightings[1]
	end
	local a = assert(look(0, -30, { near, far }), "a")
	T.equal(a.unit, 1)
	T.equal(a.description.plate, "TEST 1")
	local b = assert(look(0.5, -80, { near, far }), "b")
	T.equal(b.unit, 2, "handed over")
	T.equal(b.track, a.track)
	T.equal(b.description.plate, nil, "too far to read")
	T.equal(look(1, -80, { near }), nil)
	local c = assert(look(3, -30, { near }), "c")
	T.truthy(c.track ~= a.track)
	T.equal(Perception.owner(p, c.track), 1)
end)

T.test("a camera tells after 2 s what it saw, and only if he was too fast in its direction", function()
	local post = FirstDistrictPosts.cameras(streets)[1]
	local limit = 60 / 3.6
	local forward = vector.create(-math.sin(post.heading), 0, -math.cos(post.heading))
	local function pass(speed: number, sign: number): { EmergencyTypes.Report }
		local p = Perception.new(streets, Sightlines.new({}), { post }, 1)
		local out = {}
		for i = -20, 60 do
			local time = i * 0.1
			local truth = truthAt(post.position + forward * (sign * speed * (time - 0.03)), speed, post.heading)
			for _, report in Perception.observe(p, time, { truth }, {}, {}, Sim.DAY).reports do
				T.between(time - report.observedAt, 2, 2.11)
				T.near(report.observedAt, 0.03, 0.1)
				T.truthy(vector.magnitude(report.position - post.position) < 4)
				table.insert(out, report)
			end
		end
		return out
	end
	T.equal(#pass(limit * 1.4, 1), 0)
	T.equal(#pass(limit * 1.8, -1), 0, "from behind")
	local reports = pass(limit * 1.8, 1)
	T.equal(#reports, 1)
	T.equal(reports[1].description.plate, "TEST 1")
end)

T.test("a witness calls after 10 to 30 s, knows no plate, and calls for reckless driving only", function()
	local way = wayBetween("west_station", "alley_station")
	local position, heading = Streets.place(streets, { way = way.index, along = 40 })
	local delays: { [number]: boolean } = {}
	for seed = 1, 12 do
		for _, speed in { way.limit * 1.4, way.limit * 2.6 } do
			local p = Perception.new(streets, Sightlines.new({}), {}, seed)
			local calls = 0
			for i = 0, 400 do
				local time = i * 0.1
				local truth = truthAt(position, speed, heading)
				local witness = position + vector.create(20, 0, 0)
				for _, report in Perception.observe(p, time, { truth }, {}, { witness }, Sim.DAY).reports do
					calls += 1
					T.between(time - report.observedAt, 10, 30.11)
					T.equal(report.description.plate, nil)
					T.equal(report.position, witness, "where the caller stands")
					delays[i] = true
				end
			end
			T.equal(calls, if speed > way.limit * 2 then 1 else 0)
		end
	end
	local different = 0
	for _ in delays do
		different += 1
	end
	T.truthy(different > 6, "delays differ")
end)

local function watch(way: Streets.Way, from: number, speed: number, seconds: number, change: any?): any
	local state, found = Offences.new(), {} :: { [string]: number }
	for i = 0, math.floor(seconds * 10) do
		local position, heading = Streets.place(streets, { way = way.index, along = from + speed * i * 0.1 })
		local seen: EmergencyTypes.Sighting = {
			track = 1,
			unit = 1,
			time = i * 0.1,
			position = position,
			heading = heading,
			speed = speed,
			description = { body = "coupe", colour = "white" },
			permit = false,
			impact = 0,
			bystanders = 0,
		}
		if change then
			(change :: any)(seen, i)
		end
		local offence = Offences.watch(state, streets, Sim.program, seen)
		if offence and not found[offence] then
			found[offence] = i * 0.1
		end
	end
	return found
end

T.test("offences are measured: speed for 1.5 s, recklessness and the wrong side for 3 s", function()
	local way = wayBetween("river_landing", "river_crossing") -- 50 km/h
	T.equal(next(watch(way, 100, way.limit * 1.4, 8)), nil, "brisk driving")
	local fast = watch(way, 100, way.limit * 1.7, 8)
	T.between(fast.speeding, 1.5, 1.7)
	T.equal(fast.dangerous, nil)
	T.between(watch(way, 100, way.limit * 2.5, 8).dangerous, 3, 3.2)
	T.equal(next(watch(way, 100, way.limit * 1.7, 1.3)), nil, "a moment is no measurement")
	local function permit(seen: EmergencyTypes.Sighting)
		seen.permit = true
	end
	T.equal(next(watch(way, 100, way.limit * 2.5, 8, permit)), nil, "organised event")
	local function wrong(seen: EmergencyTypes.Sighting)
		local h = seen.heading
		seen.position += vector.create(math.cos(h), 0, -math.sin(h)) * 3
	end
	T.between(watch(way, 100, way.limit, 8, wrong).dangerous, 3, 3.2)
	T.equal(next(watch(way, 100, way.limit, 2.5, wrong)), nil, "overtaking")
	local function struck(seen: EmergencyTypes.Sighting, i: number)
		seen.impact = if i == 5 then 6 else 0
	end
	T.near(watch(way, 100, way.limit, 2, struck).collision, 0.5, 0.01)
end)

T.test("red light: over the line on red counts, on green or standing before it does not", function()
	local way = wayBetween("alley_station", "west_station")
	local function at(aspect: string): number
		for time = 0, 60 do
			if
				Signals.aspect(Sim.program, way.node, way.group, time) == aspect
				and Signals.aspect(Sim.program, way.node, way.group, time + 4) == aspect
			then
				return time
			end
		end
		error(aspect)
	end
	local function cross(start: number, seconds: number): any
		return watch(way, way.stop - 11, 10, seconds, function(seen: EmergencyTypes.Sighting)
			seen.time += start
		end).red_light
	end
	T.truthy(cross(at("red"), 1.5))
	T.equal(cross(at("red"), 0.9), nil, "stops before the line")
	T.equal(cross(at("green"), 1.5), nil)
	-- The barrier of a level crossing counts like a red light
	local rail = wayBetween("west_station", "west_crossing")
	local closed: number? = nil
	for time = 0, 300 do
		if Signals.barrier(Sim.program, rail.node, time) == "closed" then
			closed = closed or time
		end
	end
	local function over(start: number): boolean
		local state, booked = Offences.new(), false
		local driver = LaneDriver.new(streets, { way = rail.index, along = rail.stop - 11 }, 10)
		driver.exit = 1
		for i = 0, 40 do
			LaneDriver.advance(driver, streets, 0.1, 10, math.huge, 0)
			local offence = Offences.watch(state, streets, Sim.program, {
				track = 1,
				unit = 1,
				time = start + i * 0.1,
				position = driver.position,
				heading = driver.heading,
				speed = driver.speed,
				description = { body = "coupe", colour = "white" },
				permit = false,
				impact = 0,
				bystanders = 0,
			})
			booked = booked or offence == "red_light"
		end
		return booked
	end
	T.truthy(over(assert(closed, "a train comes") + 2), "past the barrier")
	T.equal(over(closed :: number - 60), false, "open")
end)

T.test("knowledge: older news change nothing, certainty fades, calls do not keep a search alive", function()
	local way = wayBetween("west_station", "alley_station")
	local position, heading = Streets.place(streets, { way = way.index, along = 40 })
	local seen: EmergencyTypes.Sighting = {
		track = 1,
		unit = 3,
		time = 100,
		position = position,
		heading = heading,
		speed = 10,
		description = { body = "coupe", colour = "white", plate = "A" },
		permit = false,
		impact = 0,
		bystanders = 0,
	}
	local record = Knowledge.fromSighting(streets, seen)
	T.equal(record.evidence.unit, 3)
	local report: EmergencyTypes.Report = {
		source = "witness",
		observedAt = 95,
		position = position + vector.create(50, 0, 0),
		heading = heading,
		speed = 0,
		description = { body = "coupe", colour = "white" },
		offence = "dangerous",
	}
	T.equal(Knowledge.fromReport(streets, report, record), record)
	report.observedAt = 110
	local newer = Knowledge.fromReport(streets, report, record)
	T.equal(newer.position, report.position)
	T.equal(newer.seenAt, 100)
	T.equal(newer.description.plate, "A")
	T.truthy(Knowledge.confidence(record, 100) == 1 and Knowledge.confidence(newer, 110) == 0.5)
	T.near(Knowledge.confidence(record, 120), 0.5, 1e-9)
	-- Drives on along his street and no further than its end
	local spot = record.spot :: EmergencyTypes.Spot
	T.near((Knowledge.guess(streets, record, 102) :: EmergencyTypes.Spot).along, spot.along + 20, 0.01)
	local late = Knowledge.guess(streets, record, 160) :: EmergencyTypes.Spot
	T.equal(late.way, spot.way)
	T.near(late.along, math.min(spot.along + 40, way.length), 0.01)
	local function match(plate: string?, colour: string, away: number): string
		local other = { body = "coupe", colour = colour, plate = plate }
		return Knowledge.matches(record, other, position + vector.create(away, 0, 0), 101)
	end
	T.equal(match("A", "wine", 900), "sure", "repainted, but the plate is known")
	T.equal(match("B", "white", 10), "no")
	T.equal(match(nil, "white", 10), "likely")
	T.equal(match(nil, "white", 900), "no", "cannot have come this far")
	T.equal(match(nil, "wine", 10), "no", "changed unseen")
end)

T.test("the search area grows with time, along the roads and no faster than he can drive", function()
	local from = { way = wayBetween("west_station", "alley_station").index, along = 40 }
	local origin = Streets.place(streets, from)
	local last = 0
	for age = 0, 120, 15 do
		local count = 0
		for way, time in Search.area(streets, from, age) do
			count += 1
			T.truthy(time <= age)
			local start = Streets.place(streets, { way = way, along = 0 })
			-- 60 km/h is the highest limit
			local reach = 60 / 3.6 * Search.PACE * age + 40
			T.truthy(vector.magnitude(start - origin) <= reach + streets.ways[from.way].length, `{age} s`)
		end
		T.truthy(count >= last)
		last = count
	end
	T.truthy(last > 60)
	T.equal(#Search.TIME, 4)
	for level, time in Search.TIME do
		T.between(time, 60, 180, `level {level}`)
	end
end)

T.test("travel times: along the graph, with the turn where it pays", function()
	local way = wayBetween("river_landing", "river_crossing")
	local time, back = Streets.travel(streets, { way = way.index, along = 100 }, { way = way.index, along = 400 })
	T.near(time, 300 / way.limit, 1e-6)
	T.equal(back, false)
	time, back = Streets.travel(
		streets,
		{ way = way.index, along = 400 },
		{ way = way.opposite :: number, along = way.length - 300 }
	)
	T.near(time, Streets.TURN + 100 / way.limit, 1e-6)
	T.equal(back, true)
	for _, a in streets.list do
		for _, b in streets.list do
			T.truthy(streets.after[a.index][b.index], "every street can be reached from every other")
		end
	end
	for _, w in streets.list do
		for along = 1, w.length - 1, 23 do
			local position, heading = Streets.place(streets, { way = w.index, along = along })
			local spot, side = Streets.locate(streets, position, heading)
			T.equal((spot :: EmergencyTypes.Spot).way, w.index)
			T.near((spot :: EmergencyTypes.Spot).along, along, 0.1)
			T.near(side, 0, 0.05)
		end
	end
end)

T.test("roadblocks: a paved gap for the widest car, without strip, beside the unit", function()
	local eligible = 0
	local hint = RoadSurface.newHint()
	for _, way in streets.list do
		local class = net.roads[net.edges[way.edge].road].class
		for along = 30, way.length - 30, 40 do
			local block = Roadblock.at(streets, 1, { way = way.index, along = along }, 0)
			if not block then
				T.truthy(class.id == "street" or class.id == "alley" or class.id == "old_lane", class.id)
				continue
			end
			eligible += 1
			T.truthy(block.gap.to - block.gap.from >= 3.4 - 1e-6)
			T.truthy(block.gap.from >= block.car.to - 1e-6, "not under the unit")
			T.truthy(block.strip.to <= block.gap.from + 1e-6, "not under the strip")
			T.truthy(block.strip.to <= -class.median / 2 + 1e-6, "never across an oncoming lane")
			if class.forward > 1 then
				T.truthy(block.gap.to <= 0, "two lanes: one of his own direction stays open for everybody")
			end
			-- The gap is road, measured on the surface itself
			local lane = net.lanes[way.lane]
			local data = streets.graph.lanes[way.lane]
			for _, right in { block.gap.from + 0.05, (block.gap.from + block.gap.to) / 2, block.gap.to - 0.05 } do
				local p = LaneGraph.point(streets.graph, way.lane, along, right - data.lane.u * lane.direction)
				T.truthy(RoadSurface.sample(net.field, p.x, p.y + 1, p.z, hint), `gap on the pavement of {class.id}`)
			end
			-- Corners of the unit stay beside the gap
			local h, across = block.heading, -math.huge
			local _, roadHeading = RoadNetwork.lanePoint(net, lane, along)
			local middle = LaneGraph.point(streets.graph, way.lane, along, -data.lane.u * lane.direction)
			for _, c in { { 0.95, 2.35 }, { -0.95, 2.35 }, { 0.95, -2.35 }, { -0.95, -2.35 } } do
				local corner = block.place
					+ vector.create(math.cos(h), 0, -math.sin(h)) * c[1]
					+ vector.create(-math.sin(h), 0, -math.cos(h)) * c[2]
				local d = corner - middle
				across = math.max(across, d.x * math.cos(roadHeading) - d.z * math.sin(roadHeading))
			end
			T.truthy(across <= block.gap.from + 0.05, `unit reaches {across}, gap from {block.gap.from}`)
		end
	end
	T.truthy(eligible > 200, `{eligible}`)
end)

T.test("a roadblock is only planned where it stands 6 s before he can arrive", function()
	local planned = 0
	for i, way in streets.list do
		for k, speed in { 10, 12, 14, 25, 35, 45 } do
			local from = { way = way.index, along = 10 }
			local unit = { way = streets.list[(i * 31 + k * 17) % #streets.list + 1].index, along = 20 }
			local block = Roadblock.find(streets, from, speed, 1, unit, 0)
			if block then
				planned += 1
				local ready = Streets.travel(streets, unit, block.spot) + Roadblock.SETUP
				T.truthy(ready + 6 <= block.expected, `ready {ready}, expected {block.expected}`)
				local meters = vector.magnitude(block.place - (Streets.place(streets, from)))
				local limit = 60 / 3.6 * 1.5
				T.truthy(meters / math.max(speed, limit) <= block.expected + 5, "not further than he can come")
			end
		end
	end
	T.truthy(planned > 20, `{planned}`)
end)

T.test("consequences: a small share of the cash, cheapest for whoever stops when asked", function()
	for _, cash in { 0, 1, 999, 100000, 1e9, -5, 0 / 0, math.huge } do
		local kept = if cash > 0 and cash < math.huge then cash else 0
		local complied = Consequences.of("complied", 1, cash)
		local last = complied.fine
		for level = 1, 4 do
			local stopped = Consequences.of("stopped", level, cash)
			T.truthy(stopped.fine <= kept * 0.10 and stopped.fine >= 0 and stopped.fine % 1 == 0)
			T.truthy(stopped.fine >= last and stopped.wait > complied.wait)
			last = stopped.fine
			T.equal(Consequences.of("complied", level, cash).fine, complied.fine)
		end
		T.truthy(Consequences.of("recorded", 2, cash).fine <= kept * 0.10)
		T.equal(Consequences.of("escaped", 4, cash).fine, 0)
		T.equal(Consequences.of("released", 4, cash).fine, 0)
	end
	T.equal(Consequences.of("complied", 1, 100000).fine, 1000)
	T.equal(Consequences.of("stopped", 4, 100000).fine, 10000)
	T.equal(Consequences.of("stopped", 4, 1e9).fine, 120000)
	T.equal(Consequences.of("complied", 1, 100000).towed, false)
end)

T.test("the lane driver can do less than the simulated catalogue car", function()
	local real, figures = PerformanceData.tsurugane_yoiyami_rs.result, LaneDriver.FIGURES
	T.truthy(figures.lateral <= (real.lateralG :: number) * 9.81)
	T.truthy(figures.brake <= (100 / 3.6) ^ 2 / 2 / (real.braking100 :: number))
	T.truthy(figures.top <= (real.topSpeed :: number))
	local way = wayBetween("river_landing", "river_crossing")
	local car = LaneDriver.new(streets, { way = way.index, along = 0 }, 0, {
		accel = figures.accel,
		top = figures.top,
		brake = figures.brake,
		lateral = 100, -- as if straight
	})
	local time = 0
	while car.speed < 100 / 3.6 do
		LaneDriver.advance(car, streets, 0.02, 60, math.huge, 0)
		time += 0.02
		T.truthy(time < 30)
	end
	T.truthy(time >= (real.to100 :: number), `{time} s`)
end)

T.finish()
