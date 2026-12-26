--!strict
--[[
	The built town. Geometry is checked against the road surface itself (points around every plot are projected on the
	roads), not with the distance code of Plots, and facades are compared by their parts, not by their labels.
]]
local Alignment = require("../src/world/roads/Alignment")
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local FirstDistrictGround = require("../src/world/ground/FirstDistrictGround")
local Ground = require("../src/world/ground/Ground")
local Plots = require("../src/world/buildings/Plots")
local Primitives = require("../src/world/Primitives")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local T = require("./support/T")
local Town = require("../src/world/buildings/Town")

type Primitive = Primitives.Primitive

local net = RoadNetwork.build(FirstDistrict)

-- The terrain of the game
local ground = Ground.build(net, FirstDistrictGround)
local function height(x: number, z: number): number
	return Ground.height(ground, x, z)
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
			local overWalk = p.style == "step" or p.group == "surface"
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
			if
				p.group == "barrier"
				and p.style ~= "wall_collider"
				and p.style ~= "frame_white"
				and high.x - low.x > 5
				and high.y - low.y > 3
			then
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

local solids: { Primitive } = {} -- walls and posts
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
				local hidden = (p.style == "step" or p.group == "surface") and q.y <= y + 0.01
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
			if p.group == "barrier" and p.shape == "box" and not string.find(p.style, "^vending") then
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

