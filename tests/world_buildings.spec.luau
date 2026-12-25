--!strict
--[[
	The built town. Geometry is checked against the road surface itself (points around every plot are projected on the
	roads), not with the distance code of Plots, and facades are compared by their parts, not by their labels.
]]
local Alignment = require("../src/world/roads/Alignment")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local Plots = require("../src/world/buildings/Plots")
local Primitives = require("../src/world/Primitives")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local T = require("./support/T")
local Town = require("../src/world/buildings/Town")

type Primitive = Primitives.Primitive

local net = RoadNetwork.build(FirstDistrict)

--[[
	Stand-in for the terrain: 0.35 m below the roads around, weighted by distance, so this file does not depend on the
	ground package. tools/world/render_town.luau uses the real one.
]]
local CELL = 60
local samples: { [string]: { vector } } = {}
for _, road in net.roads do
	for s = 0, road.alignment.length, 8 do
		local p = RoadSurface.at(road.surface, s, 0)
		local key = `{p.x // CELL} {p.z // CELL}`
		samples[key] = samples[key] or {}
		table.insert(samples[key], p)
	end
end
local cache: { [string]: number } = {}
local function node(i: number, j: number): number
	local key = `{i} {j}`
	local known = cache[key]
	if known then
		return known
	end
	local x, z = i * 10, j * 10
	local sum, weight = 0, 0
	for cx = x // CELL - 2, x // CELL + 2 do
		for cz = z // CELL - 2, z // CELL + 2 do
			for _, p in samples[`{cx} {cz}`] or {} do
				local w = 1 / ((p.x - x) ^ 2 + (p.z - z) ^ 2 + 4) ^ 2
				sum += p.y * w
				weight += w
			end
		end
	end
	local value = if weight > 0 then sum / weight - 0.35 else 8
	cache[key] = value
	return value
end
local function height(x: number, z: number): number
	local i, j = x // 10, z // 10
	local tx, tz = x / 10 - i, z / 10 - j
	return (node(i, j) * (1 - tx) + node(i + 1, j) * tx) * (1 - tz)
		+ (node(i, j + 1) * (1 - tx) + node(i + 1, j + 1) * tx) * tz
end

local town = Town.generate(net, height)

-- Points every metre around a rectangle, and across it.
local function around(r: Plots.Rect): { { number } }
	local points = {}
	local w, d = r.halfWidth, r.halfDepth
	local n, m = math.ceil(2 * w), math.ceil(2 * d)
	for i = 0, n do
		for j = 0, m do
			if i == 0 or i == n or j == 0 or j == m or (i % 5 == 0 and j % 5 == 0) then
				local a, b = -w + 2 * w * i / n, -d + 2 * d * j / m
				table.insert(points, { r.x + r.rx * a - r.rz * b, r.z + r.rz * a + r.rx * b })
			end
		end
	end
	return points
end

-- Smallest distance from a point to the pavement minus the walkway owed to that road.
local function clearance(x: number, z: number): number
	local best = math.huge
	local seen: { [number]: boolean } = {}
	for ox = -1, 1 do
		for oz = -1, 1 do
			local cell = RoadSurface.cellAt(net.field, x + ox * 8, z + oz * 8)
			for i = 1, #cell, 2 do
				local road = net.roads[cell[i]]
				if not seen[cell[i]] then
					seen[cell[i]] = true
					local start = cell[i + 1] * road.surface.step
					local s, u, beyond = RoadSurface.project(road.surface, x, z, start)
					local left, right = RoadSurface.widths(road.surface, s)
					local side = math.max(math.abs(u) - (if u < 0 then left else right), 0)
					local walk = if road.class.sidewalk > 0 then road.class.sidewalk else 2.5
					best = math.min(best, math.sqrt(side * side + beyond * beyond) - walk)
				end
			end
		end
	end
	return best
end

local function key(p: Primitive): string
	return `{p.shape} {p.group} {p.style} {p.position} {p.right} {p.up} {p.back} {p.size} {p.text}`
end

