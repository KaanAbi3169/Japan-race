--!strict
--!native
-- Standing cars: what counts as parked, rolling back, reserving a junction to pass one, and giving all that up again.
-- Also hits of long steps, leaps of the clock, and rain.
local Alignment = require("../src/world/roads/Alignment")
local Check = require("./world_traffic_check")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local Junction = require("../src/world/traffic/Junction")
local LaneGraph = require("../src/world/traffic/LaneGraph")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local Signals = require("../src/world/traffic/Signals")
local T = require("./support/T")
local Traffic = require("../src/world/traffic/Traffic")

local net = RoadNetwork.build(FirstDistrict)
local graph = LaneGraph.new(net)
local CAR = vector.create(1.9, 1.3, 4.6)

local function carOn(lane: number, s: number, id: number?, speed: number?, side: number?): Traffic.Obstacle
	local a, b = LaneGraph.point(graph, lane, s, side or 0), LaneGraph.point(graph, lane, s + 0.5, side or 0)
	local d = vector.normalize(b - a)
	return {
		id = id,
		position = a,
		velocity = d * (speed or 0),
		size = CAR,
		heading = Alignment.headingOf(d.x, d.z),
	}
end

local function touches(v: Traffic.Vehicle, o: Traffic.Obstacle): boolean
	return Check.overlap(
		Check.pose(v),
		{ position = o.position, heading = o.heading or 0, width = o.size.x, length = o.size.z }
	)
end

