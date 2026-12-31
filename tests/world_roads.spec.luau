--!strict
-- Road network of the first district: graph, geometry rules, clearances. Queries and driving: world_roads_drive.spec.
local Alignment = require("../src/world/roads/Alignment")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local GradeLine = require("../src/world/roads/GradeLine")
local Junctions = require("../src/world/roads/Junctions")
local RoadClasses = require("../src/world/roads/RoadClasses")
local RoadMarkings = require("../src/world/roads/RoadMarkings")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local RoadTypes = require("../src/world/roads/RoadTypes")
local T = require("./support/T")

local net = RoadNetwork.build(FirstDistrict)

local function angleBetween(a: number, b: number): number
	return math.abs((a - b + math.pi) % (2 * math.pi) - math.pi)
end

-- Values from articles 15, 18 and 22, typed in here a second time so that a slip in RoadClasses shows up.
local LAW = {
	[20] = { radius = 15, transition = 20, crest = 100, sag = 100 },
	[30] = { radius = 30, transition = 25, crest = 250, sag = 250 },
	[40] = { radius = 50, transition = 35, crest = 450, sag = 450 },
	[50] = { radius = 80, transition = 40, crest = 800, sag = 700 },
	[60] = { radius = 120, transition = 50, crest = 1400, sag = 1000 },
}

T.test("a corner without transitions is a plain circle", function()
	-- Right-angled left turn, radius 100: tangent length 100, arc 50 pi. A tiny transition stands for none.
	local a = Alignment.new("corner", {
		{ x = 0, z = 0 },
		{ x = 0, z = -300, radius = 100, transition = 0.01 },
		{ x = -300, z = -300 },
	})
	T.near(a.length, 400 + 50 * math.pi, 0.02)
	local x, z = Alignment.point(a, 200 + 25 * math.pi) -- middle of the arc
	T.near(x, -100 + 100 * math.cos(math.pi / 4), 0.02)
	T.near(z, -200 - 100 * math.sin(math.pi / 4), 0.02)
	T.near(Alignment.state(a, 250).curvature, 0.01, 1e-9, "left turns have positive curvature")
end)

T.test("left-hand traffic: a turn to the left stays on the near side", function()
	T.equal(Junctions.movement(0, -1, -1, 0), "left") -- north to west
	T.equal(Junctions.movement(0, -1, 1, 0), "right") -- north to east
	T.equal(Junctions.movement(0, -1, 0, -1), "straight")
	local lefts, rights = 0, 0
	for _, link in net.links do
		local from, to = net.lanes[link.from], net.lanes[link.to]
		local function kerbDistance(lane: RoadTypes.Lane): number
			local road = net.roads[net.edges[lane.edge].road]
			return RoadClasses.halfWidth(road.class) + lane.u * lane.direction
		end
		if link.movement == "left" then
			lefts += 1
			T.between(kerbDistance(from), 0, 2.6, "left turns start in the kerb lane")
			T.between(kerbDistance(to), 0, 2.6, "and end in it")
		elseif link.movement == "right" then
			rights += 1
		end
	end
	T.truthy(lefts > 60 and rights > 60)
end)

T.test("every lane lies left of the centre line in its driving direction", function()
	for _, lane in net.lanes do
		local road = net.roads[net.edges[lane.edge].road]
		local place, heading = RoadNetwork.lanePoint(net, lane, 1)
		local _, distance = Alignment.nearest(road.alignment, place.x, place.z)
		if road.class.backward == 0 then
			T.near(distance, 0, 0.01)
			continue
		end
		local s = Alignment.nearest(road.alignment, place.x, place.z)
		local cx, cz = Alignment.point(road.alignment, s)
		local fx, fz = Alignment.forward(heading)
		-- z of (forward x offset): offset to the left of the heading
		local left = (place.z - cz) * -fx + (place.x - cx) * fz
		T.near(left, distance, 0.01, `lane {lane.index} of {road.id}`)
		T.truthy(distance > 1)
	end
end)

