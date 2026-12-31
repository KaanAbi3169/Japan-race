--!strict
--!native
-- Civilian traffic and players: obstacles, passing, hits, closed roads, population.
local Alignment = require("../src/world/roads/Alignment")
local Check = require("./world_traffic_check")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local LaneGraph = require("../src/world/traffic/LaneGraph")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local Routes = require("../src/world/roads/Routes")
local T = require("./support/T")
local Traffic = require("../src/world/traffic/Traffic")

local net = RoadNetwork.build(FirstDistrict)
local graph = LaneGraph.new(net)
local TOWN = vector.create(0, 8, 50)
local CAR = vector.create(1.9, 1.3, 4.6)

-- The longest lane of a road that traffic uses.
local function longest(road: string): number
	local best = 0
	for i, lane in graph.lanes do
		if lane.used and net.roads[net.edges[lane.lane.edge].road].id == road then
			if best == 0 or graph.length[i] > graph.length[best] then
				best = i
			end
		end
	end
	assert(best > 0)
	return best
end

local function carOn(lane: number, s: number, side: number, speed: number?): Traffic.Obstacle
	local a, b = LaneGraph.point(graph, lane, s, side), LaneGraph.point(graph, lane, s + 0.5, side)
	local d = vector.normalize(b - a)
	return {
		id = 77,
		position = a,
		velocity = d * (speed or 0),
		size = CAR,
		heading = Alignment.headingOf(d.x, d.z),
	}
end

local function poseOf(o: Traffic.Obstacle): Check.Pose
	return { position = o.position, heading = o.heading or 0, width = o.size.x, length = o.size.z }
end

local function clean(r: Check.Report, label: string)
	T.equal(
		r.overlaps + r.redLines + r.onTracks + r.jumps + r.brakes + r.broken,
		0,
		`{label}: {r.first} (overlaps {r.overlaps}, red {r.redLines}, tracks {r.onTracks})`
	)
end

