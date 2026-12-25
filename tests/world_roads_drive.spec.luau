--!strict
-- Wheel queries, race routes and test drives of the real vehicle simulation on the first district.
local Alignment = require("../src/world/roads/Alignment")
local Course = require("../src/race/Course")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local ProvingGround = require("../src/vehicles/ProvingGround")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local RoadTypes = require("../src/world/roads/RoadTypes")
local Routes = require("../src/world/roads/Routes")
local T = require("./support/T")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local buildStart = os.clock()
local net = RoadNetwork.build(FirstDistrict)
local buildTime = os.clock() - buildStart
local field = net.field
local DOWN = vector.create(0, -1, 0)

local routes: { [string]: Routes.Route } = {}
for _, source in FirstDistrict.routes do
	routes[source.id] = Routes.build(net, source)
end

T.test("a ray hits the surface at the height of the road, from any tilt", function()
	for _, road in net.roads do
		for s = 3, road.alignment.length - 3, 37 do
			local place, normal = RoadSurface.at(road.surface, s, 1.3)
			for _, direction in
				{
					DOWN,
					vector.normalize(vector.create(0.12, -1, -0.08)),
					vector.normalize(vector.create(-0.5, -1, 0.3)),
				}
			do
				local origin = place - direction * 0.8
				local distance, n, surface = RoadSurface.cast(field, RoadSurface.newHint(), origin, direction, 2)
				T.truthy(distance and n and surface, `{road.id} at {s} m`)
				T.near(distance :: number, 0.8, 2e-3, `{road.id} at {s} m`)
				T.near(vector.magnitude((n :: vector) - normal), 0, 5e-3)
			end
		end
	end
end)

T.test("the hint changes the cost, not the answer", function()
	local hint = RoadSurface.newHint()
	local worst = 0
	local compared = 0
	for _, road in net.roads do
		for s = 0, road.alignment.length, 1.7 do
			-- Zigzag across the road and over both edges
			local u = 6 * math.sin(s * 0.7)
			local place = RoadSurface.at(road.surface, s, u)
			local a = RoadSurface.sample(field, place.x, place.y + 0.7, place.z, hint)
			local b = RoadSurface.sample(field, place.x, place.y + 0.7, place.z, RoadSurface.newHint())
			T.equal(a == nil, b == nil, `{road.id} at {s} m, {u} m aside`)
			if a and b then
				compared += 1
				worst = math.max(worst, math.abs(a - b))
			end
		end
	end
	T.truthy(compared > 5000)
	T.truthy(worst < 2e-4, `hinted and free answers differ by {worst} m`)
end)

local seed = 11
local function rand(): number
	seed = (seed * 16807) % 2147483647
	return seed / 2147483647
end