-- Lanes with an oncoming lane that end at a junction of this kind
local function lanesTo(control: string, count: number): { number }
	local result: { number } = {}
	for i, lane in graph.lanes do
		if
			lane.used
			and lane.opposite > 0
			and lane.stop > 110
			and lane.class ~= "alley"
			and lane.class ~= "old_lane"
		then
			if net.nodes[lane.node].control == control and #result < count then
				table.insert(result, i)
			end
		end
	end
	T.equal(#result, count)
	return result
end

local function straight(lane: number): number?
	for _, link in graph.lanes[lane].next do
		if graph.links[link - graph.laneCount].link.movement == "straight" then
			return link
		end
	end
	return nil
end

-- A vehicle that has stood behind a car 6 m before the line for a while and asks for the junction
local function waiting(lane: number): (Traffic.World, Traffic.Vehicle, number, number)
	local world = Traffic.new(net, { cap = 0 })
	local v = assert(Traffic.place(world, lane, graph.lanes[lane].stop - 13, 2, 0))
	v.still = 60
	world.time = 1
	local node = graph.lanes[lane].node
	while not Junction.openFor(world, v.path[2], 8) do
		world.time += 0.5
	end
	return world, v, node, v.path[2]
end

T.test("reservation: somebody asks, and the others wait for him", function()
	for _, lane in lanesTo("priority", 3) do
		local world, v, node, link = waiting(lane)
		v.still = 5
		Junction.ask(world, v, 2)
		T.equal(world.sole[node], nil, "not at once")
		v.still = 60
		Junction.ask(world, v, 2)
		T.equal(world.sole[node], v)
		local refused = 0
		for i, other in graph.lanes do
			if i ~= lane and other.node == node and other.used then
				local w = assert(Traffic.place(world, i, other.stop - 5, 2, 0))
				T.equal(Junction.mayEnter(world, w, w.path[2], 5, false, {}), "conflict", "reserved")
				refused += 1
			end
		end
		T.truthy(refused >= 2)
		T.truthy(Junction.claimAll(world, v, 2, 5, {}))
		T.equal(world.claims[link], 1)
	end
end)

T.test("reservation: the junction must be empty before the way through it starts", function()
	for _, lane in lanesTo("priority", 3) do
		local world, v, node, link = waiting(lane)
		Junction.ask(world, v, 2)
		-- Somebody still has a claim that does not cross the usual way
		local other = 0
		for _, k in net.nodes[node].links do
			local data = graph.links[link - graph.laneCount]
			if graph.laneCount + k ~= link and not data.conflictsWith[graph.laneCount + k] then
				other = graph.laneCount + k
			end
		end
		T.truthy(other > 0)
		world.claims[other] += 1
		T.truthy(not Junction.claimAll(world, v, 2, 5, {}))
		world.claims[other] -= 1
		T.truthy(Junction.claimAll(world, v, 2, 5, {}))
	end
end)

T.test("reservation: ends after a time, without a renewal, and when the vehicle is taken out", function()
	local lane = lanesTo("priority", 1)[1]
	local world, v, node = waiting(lane)
	local start = world.time
	while world.time < start + 60 do
		Junction.ask(world, v, 2)
		Junction.stopAsking(world, v)
		if not world.sole[node] then
			break
		end
		world.time += 0.1
	end
	T.between(world.time - start, 5, 30, "limit")
	Junction.ask(world, v, 2)
	T.equal(world.sole[node], nil, "a break before it asks again")

	world, v, node = waiting(lane)
	Junction.ask(world, v, 2)
	Junction.stopAsking(world, v)
	T.equal(world.sole[node], v)
	Junction.stopAsking(world, v)
	T.equal(world.sole[node], nil, "nobody has asked in this step")

	world, v, node = waiting(lane)
	Junction.ask(world, v, 2)
	T.truthy(Traffic.release(world, v.id))
	T.equal(world.sole[node], nil, "removed")
end)

T.test("reservation: not for a way that is blocked behind the junction", function()
	local tried = 0
	for _, lane in lanesTo("priority", 8) do
		local link = straight(lane)
		if not link then
			continue
		end
		local exit = graph.links[link - graph.laneCount].to
		local obstacles = { carOn(lane, graph.lanes[lane].stop - 6, 1), carOn(exit, 6, 2) }
		local world = Traffic.new(net, { seed = lane, perPlayer = 24 })
		local held = 0
		for i = 1, 3000 do
			Traffic.step(world, i * 0.1, 0.1, { obstacles[1].position }, obstacles)
			held += if world.sole[graph.lanes[lane].node] then 0.1 else 0
		end
		T.truthy(held < 120, `lane {lane}: reserved {held} of 300 s`)
		tried += 1
	end
	T.truthy(tried >= 4)
end)

T.test("reservation: the parked car leaves meanwhile", function()
	local left = 0
	for _, lane in { 29, 82, 60, 105, 72 } do
		for seed = 1, 3 do
			local world = Traffic.new(net, { seed = seed })
			local o = carOn(lane, graph.lanes[lane].stop - 6, 1)
			local node = graph.lanes[lane].node
			local gone = 0
			for i = 1, 3000 do
				Traffic.step(world, i * 0.1, 0.1, { o.position }, if gone > 0 or i < 50 then {} else { o })
				local holder = world.sole[node]
				if gone == 0 and holder and holder.passEnd == 0 then
					gone = i
					left += 1
				elseif gone > 0 and i > gone then
					T.equal(world.sole[node], nil, "the reservation has lost its reason")
				end
				if gone > 0 and i > gone + 200 then
					break
				end
			end
		end
	end
	T.truthy(left >= 5, `{left} cases`)
end)

T.test("too close to steer out: it rolls back first, and those behind make room", function()
	for _, before in { 400, 9 } do -- m to the stop line: on the open road, and at the junction
		for _, lane in lanesTo("priority", 4) do
			local s = math.max(graph.lanes[lane].stop - before, 60)
			for _, gap in { 0.6, 1.5, 2 } do
				local world = Traffic.new(net, { cap = 0, seed = 2 })
				local o = carOn(lane, s, 1)
				local first = assert(Traffic.place(world, lane, s - 2.3 - gap, 2, 0))
				local cars = { first }
				if first.s - 40 > 0 then
					table.insert(cars, assert(Traffic.place(world, lane, first.s - first.body.length - 8, 1, 0)))
				end
				for i = 1, 900 do
					-- The second one closes up before the car stops there
					Traffic.step(world, i * 0.1, 0.1, { o.position }, if i > 40 then { o } else { carOn(lane, s, 1) })
					T.truthy(first.gone or not touches(first, o), "touches the car")
					T.equal(#world.events, 0)
					if #cars == 2 and not first.gone and not cars[2].gone then
						T.truthy(not Check.overlap(Check.pose(first), Check.pose(cars[2])), "touches the one behind")
					end
				end
				for _, v in cars do
					T.truthy(
						v.gone or v.path[v.at] ~= lane or v.s > s,
						`lane {lane}, {gap} m, {before} m before the line: stuck`
					)
				end
				T.equal(next(world.sole), nil)
			end
		end
	end
end)

T.test("it does not roll back into somebody", function()
	local lane = lanesTo("priority", 1)[1]
	local s = 60
	local world = Traffic.new(net, { cap = 0 })
	local v = assert(Traffic.place(world, lane, s, 2, 0))
	local rear = s - v.body.length
	local ahead, behind = carOn(lane, s + 1 + 2.3, 1), carOn(lane, rear - 0.6 - 2.3, 2)
	for i = 1, 200 do
		Traffic.step(world, i * 0.1, 0.1, { v.position }, { ahead, behind })
		T.truthy(v.s - v.body.length > rear - 0.5, "into the car behind")
		T.truthy(not touches(v, behind) and not touches(v, ahead))
	end
end)

T.test("a pass that does not get on is given up", function()
	local lane = lanesTo("priority", 1)[1]
	local s = graph.lanes[lane].stop - 9
	local world = Traffic.new(net, { cap = 0 })
	local o = carOn(lane, s, 1)
	local v = assert(Traffic.place(world, lane, s - 7, 2, 0))
	local i = 0
	while v.passEnd == 0 and i < 600 do
		i += 1
		Traffic.step(world, i * 0.1, 0.1, { o.position }, { o })
	end
	T.truthy(v.sole > 0 and v.passEnd > 0, "it has started")
	-- Somebody comes along on the other side and stays there
	local block = carOn(lane, s - 1, 2, 0, 2.6)
	local held = 0
	for _ = 1, 600 do
		i += 1
		Traffic.step(world, i * 0.1, 0.1, { o.position }, { o, block })
		held += if world.sole[graph.lanes[lane].node] then 0.1 else 0
	end
	T.truthy(held < 30, `holds the junction for {held} s`)
	for _ = 1, 900 do
		i += 1
		Traffic.step(world, i * 0.1, 0.1, { o.position }, { o })
	end
	T.truthy(v.path[v.at] ~= lane, "and goes on when the way is free")
end)

T.test("a player at a red signal is not parked: nobody swings out when he starts late", function()
	for _, lane in lanesTo("signal", 6) do
		local link = straight(lane) or graph.lanes[lane].next[1]
		local data = graph.links[link - graph.laneCount]
		for _, delay in { 4, math.huge } do
			local world = Traffic.new(net, { cap = 0 })
			local v = assert(Traffic.place(world, lane, graph.lanes[lane].stop - 45, 2, 7))
			local time = 1000
			while true do
				local aspect, left = Signals.aspect(world.program, data.node, data.link.signalGroup, time)
				if aspect == "red" and left > 18 then
					break
				end
				time += 0.1
			end
			local s, speed, green = graph.lanes[lane].stop - 3.8, 0, 0
			local out = math.huge
			for _ = 1, if delay < 100 then 700 else 1500 do
				time += 0.1
				if Signals.aspect(world.program, data.node, data.link.signalGroup, time) == "green" then
					green += 0.1
				end
				if green > delay then
					speed = math.min(speed + 0.35, 12)
					s += speed * 0.1
				end
				local there = s < graph.length[lane] - 1
				local o = carOn(lane, math.min(s, graph.length[lane] - 1), 1, speed)
				Traffic.step(world, time, 0.1, { o.position }, if there then { o } else {})
				T.equal(#world.events, 0)
				if v.passEnd > 0 then
					out = math.min(out, green)
				end
			end
			if delay < 100 then
				T.equal(out, math.huge, `lane {lane}: swings out {out} s after green`)
				T.truthy(v.path[v.at] ~= lane, "follows")
			else
				T.between(out, 7, 60, `lane {lane}: passes who ignores the green`)
			end
		end
	end
end)

T.test("reasons to wait before a line: closed barrier, crossing traffic", function()
	local world = Traffic.new(net, { cap = 0 })
	local lanes = lanesTo("level_crossing", 1)
	local open, closed = 0, 0
	for time = 0, 239 do
		world.time = time
		if Junction.excused(world, lanes[1]) then
			closed += 1
		else
			open += 1
		end
	end
	T.truthy(open > 60 and closed > 30, `{open} s open, {closed} s closed`)
	local lane = lanesTo("priority", 1)[1]
	T.truthy(not Junction.excused(world, lane))
	world.claims[graph.laneCount + net.nodes[graph.lanes[lane].node].links[1]] += 1
	T.truthy(Junction.excused(world, lane))
end)

T.test("the car drives off while it is being passed: no contact", function()
	local lane = lanesTo("priority", 1)[1]
	local passed = 0
	for wait = 0, 40, 4 do -- steps after the vehicle has started to steer out
		local world = Traffic.new(net, { cap = 0 })
		local s, speed, count = 70, 0, -1
		local v = assert(Traffic.place(world, lane, s - 7, 2, 0))
		for i = 1, 500 do
			if v.passEnd > 0 or count >= 0 then
				count += 1
			end
			if count >= wait then
				speed = math.min(speed + 0.3, 10)
				s += speed * 0.1
			end
			if s > graph.length[lane] - 2 then
				break
			end
			local o = carOn(lane, s, 1, speed)
			Traffic.step(world, i * 0.1, 0.1, { o.position }, { o })
			T.equal(#world.events, 0)
			T.truthy(not touches(v, o), `touches it, {wait} steps after steering out`)
		end
		passed += if count >= 0 then 1 else 0
	end
	T.equal(passed, 11)
end)

T.test("a long step does not let anything through a vehicle", function()
	local lane = lanesTo("priority", 1)[1]
	for _, dt in { 0.1, 0.5 } do
		local world = Traffic.new(net, { cap = 0 })
		local v = assert(Traffic.place(world, lane, 60, 2, 0))
		Traffic.step(world, dt, dt, { v.position }, {})
		-- Right across it: 10 m beyond after the step, 40 m/s
		local right = vector.create(math.cos(v.heading), 0, -math.sin(v.heading))
		local o: Traffic.Obstacle =
			{ position = v.position + right * 10, velocity = right * 40, size = CAR, heading = v.heading - math.pi / 2 }
		Traffic.step(world, 2 * dt, dt, { v.position }, { o })
		-- In 0.1 s it was not there: 4 m are less than the distance
		T.equal(#world.events, if dt == 0.5 then 1 else 0, `{dt} s`)
	end
end)

T.test("two cars at the same vehicle: each contact counts for itself", function()
	local lane = lanesTo("priority", 1)[1]
	local world = Traffic.new(net, { cap = 0 })
	local v = assert(Traffic.place(world, lane, 60, 2, 0))
	for i = 1, 3 do
		local forward = vector.create(-math.sin(v.heading), 0, -math.cos(v.heading))
		local cars: { Traffic.Obstacle } = {}
		for k, side in { 1, -1 } do
			cars[k] = {
				id = k,
				position = v.position + forward * (3.5 * side),
				velocity = forward * (-3 * side),
				size = CAR,
				heading = v.heading,
			}
		end
		Traffic.step(world, i * 0.1, 0.1, { v.position }, cars)
		T.equal(#world.events, if i == 3 then 1 else 0, `step {i}`)
	end
end)

T.test("a leap of the clock: what nobody sees starts afresh", function()
	local world = Traffic.new(net, { seed = 4 })
	local here = vector.create(0, 8, 50)
	for i = 1, 600 do
		Traffic.step(world, i * 0.1, 0.1, { here }, {})
	end
	local function far(): { [Traffic.Vehicle]: boolean }
		local set: { [Traffic.Vehicle]: boolean } = {}
		for _, v in world.vehicles do
			local d = v.position - here
			set[v] = math.sqrt(d.x * d.x + d.z * d.z) > world.config.spawnNear + 2
		end
		return set
	end
	local before = far()
	Traffic.step(world, 60.1, 0.1, { here }, {})
	for v in before do
		T.truthy(not v.gone, "no leap, nobody leaves")
	end
	before = far()
	Traffic.step(world, 500, 0.1, { here }, {})
	local unseen = 0
	for v, away in before do
		T.equal(v.gone, away)
		unseen += if away then 1 else 0
	end
	T.truthy(unseen >= 3, `{unseen} unseen`)
end)

T.test("rain: slower, more distance, longer braking, and still no contact", function()
	local lane = lanesTo("priority", 1)[1]
	local speeds, gaps = {}, {}
	for k, wet in { 0, 1 } do
		local world = Traffic.new(net, { cap = 0, seed = 1 })
		Traffic.setWetness(world, wet)
		local v = assert(Traffic.place(world, lane, 12, 2, 8))
		local fastest, hardest = 0, 0
		local at = graph.lanes[lane].stop - 30
		for i = 1, 400 do
			local before = v.speed
			Traffic.step(world, i * 0.1, 0.1, { v.position }, {})
			fastest = math.max(fastest, v.speed)
			hardest = math.max(hardest, (before - v.speed) * 10)
			if v.s > at / 2 then
				break
			end
		end
		speeds[k] = fastest
		-- Something appears 25 m ahead
		local o = carOn(lane, v.s + 25 + 2.3, 1)
		for i = 401, 460 do
			local before = v.speed
			Traffic.step(world, i * 0.1, 0.1, { v.position }, { o })
			hardest = math.max(hardest, (before - v.speed) * 10)
			T.equal(#world.events, 0)
		end
		T.truthy(hardest <= v.body.brake * (1 - 0.3 * wet) + 1e-6, `brakes with {hardest} m/s2`)
		-- Distance to one that drives 6 m/s
		local other = Traffic.new(net, { cap = 0, seed = 1 })
		Traffic.setWetness(other, wet)
		local w = assert(Traffic.place(other, lane, 20, 2, 6))
		local s = 40
		for i = 1, 120 do
			s += 0.6
			local lead = carOn(lane, s, 1, 6)
			Traffic.step(other, i * 0.1, 0.1, { w.position }, { lead })
		end
		gaps[k] = s - 2.3 - w.s
	end
	T.between(speeds[2] / speeds[1], 0.8, 0.9)
	T.truthy(gaps[2] > gaps[1] + 1.5, `{gaps[1]} m dry, {gaps[2]} m wet`)
	-- Half an hour of rain that comes and goes
	local world = Traffic.new(net, { seed = 2, cap = 24, perPlayer = 24 })
	local r = Check.new()
	for i = 1, 18000 do
		Traffic.setWetness(world, math.clamp(math.sin(i / 1500) * 1.5, 0, 1))
		Check.step(r, world, i * 0.1, 0.1, { vector.create(0, 8, 50) }, {})
	end
	T.equal(r.overlaps + r.redLines + r.onTracks + r.jumps + r.brakes + r.broken, 0, r.first)
	T.truthy(r.longestStop < 90 and r.crossed > 300)
	Traffic.setWetness(world, 0 / 0)
	T.equal(world.wetness, 0)
end)

T.finish()