local function reach(start: number, backwards: boolean): number
	local into: { { number } } = {}
	for i in net.lanes do
		into[i] = {}
	end
	for _, link in net.links do
		if backwards then
			table.insert(into[link.to], link.from)
		else
			table.insert(into[link.from], link.to)
		end
	end
	local seen, queue, count = { [start] = true }, { start }, 0
	while #queue > 0 do
		local lane = table.remove(queue) :: number
		count += 1
		for _, other in into[lane] do
			if not seen[other] then
				seen[other] = true
				table.insert(queue, other)
			end
		end
	end
	return count
end

T.test("every lane can be reached from the garage yard and leads back to it", function()
	local yard = net.nodeById.yard
	local start = net.links[yard.links[1]].to
	T.equal(reach(start, false), #net.lanes, "lanes reached from the yard")
	T.equal(reach(start, true), #net.lanes, "lanes from which the yard is reached")
	-- The junctions left out on purpose would be found here
	for _, node in net.nodes do
		T.truthy(#node.links > 0, node.id)
		if #node.arms == 1 then
			T.equal(node.control, "turnaround", `{node.id} is a dead end without a lot`)
		end
	end
end)

T.test("links start and end on their lanes, in lane direction, without a step", function()
	for _, link in net.links do
		local from, to = net.lanes[link.from], net.lanes[link.to]
		local a, headingA = RoadNetwork.lanePoint(net, from, RoadNetwork.laneLength(net, from))
		local b, headingB = RoadNetwork.lanePoint(net, to, 0)
		T.near(vector.magnitude(a - link.p0), 0, 1e-4)
		T.near(vector.magnitude(b - link.p3), 0, 1e-4)
		local out, into = link.p1 - link.p0, link.p3 - link.p2
		T.near(angleBetween(Alignment.headingOf(out.x, out.z), headingA), 0, 1e-3)
		T.near(angleBetween(Alignment.headingOf(into.x, into.z), headingB), 0, 1e-3)
		-- The whole path runs on pavement of the junction
		for i = 0, 10 do
			local q = Junctions.linkPoint(link, i / 10)
			local height = RoadSurface.sample(net.field, q.x, q.y, q.z, RoadSurface.newHint())
			T.truthy(height, `{net.nodes[link.node].id}: {link.movement} link leaves the pavement`)
			T.near(height :: number, q.y, 1e-3)
		end
	end
end)

-- Smallest radius of a link from three neighbouring points at a time.
local function tightest(link: RoadTypes.Link): number
	local n = if link.path then #link.path - 1 else 40
	local result = math.huge
	for i = 1, n - 1 do
		local a = Junctions.linkPoint(link, (i - 1) / n)
		local b = Junctions.linkPoint(link, i / n)
		local c = Junctions.linkPoint(link, (i + 1) / n)
		local u, v = b - a, c - b
		local turn = angleBetween(Alignment.headingOf(u.x, u.z), Alignment.headingOf(v.x, v.z))
		result = math.min(result, (vector.magnitude(u) + vector.magnitude(v)) / 2 / math.max(turn, 1e-9))
	end
	return result
end

T.test("a car can steer along every link", function()
	-- Small cars turn on about 4.5 m measured at their centre; 15 m is a bend taken at 20 km/h with 0.2 g
	local least = { straight = 15, left = 4.5, right = 4.5, turnaround = 6 }
	local turnarounds = 0
	for _, link in net.links do
		local radius = tightest(link)
		T.truthy(radius >= least[link.movement], `{net.nodes[link.node].id}: {link.movement} link, radius {radius} m`)
		if link.movement == "turnaround" then
			turnarounds += 1
			-- Room for a car 2 m wide on pavement all the way round
			local path = link.path :: { vector }
			T.near(vector.magnitude(path[1] - link.p0), 0, 1e-3)
			T.near(vector.magnitude(path[#path] - link.p3), 0, 1e-3)
			for i = 1, #path - 1 do
				local d = vector.normalize(path[i + 1] - path[i])
				T.between(vector.magnitude(path[i + 1] - path[i]), 0.2, 0.6, "spacing of the path")
				for _, side in { -1, 1 } do
					local q = path[i] + vector.create(-d.z, 0, d.x) * side
					local height = RoadSurface.sample(net.field, q.x, q.y + 0.5, q.z, RoadSurface.newHint())
					T.near(height or 99, q.y, 0.05, `{net.nodes[link.node].id}: turning off the pavement`)
				end
			end
		end
	end
	T.equal(turnarounds, 3)
end)

T.test("a 7 m bus and a 4.7 m car keep all wheels on the pavement in every turn", function()
	-- Both axles follow the way of the lane, as traffic does it. Outer width over the tires.
	local vehicles = { { name = "bus", wheelbase = 3.9, width = 2.1 }, { name = "car", wheelbase = 2.8, width = 1.95 } }
	local wheels = 0
	for _, link in net.links do
		if link.movement ~= "left" and link.movement ~= "right" then
			continue
		end
		local from, to = net.lanes[link.from], net.lanes[link.to]
		local arriving, leaving = RoadNetwork.laneLength(net, from), RoadNetwork.laneLength(net, to)
		local way: { vector } = {}
		for d = math.min(8, arriving), 0.2, -0.2 do
			table.insert(way, (RoadNetwork.lanePoint(net, from, arriving - d)))
		end
		for i = 0, 60 do
			table.insert(way, Junctions.linkPoint(link, i / 60))
		end
		for d = 0.2, math.min(8, leaving), 0.2 do
			table.insert(way, (RoadNetwork.lanePoint(net, to, d)))
		end
		for _, vehicle in vehicles do
			local back = 1
			for _, front in way do
				if vector.magnitude(front - way[1]) < vehicle.wheelbase then
					continue
				end
				while vector.magnitude(front - way[back + 1]) >= vehicle.wheelbase do
					back += 1
				end
				local rear = way[back]
				local d = vector.normalize(vector.create(front.x - rear.x, 0, front.z - rear.z))
				local side = vector.create(-d.z, 0, d.x) * (vehicle.width / 2)
				for _, q in { front - side, front + side, rear - side, rear + side } do
					local height = RoadSurface.sample(net.field, q.x, q.y + 0.6, q.z, RoadSurface.newHint())
					wheels += 1
					T.truthy(
						height and math.abs(height - q.y) < 0.6,
						`{net.nodes[link.node].id}: a wheel of the {vehicle.name} leaves the pavement in a {link.movement} turn at {q}`
					)
				end
			end
		end
	end
	T.truthy(wheels > 50000, `{wheels}`)
end)

T.test("links that are free at the same time never conflict", function()
	-- At signals: same group and same rank. Without signals everybody is free: same rank, except where left goes first.
	local pairsSeen, conflicts = 0, 0
	for _, node in net.nodes do
		for _, index in node.links do
			local link = net.links[index]
			for _, other in RoadNetwork.conflicts(net, link) do
				local rival = net.links[other]
				conflicts += 1
				if rival.rank == link.rank and rival.signalGroup == link.signalGroup and node.control ~= "equal" then
					pairsSeen += 1
					error(`{node.id}: {link.movement} {index} and {rival.movement} {other} have equal rank and group`)
				end
			end
		end
		if node.control == "signal" then
			for _, a in node.arms do
				for _, b in node.arms do
					local straight = -(a.dx * b.dx + a.dz * b.dz) > math.cos(math.rad(35))
					if a ~= b and not straight then
						T.truthy(a.signalGroup ~= b.signalGroup, `{node.id}: arms that cross share a green phase`)
					end
				end
			end
		end
	end
	T.truthy(conflicts > 200 and pairsSeen == 0)
end)

T.test("junctions have a clear shape", function()
	for _, node in net.nodes do
		T.truthy(#node.arms <= 4, `{node.id}: article 27 allows four arms`)
		local mains = 0
		for i, arm in node.arms do
			mains += if arm.main then 1 else 0
			local following = node.arms[i % #node.arms + 1]
			if following ~= arm then
				local angle = math.deg(
					angleBetween(Alignment.headingOf(arm.dx, arm.dz), Alignment.headingOf(following.dx, following.dz))
				)
				T.truthy(angle >= 60, `{node.id}: arms meet at {angle} degrees`)
			end
		end
		T.truthy(mains >= 1 and mains <= 2, `{node.id}: {mains} arms with priority`)
		-- Builders fill the outline with a fan from the centre: every triangle must turn the same way
		for i, a in node.outline do
			local b = node.outline[i % #node.outline + 1]
			local u, v = a - node.position, b - node.position
			T.truthy(u.x * v.z - u.z * v.x > -1e-6, `{node.id}: outline is not visible from the centre`)
		end
	end
end)

T.test("signals and priority never send conflicting straight traffic at the same rank", function()
	for _, node in net.nodes do
		if node.control ~= "signal" and node.control ~= "priority" then
			continue
		end
		for _, index in node.links do
			local link = net.links[index]
			if link.movement ~= "straight" then
				continue
			end
			for _, other in RoadNetwork.conflicts(net, link) do
				local rival = net.links[other]
				if rival.movement == "straight" then
					local separated = if node.control == "signal"
						then rival.signalGroup ~= link.signalGroup
						else rival.rank ~= link.rank
					T.truthy(separated, `{node.id}: links {index} and {other}`)
				end
			end
		end
	end
end)

T.test("curves keep the radius, transition and gradient of their class", function()
	for _, road in net.roads do
		local class = road.class
		T.truthy(class.maxGrade <= 0.12 + 1e-9)
		for _, curve in road.alignment.curves do
			local law = LAW[class.minDesign]
			T.truthy(curve.radius >= law.radius, `{road.id}: radius {curve.radius}`)
			-- The fastest speed whose radius fits also sets the transition; short ones only in the town (article 18)
			local speed = class.minDesign
			for _, candidate in { 20, 30, 40, 50, 60 } do
				if candidate <= class.design and candidate >= speed and curve.radius >= LAW[candidate].radius then
					speed = candidate
				end
			end
			if class.id ~= "street" then
				T.truthy(curve.transition >= LAW[speed].transition, `{road.id}: transition {curve.transition}`)
			end
		end
		for s = 0, road.alignment.length do
			local _, along, across = RoadSurface.relief(road.surface, s, 0)
			T.truthy(math.abs(along) <= class.maxGrade + 0.002, `{road.id}: gradient {along} at {s} m`)
			T.truthy(math.abs(across) <= 0.0801, `{road.id}: cross slope {across} at {s} m`)
		end
	end
end)

T.test("vertical curves are as large as the design speed asks for", function()
	for _, road in net.roads do
		local law = LAW[road.class.design]
		local knots = road.grade.profile.knots
		for i = 2, #knots do
			local bend = (knots[i][2] - knots[i - 1][2]) / (knots[i][1] - knots[i - 1][1])
			if math.abs(bend) > 1e-7 then
				local least = if bend < 0 then law.crest else law.sag
				T.truthy(1 / math.abs(bend) >= least * 0.999, `{road.id}: vertical radius {1 / bend} at {knots[i][1]}`)
			end
		end
	end
end)

T.test("the baked surface keeps the vertical radius, also next to junctions", function()
	-- What wheels meet, not the grade line: change of gradient from station to station at the centre line
	for _, road in net.roads do
		local law = LAW[road.class.design]
		local t, dy = road.surface, RoadSurface.FIELDS.dy
		local crest, sag = math.huge, math.huge
		for i = 0, t.count - 1 do
			local a, b = t.data[i * RoadSurface.STRIDE + dy], t.data[(i + 1) * RoadSurface.STRIDE + dy]
			local radius = t.step / math.max(math.abs(b - a), 1e-9)
			if b < a then
				crest = math.min(crest, radius)
			else
				sag = math.min(sag, radius)
			end
			local least = if b < a then law.crest else law.sag
			T.truthy(radius >= least * 0.99, `{road.id}: vertical radius {radius} m at {i * t.step} m, needed {least}`)
		end
		if math.min(crest, sag) < 5000 then
			print(string.format("        %s: crest %.0f m, sag %.0f m", road.id, crest, sag))
		end
	end
end)

T.test("friction demand at the design speed of each curve is comfortable", function()
	-- v^2 / (g R) minus superelevation. 0.17 is our ceiling (judgement); dry asphalt gives about 1.
	for _, road in net.roads do
		for _, curve in road.alignment.curves do
			local v = RoadClasses.curveRule(road.class, curve.radius).speed / 3.6
			local middle = (curve.from + curve.to) / 2
			local _, _, bank = RoadSurface.relief(road.surface, middle, 0)
			local outward = v * v / (9.81 * curve.radius)
			local help = bank * math.sign(curve.turn)
			T.truthy(outward - help <= 0.17, `{road.id} at {middle} m: {outward - help} g`)
			if road.class.maxBank > 0 then
				T.truthy(help > 0.01, `{road.id} at {middle} m leans the wrong way`)
			end
		end
	end
end)

T.test("heading, curvature, height and gradient are continuous along every road", function()
	local d = 0.25
	for _, road in net.roads do
		local t = road.surface
		for _, side in { -1, 0, 1 } do
			local width = RoadClasses.halfWidth(road.class) - 0.01
			local last: vector? = nil
			local lastStep: vector? = nil
			local lastNormal: vector? = nil
			local lastTurn = 0
			for i = 0, math.floor(t.length / d) do
				local place, normal = RoadSurface.at(t, i * d, side * width)
				if last then
					local step = (place - last) / d
					if lastStep then
						local turn = angleBetween(
							Alignment.headingOf(step.x, step.z),
							Alignment.headingOf(lastStep.x, lastStep.z)
						)
						-- Tightest inside edge: radius 16 - 3.5 m
						T.truthy(turn <= d / 12, `{road.id}: kink of {turn} rad at {i * d} m`)
						T.truthy(
							math.abs(turn - lastTurn) < 0.004,
							`{road.id}: curvature jumps by {(turn - lastTurn) / d} at {i * d} m`
						)
						lastTurn = turn
						T.truthy(
							math.abs(step.y - lastStep.y) < 0.004,
							`{road.id}: gradient jumps by {step.y - lastStep.y} at {i * d} m, side {side}`
						)
					end
					lastStep = step
				end
				if lastNormal then
					T.truthy(
						vector.magnitude(normal - lastNormal) < 0.004,
						`{road.id}: normal jumps at {i * d} m, side {side}`
					)
				end
				last, lastNormal = place, normal
			end
		end
	end
end)

T.test("no step anywhere: random straight lines over all junctions and lots", function()
	local seed = 7
	local function rand(): number
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end
	local checked = 0
	for _, node in net.nodes do
		for _ = 1, 24 do
			local angle = rand() * 2 * math.pi
			local offset = (rand() - 0.5) * 24
			local dx, dz = math.cos(angle), math.sin(angle)
			local lastHeight: number? = nil
			local lastNormal: vector? = nil
			local hint = RoadSurface.newHint()
			for k = -400, 400 do
				local r = k * 0.1
				local x, z = node.position.x + dx * r - dz * offset, node.position.z + dz * r + dx * offset
				local height, normal = RoadSurface.sample(net.field, x, node.position.y + 3, z, hint)
				if height and normal and lastHeight and lastNormal then
					checked += 1
					-- What the slope explains is no step
					local rise = -(normal.x * dx + normal.z * dz) / normal.y * 0.1
					T.truthy(
						math.abs(height - lastHeight - rise) < 5e-4,
						`{node.id}: step of {height - lastHeight - rise} m at {x}, {z}`
					)
					T.truthy(vector.magnitude(normal - lastNormal) < 0.004, `{node.id}: normal jumps at {x}, {z}`)
				end
				lastHeight, lastNormal = height, normal
			end
		end
	end
	T.truthy(checked > 100000, `only {checked} pairs`)
end)

T.test("all roads of a junction give the same height where they overlap", function()
	local overlaps = 0
	for _, node in net.nodes do
		for gx = -20, 20 do
			for gz = -20, 20 do
				local x, z = node.position.x + gx, node.position.z + gz
				local first: number? = nil
				for _, arm in node.arms do
					local road = net.roads[net.edges[arm.edge].road]
					local start = if arm.atStart then net.edges[arm.edge].s0 else net.edges[arm.edge].s1
					local s, u, beyond = RoadSurface.project(road.surface, x, z, start)
					local left, right = RoadSurface.widths(road.surface, s)
					if beyond == 0 and u >= -left and u <= right then
						local height = RoadSurface.relief(road.surface, s, u)
						if first then
							overlaps += 1
							T.near(height, first, 1e-5, `{node.id} at {x}, {z}`)
						end
						first = height
					end
				end
			end
		end
	end
	T.truthy(overlaps > 1000)
end)

type Sample = { road: RoadTypes.Road, s: number, x: number, y: number, z: number, half: number }
local samples: { Sample } = {}
local cells: { [number]: { Sample } } = {}
local GRID = 40
for _, road in net.roads do
	for s = 0, road.alignment.length, 2 do
		local section = RoadNetwork.section(road, s)
		local c = section.center
		local sample: Sample =
			{ road = road, s = s, x = c.x, y = c.y, z = c.z, half = math.max(section.leftWidth, section.rightWidth) }
		table.insert(samples, sample)
		local key = (c.x // GRID) * 10000 + c.z // GRID
		cells[key] = cells[key] or {}
		table.insert(cells[key], sample)
	end
end

local function nearJunction(a: Sample, b: Sample): boolean
	for _, entry in a.road.nodes do
		if math.abs(entry.s - a.s) < 60 then
			for _, other in b.road.nodes do
				if other.node == entry.node and math.abs(other.s - b.s) < 60 then
					return true
				end
			end
		end
	end
	return false
end

local function onStructure(road: RoadTypes.Road, s: number, kind: RoadTypes.StructureKind): boolean
	for _, structure in road.structures do
		if structure.kind == kind and s >= structure.from and s <= structure.to then
			return true
		end
	end
	return false
end

T.test("roads only meet at junctions and keep their distance elsewhere", function()
	local closest = math.huge
	for _, a in samples do
		for ox = -1, 1 do
			for oz = -1, 1 do
				for _, b in cells[(a.x // GRID + ox) * 10000 + a.z // GRID + oz] or {} do
					local gap = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) - a.half - b.half
					if a.road == b.road and math.abs(a.s - b.s) < 90 then
						-- Two legs of one hairpin share their apex; everything further apart is another road
						continue
					elseif a.road ~= b.road and nearJunction(a, b) then
						continue
					end
					closest = math.min(closest, gap)
					-- Room for a kerb strip on both sides, and for a slope of 1 in 1 between different heights
					local need = 4 + math.abs(a.y - b.y)
					T.truthy(gap >= need, `{a.road.id} at {a.s} and {b.road.id} at {b.s}: gap {gap} m, needed {need}`)
				end
			end
		end
	end
	print(`        closest unrelated carriageways: {string.format("%.1f", closest)} m within the search range`)
end)

T.test("legs of a hairpin leave room for a retaining wall", function()
	for _, road in net.roads do
		for _, curve in road.alignment.curves do
			if math.abs(curve.turn) < math.rad(100) then
				continue
			end
			local middle = (curve.from + curve.to) / 2
			for d = (curve.to - curve.from) / 2, 45, 5 do
				local a, b = RoadNetwork.section(road, middle - d), RoadNetwork.section(road, middle + d)
				local inner = if curve.turn > 0 then a.left - b.left else a.right - b.right
				local gap = math.sqrt(inner.x * inner.x + inner.z * inner.z)
				T.truthy(
					gap >= 8 and gap >= math.abs(inner.y),
					`{road.id} at {middle} m: {gap} m apart, {inner.y} m high`
				)
			end
		end
	end
end)

T.test("railway and river pass below bridges or through a level crossing", function()
	for _, corridor in net.corridors do
		local crossings = 0
		for s = 0, corridor.alignment.length, 2 do
			local x, z = Alignment.point(corridor.alignment, s)
			local y = RoadNetwork.corridorHeight(corridor, s)
			for ox = -1, 1 do
				for oz = -1, 1 do
					for _, b in cells[(x // GRID + ox) * 10000 + z // GRID + oz] or {} do
						local distance = math.sqrt((x - b.x) ^ 2 + (z - b.z) ^ 2)
						if distance > corridor.halfWidth + b.half + 2 then
							continue
						end
						crossings += 1
						local place = `{b.road.id} at {b.s} m over {corridor.id}`
						if onStructure(b.road, b.s, "bridge") then
							local free = b.y - RoadClasses.DECK - y
							T.truthy(
								free >= (if corridor.kind == "rail" then RoadClasses.RAIL_CLEARANCE else 2),
								`{place}: {free} m free`
							)
						else
							T.equal(corridor.kind, "rail", place)
							local atCrossing = false
							for _, entry in b.road.nodes do
								if
									net.nodes[entry.node].control == "level_crossing"
									and math.abs(entry.s - b.s) < 25
								then
									atCrossing = true
								end
							end
							T.truthy(atCrossing, `{place} without bridge or level crossing`)
							if distance < corridor.halfWidth then
								T.near(b.y, y, 0.1, `{place}: rails and road`)
							end
						end
					end
				end
			end
		end
		T.truthy(crossings > 0, corridor.id)
	end
end)

T.test("vertical profile passes the heights it was given", function()
	-- 0 to 100 m at 5 %, then level: with a crest radius of at least 450 m the curve is at most 45 m long here
	local rule = RoadClasses.rule(40)
	local line = GradeLine.new("test", { { s = 0, y = 2 }, { s = 100, y = 7 }, { s = 200, y = 7 } }, 200, rule)
	local y0, g0 = GradeLine.at(line, 0)
	local y1, g1 = GradeLine.at(line, 200)
	T.near(y0, 2, 1e-9)
	T.near(g0, 0.05, 1e-9)
	T.near(y1, 7, 1e-9)
	T.near(g1, 0, 1e-9)
	-- Parabola: the top lies change * length / 8 below the corner
	local length = 2 * (100 - line.profile.knots[2][1])
	T.near(GradeLine.at(line, 100), 7 - 0.05 * length / 8, 1e-9)
end)

T.test("markings end at the junctions and stop lines face arriving traffic", function()
	for _, edge in net.edges do
		local lines, bars = RoadMarkings.edge(net, edge)
		for _, line in lines do
			T.truthy(line.from >= edge.s0 + edge.trim0 - 1e-6 and line.to <= edge.s1 - edge.trim1 + 1e-6)
			T.truthy(line.to - line.from > 5, `edge {edge.index} is all junction`)
		end
		for _, bar in bars do
			if bar.kind == "stop_line" then
				local middle = (bar.from + bar.to) / 2
				local atStart = middle - edge.s0 < edge.s1 - middle
				local arriving = 0
				for _, index in edge.lanes do
					local lane = net.lanes[index]
					if (lane.direction < 0) == atStart then
						arriving += 1
						T.truthy(lane.u > bar.left and lane.u < bar.right, `stop line misses lane {index}`)
					else
						T.truthy(lane.u < bar.left or lane.u > bar.right, `stop line blocks lane {index}`)
					end
				end
				T.truthy(arriving > 0)
			end
		end
	end
end)

T.test("facets from stations() stay within the tolerance, checked on a finer grid", function()
	for _, road in net.roads do
		for _, tolerance in { 0.02, 0.05 } do
			local list = RoadNetwork.stations(road, 0, road.alignment.length, tolerance)
			T.equal(list[#list], road.alignment.length)
			local worst = 0
			for i = 2, #list do
				local a, b = list[i - 1], list[i]
				T.truthy(b > a)
				for _, u in { -2, 0, 2 } do
					local p, q = RoadSurface.at(road.surface, a, u), RoadSurface.at(road.surface, b, u)
					for k = 1, 9 do
						local m = RoadSurface.at(road.surface, a + (b - a) * k / 10, u)
						local d = q - p
						local along = math.clamp(vector.dot(m - p, d) / vector.dot(d, d), 0, 1)
						worst = math.max(worst, vector.magnitude(m - (p + d * along)))
					end
				end
			end
			T.truthy(worst <= tolerance * 1.15, `{road.id}: {worst} m at tolerance {tolerance}`)
		end
	end
end)

T.test("a plan with a mistake is refused", function()
	local function broken(change: (RoadTypes.Plan) -> ()): () -> ()
		return function()
			local plan: any = table.clone(FirstDistrict)
			plan.nodes = table.clone(FirstDistrict.nodes)
			plan.roads = table.clone(FirstDistrict.roads)
			change(plan)
			RoadNetwork.build(plan)
		end
	end
	T.throws(
		broken(function(plan)
			local node = table.clone(plan.nodes.station)
			node.z += 1
			plan.nodes.station = node
		end),
		"straight leg"
	)
	T.throws(
		broken(function(plan)
			plan.nodes.orphan = { x = 0, z = 0, control = "equal" }
		end),
		"not used"
	)
	T.throws(
		broken(function(plan)
			plan.roads[1] = {
				id = "sharp",
				class = "street",
				points = { "yard", { x = -530, z = 250, radius = 30 } :: any, "yard_gate" },
			}
		end),
		"too "
	)
end)

T.finish()