T.test("a stale hint or one of another road gives the same ground as no hint", function()
	local hits = 0
	for k = 1, 40000 do
		local road = net.roads[1 + math.floor(rand() * #net.roads)]
		local s = rand() * road.alignment.length
		local place = RoadSurface.at(road.surface, s, (rand() - 0.5) * 9)
		local hint = RoadSurface.newHint()
		if k % 2 == 0 then
			hint.road = 1 + math.floor(rand() * #net.roads)
			hint.s = rand() * net.roads[hint.road].alignment.length
		else
			-- Left behind on the same road, as after a reset or a long jump
			hint.road = road.index
			hint.s = math.clamp(s + (rand() - 0.5) * 900, 0, road.alignment.length)
		end
		local described = `{road.id} at {s} m, hint {net.roads[hint.road].id} at {hint.s} m`
		local a = RoadSurface.sample(field, place.x, place.y + 0.7, place.z, hint)
		local b = RoadSurface.sample(field, place.x, place.y + 0.7, place.z, RoadSurface.newHint())
		T.equal(a == nil, b == nil, described)
		if a and b then
			hits += 1
			T.near(a, b, 5e-4, described)
		end
	end
	T.truthy(hits > 25000, `only {hits} points on pavement`)
end)

T.test("positions that are not numbers find nothing", function()
	for _, bad in { 0 / 0, math.huge, -math.huge } do
		for _, at in { { bad, 0 }, { 0, bad } } do
			local hint = RoadSurface.newHint()
			hint.road, hint.s = 1, 100
			T.equal(RoadSurface.sample(field, at[1], 10, at[2], hint), nil)
			T.equal(hint.road, 0)
			hint.road = 1
			T.equal(RoadSurface.cast(field, hint, vector.create(at[1], 10, at[2]), DOWN, 2), nil)
		end
	end
end)

T.test("nearest lane agrees with a search over all roads", function()
	local found = 0
	for k = 1, 1500 do
		local reach = if k % 2 == 0 then 20 else 45
		local road = net.roads[1 + math.floor(rand() * #net.roads)]
		local place = RoadSurface.at(road.surface, rand() * road.alignment.length, 0)
		local p = place + vector.create((rand() - 0.5) * 2.4 * reach, 0, (rand() - 0.5) * 2.4 * reach)
		local best = math.huge
		for _, other in net.roads do
			local t = other.surface
			for i = 0, t.count, 4 do
				local a = i * RoadSurface.STRIDE
				local dx, dz = t.data[a + 1] - p.x, t.data[a + 2] - p.z
				if dx * dx + dz * dz < 70 * 70 then
					local s, u, beyond = RoadSurface.project(t, p.x, p.z, i * t.step)
					if beyond == 0 then
						local climb = 3 * math.abs(p.y - RoadSurface.relief(t, s, u))
						for _, index in RoadNetwork.edgeAt(net, other.index, s).lanes do
							local side = math.abs(u - net.lanes[index].u)
							if side <= reach then
								best = math.min(best, side + climb)
							end
						end
					end
				end
			end
		end
		local lane, _, side = RoadNetwork.nearestLane(net, p, nil, if reach == 20 then nil else reach)
		T.equal(lane == nil, best == math.huge, `lane near {p}`)
		if lane then
			found += 1
			T.truthy(math.abs(side) <= best + 0.01, `{p}: a lane {best} m away was missed for one at {side} m`)
		end
	end
	T.truthy(found > 1000)
end)

T.test("beside the road there is nothing, and rays that are short, flat or go up miss", function()
	local road = net.roadById.pass
	local left, right = RoadSurface.widths(road.surface, 900)
	for _, u in { -left - 0.05, right + 0.05 } do
		local place = RoadSurface.at(road.surface, 900, u)
		T.equal(RoadSurface.sample(field, place.x, place.y + 1, place.z, RoadSurface.newHint()), nil)
	end
	local place = RoadSurface.at(road.surface, 900, 0)
	local query = RoadSurface.groundQuery(field)
	local above = place + vector.create(0, 1, 0)
	T.truthy(query(above, DOWN, 1.1))
	T.equal(query(above, DOWN, 0.9), nil)
	T.equal(query(above, vector.create(0, 1, 0), 5), nil)
	T.equal(query(above, vector.create(1, 0, 0), 5), nil)
end)

T.test("a bridge and the road below it are told apart by height", function()
	local plan: RoadTypes.Plan = {
		id = "overpass",
		ground = { y = 0, slopeX = 0, slopeZ = 0 },
		nodes = {
			south = { x = 0, z = 200, control = "turnaround" },
			north = { x = 0, z = -200, control = "turnaround" },
			west = { x = -200, z = 0, y = 7, control = "turnaround" },
			east = { x = 200, z = 0, y = 7, control = "turnaround" },
		},
		roads = {
			{ id = "low", class = "street", points = { "south", "north" } },
			{ id = "high", class = "street", points = { "west", "east" } },
		},
		lots = {},
		corridors = {},
		spawn = { x = 0, z = 100, heading = 0, lot = "" },
		routes = {},
	}
	local small = RoadNetwork.build(plan).field
	for _, start in { -40, 40 } do
		-- One hint for the whole way, as a car has it
		local hint = RoadSurface.newHint()
		for k = 0, 80 do
			local z = start - math.sign(start) * k
			T.near(RoadSurface.sample(small, 0.5, 0.6, z, hint) or 99, 0, 0.03, `under the bridge at {z}`)
		end
		hint = RoadSurface.newHint()
		for k = 0, 80 do
			local x = start - math.sign(start) * k
			T.near(RoadSurface.sample(small, x, 7.6, 0.5, hint) or 99, 7, 0.03, `on the bridge at {x}`)
		end
		-- Falling off the bridge: the low road takes over
		T.near(RoadSurface.sample(small, 0, 4, 0, hint) or 99, 0, 0.03)
	end
end)

T.test("nearest lane and road position", function()
	for _, lane in net.lanes do
		local half = RoadNetwork.laneLength(net, lane) / 2
		local place, heading = RoadNetwork.lanePoint(net, lane, half)
		local found, along, side = RoadNetwork.nearestLane(net, place, heading)
		T.equal(found and found.index, lane.index)
		T.near(along, half, 0.02)
		T.near(side, 0, 0.02)
		local edge = RoadNetwork.locate(net, place + vector.create(0, 0.5, 0), RoadSurface.newHint())
		T.equal(edge and edge.index, lane.edge)
		-- A step to the right of the driver counts positive
		local fx, fz = Alignment.forward(heading)
		local aside = place + vector.create(-fz, 0, fx) * 0.4
		local same, _, offset = RoadNetwork.nearestLane(net, aside, heading)
		T.equal(same and same.index, lane.index)
		T.near(offset, 0.4, 0.02)
	end
	T.equal(RoadNetwork.nearestLane(net, vector.create(-150, 10, 700)), nil, "across the river")
end)

T.test("spawn and starting grids are on pavement", function()
	local places = { net.spawn.position }
	for _, route in routes do
		T.equal(#route.grid, 8)
		for i, place in route.grid do
			table.insert(places, place.position)
			-- Behind the line and looking at it
			local gate = route.gates[1]
			local fx, fz = Alignment.forward(place.heading)
			T.truthy(vector.dot(place.position - gate.center, gate.forward) < -4)
			T.truthy(fx * gate.forward.x + fz * gate.forward.z > 0.99)
			for k = i + 1, #route.grid do
				local gap = vector.magnitude(route.grid[k].position - place.position)
				T.truthy(gap > 4.8 or gap > 3 and k == i + 1, `{route.id}: cars {i} and {k} are {gap} m apart`)
			end
		end
	end
	for _, p in places do
		-- Footprint of a car, 4.6 x 1.9 m, in every orientation
		for _, d in { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local height = RoadSurface.sample(field, p.x + d[1], p.y + 1, p.z + d[2], RoadSurface.newHint())
			T.near(height or 99, p.y, 0.15)
		end
	end
end)

T.test("routes become courses and the way of an obedient driver passes all gates in order", function()
	for _, route in routes do
		local course = Course.new(route.id, route.circuit, route.gates)
		local path = Routes.path(net, route, 1)
		local following = 1
		-- A circuit is driven from its start line; the path begins at the first junction
		local laps = if route.circuit then 2 else 1
		local last: vector? = nil
		for _ = 1, laps do
			for _, q in path do
				if last then
					T.truthy(vector.magnitude(q - last) < 1.6, `{route.id}: gap in the path at {q}`)
					if following <= #course.gates and Course.crossing(course.gates[following], last, q) then
						following += 1
					end
				end
				last = q
			end
		end
		T.equal(following, #course.gates + 1, `{route.id}: gates passed`)
		-- Never against the direction of a one-way street
		for _, leg in route.legs do
			local ways = 0
			for _, lane in net.edges[leg.edge].lanes do
				ways += if net.lanes[lane].direction == leg.direction then 1 else 0
			end
			T.truthy(ways > 0)
		end
	end
end)

type Drive = {
	time: number,
	distance: number,
	offLane: number,
	loadJump: number,
	lightest: number,
	lost: number,
	peakLateral: number,
	finished: boolean,
	topSpeed: number,
}

--[[
	Drives the vehicle simulation along a path: pure pursuit steering, speed from the curvature ahead.
	`lateral` = cornering the driver allows (m/s^2), `limit` = m/s.
]]
local function drive(path: { vector }, lateral: number, limit: number, rate: number, flat: boolean?): Drive
	local n = #path
	local speeds = table.create(n, limit)
	for i = 5, n - 4 do
		local a, b, c = path[i - 4], path[i], path[i + 4]
		local ux, uz, vx, vz = b.x - a.x, b.z - a.z, c.x - b.x, c.z - b.z
		local turn = math.abs(math.atan2(ux * vz - uz * vx, ux * vx + uz * vz))
		local k = turn / ((math.sqrt(ux * ux + uz * uz) + math.sqrt(vx * vx + vz * vz)) / 2)
		speeds[i] = math.min(limit, math.sqrt(lateral / math.max(k, 1e-4)))
	end
	for i = n - 1, 1, -1 do
		local d = vector.magnitude(path[i + 1] - path[i])
		speeds[i] = math.min(speeds[i], math.sqrt(speeds[i + 1] ^ 2 + 2 * lateral * 0.7 * d))
	end

	local query = if flat then ProvingGround.plane(0, "asphalt") else RoadSurface.groundQuery(field)
	local lost = 0
	local world = ProvingGround.new(spec, {
		dt = 1 / rate,
		assists = { steerSpeedReduction = 0 },
		query = function(origin: vector, direction: vector, reach: number)
			local hit = query(origin, direction, reach)
			if not hit then
				lost += 1
			end
			return hit
		end,
	})
	local body = world.body
	local start = path[1]
	local _, up = RoadSurface.sample(field, start.x, start.y + 1, start.z, RoadSurface.newHint())
	local ahead = vector.normalize(path[4] - start)
	local normal = if flat then vector.create(0, 1, 0) else up :: vector
	body.position = start + normal * spec.cgHeight
	body.right = vector.normalize(vector.cross(ahead, normal))
	body.up = normal
	body.back = -vector.normalize(vector.cross(normal, body.right))
	body.velocity = vector.zero

	local result: Drive = {
		time = 0,
		distance = 0,
		offLane = 0,
		loadJump = 0,
		lightest = math.huge,
		lost = 0,
		peakLateral = 0,
		finished = false,
		topSpeed = 0,
	}
	local index = 1
	local loads: { number } = {}
	local static = spec.mass * 9.81 / 4
	local steps = math.floor(900 * rate)
	for step = 1, steps do
		local p = body.position
		while index < n - 1 do
			local d = path[index + 1] - path[index]
			if (p.x - path[index + 1].x) * d.x + (p.z - path[index + 1].z) * d.z < 0 then
				break
			end
			index += 1
		end
		if index >= n - 12 then
			result.finished = true
			break
		end
		local a, b = path[index], path[index + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local size = math.sqrt(dx * dx + dz * dz)
		local aside = math.abs((p.x - a.x) * dz - (p.z - a.z) * dx) / size
		local speed = ProvingGround.speed(world)
		result.offLane = math.max(result.offLane, aside)
		result.topSpeed = math.max(result.topSpeed, speed)

		local look = 2 + 0.35 * math.max(speed, 0)
		local target = path[math.min(n, index + math.ceil(look))]
		local to = target - p
		local x, z = vector.dot(to, body.right), -vector.dot(to, body.back)
		local curvature = 2 * x / math.max(x * x + z * z, 1)
		local angle = math.atan(curvature * (spec.wheelbase + 0.0025 * speed * speed))
		world.controls.steer = math.clamp(angle / spec.maxSteerAngle, -1, 1)
		local wish = speeds[math.min(n, index + 2 + math.floor(speed * 0.25))]
		local pedal = (wish - speed) * 0.5 + (math.max(body.velocity.y, 0) / math.max(speed, 3)) * 2
		world.controls.throttle = math.clamp(pedal, 0, 1)
		world.controls.brake = math.clamp(-pedal * 0.6, 0, 1)
		ProvingGround.step(world)

		if step > 2 * rate then
			for i, wheel in world.sim.telemetry.wheels do
				if loads[i] then
					result.loadJump = math.max(result.loadJump, math.abs(wheel.load - loads[i]) / static)
				end
				loads[i] = wheel.load
				result.lightest = math.min(result.lightest, wheel.load / static)
			end
			result.peakLateral = math.max(result.peakLateral, math.abs(world.sim.telemetry.accelLat))
		end
	end
	result.time, result.lost = world.time, lost
	for i = 2, index do
		result.distance += vector.magnitude(path[i] - path[i - 1])
	end
	return result
end

local function report(name: string, d: Drive)
	print(
		string.format(
			"        %s: %.0f m in %.0f s, top %.0f km/h, %.2f m off the lane centre, load change %.3f of static per step, lightest wheel %.2f, %.2f g",
			name,
			d.distance,
			d.time,
			d.topSpeed * 3.6,
			d.offLane,
			d.loadJump,
			d.lightest,
			d.peakLateral / 9.81
		)
	)
end

T.test("the pass can be driven at its design speed within the lane", function()
	local d = drive(Routes.path(net, routes.pass_run, 1), 2.5, 40 / 3.6, 60)
	report("pass, 40 km/h", d)
	T.truthy(d.finished, `stopped after {d.distance} m`)
	T.equal(d.lost, 0, "wheels without ground")
	-- Lane 3 m, car about 1.7 m: 0.65 m to each line, plus the 0.5 m shoulder
	T.truthy(d.offLane < 0.6, `{d.offLane} m off the lane centre`)
	T.truthy(d.lightest > 0.4)
end)

T.test("town, bypass, foothill and riverside can be driven at the limit of their class", function()
	for _, id in { "town_circuit", "ring_circuit", "river_sprint" } do
		local d = drive(Routes.path(net, routes[id], 1), 2.5, (if id == "town_circuit" then 40 else 50) / 3.6, 60)
		report(id, d)
		T.truthy(d.finished and d.lost == 0, id)
		T.truthy(d.offLane < 0.6, `{id}: {d.offLane} m off the lane centre`)
		T.truthy(d.lightest > 0.4)
	end
end)

T.test("a fast run over the pass keeps all wheels on the ground", function()
	-- 0.65 g cornering, up to 110 km/h; the driver still follows the lane centre
	local d = drive(Routes.path(net, routes.pass_run, 1), 6.4, 110 / 3.6, 60)
	report("pass, fast", d)
	T.truthy(d.finished and d.lost == 0)
	T.truthy(d.offLane < 1.1, `{d.offLane} m off the lane centre`)
	T.truthy(d.lightest > 0, "a wheel lifted")
end)

T.test("the tire feels no step at 240 Hz", function()
	-- The same driver on an ideal plane is the reference: what the loads change there comes from steering, braking
	-- and gear changes. As a counter-check, steps of 2 mm put
	-- into RoadSurface.cast every 5 m doubled the value (0.041 against 0.021) and failed this test.
	local path = Routes.path(net, routes.town_circuit, 1)
	local level = table.create(#path, vector.zero)
	for i, q in path do
		level[i] = vector.create(q.x, 0, q.z)
	end
	local reference = drive(level, 2.5, 40 / 3.6, 240, true)
	report("plane at 240 Hz", reference)
	local d = drive(path, 2.5, 40 / 3.6, 240)
	report("town_circuit at 240 Hz", d)
	T.truthy(d.finished and reference.finished)
	T.truthy(d.loadJump < reference.loadJump + 0.005, `{d.loadJump} against {reference.loadJump} of the static load`)
end)

T.test("query cost", function()
	local path = Routes.path(net, routes.ring_circuit, 0.25)
	local rays = 0
	local hint = RoadSurface.newHint()
	local tilt = vector.normalize(vector.create(0.03, -1, 0.02))
	local lift = vector.create(0, 0.8, 0)
	local start = os.clock()
	for _, p in path do
		-- Four wheels of one car share the hint
		for wheel = 0, 3 do
			local origin = p + lift + vector.create((wheel % 2) * 1.5, 0, (wheel // 2) * 2.5)
			RoadSurface.cast(field, hint, origin, tilt, 2)
			rays += 1
		end
	end
	local hinted = (os.clock() - start) / rays * 1e6
	start = os.clock()
	for _, p in path do
		RoadSurface.cast(field, RoadSurface.newHint(), p + lift, tilt, 2)
	end
	local free = (os.clock() - start) / #path * 1e6
	local cells, entries, most = 0, 0, 0
	for _, cell in field.cells do
		cells += 1
		entries += #cell / 2
		most = math.max(most, #cell / 2)
	end
	print(
		string.format(
			"        with hint %.2f us, without %.2f us per ray; 960 rays/s = %.2f ms per second; build %.0f ms; %d cells, %.1f stations per cell, at most %d",
			hinted,
			free,
			hinted * 960 / 1000,
			buildTime * 1000,
			cells,
			entries / cells,
			most
		)
	)
	-- Far above what was measured, so that a busy machine passes and a full search over all roads fails.
	T.truthy(hinted < 15, `{hinted} us per ray`)
	T.truthy(free < 40, `{free} us per ray without hint`)
	T.truthy(most <= 40, `{most} stations in one cell`)
end)

T.finish()
