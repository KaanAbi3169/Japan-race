--!strict
--!native
-- Civilian traffic: signals, junction rules and long runs without players on the road. Obstacles and closed roads:
-- world_traffic_events.spec. Wire format: world_traffic_codec.spec.
local Check = require("./world_traffic_check")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local LaneGraph = require("../src/world/traffic/LaneGraph")
local RoadClasses = require("../src/world/roads/RoadClasses")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local Signals = require("../src/world/traffic/Signals")
local T = require("./support/T")
local Traffic = require("../src/world/traffic/Traffic")
local VehicleKinds = require("../src/world/traffic/VehicleKinds")

local net = RoadNetwork.build(FirstDistrict)
local TOWN, FOOTHILL, PASS = vector.create(0, 8, 50), vector.create(0, 14, -250), vector.create(-100, 100, -700)

T.test("signals: every group gets green, never two at once, with amber and all red between", function()
	local program = Signals.new(net)
	local count = 0
	for index, junction in program.junctions do
		local groups = #junction.greens
		T.truthy(groups >= 2)
		count += 1
		local green: { number } = table.create(groups, 0)
		local last = 0 -- group that had green or amber
		local clear = 0
		for tick = 0, Signals.CYCLE * 10 - 1 do
			local open = 0
			for group = 1, groups do
				local aspect, left = Signals.aspect(program, index, group, 5000 + tick / 10)
				T.truthy(left > 0 and left <= Signals.CYCLE)
				green[group] += if aspect == "green" then 0.1 else 0
				if aspect ~= "red" then
					open += 1
					if last ~= 0 and last ~= group then
						T.between(clear, 1.8, 2.2, "all red between two groups")
					end
					last, clear = group, 0
				end
			end
			T.truthy(open <= 1, "two groups at once")
			clear += if open == 0 then 0.1 else 0
		end
		local sum = 0
		for _, seconds in green do
			T.truthy(seconds >= 10, "too short to cross")
			sum += seconds
		end
		T.near(sum, 60 - groups * 5, 0.5)
	end
	T.equal(count, 9)
end)