T.test("same input, same town; another seed, another town", function()
	local again = Town.generate(net, height)
	T.equal(#again.primitives, #town.primitives)
	for i, p in town.primitives do
		if key(p) ~= key(again.primitives[i]) then
			error(`part {i} differs`)
		end
	end
	local other = Town.generate(net, height, 7)
	T.truthy(#other.primitives ~= #town.primitives or key(other.primitives[1]) ~= key(town.primitives[1]))
	T.between(#other.primitives, 4500, 7000, "another seed keeps the size of the town")
end)

T.test("plots keep the walkway free and stay off roads, junctions, lots, railway and river", function()
	for _, plot in town.plots do
		local name = `plot {plot.index} at {plot.road}`
		for _, p in around(plot.rect) do
			local x, z = p[1], p[2]
			T.truthy(clearance(x, z) > -0.02, `{name} takes the walkway: {clearance(x, z)}`)
			local hint = RoadSurface.newHint()
			T.equal(RoadSurface.sample(net.field, x, 300, z, hint), nil, `{name} lies on a road, corner or lot`)
		end
		for _, corridor in net.corridors do
			local r = plot.rect
			for _, p in { { 0, 0 }, { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
				local a, b = p[1] * r.halfWidth, p[2] * r.halfDepth
				local _, distance =
					Alignment.nearest(corridor.alignment, r.x + r.rx * a - r.rz * b, r.z + r.rz * a + r.rx * b)
				T.truthy(distance > corridor.halfWidth + 2.9, `{name} is too close to the {corridor.id}`)
			end
		end
	end
end)

T.test("a site beside the railway is free only from 3 m on", function()
	local site = Plots.newSite(net)
	for _, corridor in net.corridors do
		if corridor.kind == "rail" then
			local s = Alignment.nearest(corridor.alignment, -450, -44) -- open country, no road near
			local x, z = Alignment.point(corridor.alignment, s)
			local dx, dz = Alignment.forward(Alignment.state(corridor.alignment, s).heading)
			for gap, free in { [2.8] = false, [3.2] = true } do
				local d = corridor.halfWidth + gap + 2
				local rect: Plots.Rect =
					{ x = x - dz * d, z = z + dx * d, rx = dx, rz = dz, halfWidth = 2, halfDepth = 2 }
				T.equal(Plots.isFree(site, rect, true, 0, 0), free, `{gap} m beside the track`)
			end
		end
	end
end)

T.test("no two plots share ground", function()
	local function contains(r: Plots.Rect, x: number, z: number): boolean
		local dx, dz = x - r.x, z - r.z
		return math.abs(dx * r.rx + dz * r.rz) < r.halfWidth - 0.03
			and math.abs(dz * r.rx - dx * r.rz) < r.halfDepth - 0.03
	end
	for i, plot in town.plots do
		local points = around(plot.rect)
		for j, other in town.plots do
			local near = vector.magnitude(plot.front - other.front) < 120
			if i ~= j and near then
				for _, p in points do
					T.truthy(not contains(other.rect, p[1], p[2]), `plots {i} and {j} overlap`)
				end
			end
		end
	end
end)

T.test("every plot faces its own street at the distance of the walkway", function()
	for _, plot in town.plots do
		local road = net.roadById[plot.road]
		local s, distance = Alignment.nearest(road.alignment, plot.front.x, plot.front.z)
		local left, right = RoadSurface.widths(road.surface, s)
		local walk = if road.class.sidewalk > 0 then road.class.sidewalk else 2.5
		local gap = distance - (if plot.side < 0 then left else right)
		T.between(gap, walk, walk + (if plot.zone == "rural" then 8.2 else 2), `plot {plot.index} to the pavement`)
		T.near(gap, plot.toPavement, 0.05)
		local x, z = Alignment.point(road.alignment, s)
		local to = vector.normalize(vector.create(x - plot.front.x, 0, z - plot.front.z))
		T.truthy(vector.dot(to, plot.facing) > 0.995, `plot {plot.index} looks past its street`)
	end
end)

-- Local coordinates of a part in the frame of a plot: along the front, up, into the plot.
local function localBox(p: Primitive, plot: Plots.Plot): (vector, vector)
	local function extent(axis: vector): number
		return (
			math.abs(vector.dot(p.right, axis)) * p.size.x
			+ math.abs(vector.dot(p.up, axis)) * p.size.y
			+ math.abs(vector.dot(p.back, axis)) * p.size.z
		) / 2
	end
	local d = p.position - plot.front
	local inward = -plot.facing
	local center = vector.create(vector.dot(d, plot.right), d.y, vector.dot(d, inward))
	local half = vector.create(extent(plot.right), extent(vector.create(0, 1, 0)), extent(inward))
	return center - half, center + half
end

T.test("buildings stay on their plot; only awnings and signs reach over the walkway, above head height", function()
	for _, b in town.buildings do
		local plot = b.plot
		for i = b.first, b.last do
			local p = town.primitives[i]
			local low, high = localBox(p, plot)
			local name = `{b.id} {p.style}`
			local side = plot.width / 2 + (if p.group == "barrier" then 0.02 else 0.35)
			T.truthy(low.x > -side and high.x < side, `{name} crosses the side line`)
			T.truthy(high.z < plot.depth + 0.4, `{name} crosses the back line`)
			local overWalk = p.style == "step" or p.style == "paving"
			if p.group == "barrier" then
				T.truthy(low.z > -0.02, `{name} stands on the walkway`)
			elseif low.z < -0.02 and not overWalk then
				T.truthy(low.z > -1.1, `{name} reaches too far over the street`)
				T.truthy(low.y + plot.front.y > plot.street + 2, `{name} hangs too low over the walkway`)
			end
		end
	end
end)

T.test("every building has a purpose, a solid body, a door to the street and a back door", function()
	for _, b in town.buildings do
		T.truthy(#b.purpose > 0)
		T.truthy(vector.dot(b.facing, b.plot.facing) > 0.999)
		if b.use == "parking" then
			continue
		end
		local bodies, back, front = 0, 0, 0
		local rear = 0
		for i = b.first, b.last do
			local low, high = localBox(town.primitives[i], b.plot)
			if town.primitives[i].group == "barrier" and high.y - low.y > 3 and high.x - low.x > 5 then
				rear = math.max(rear, high.z)
			end
		end
		for i = b.first, b.last do
			local p = town.primitives[i]
			local low, high = localBox(p, b.plot)
			if p.group == "barrier" and p.style ~= "block_wall" and high.x - low.x > 5 and high.y - low.y > 3 then
				bodies += 1
				-- The door lies in front of the body, not inside
				local e = b.entrance - b.plot.front
				T.truthy(vector.dot(e, -b.facing) < low.z + 0.01, `{b.id}: the door is inside the building`)
				T.between(vector.dot(e, b.plot.right), low.x - 0.01, high.x + 0.01, `{b.id}: door beside the building`)
			end
			if string.find(p.style, "door") and low.z > rear - 0.1 then
				back += 1
			end
			local e = b.entrance - b.plot.front
			local ex, ez = vector.dot(e, b.plot.right), vector.dot(e, -b.facing)
			local opening = string.find(p.style, "door") or string.find(p.style, "glass") or p.style == "lattice"
			-- A panel a person can walk through: reaches the floor, wide enough, where the entrance says
			if
				opening
				and low.y + b.plot.front.y < b.floor + 0.4
				and high.y - low.y > 1.8
				and ex > low.x - 0.05
				and ex < high.x + 0.05
				and low.z > ez
			then
				front += 1
			end
		end
		T.truthy(bodies >= 1, `{b.id} has no body`)
		if b.use ~= "shrine" then
			T.truthy(back >= 1, `{b.id} has no back door`)
		end
		if b.use ~= "apartment" and b.use ~= "shrine" then
			T.truthy(front >= 1, `{b.id} has no door where its entrance is`)
		end
	end
end)

local solids: { Primitive } = {}
for _, p in town.primitives do
	if p.group == "barrier" then
		table.insert(solids, p)
	end
end

T.test("the way from the street to every entrance is free", function()
	for _, b in town.buildings do
		local reach = b.plot.toPavement - 0.05
		local e = b.entrance
		local total = vector.dot(b.plot.front - e, b.facing) + reach
		T.truthy(total > 0, `{b.id}: entrance on the road`)
		for _, p in solids do
			if vector.magnitude(p.position - e) < 90 then
				for t = 0, total, 0.25 do
					local at = e + b.facing * t + vector.create(0, 1, 0)
					local d = at - p.position
					local inside = math.abs(vector.dot(d, p.right)) < p.size.x / 2 + 0.3
						and math.abs(vector.dot(d, p.up)) < p.size.y / 2
						and math.abs(vector.dot(d, p.back)) < p.size.z / 2 + 0.3
					T.truthy(not inside, `{b.id}: {p.style} stands in the way`)
				end
			end
		end
	end
end)

T.test("solid parts leave the carriageway alone and nothing low hangs over it", function()
	for i, p in town.primitives do
		local ends = { p.position }
		-- Corners of the part seen from above
		for _, a in { -0.5, 0.5 } do
			for _, b in { -0.5, 0.5 } do
				for _, c in { -0.5, 0.5 } do
					table.insert(
						ends,
						p.position + p.right * p.size.x * a + p.up * p.size.y * b + p.back * p.size.z * c
					)
				end
			end
		end
		for _, q in ends do
			local y = RoadSurface.sample(net.field, q.x, q.y + 1, q.z, RoadSurface.newHint())
			if y then
				T.truthy(p.group ~= "barrier" or q.y > y + 4.5, `part {i} {p.style} stands on a road`)
				-- Ramps may end just under the edge of the pavement.
				local hidden = (p.style == "step" or p.style == "paving") and q.y <= y + 0.01
				T.truthy(hidden or q.y > y + 4.5, `part {i} {p.style} hangs {q.y - y} m above a road`)
			end
		end
	end
	-- Between its two ends a wire crosses side roads
	for _, p in town.primitives do
		if p.style == "wire" then
			for k = -10, 10 do
				local q = p.position + p.back * p.size.z * k / 20
				local y = RoadSurface.sample(net.field, q.x, q.y, q.z, RoadSurface.newHint())
				T.truthy(not y or q.y > y + 4.5, "wire too low")
			end
		end
	end
end)

T.test("no building floats: bodies reach below the ground at every corner", function()
	for _, b in town.buildings do
		for i = b.first, b.last do
			local p = town.primitives[i]
			if p.group == "barrier" and p.shape == "box" then
				for _, a in { -0.5, 0.5 } do
					for _, c in { -0.5, 0.5 } do
						local q = p.position + p.right * p.size.x * a + p.back * p.size.z * c
						local bottom = q.y - p.size.y / 2
						T.truthy(bottom < height(q.x, q.z) - 0.3, `{b.id} {p.style} floats`)
					end
				end
			end
		end
		T.truthy(b.floor > b.plot.front.y, `{b.id}: floor below the ground`)
	end
end)

-- What a facade consists of: style, place and size of its parts to a quarter of a metre, without looking at labels.
local function appearance(b: Town.Building, mirrored: boolean): string
	local parts = {}
	for i = b.first, b.last do
		local p = town.primitives[i]
		if p.group ~= "marking" and p.style ~= "step" then
			local low, high = localBox(p, b.plot)
			local x0, x1 = low.x, high.x
			if mirrored then
				x0, x1 = -high.x, -low.x
			end
			local floor = b.plot.front.y - b.floor
			table.insert(
				parts,
				string.format(
					"%s %d %d %d %d",
					p.style,
					math.round(x0 * 4),
					math.round(x1 * 4),
					math.round((low.y + floor) * 4),
					math.round((high.y + floor) * 4)
				)
			)
		end
	end
	table.sort(parts)
	return table.concat(parts, "|")
end

T.test("no facade twice in the whole town, not even mirrored", function()
	local known: { [string]: string } = {}
	for _, b in town.buildings do
		if b.use == "parking" then
			continue
		end
		local a = appearance(b, false)
		T.truthy(not known[a], `{b.id} equals {known[a]}`)
		known[a] = b.id
		known[appearance(b, true)] = b.id
	end
end)

T.test("neighbours differ at a glance: colour, storeys or roof", function()
	local function glance(b: Town.Building): (string, string)
		local wall, roof, best = "", "", 0
		for i = b.first, b.last do
			local p = town.primitives[i]
			if p.group == "barrier" and p.shape == "box" and p.size.x * p.size.y * p.size.z > best then
				best, wall = p.size.x * p.size.y * p.size.z, p.style
			end
			if string.find(p.style, "roof_tile") or string.find(p.style, "roof_sheet") then
				roof = p.style
			end
		end
		return wall, `{wall} {roof} {math.round(b.height)}`
	end
	local same, pairs_ = 0, 0
	for i, b in town.buildings do
		-- The stores are a chain and look alike on purpose; they are hundreds of metres apart.
		if b.use == "parking" or b.use == "store" then
			continue
		end
		local wall, all = glance(b)
		for j, other in town.buildings do
			local distance = vector.magnitude(b.plot.front - other.plot.front)
			if j <= i or other.use ~= b.use then
				continue
			end
			local otherWall, otherAll = glance(other)
			T.truthy(distance > 60 or all ~= otherAll, `{b.id} and {other.id} look alike, {distance} m apart`)
			if distance < 26 then
				pairs_ += 1
				same += if wall == otherWall then 1 else 0
			end
		end
	end
	T.truthy(pairs_ > 100, "the town has neighbours")
	T.truthy(same <= pairs_ * 0.03, `{same} of {pairs_} neighbouring pairs share the wall colour`)
	for i, b in town.buildings do
		for j, other in town.buildings do
			if b.use == "store" and other.use == "store" and i < j then
				T.truthy(vector.magnitude(b.plot.front - other.plot.front) > 300, "stores in one sight line")
			end
		end
	end
end)

T.test("budget for phones", function()
	local parts = 0
	for _, b in town.buildings do
		parts += b.last - b.first + 1
	end
	T.truthy(#town.primitives <= 6000, `{#town.primitives} primitives`)
	T.truthy(parts / #town.buildings < 25, `{parts / #town.buildings} parts per building`)
	T.truthy(#solids < 700, `{#solids} solid parts`)
	local lamps = 0
	for _, p in town.primitives do
		lamps += if p.style == "lamp" then 1 else 0
	end
	T.truthy(lamps < 80, `{lamps} real lights`)
end)

T.test("parts are finite, orthonormal, at least 5 cm and of a known style", function()
	local damage = { wall = true, pole = true, guardrail = true }
	for name, style in Town.STYLES do
		T.equal(#style.color, 3, name)
		for _, c in style.color do
			T.between(c, 0, 255, name)
		end
		T.truthy(style.damage == nil or damage[style.damage], name)
	end
	local shared = { line_yellow = true } -- defined by the world builder
	for i, p in town.primitives do
		local name = `part {i} {p.style}`
		for _, v in { p.position, p.right, p.up, p.back, p.size } do
			for _, n in { v.x, v.y, v.z } do
				T.truthy(n == n and math.abs(n) < 5000, `{name} has a wild number`)
			end
		end
		T.truthy(math.min(p.size.x, p.size.y, p.size.z) >= 0.05 - 1e-6, `{name} is too thin`)
		T.near(vector.magnitude(vector.cross(p.right, p.up) - p.back), 0, 1e-4, `{name} frame`)
		T.near(vector.magnitude(p.up), 1, 1e-4, name)
		local style = Town.STYLES[p.style]
		T.truthy(style or shared[p.style], `{name}: unknown style`)
		if p.group == "barrier" then
			T.truthy(style and style.damage, `{name}: solid without a damage class`)
		end
	end
end)

T.test("the town has what it needs, dense around the station and thin outside", function()
	local count: { [string]: number } = {}
	local centre, edge, countryside = 0, 0, 0
	local middle = net.nodeById.station.position
	for _, b in town.buildings do
		count[b.use] = (count[b.use] or 0) + 1
		local distance = vector.magnitude(b.plot.front - middle)
		if b.plot.zone == "rural" then
			countryside += 1
		elseif distance < 200 then
			centre += 1
		elseif distance < 400 then
			edge += 1
		end
		T.truthy(b.road ~= "pass" and b.road ~= "old_lane", "nobody lives on the pass")
	end
	T.equal(count.station, 1)
	T.equal(count.shrine, 1)
	T.equal(count.store, 3)
	local needed: { [string]: number } =
		{ shop = 60, house = 60, apartment = 8, workshop = 5, warehouse = 2, parking = 10 }
	for use, least in needed do
		T.truthy((count[use] or 0) >= least, `only {count[use]} of {use}`)
	end
	-- Per area: the ring from 200 to 400 m is three times as large.
	T.truthy(centre > 1.5 * edge / 3, `{centre} buildings inside, {edge} in the ring`)
	-- 4.9 km of country road with two sides: less than one house in 200 m of frontage
	T.between(countryside, 5, 48)
	T.truthy(#town.plots > #town.buildings + 15, "some lots stay empty")
end)

T.finish()