local function noContact(world: Traffic.World, obstacles: { Traffic.Obstacle })
	for _, v in world.vehicles do
		for _, o in obstacles do
			T.truthy(not Check.overlap(Check.pose(v), poseOf(o)), `vehicle {v.id} touches the obstacle`)
		end
	end
	T.equal(#world.events, 0)
end

T.test("a parked car is passed on a two-lane road, on the bypass and in a street", function()
	for _, road in { "riverside", "bypass", "west_street", "temple_lane" } do
		local lane = longest(road)
		local s = graph.length[lane] / 2
		local world = Traffic.new(net, { cap = 0 })
		local o = carOn(lane, s, 0)
		local v = assert(Traffic.place(world, lane, s - 45, 2, 8))
		local r = Check.new()
		local passed, stood = false, false
		for i = 1, 600 do
			Check.step(r, world, i * 0.1, 0.1, { o.position }, { o })
			noContact(world, { o })
			stood = stood or v.speed == 0
			passed = passed or v.path[v.at] ~= lane or v.s > s + 15
			if passed then
				break
			end
		end
		clean(r, road)
		T.truthy(passed, `{road}: still behind the parked car`)
		T.truthy(stood or road == "bypass", `{road}: it stops before it swings out`)
		for i = 601, 700 do
			Check.step(r, world, i * 0.1, 0.1, { o.position }, { o })
		end
		T.near(v.side, 0, 0.01, "back in its lane")
	end
end)

T.test("a car parked right before the stop line is passed as well, alone and in traffic", function()
	local runs, longestWait = 0, 0
	for _, road in { "riverside", "bypass", "station_street", "station_avenue", "west_street" } do
		local lane = longest(road)
		for _, before in { 4, 5, 10, 16, 20, 30 } do
			local s = graph.lanes[lane].stop - before
			local o = carOn(lane, s, 0)
			-- Alone
			local world = Traffic.new(net, { cap = 0, seed = before })
			local v = assert(Traffic.place(world, lane, s - 45, 2, 8))
			local r = Check.new()
			local seconds = 0
			while v.path[v.at] == lane and v.s < s + 3 and seconds < 120 do
				seconds += 0.1
				Check.step(r, world, seconds, 0.1, { o.position }, { o })
				noContact(world, { o })
			end
			T.truthy(seconds < 120, `{road}: stuck behind a car {before} m before the line`)
			local back = false
			for i = 1, 100 do
				Check.step(r, world, seconds + i * 0.1, 0.1, { o.position }, { o })
				noContact(world, { o })
				back = back or (v.side == 0 and v.passEnd == 0)
			end
			T.truthy(back, `{road}: back in its lane`)
			T.equal(next(world.sole), nil, "the junction is open to others again")
			clean(r, `{road} {before} m`)
			runs += 1
		end
		-- In traffic: whoever comes to it gets away again
		local o = carOn(lane, graph.lanes[lane].stop - 6, 0)
		local world = Traffic.new(net, { seed = 3 })
		local r = Check.new()
		local gone = 0
		local on: { [Traffic.Vehicle]: boolean } = {}
		for i = 1, 6000 do
			Check.step(r, world, i * 0.1, 0.1, { o.position }, if i > 1 then { o } else {})
			for _, v in world.vehicles do
				local here = v.path[v.at] == lane
				if here and v.blockedBy > 0 then
					longestWait = math.max(longestWait, v.still)
				end
				gone += if on[v] and not here then 1 else 0
				on[v] = here
			end
		end
		T.truthy(gone > 2, `{road}: only {gone} got past in ten minutes`)
		clean(r, `{road} in traffic`)
	end
	print(`        {runs} places, longest wait behind the car in traffic {longestWait // 1} s`)
	T.truthy(longestWait < 120, `{longestWait} s behind the parked car`)
end)

T.test("steering out turns the vehicle smoothly", function()
	for _, road in { "riverside", "west_street", "bypass" } do
		local lane = longest(road)
		local s = graph.length[lane] / 2
		local o = carOn(lane, s, 0)
		local world = Traffic.new(net, { cap = 0 })
		local v = assert(Traffic.place(world, lane, s - 45, 2, 8))
		for i = 1, 400 do
			local before = v.heading
			Traffic.step(world, i * 0.1, 0.1, { o.position }, { o })
			local turned = math.abs((v.heading - before + math.pi) % (2 * math.pi) - math.pi)
			T.truthy(turned <= math.rad(1) + v.speed * 0.1 / 3.5, `{road}: {math.deg(turned)} deg at {v.speed} m/s`)
		end
		T.truthy(v.path[v.at] ~= lane or v.s > s, "it has passed")
	end
end)

T.test("no passing where the road is too narrow; the queue dissolves when the car leaves", function()
	local lane = longest("alley_west")
	local s = graph.length[lane] / 2
	local world = Traffic.new(net, { cap = 0 })
	local o = carOn(lane, s, 0)
	local v = assert(Traffic.place(world, lane, s - 25, 1, 4))
	local r = Check.new()
	for i = 1, 600 do
		Check.step(r, world, i * 0.1, 0.1, { o.position }, { o })
		noContact(world, { o })
	end
	T.equal(v.speed, 0)
	T.between(s - 2.3 - v.s, 2, 6, "stands close behind the car")
	for i = 601, 800 do
		Check.step(r, world, i * 0.1, 0.1, { o.position }, {})
	end
	T.truthy(v.path[v.at] ~= lane or v.s > s + 10)
	clean(r, "alley")
end)

T.test("it does not swing out against oncoming traffic", function()
	local lane = longest("riverside")
	local opposite = graph.lanes[lane].opposite
	local s = graph.length[lane] / 2
	local meetAt = graph.length[lane] - s
	local waited = 0
	for shift = 0, 12 do
		local world = Traffic.new(net, { cap = 0, seed = shift + 1 })
		local o = carOn(lane, s, 0)
		local v = assert(Traffic.place(world, lane, s - 30, 2, 8))
		-- A column on the other side
		for k = 1, 4 do
			assert(Traffic.place(world, opposite, meetAt - 20 - shift * 6 - k * 45, 1 + k % 3))
		end
		local r = Check.new()
		local passed = false
		for i = 1, 900 do
			local before = v.passEnd
			Check.step(r, world, i * 0.1, 0.1, { o.position }, { o })
			noContact(world, { o })
			if before == 0 and v.passEnd > 0 then
				waited += if i > 100 then 1 else 0
			end
			passed = passed or v.s > s + 15
		end
		clean(r, `shift {shift}`)
		T.truthy(passed, "passes in the end")
	end
	T.truthy(waited > 3, "some had to wait for the column")
end)

T.test("a player coming towards it on the other lane is let through", function()
	local lane = longest("riverside")
	local s = graph.length[lane] / 2
	for shift = 0, 10 do
		local world = Traffic.new(net, { cap = 0 })
		local parked = carOn(lane, s, 0)
		local v = assert(Traffic.place(world, lane, s - 20, 2, 5))
		local r = Check.new()
		local start = s + 180 + shift * 25
		for i = 1, 400 do
			-- 20 m/s on the opposite lane
			local at = start - i * 2
			local other = LaneGraph.point(graph, lane, math.max(at, 1), 3)
			local ahead = LaneGraph.point(graph, lane, math.max(at - 0.5, 0.5), 3)
			local d = vector.normalize(ahead - other)
			local player: Traffic.Obstacle = {
				position = other,
				velocity = d * 20,
				size = CAR,
				heading = Alignment.headingOf(d.x, d.z),
			}
			Check.step(r, world, i * 0.1, 0.1, { other }, { parked, player })
			noContact(world, { parked, player })
			if at < v.s - 60 then
				break
			end
		end
		clean(r, `player {shift}`)
	end
end)

T.test("it follows a slow player and stops behind a braking one", function()
	local lane = longest("riverside")
	local world = Traffic.new(net, { cap = 0 })
	local v = assert(Traffic.place(world, lane, 200, 2, 12))
	local r = Check.new()
	local s, speed = 240, 12
	for i = 1, 700 do
		speed = if i < 200 then math.max(speed - 0.2, 5) elseif i < 300 then 5 else math.max(speed - 0.9, 0)
		s += speed * 0.1
		local o = carOn(lane, s, 0, speed)
		Check.step(r, world, i * 0.1, 0.1, { o.position }, { o })
		noContact(world, { o })
		if i == 299 then
			T.near(v.speed, 5, 0.5, "same speed as the player")
			T.between(s - 2.3 - v.s, 6, 18, "distance while following")
		elseif i == 330 then
			T.between(s - 2.3 - v.s, 1.5, 12, "distance after the stop")
		end
	end
	clean(r, "following")
end)

T.test("an obstacle appears: full braking within the limit, or a hit where physics allows nothing else", function()
	local lane = longest("riverside")
	for kind = 1, 6 do
		for _, room in { 14, 6 } do
			local world = Traffic.new(net, { cap = 0 })
			local v = assert(Traffic.place(world, lane, 300, kind, 11))
			T.near(v.speed, 11, 0.01)
			local o = carOn(lane, 300 + room + 2.3, 0)
			o.id = nil -- counts at once
			local r = Check.new()
			local hit, hardest = nil :: Traffic.HitEvent?, 0
			for i = 1, 200 do
				local before = v.speed
				Check.step(r, world, i * 0.1, 0.1, { o.position }, { o })
				hardest = math.max(hardest, (before - v.speed) / 0.1)
				hit = hit or world.events[1]
				if hit or v.speed < 0.3 then
					break -- later it would pass the car
				end
			end
			clean(r, "braking")
			T.truthy(hardest <= v.body.brake + 1e-6)
			-- v^2 / 2b: 11 m/s needs 7.6 m with 8 and 10.1 m with 6 m/s2
			if room == 14 then
				T.truthy(not hit, `{v.body.id} can stop in 14 m`)
				T.truthy(v.speed < 0.3)
			else
				T.truthy(hardest > 0.85 * v.body.brake, "brakes with everything it has")
				assert(hit, `{v.body.id} cannot stop in 6 m`)
				T.equal(hit.id, v.id)
				local rest = math.sqrt(11 * 11 - 2 * v.body.brake * room)
				T.near(vector.magnitude(hit.velocity), rest, 1.8, "speed at the impact")
				T.near(vector.magnitude(hit.closing), vector.magnitude(hit.velocity), 1e-3)
				T.equal(#world.vehicles, 0, "it has left the simulation")
			end
		end
	end
end)

T.test("a player rams a waiting car: one event, the place counts until the body is gone", function()
	local lane = longest("riverside")
	local world = Traffic.new(net, { cap = 1, perPlayer = 1 })
	local v = assert(Traffic.place(world, lane, 300, 2, 0))
	local events = 0
	for i = 1, 60 do
		local o = carOn(lane, 270 + i * 2.5, 0, 25)
		Traffic.step(world, i * 0.1, 0.1, { o.position }, { o })
		events += #world.events
		if #world.events > 0 then
			T.equal(world.events[1].id, v.id)
			T.equal(world.events[1].obstacleId, 77)
			T.truthy(vector.magnitude(world.events[1].closing) > 15)
		end
	end
	T.equal(events, 1)
	T.equal(world.releasedCount, 1)
	T.equal(#world.vehicles, 0, "the cap holds while the wreck lies there")
	Traffic.forget(world, v.id)
	Traffic.forget(world, v.id)
	T.equal(world.releasedCount, 0)
	for i = 61, 400 do
		Traffic.step(world, i * 0.1, 0.1, { TOWN }, {})
	end
	T.equal(#world.vehicles, 1)
	T.truthy(Traffic.release(world, world.vehicles[1].id))
	T.equal(#world.vehicles, 0)
	T.truthy(not Traffic.release(world, 200))
end)

T.test("sideswipe: the side of a bus counts although the centre of the faster car is already past", function()
	local lane = longest("riverside")
	local world = Traffic.new(net, { cap = 0 })
	local bus = assert(Traffic.place(world, lane, 300, 5, 10))
	Traffic.step(world, 0.1, 0.1, { bus.position }, {})
	local forward = vector.create(-math.sin(bus.heading), 0, -math.cos(bus.heading))
	local right = vector.create(-forward.z, 0, forward.x)
	-- 1.2 m ahead of the middle of the bus after the step, 0.15 m into its side, pulling away at 5 m/s
	local o: Traffic.Obstacle = {
		position = bus.position + forward * (1 + 1.2) + right * (bus.body.width / 2 + CAR.x / 2 - 0.15),
		velocity = forward * 15,
		size = CAR,
		heading = bus.heading,
	}
	Traffic.step(world, 0.2, 0.1, { bus.position }, { o })
	T.equal(#world.events, 1)
	T.equal(world.events[1].id, bus.id)
	-- The same beside it, with 0.2 m between them, is none
	world = Traffic.new(net, { cap = 0 })
	bus = assert(Traffic.place(world, lane, 300, 5, 10))
	Traffic.step(world, 0.1, 0.1, { bus.position }, {})
	o.position += right * 0.35
	Traffic.step(world, 0.2, 0.1, { bus.position }, { o })
	T.equal(#world.events, 0)
end)

T.test("a car with an id: only an overlap of 0.3 s counts, a wreck counts at once", function()
	local lane = longest("riverside")
	-- Steps of overlap, step length, does it have an id -> hit?
	for _, case in
		{
			{ 2, 0.1, true, false },
			{ 3, 0.1, true, true },
			{ 4, 0.05, true, false },
			{ 6, 0.05, true, true },
			{ 1, 0.1, false, true },
		} :: { { any } }
	do
		local steps: number, dt: number, named: boolean, hit: boolean = case[1], case[2], case[3], case[4]
		local world = Traffic.new(net, { cap = 0 })
		local v = assert(Traffic.place(world, lane, 300, 2, 10))
		local events = 0
		for i = 1, steps do
			local forward = vector.create(-math.sin(v.heading), 0, -math.cos(v.heading))
			local o: Traffic.Obstacle = {
				id = if named then 5 else nil,
				position = v.position + forward * 3,
				velocity = forward * 4,
				size = CAR,
				heading = v.heading,
			}
			Traffic.step(world, i * dt, dt, { v.position }, { o })
			events += #world.events
		end
		T.equal(events > 0, hit, `{steps} steps of {dt} s, id {named}`)
		-- A gap starts the count again
		if not hit then
			Traffic.step(world, 10, dt, { v.position }, {})
			T.equal(next(v.contacts), nil)
		end
	end
end)

T.test("nobody pulls out in front of a fast player on the main road", function()
	-- Side road onto the riverside road at river_landing; the player crosses at 25 m/s
	local node = net.nodeById.river_landing
	local side, main = 0, 0
	for i, lane in graph.lanes do
		if lane.node == node.index then
			if net.roads[net.edges[lane.lane.edge].road].id == "station_avenue" then
				side = i
			elseif lane.lane.direction > 0 then
				main = i
			end
		end
	end
	local held = 0
	for shift = 0, 30 do
		local world = Traffic.new(net, { cap = 0, seed = shift + 1 })
		local v = assert(Traffic.place(world, side, graph.lanes[side].stop - 14, 2, 4))
		local r = Check.new()
		local start = graph.length[main] - 50 - shift * 6
		for i = 1, 100 do
			local s = start + i * 2.5
			if s > graph.length[main] + 25 then
				break
			end
			local o = carOn(main, math.min(s, graph.length[main] - 1), 0, 25)
			-- Straight on through the junction
			o.position += o.velocity * (math.max(s - graph.length[main] + 1, 0) / 25)
			Check.step(r, world, i * 0.1, 0.1, { node.position }, { o })
			noContact(world, { o })
			held += if v.waiting == "yield" then 1 else 0
		end
		clean(r, `player {shift}`)
	end
	T.truthy(held > 50, "it did wait")
end)

T.test("a blocked street: queues build up behind the block and dissolve after it", function()
	local lane = longest("east_street")
	local s = graph.length[lane] / 2
	local block = carOn(lane, s, 1.5)
	block.size = vector.create(9, 2, 3) -- right across both lanes
	local world = Traffic.new(net, { seed = 3, cap = 60, perPlayer = 60 })
	local r = Check.new()
	local time = 0
	local function go(seconds: number, obstacles: { Traffic.Obstacle }, each: (() -> ())?)
		for _ = 1, seconds * 10 do
			time += 0.1
			Check.step(r, world, time, 0.1, { block.position }, obstacles)
			if each then
				each()
			end
		end
	end
	go(60, {})
	local queue = 0
	local waiting: { Traffic.Vehicle } = {}
	go(400, { block }, function()
		local count = 0
		for _, v in world.vehicles do
			if v.still > 5 and vector.magnitude(v.position - block.position) < 60 then
				count += 1
			end
		end
		queue = math.max(queue, count)
	end)
	for _, v in world.vehicles do
		if v.still > 5 and vector.magnitude(v.position - block.position) < 60 then
			table.insert(waiting, v)
		end
	end
	print(`        longest queue at the block: {queue}, at the end {#waiting}`)
	T.truthy(queue >= 4 and #waiting >= 2)
	go(120, {})
	for _, v in waiting do
		T.truthy(v.gone or vector.magnitude(v.position - block.position) > 60, `vehicle {v.id} has moved on`)
	end
	clean(r, "blocked street")
end)

T.test("a blocked exit: nobody stops inside the junction, the crossing road keeps moving", function()
	-- Something wide stands 6 m behind the junction on every way north
	local node = net.nodeById.centre_middle
	local exit = 0
	for i, lane in graph.lanes do
		local edge = net.edges[lane.lane.edge]
		local from = if lane.lane.direction > 0 then edge.from else edge.to
		if from == node.index and net.roads[edge.road].id == "station_avenue" and lane.lane.direction < 0 then
			exit = i
		end
	end
	local block = carOn(exit, 6, 1.5)
	block.size = vector.create(9, 2, 2)
	for seed = 4, 6 do
		local world = Traffic.new(net, { seed = seed, cap = 60, perPlayer = 60 })
		local inside: { [number]: number } = {}
		local waited, crossed = 0, 0
		local r = Check.new()
		for i = 1, 6000 do
			Check.step(r, world, i * 0.1, 0.1, { node.position }, { block })
			for _, v in world.vehicles do
				local segment = v.path[v.at]
				local on = segment > graph.laneCount and graph.links[segment - graph.laneCount].node == node.index
				local tail = segment == exit and v.s < v.body.length
				inside[v.id] = if (on or tail) and v.speed < 0.6 then (inside[v.id] or 0) + 0.1 else 0
				T.truthy(inside[v.id] < 3, `{v.body.id} {v.id} stands in the junction`)
				crossed += if on then 1 else 0
				waited += if v.waiting == "room" and v.still > 1 then 1 else 0
			end
		end
		T.truthy(waited > 20, "somebody wanted to go there")
		T.truthy(crossed > 500, `the others still cross: {crossed}`)
		clean(r, "blocked exit")
	end
end)

T.test("players drive through the town at speed: the others stay in order", function()
	-- Three cars on the town circuit that respect nothing. They may hit somebody; traffic must not hit itself.
	local route = Routes.build(net, net.plan.routes[1])
	local path = Routes.path(net, route, 2)
	local world = Traffic.new(net, { seed = 5, cap = 24, perPlayer = 24 })
	local r = Check.new()
	local events = 0
	for i = 1, 9000 do
		local cars: { Traffic.Obstacle } = {}
		local viewers = {}
		for k = 1, 3 do
			local at = (i * 0.1 * (12 + k) / 2 + k * 200) % (#path - 2) + 1
			local a, b = path[at // 1], path[at // 1 + 1]
			local d = vector.normalize(b - a)
			cars[k] = { id = k, position = a + (b - a) * (at % 1), velocity = d * (12 + k), size = CAR }
			viewers[k] = cars[k].position
		end
		Check.step(r, world, i * 0.1, 0.1, viewers, cars)
		for _, event in world.events do
			events += 1
			T.truthy(vector.magnitude(event.closing) >= 1)
			Traffic.forget(world, event.id)
		end
	end
	print(`        hits in 15 min with three reckless cars: {events}`)
	clean(r, "reckless players")
	T.truthy(r.longestStop < 150)
end)

T.test("closed roads drain, stay empty and fill again", function()
	-- The long bypass of the river sprint empties through a junction where it has to give way: several seeds
	local runs: { { any } } = {}
	for _, plan in net.plan.routes do
		for _, seed in if plan.id == "river_sprint" then { 7, 26, 28, 29, 31 } else { 7 } do
			table.insert(runs, { plan, seed })
		end
	end
	for _, run in runs do
		local plan, seed = run[1], run[2]
		local route = Routes.build(net, plan)
		local edges, closed = {}, {}
		for i, leg in route.legs do
			edges[i] = leg.edge
			closed[leg.edge] = true
		end
		local arms: { number } = table.create(#net.nodes, 0) -- closed arms per node
		for edge in closed do
			arms[net.edges[edge].from] += 1
			arms[net.edges[edge].to] += 1
		end
		local world = Traffic.new(net, { seed = seed, cap = 40, perPlayer = 40 })
		local viewer = route.grid[1].position
		local r = Check.new()
		local time = 0
		local function on(): number
			local count = 0
			for _, v in world.vehicles do
				local segment = v.path[v.at]
				local lane = if segment > graph.laneCount then graph.links[segment - graph.laneCount].to else segment
				-- Crossing the race at a junction counts as well
				local on = closed[graph.lanes[lane].lane.edge]
				if segment > graph.laneCount and arms[graph.links[segment - graph.laneCount].node] >= 2 then
					on = true
				end
				count += if on then 1 else 0
			end
			return count
		end
		local function go(seconds: number): number
			local most = 0
			for _ = 1, seconds * 10 do
				time += 0.1
				Check.step(r, world, time, 0.1, { viewer }, {})
				most = math.max(most, on())
			end
			return most
		end
		T.truthy(go(120) > 0, `{plan.id}: traffic before the race`)
		Traffic.setClosed(world, edges)
		local seconds = 0
		while on() > 0 and seconds < 240 do
			go(1)
			seconds += 1
		end
		print(`        {plan.id}, seed {seed}: empty after {seconds} s`)
		T.truthy(seconds < 120, `{plan.id} does not drain`)
		T.equal(go(400), 0, `{plan.id}: somebody drove onto the closed road`)
		Traffic.setClosed(world, {})
		T.truthy(go(240) > 0, `{plan.id}: traffic returns`)
		clean(r, plan.id)
	end
end)

T.test("population: appears and vanishes out of sight, keeps cap and share", function()
	local options = { seed = 9, cap = 24, perPlayer = 12, spawnNear = 180, spawnFar = 330, despawn = 390 }
	local world = Traffic.new(net, options :: Traffic.Options)
	local places = { TOWN, vector.create(700, 10, 280), vector.create(-600, 15, -300), vector.create(-100, 100, -700) }
	local ids: { [number]: boolean } = {}
	local time = 0
	local function go(seconds: number, viewers: { vector })
		for _ = 1, seconds * 10 do
			time += 0.1
			local before: { [Traffic.Vehicle]: boolean } = {}
			for _, v in world.vehicles do
				before[v] = true
			end
			Traffic.step(world, time, 0.1, viewers, {})
			T.truthy(#world.vehicles <= options.cap, "hard cap")
			table.clear(ids)
			local now: { [Traffic.Vehicle]: boolean } = {}
			for _, v in world.vehicles do
				now[v] = true
				T.truthy(not ids[v.id] and v.id >= 1 and v.id <= 255, "unique id")
				ids[v.id] = true
				if not before[v] then
					local near = math.huge
					for _, p in viewers do
						near = math.min(near, vector.magnitude((v.position - p) * vector.create(1, 0, 1)))
					end
					T.between(near, options.spawnNear, options.spawnFar + 10, "place of appearance")
				end
			end
			for v in before do
				if not now[v] then
					for _, p in viewers do
						local d = vector.magnitude((v.position - p) * vector.create(1, 0, 1))
						T.truthy(d > options.spawnNear, `vanished {d} m from a player`)
					end
				end
			end
		end
	end
	local function around(p: vector): number
		local count = 0
		for _, v in world.vehicles do
			count += if vector.magnitude((v.position - p) * vector.create(1, 0, 1)) < options.despawn then 1 else 0
		end
		return count
	end
	go(60, { TOWN })
	T.equal(around(TOWN), 12)
	go(120, { places[1], places[2] })
	T.between(around(places[1]), 10, 14)
	T.between(around(places[2]), 10, 14)
	go(300, places)
	for i, p in places do
		T.between(around(p), 3, 14, `viewer {i} gets a share of the cap`)
	end
	-- Everybody leaves
	go(1, {})
	T.equal(#world.vehicles, 0)
	for _, value in world.claims do
		T.equal(value, 0, "no claim is left behind")
	end
	for _, value in world.pledged do
		T.near(value, 0, 1e-6)
	end
end)

T.test("broken obstacles are ignored", function()
	local world = Traffic.new(net, { seed = 2, perPlayer = 24 })
	local nan = 0 / 0
	local bad: { Traffic.Obstacle } = {
		{ position = vector.create(nan, 0, 0), velocity = vector.zero, size = CAR },
		{ position = TOWN, velocity = vector.create(math.huge, 0, 0), size = CAR },
		{ position = TOWN, velocity = vector.zero, size = vector.create(nan, 1, 1) },
		{ position = vector.create(1e6, 0, 1e6), velocity = vector.zero, size = CAR, heading = nan },
	}
	local r = Check.new()
	for i = 1, 1000 do
		Check.step(r, world, i * 0.1, 0.1, { TOWN }, bad)
		T.equal(#world.events, 0)
	end
	clean(r, "broken obstacles")
	T.truthy(r.metres > 1000)
end)

T.finish()