T.test("signals: a junction with three groups works too", function()
	local program = Signals.new(net)
	local own = net.nodeById.shrine
	local copy = table.clone(own)
	copy.arms = {}
	for i, arm in own.arms do
		copy.arms[i] = table.clone(arm)
		copy.arms[i].signalGroup = math.min(i, 3)
	end
	local other = table.clone(net)
	other.nodes = table.clone(net.nodes)
	other.nodes[own.index] = copy
	program = Signals.new(other)
	for tick = 0, 599 do
		local open = 0
		for group = 1, 3 do
			open += if Signals.aspect(program, own.index, group, tick / 10) ~= "red" then 1 else 0
		end
		T.truthy(open <= 1)
	end
	T.equal(#program.junctions[own.index].greens, 3)
end)

T.test("level crossings close long before the train and open behind it", function()
	local program = Signals.new(net)
	local rail = program.rail
	assert(rail)
	local seen = 0
	for index, crossing in program.crossings do
		local shut = 0
		for tick = 0, 2399 do
			local time = 7000 + tick / 10
			local state = Signals.barrier(program, index, time)
			shut += if state == "open" then 0 else 0.1
			for service, item in program.services do
				local front = Signals.train(program, service, time)
				if front then
					local ahead = (front - crossing.s) * item.direction
					if ahead > -5 and ahead < Signals.TRAIN_LENGTH + 5 then
						seen += 1
						T.equal(state, "closed", "a train on an open crossing")
						T.equal(Signals.barrier(program, index, time - 15), "closed", "15 s before the train")
					end
				end
			end
		end
		T.between(shut, 25, 70, "seconds closed in four minutes")
	end
	T.truthy(seen > 100)
end)

T.test("lane graph: segments join, conflicts are mutual, poses lie on the road", function()
	local graph = LaneGraph.new(net)
	local hint = RoadSurface.newHint()
	for i, data in graph.links do
		local segment = graph.laneCount + i
		local fromEnd = LaneGraph.point(graph, data.from, graph.length[data.from], 0)
		local start = LaneGraph.point(graph, segment, 0, 0)
		local finish = LaneGraph.point(graph, segment, graph.length[segment], 0)
		local toStart = LaneGraph.point(graph, data.to, 0, 0)
		T.near(vector.magnitude(fromEnd - start), 0, 0.03)
		T.near(vector.magnitude(finish - toStart), 0, 0.03)
		for _, other in data.conflicts do
			T.truthy(graph.links[other - graph.laneCount].conflictsWith[segment])
		end
		if data.link.movement ~= "turnaround" then
			local p, normal = LaneGraph.point(graph, segment, graph.length[segment] / 2, 0)
			local y = RoadSurface.sample(net.field, p.x, p.y + 1, p.z, hint)
			T.near(p.y, y or math.huge, 0.02, "link height")
			T.near(vector.magnitude(normal), 1, 1e-6)
			-- 1 m to the right of the way
			local side = LaneGraph.point(graph, segment, graph.length[segment] / 2, 1)
			T.near(vector.magnitude(side - p), 1, 1e-3)
		end
	end
	-- Straight on across a junction conflicts with the crossing road, not with the opposite direction
	for i, a in graph.links do
		for _, k in net.nodes[a.node].links do
			local b = graph.links[k]
			if a.link.movement == "straight" and b.link.movement == "straight" and a.from ~= b.from then
				local dot = a.dx * b.dx + a.dz * b.dz
				if dot < -0.9 then
					T.truthy(not a.conflictsWith[graph.laneCount + k], `opposing links {i} and {k}`)
				elseif math.abs(dot) < 0.5 and net.nodes[a.node].control ~= "turnaround" then
					T.truthy(a.conflictsWith[graph.laneCount + k], `crossing links {i} and {k}`)
				end
			end
		end
	end
	for _, lane in graph.lanes do
		for k, speed in lane.profile do
			T.between(speed, 3, lane.limit + 1e-9)
			if k > 1 then
				T.truthy(lane.profile[k - 1] ^ 2 <= speed ^ 2 + 2 * LaneGraph.SLOWING * 5 + 1e-6)
			end
		end
	end
end)

T.test("vehicle kinds are complete and fit their roads", function()
	T.truthy(#VehicleKinds.KINDS <= 8 and #VehicleKinds.COLOURS <= 8, "three bits on the wire")
	for _, kind in VehicleKinds.KINDS do
		T.truthy(kind.wheelbase < kind.length and kind.comfort < kind.brake and kind.brake <= 8.5)
		T.truthy(kind.width <= 2.1 and #kind.colours > 0)
		for _, colour in kind.colours do
			T.truthy(VehicleKinds.COLOURS[colour])
		end
		for class in VehicleKinds.DENSITY do
			if VehicleKinds.fits(kind, class) then
				T.truthy(kind.width + 0.6 < RoadClasses.CLASSES[class].laneWidth)
			end
		end
	end
end)

local function clean(r: Check.Report, label: string, quiet: boolean?)
	if not quiet then
		print(
			string.format(
				"        %s: %.1f vehicle hours, %.0f km, %d lines crossed, longest stop %.0f s",
				label,
				r.vehicleSeconds / 3600,
				r.metres / 1000,
				r.crossed,
				r.longestStop
			)
		)
	end
	T.equal(
		r.overlaps + r.redLines + r.onTracks + r.jumps + r.brakes + r.broken,
		0,
		`{label}: {r.first} (overlaps {r.overlaps}, red {r.redLines}, tracks {r.onTracks})`
	)
end

local function run(
	label: string,
	options: Traffic.Options,
	minutes: number,
	dt: number,
	where: (number) -> vector
): (Check.Report, Traffic.World)
	local world = Traffic.new(net, options)
	local r = Check.new()
	for i = 1, math.round(minutes * 60 / dt) do
		local time = 1000 + i * dt
		Check.step(r, world, time, dt, { where(time) }, {})
	end
	clean(r, label)
	return r, world
end

T.test("one hour in town: no collision, no red light, no blocked crossing, nobody stuck", function()
	local r, world = run("town, 24 vehicles, 10 Hz", { seed = 1, perPlayer = 24 }, 60, 0.1, function()
		return TOWN
	end)
	T.truthy(r.longestStop < 120)
	T.between(r.metres / r.vehicleSeconds, 5, 12, "mean speed")
	T.truthy(r.vehicleSeconds > 23 * 3600, "the road is not empty")
	T.truthy(r.crossed > 2000 and r.red > 1000, "signals and junctions are really used")
	T.equal(world.stats.resolved, 0)
end)

T.test("the same rules at 20 Hz, on the foothill, on the pass and along with a moving player", function()
	run("town, 20 Hz", { seed = 2, perPlayer = 24 }, 20, 0.05, function()
		return TOWN
	end)
	run("foothill road", { seed = 3, perPlayer = 24 }, 20, 0.1, function()
		return FOOTHILL
	end)
	run("pass", { seed = 4, perPlayer = 24 }, 20, 0.1, function()
		return PASS
	end)
	run("moving player", { seed = 5, perPlayer = 24 }, 20, 0.1, function(time)
		local angle = time * 15 / 450
		return vector.create(500 * math.cos(angle), 10, 380 * math.sin(angle))
	end)
end)

T.test("all four wheels stay on the pavement and at its height", function()
	local hint = RoadSurface.newHint()
	local checked, worst = 0, 0
	for _, where in { TOWN, FOOTHILL, PASS, vector.create(500, 120, -1000) } do
		local world = Traffic.new(net, { seed = 10, cap = 40, perPlayer = 40 })
		for i = 1, 6000 do
			Traffic.step(world, i * 0.1, 0.1, { where }, {})
			if i % 7 ~= 0 then
				continue
			end
			for _, v in world.vehicles do
				local forward = vector.create(-math.sin(v.heading), 0, -math.cos(v.heading))
				local right = vector.create(-forward.z, 0, forward.x)
				for _, wheel in { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } do
					local ahead, side = wheel[1] * v.body.wheelbase / 2, wheel[2] * v.body.width / 2
					local p = v.position + forward * ahead + right * side
					local height = p.y + ahead * math.tan(v.pitch) + side * math.tan(v.roll)
					local y = RoadSurface.sample(net.field, p.x, p.y + 2, p.z, hint)
					assert(y, `{v.body.id} beside the road at {p}`)
					worst = math.max(worst, math.abs(y - height))
					checked += 1
				end
			end
		end
	end
	print(string.format("        %d wheel positions, worst height error %.3f m", checked, worst))
	T.truthy(checked > 200000 and worst < 0.04)
end)

T.test("four times the planned traffic does not lock up", function()
	local r, world = run("town, 96 vehicles", { seed = 6, cap = 96, perPlayer = 96 }, 15, 0.1, function()
		return TOWN
	end)
	T.between(r.metres / r.vehicleSeconds, 3.5, 12, "mean speed")
	T.truthy(r.longestStop < 150)
	print(`        replaced after standing for 90 s: {world.stats.resolved}`)
	T.truthy(world.stats.resolved < 10)
end)

T.test("four vehicles at an equal junction: from the left first, and no deadlock", function()
	local graph = LaneGraph.new(net)
	local node = net.nodeById.street_middle
	local tried = 0
	for seed = 1, 20 do
		local world = Traffic.new(net, { cap = 0, seed = seed })
		for i, lane in graph.lanes do
			if lane.node == node.index and lane.used then
				assert(Traffic.place(world, i, lane.stop - 15, 1, 5))
			end
		end
		T.equal(#world.vehicles, 4)
		local r = Check.new()
		for i = 1, 400 do
			Check.step(r, world, i * 0.1, 0.1, { node.position }, {})
		end
		clean(r, `seed {seed}`, true)
		T.truthy(r.crossed >= 4, "all four have left")
		T.truthy(r.longestStop < 25)
		tried += 1
	end
	T.equal(tried, 20)
end)

T.test("an equal junction lets the vehicle from the left go first", function()
	local graph = LaneGraph.new(net)
	local node = net.nodeById.street_middle
	local checked = 0
	for i, a in graph.lanes do
		for k, b in graph.lanes do
			if a.node ~= node.index or b.node ~= node.index or not a.used or not b.used then
				continue
			end
			local pa = LaneGraph.point(graph, i, a.stop - 1, 0)
			local qa = LaneGraph.point(graph, i, a.stop, 0)
			local pb = LaneGraph.point(graph, k, b.stop - 1, 0)
			local qb = LaneGraph.point(graph, k, b.stop, 0)
			local da, db = qa - pa, qb - pb
			-- b drives to the right as seen by a, so it comes from the left of a
			if da.x * db.z - da.z * db.x < 0.8 then
				continue
			end
			local function straight(from: number): number?
				for _, link in graph.lanes[from].next do
					if graph.links[link - graph.laneCount].link.movement == "straight" then
						return link
					end
				end
				return nil
			end
			local wayA, wayB = straight(i), straight(k)
			if not wayA or not wayB then
				continue
			end
			local world = Traffic.new(net, { cap = 0 })
			local v = assert(Traffic.place(world, i, a.stop - 22, 1, 3))
			local w = assert(Traffic.place(world, k, b.stop - 22, 1, 3))
			for _, pair in { { v, wayA }, { w, wayB } } :: { any } do
				local car: Traffic.Vehicle, way: number = pair[1], pair[2]
				table.clear(car.path)
				car.path[1] = if car == v then i else k
				car.path[2] = way
				table.clear(car.held)
				car.held[1], car.held[2] = false, false
			end
			local firstIn = 0
			for n = 1, 200 do
				Traffic.step(world, n * 0.1, 0.1, { node.position }, {})
				if firstIn == 0 then
					if v.path[v.at] ~= i then
						firstIn = v.id
					elseif w.path[w.at] ~= k then
						firstIn = w.id
					end
				end
			end
			T.equal(firstIn, w.id, "the one from the left")
			checked += 1
		end
	end
	T.truthy(checked >= 4)
end)

T.test("same seed, same traffic; another seed, other traffic", function()
	local function trace(seed: number): string
		local world = Traffic.new(net, { seed = seed, perPlayer = 24 })
		local parts = {}
		for i = 1, 3000 do
			Traffic.step(world, i * 0.1, 0.1, { TOWN }, {})
			if i % 100 == 0 then
				for _, v in world.vehicles do
					table.insert(parts, string.format("%d %d %.17g %.17g", v.id, v.kind, v.position.x, v.speed))
				end
			end
		end
		return table.concat(parts, ";")
	end
	local one = trace(11)
	T.truthy(#one > 1000)
	T.truthy(one == trace(11), "repeatable")
	T.truthy(one ~= trace(12))
end)

T.test("bad time steps do no harm", function()
	local world = Traffic.new(net, { seed = 8, perPlayer = 24 })
	local r = Check.new()
	local time = 0
	for i = 1, 6000 do
		-- Frame hitches up to 0.5 s
		local dt = if i % 40 == 0 then 0.5 else 0.066
		time += dt
		Check.step(r, world, time, dt, { TOWN }, {})
	end
	clean(r, "hitches")
	for _, dt in { 0, -1, 0 / 0 } do
		Traffic.step(world, time, dt, { TOWN }, {})
	end
	Traffic.step(world, 0 / 0, 0.1, { TOWN }, {})
	Check.step(r, world, time + 0.1, 0.1, { TOWN }, {})
	clean(r, "after bad steps")
end)

T.test("cost of a step", function()
	for _, count in { 24, 96 } do
		local world = Traffic.new(net, { seed = 9, cap = count, perPlayer = count })
		local players: { Traffic.Obstacle } = {}
		for i = 1, 8 do
			local lane = world.graph.lanes[i * 9]
			local p = LaneGraph.point(world.graph, i * 9, lane.stop / 2, 5)
			players[i] = { position = p, velocity = vector.zero, size = vector.create(1.9, 1.3, 4.6), heading = 0 }
		end
		for i = 1, 3000 do
			Traffic.step(world, i * 0.1, 0.1, { TOWN }, players)
		end
		local start = os.clock()
		for i = 3001, 6000 do
			Traffic.step(world, i * 0.1, 0.1, { TOWN }, players)
		end
		local cost = (os.clock() - start) / 3000 * 1000
		print(string.format("        %d vehicles, 8 cars: %.3f ms per step (native CLI)", #world.vehicles, cost))
		-- Wide margin for a loaded machine; the measured value is printed
		T.truthy(cost < 0.5 * count / 24, "budget 0.5 ms for 24 vehicles")
	end
end)

T.finish()