--[[
	One street is one sight line. Seen are wall, roof, storeys and which opening sits at which height; not seen are the
	colour of awning and sign, the word on it, the depth of the garden and which side is which.
]]
T.test("no facade twice along a street, whatever the colour of its sign", function()
	local function seen(b: Town.Building): string
		local parts = {}
		for i = b.first, b.last do
			local p = town.primitives[i]
			local low, high = localBox(p, b.plot)
			local style = string.gsub(p.style, "^glass_.*", "glass")
			style = string.gsub(style, "^shutter_.*", "shutter")
			style = string.gsub(style, "^door_.*", "door")
			local accent = string.find(style, "^sign_")
				or string.find(style, "^cloth_")
				or string.find(style, "^vending")
			-- Windows in side walls depend on the neighbour, not on the design.
			local beside = style == "glass" and high.x - low.x < 0.2
			if p.group ~= "marking" and p.group ~= "surface" and style ~= "step" and not accent and not beside then
				local floor = b.plot.front.y - b.floor
				table.insert(parts, `{style} {math.round((low.y + floor) * 4)} {math.round((high.y + floor) * 4)}`)
			end
		end
		table.sort(parts)
		return table.concat(parts, "|")
	end
	local known: { [string]: string } = {}
	local designs: { [string]: string } = {}
	for _, b in town.buildings do
		if b.use == "parking" then
			continue
		end
		local a, c = `{b.road}: {seen(b)}`, `{b.road}: {b.facade}`
		T.truthy(not known[a], `{b.id} looks like {known[a]}`)
		T.truthy(not designs[c], `{b.id} has the design of {designs[c]}`)
		known[a], designs[c] = b.id, b.id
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

-- Corners of a part; a wedge has no edge at the top front.
local function cornersOf(p: Primitive): { vector }
	local list = {}
	for _, a in { -0.5, 0.5 } do
		for _, b in { -0.5, 0.5 } do
			for _, c in { -0.5, 0.5 } do
				if p.shape ~= "wedge" or b < 0 or c > 0 then
					table.insert(
						list,
						p.position + p.right * p.size.x * a + p.up * p.size.y * b + p.back * p.size.z * c
					)
				end
			end
		end
	end
	return list
end

-- Gap between two parts along the best separating axis; negative: they overlap.
local function gapBetween(p: Primitive, q: Primitive, enough: number): number
	local a, b = cornersOf(p), cornersOf(q)
	local axes = { p.right, p.up, p.back, q.right, q.up, q.back }
	for _, u in { p.right, p.up, p.back } do
		for _, v in { q.right, q.up, q.back } do
			local w = vector.cross(u, v)
			if vector.magnitude(w) > 1e-3 then
				table.insert(axes, vector.normalize(w))
			end
		end
	end
	local best = -math.huge
	for _, axis in axes do
		local a0, a1, b0, b1 = math.huge, -math.huge, math.huge, -math.huge
		for _, c in a do
			local d = vector.dot(c, axis)
			a0, a1 = math.min(a0, d), math.max(a1, d)
		end
		for _, c in b do
			local d = vector.dot(c, axis)
			b0, b1 = math.min(b0, d), math.max(b1, d)
		end
		best = math.max(best, a0 - b1, b0 - a1)
		if best > enough then
			return best
		end
	end
	return best
end

local function radius(p: Primitive): number
	return vector.magnitude(p.size) / 2
end

T.test("nothing floats: every part touches the ground or a part that is held", function()
	-- Groups: the parts of one building; behind the last building every neighbourhood of 24 m
	local groups: { [string]: { Primitive } } = {}
	local last = town.buildings[#town.buildings].last
	for _, b in town.buildings do
		groups[b.id] = {}
		for i = b.first, b.last do
			table.insert(groups[b.id], town.primitives[i])
		end
	end
	groups.street = {}
	for i = last + 1, #town.primitives do
		if town.primitives[i].style ~= "wire" then
			table.insert(groups.street, town.primitives[i])
		end
	end
	for name, parts in groups do
		local held, queue = {}, {}
		for i, p in parts do
			for _, c in cornersOf(p) do
				if c.y < height(c.x, c.z) + 0.02 then
					held[i] = true
					table.insert(queue, i)
					break
				end
			end
		end
		while #queue > 0 do
			local p = parts[table.remove(queue) :: number]
			for j, q in parts do
				if
					not held[j]
					and vector.magnitude(p.position - q.position) < radius(p) + radius(q) + 0.02
					and gapBetween(p, q, 0.015) <= 0.015
				then
					held[j] = true
					table.insert(queue, j)
				end
			end
		end
		for i, p in parts do
			T.truthy(held[i], `{name}: {p.style} at {p.position} floats`)
		end
	end
end)

T.test("wires touch no building, gate or lamp", function()
	for _, wire in town.primitives do
		if wire.style ~= "wire" then
			continue
		end
		for i, p in town.primitives do
			local pole = p.style == "utility_pole" or p.style == "wire" or p.style == "steel"
			if (not pole or i <= town.buildings[#town.buildings].last) and p.position.y > wire.position.y - 8 then
				-- distance of the middle of the part from the line first, the exact test only close to it
				local along = vector.dot(p.position - wire.position, wire.back)
				local reach = wire.size.z / 2
				local foot = wire.position + wire.back * math.clamp(along, -reach, reach)
				if vector.magnitude(p.position - foot) < radius(p) + 0.3 then
					T.truthy(gapBetween(wire, p, 0.2) > 0.2, `wire at {wire.position} touches {p.style} {p.position}`)
				end
			end
		end
	end
end)

local function topAt(p: Primitive, x: number, z: number): number?
	-- Height of the upper face of a box above (x, z), or nil beside it
	if p.shape ~= "box" or p.up.y < 0.6 then
		return nil
	end
	local top = p.position + p.up * (p.size.y / 2)
	local y = top.y - ((x - top.x) * p.up.x + (z - top.z) * p.up.z) / p.up.y
	local d = vector.create(x, y, z) - top
	if
		math.abs(vector.dot(d, p.right)) > p.size.x / 2 + 0.01
		or math.abs(vector.dot(d, p.back)) > p.size.z / 2 + 0.01
	then
		return nil
	end
	return y
end

local decks: { [Town.Building]: Primitive } = {}

T.test("forecourts are terraces: above the terrain, rooted in it, level with the street and gently sloping", function()
	local steepest, count = 0, 0
	local owner: { [number]: Town.Building } = {}
	for _, b in town.buildings do
		for i = b.first, b.last do
			owner[i] = b
		end
	end
	for index, p in town.primitives do
		if p.group ~= "surface" or not string.find(p.style, "^paving") then
			continue
		end
		count += 1
		local b = owner[index]
		if b then
			decks[b] = p
		end
		local n, m = math.ceil(p.size.x * 2), math.ceil(p.size.z * 2)
		local mean, points = 0, 0
		for i = 0, n do
			for j = 0, m do
				local q = p.position
					+ p.up * (p.size.y / 2)
					+ p.right * p.size.x * (i / n - 0.5)
					+ p.back * p.size.z * (j / m - 0.5)
				local below = height(q.x, q.z)
				T.truthy(q.y > below + 0.015, `{p.style} at {q} lies {below - q.y} m below the terrain`)
				local foot = q - p.up * p.size.y
				T.truthy(foot.y < height(foot.x, foot.z) - 0.1, `{p.style} at {q}: open below`)
				mean += q.y - below
				points += 1
			end
		end
		steepest = math.max(steepest, math.sqrt(1 - p.up.y ^ 2) / p.up.y)
		-- The front edge meets sidewalk or pavement: no step a low car would hit
		for i = 0, 8 do
			local q = p.position
				+ p.up * (p.size.y / 2)
				- p.back * (p.size.z / 2)
				+ p.right * p.size.x * (i / 8 - 0.5) * 0.98
			local bestStep, class = math.huge, nil :: any
			for _, road in net.roads do
				local s, distance = Alignment.nearest(road.alignment, q.x, q.z)
				local x, z = Alignment.point(road.alignment, s)
				local dx, dz = Alignment.forward(Alignment.state(road.alignment, s).heading)
				local side = if (q.x - x) * -dz + (q.z - z) * dx > 0 then 1 else -1
				local left, right = RoadSurface.widths(road.surface, s)
				local edge = if side > 0 then right else left
				local parallel = math.abs(dx * p.back.x + dz * p.back.z) < 0.4 -- not the street round the corner
				if parallel and distance - edge < 6 and distance - edge < bestStep then
					bestStep = distance - edge
					local walk = road.class.sidewalk
					T.near(distance - edge, walk, 0.3, `{p.style} at {q}: front edge away from the {road.id}`)
					local level = RoadSurface.relief(road.surface, s, side * edge) + (if walk > 0 then 0.17 else 0)
					T.near(q.y, level, 0.07, `{p.style} at {q}: step to the {road.id}`)
					class = road.class
				end
			end
			T.truthy(class, "forecourt without a street")
		end
	end
	print(string.format("        %d forecourts, steepest %.1f %%", count, steepest * 100))
	T.truthy(count > 40)
	-- With 0.09 m of clearance and 0.9 m of overhang a nose touches from 10 % on.
	T.truthy(steepest < 0.08, `{steepest}`)
end)

T.test("bay lines and wheel stops lie on the paving", function()
	local lines = 0
	for b, deck in decks do
		for i = b.first, b.last do
			local p = town.primitives[i]
			if p.style ~= "bay_line" then
				continue
			end
			lines += 1
			for _, share in { -0.49, -0.2, 0, 0.2, 0.49 } do
				local q = p.position + p.up * (p.size.y / 2) + p.back * p.size.z * share
				local floor = topAt(deck, q.x, q.z)
				T.truthy(floor, `{b.id}: bay line beside the paving`)
				T.between(q.y - (floor :: number), 0.006, 0.03, `{b.id}: bay line above the paving`)
			end
		end
	end
	T.truthy(lines > 60)
end)

--[[
	A person on foot: where can they stand, and which places can they reach? Cells of 0.2 m, steps up to 0.32 m, a body
	of 1.7 m that no part may cross.
]]
local CELL = 0.2
local function walkable(parts: { Primitive }, start: vector, x0: number, x1: number, z0: number, z1: number)
	local function levels(x: number, z: number): { number }
		local found = {}
		for _, p in parts do
			local y = topAt(p, x, z)
			if y then
				local free = true
				for _, q in parts do
					if q.style == "wall_collider" then
						continue
					end
					for _, h in { 0.4, 0.9, 1.3, 1.7 } do
						local d = vector.create(x, y + h, z) - q.position
						if
							math.abs(vector.dot(d, q.right)) < q.size.x / 2 + 0.12
							and math.abs(vector.dot(d, q.up)) < q.size.y / 2
							and math.abs(vector.dot(d, q.back)) < q.size.z / 2 + 0.12
						then
							free = false
						end
					end
				end
				if free then
					table.insert(found, y)
				end
			end
		end
		return found
	end
	local cells: { [string]: { number } } = {}
	local function at(i: number, j: number): { number }
		local name = `{i} {j}`
		local known = cells[name]
		if not known then
			local x, z = start.x + i * CELL, start.z + j * CELL
			known = if x < x0 or x > x1 or z < z0 or z > z1 then {} else levels(x, z)
			cells[name] = known
		end
		return known
	end
	local reached: { vector } = {}
	local seen: { [string]: boolean } = {}
	local queue = { { 0, 0, start.y } }
	while #queue > 0 do
		local here = table.remove(queue) :: { number }
		for _, step in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local i, j = here[1] + step[1], here[2] + step[2]
			for _, y in at(i, j) do
				local name = `{i} {j} {math.round(y * 20)}`
				if math.abs(y - here[3]) < 0.32 and not seen[name] then
					seen[name] = true
					table.insert(reached, vector.create(start.x + i * CELL, y, start.z + j * CELL))
					table.insert(queue, { i, j, y })
				end
			end
		end
	end
	return reached
end

local function isReached(reached: { vector }, target: vector): boolean
	for _, p in reached do
		if vector.magnitude(p - target) < 0.35 then
			return true
		end
	end
	return false
end

T.test("a person walks from the street up the outside stairs to every flat", function()
	local doors = 0
	for _, b in town.buildings do
		if b.use ~= "apartment" then
			continue
		end
		-- Same building in its own frame: x along the front, z into the plot
		local parts: { Primitive } = {}
		local right, back = b.plot.right, -b.facing
		local function turn(v: vector): vector
			return vector.create(vector.dot(v, right), v.y, vector.dot(v, back))
		end
		local origin = vector.create(b.plot.front.x, b.floor, b.plot.front.z)
		for i = b.first, b.last do
			local p = table.clone(town.primitives[i])
			p.position, p.right, p.up, p.back = turn(p.position - origin), turn(p.right), turn(p.up), turn(p.back)
			table.insert(parts, p)
		end
		local w = b.width / 2 + 0.2
		local start = turn(b.entrance - origin)
		local reached = walkable(parts, vector.create(start.x, 0, start.z), -w, w, 0, 5)
		local found = 0
		for _, p in parts do
			-- Doors in the front wall (the back door is far behind)
			if string.find(p.style, "^door_") and p.position.z < 5 then
				found += 1
				local foot = vector.create(p.position.x, p.position.y - p.size.y / 2, p.position.z - 0.45)
				T.truthy(isReached(reached, foot), `{b.id}: no way to the door at {foot}`)
			end
		end
		T.equal(found, b.doors * b.storeys, `{b.id}: doors`)
		doors += found
	end
	T.truthy(doors > 80, `{doors} doors`)
end)

T.test("the platform is reached from the back door of the station", function()
	for _, b in town.buildings do
		if b.use ~= "station" then
			continue
		end
		local parts: { Primitive } = {}
		local door: Primitive? = nil
		local platform: Primitive? = nil
		for i, p in town.primitives do
			if vector.magnitude(p.position - b.plot.front) < 130 and p.style ~= "wire" then
				local low = localBox(p, b.plot)
				if i > b.last and low.z > 40 then
					table.insert(parts, p)
					platform = if p.style == "platform" and p.group == "barrier" then p else platform
				elseif i >= b.first and i <= b.last and p.style == "door_grey" and low.z > 55 then
					door = p
				end
			end
		end
		local from, deck = door :: Primitive, platform :: Primitive
		local start = from.position + from.back * 0.6
		local first: number? = nil
		for _, p in parts do
			first = topAt(p, start.x, start.z) or first
		end
		T.near(first :: number, b.floor, 0.2, "the stairs start at the door")
		local reached = walkable(
			parts,
			vector.create(start.x, first :: number, start.z),
			start.x - 5,
			start.x + 5,
			start.z - 14,
			start.z + 1
		)
		local arrived = false
		for _, p in reached do
			local y = topAt(deck, p.x, p.z)
			arrived = arrived or (y ~= nil and math.abs(p.y - y) < 0.02)
		end
		T.truthy(arrived, "no way up to the platform")
	end
end)

T.test("the shop sign can be read from the street", function()
	local signs = 0
	for _, b in town.buildings do
		if b.use ~= "shop" then
			continue
		end
		local readable = false
		for i = b.first, b.last do
			local sign = town.primitives[i]
			-- Board parallel to the facade
			if not sign.text or math.abs(vector.dot(sign.back, b.facing)) < 0.9 then
				continue
			end
			local free, all = 0, 0
			for _, u in { -0.4, -0.2, 0, 0.2, 0.4 } do
				for _, v in { -0.4, 0, 0.4 } do
					local from = sign.position
						+ sign.right * sign.size.x * u
						+ sign.up * sign.size.y * v
						- sign.back * (sign.size.z / 2 + 0.01)
					local eye = b.plot.front + b.facing * 9 + vector.create(0, 1.3, 0)
					all += 1
					local hit = false
					for j = b.first, b.last do
						local q = town.primitives[j]
						for t = 0, 0.25, 0.005 do
							local d = from + (eye - from) * t - q.position
							hit = hit
								or (
									j ~= i
									and math.abs(vector.dot(d, q.right)) < q.size.x / 2
									and math.abs(vector.dot(d, q.up)) < q.size.y / 2
									and math.abs(vector.dot(d, q.back)) < q.size.z / 2
								)
						end
					end
					free += if hit then 0 else 1
				end
			end
			readable = readable or free >= all * 0.8
		end
		T.truthy(readable, `{b.id}: something hides the sign`)
		signs += 1
	end
	T.truthy(signs > 60)
end)

T.test("what looks heavy stops a car", function()
	local heavy = { "^vending", "^stone$", "^block_wall$", "^utility_pole$", "^lamp_post$", "^torii$" }
	for index, p in town.primitives do
		for _, pattern in heavy do
			local tall = p.position.y - math.max(p.size.x, p.size.y) < height(p.position.x, p.position.z)
			if string.find(p.style, pattern) and p.right.y > 0.9 or string.find(p.style, "^vending") then
				T.truthy(p.group == "barrier" or not tall, `part {index} {p.style} lets cars through`)
			end
		end
	end
	for _, b in town.buildings do
		local solid = 0
		for i = b.first, b.last do
			local p = town.primitives[i]
			solid += if p.group == "barrier" then 1 else 0
			if p.style == "block_wall" and p.group ~= "barrier" then
				-- A thin wall needs its collider: at least 1 m deep, over its whole length
				local covered = false
				for j = b.first, b.last do
					local q = town.primitives[j]
					covered = covered
						or q.style == "wall_collider"
							and q.group == "barrier"
							and q.size.z > 1
							and q.size.x >= p.size.x - 0.01
							and vector.magnitude(q.position - p.position) < 1
				end
				T.truthy(covered, `{b.id}: garden wall without a collider`)
			end
		end
		T.truthy(solid >= if b.use == "parking" then 2 else 1, `{b.id}: {solid} solid parts`)
	end
end)

T.test("budget for phones", function()
	local parts = 0
	for _, b in town.buildings do
		parts += b.last - b.first + 1
	end
	T.truthy(#town.primitives <= 6000, `{#town.primitives} primitives`)
	T.truthy(parts / #town.buildings < 25, `{parts / #town.buildings} parts per building`)
	local solid = 0
	for _, p in town.primitives do
		solid += if p.group == "barrier" or p.group == "surface" then 1 else 0
	end
	T.truthy(solid < 700, `{solid} solid parts`)
	local lamps = 0
	for _, p in town.primitives do
		lamps += if p.style == "lamp" then 1 else 0
	end
	T.truthy(lamps < 80, `{lamps} real lights`)
end)

T.test("parts are finite, orthonormal, at least 5 cm and of a known style", function()
	local damage = { wall = true, pole = true, guardrail = true, ground = true }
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
