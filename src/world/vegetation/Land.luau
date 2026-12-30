--!strict
--!native
--[[
	What every place of the map may be used for (pure, metres): distance to pavement and river, places that must stay open,
	and the kind of ground. A grid of 2.24 m, half a step of the terrain. Vegetation plants by it, the terrain takes its
	material from it, the shape of the ground is never touched.

	Kept open
	  TAKEN    pavement, walkways, buildings with their yards, walls, railway: nothing grows here
	  SIGHT    nothing that hides a car: inside of bends, corners of junctions, along the rails at crossings, in front of
	           signals
	  RUNOUT   nothing solid: where a car that does not follow a bend leaves the road, up to a guard rail
	  WIRE     no crowns: overhead wires
	`view`: from here the valley can be seen, plants stay below the line of sight.
]]
local Alignment = require("../roads/Alignment")
local Ground = require("../ground/Ground")
local Plots = require("../buildings/Plots")
local Primitives = require("../Primitives")
local RoadNetwork = require("../roads/RoadNetwork")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")

export type View = { eye: vector, dx: number, dz: number, cosine: number, reach: number, fall: number }
export type Land = {
	x0: number,
	z0: number,
	nx: number,
	nz: number,
	road: buffer, -- f32, m from the pavement, 0 on it, at most FAR
	river: buffer, -- f32, m from the water, negative in it
	flags: buffer, -- u8
	cover: buffer, -- u8
	views: { View },
}

local Land = {}

Land.STEP = 2.24
Land.FAR = 200
Land.TAKEN, Land.SIGHT, Land.RUNOUT, Land.WIRE = 1, 2, 4, 8
Land.RAIL = 16 -- guard rail, ends a run-out
Land.PLOT = 32
Land.PLANTED = 64 -- foot of a single tree or a shrub

-- Numbers of the kinds of ground; Voxels turns them into materials.
Land.COVER = {
	meadow = 1, -- long grass
	lawn = 2, -- short grass beside roads and houses
	mixed = 3, -- leaf litter below broad-leaved trees
	cedar = 4, -- needles and earth
	bamboo = 5,
	clearing = 6,
	paddy = 7,
	field = 8,
	shingle = 9,
	canopy = 10, -- forest nobody comes close to: the colour of its crowns, for devices that draw no trees there
}

local STEP, FAR = Land.STEP, Land.FAR
local EYE = 1.1 -- m
-- m a driver has to see ahead: stopping at race speed on the open roads, at the limit in town
local SIGHT =
	{ bypass = 90, arterial = 75, pass = 55, old_lane = 35, main = 48, street = 32, alley = 32 } :: { [string]: number }
-- m behind the edge of the pavement
local RUNOUT =
	{ bypass = 14, arterial = 12, pass = 9, old_lane = 6, main = 6, street = 5, alley = 4 } :: { [string]: number }
local TANGENT = 90 -- m, a car that goes straight on has left the road by then
local STAND = 115 -- m, size of a stand of one kind of tree
local STEEP = 0.075 -- from here on nobody farms
local FIELD_TOP = 34 -- m, no paddies above

-- [0, 1), the same on every platform
local function chance(a: number, b: number, salt: number): number
	local h = bit32.bxor((a * 73856093) % 4294967296, (b * 19349663) % 4294967296, (salt * 83492791) % 4294967296)
	for _ = 1, 2 do
		h = bit32.bxor(h, bit32.rshift(h, 15))
		h = (h * 48271 + 11) % 4294967296
	end
	return bit32.bxor(h, bit32.rshift(h, 16)) / 4294967296
end
Land.chance = chance

function Land.index(land: Land, x: number, z: number): number
	local i = math.clamp((x - land.x0) // STEP, 0, land.nx - 1)
	local j = math.clamp((z - land.z0) // STEP, 0, land.nz - 1)
	return j * land.nx + i
end

function Land.has(land: Land, x: number, z: number, flags: number): boolean
	return bit32.btest(buffer.readu8(land.flags, Land.index(land, x, z)), flags)
end

-- Is a place with one of these flags about `reach` m away?
function Land.near(land: Land, x: number, z: number, reach: number, flags: number): boolean
	for k = 1, 8 do
		local dx, dz = math.cos(k * math.pi / 4), math.sin(k * math.pi / 4)
		if
			Land.has(land, x + dx * reach, z + dz * reach, flags)
			or Land.has(land, x + dx * reach / 2, z + dz * reach / 2, flags)
		then
			return true
		end
	end
	return false
end

function Land.roadDistance(land: Land, x: number, z: number): number
	return buffer.readf32(land.road, Land.index(land, x, z) * 4)
end

-- The same between the centres of the cells, for small plants close to the edge
function Land.roadExact(land: Land, x: number, z: number): number
	local u, v = (x - land.x0) / STEP - 0.5, (z - land.z0) / STEP - 0.5
	local i, j = math.clamp(u // 1, 0, land.nx - 2), math.clamp(v // 1, 0, land.nz - 2)
	local at = (j * land.nx + i) * 4
	local row = land.nx * 4
	local field = land.road
	local near = math.lerp(buffer.readf32(field, at), buffer.readf32(field, at + 4), math.clamp(u - i, 0, 1))
	local far = math.lerp(buffer.readf32(field, at + row), buffer.readf32(field, at + row + 4), math.clamp(u - i, 0, 1))
	return math.lerp(near, far, math.clamp(v - j, 0, 1))
end

function Land.coverAt(land: Land, x: number, z: number): number
	return buffer.readu8(land.cover, Land.index(land, x, z))
end

-- Highest point a plant may reach, seen from the places with a view
function Land.ceiling(land: Land, x: number, z: number): number
	local limit = math.huge
	for _, view in land.views do
		local dx, dz = x - view.eye.x, z - view.eye.z
		local d = math.sqrt(dx * dx + dz * dz)
		if d < view.reach and dx * view.dx + dz * view.dz > d * view.cosine then
			limit = math.min(limit, view.eye.y - view.fall * d)
		end
	end
	return limit
end

-- Calls visit for the cells whose centre lies in the oriented rectangle.
local function rectangle(
	land: Land,
	x: number,
	z: number,
	ax: number,
	az: number,
	half: number,
	depth: number,
	visit: (index: number, along: number, across: number) -> ()
)
	local ex = math.abs(ax) * half + math.abs(az) * depth
	local ez = math.abs(az) * half + math.abs(ax) * depth
	local i0, i1 = math.ceil((x - ex - land.x0) / STEP - 0.5), math.floor((x + ex - land.x0) / STEP - 0.5)
	local j0, j1 = math.ceil((z - ez - land.z0) / STEP - 0.5), math.floor((z + ez - land.z0) / STEP - 0.5)
	for j = math.max(j0, 0), math.min(j1, land.nz - 1) do
		for i = math.max(i0, 0), math.min(i1, land.nx - 1) do
			local dx, dz = land.x0 + (i + 0.5) * STEP - x, land.z0 + (j + 0.5) * STEP - z
			local along, across = dx * ax + dz * az, dz * ax - dx * az
			if math.abs(along) <= half and math.abs(across) <= depth then
				visit(j * land.nx + i, along, across)
			end
		end
	end
end

function Land.mark(land: Land, flag: number, x: number, z: number, ax: number, az: number, half: number, depth: number)
	local flags = land.flags
	rectangle(land, x, z, ax, az, half, depth, function(index)
		buffer.writeu8(flags, index, bit32.bor(buffer.readu8(flags, index), flag))
	end)
end

-- All cells a line of sight passes, `wide` m to both sides and never less than one cell
local function markLine(land: Land, flag: number, x0: number, z0: number, x1: number, z1: number, wide: number)
	local dx, dz = x1 - x0, z1 - z0
	local length = math.sqrt(dx * dx + dz * dz)
	if length > 0.1 then
		Land.mark(
			land,
			flag,
			(x0 + x1) / 2,
			(z0 + z1) / 2,
			dx / length,
			dz / length,
			length / 2 + 1,
			math.max(wide, STEP * 0.75)
		)
	end
end

local function near(field: buffer, index: number, distance: number)
	if distance < buffer.readf32(field, index * 4) then
		buffer.writef32(field, index * 4, distance)
	end
end

-- Distances away from the exact cells: two passes over the eight neighbours
local function spread(land: Land, field: buffer)
	local nx, nz = land.nx, land.nz
	local side, corner = STEP, STEP * math.sqrt(2)
	local function pass(j0: number, j1: number, way: number)
		for j = j0, j1, way do
			for k = 0, nx - 1 do
				local i = if way > 0 then k else nx - 1 - k
				local at = (j * nx + i) * 4
				local d = buffer.readf32(field, at)
				if i - way >= 0 and i - way < nx then
					d = math.min(d, buffer.readf32(field, at - 4 * way) + side)
				end
				if j - way >= 0 and j - way < nz then
					local row = at - 4 * way * nx
					d = math.min(d, buffer.readf32(field, row) + side)
					if i > 0 then
						d = math.min(d, buffer.readf32(field, row - 4) + corner)
					end
					if i < nx - 1 then
						d = math.min(d, buffer.readf32(field, row + 4) + corner)
					end
				end
				buffer.writef32(field, at, d)
			end
		end
	end
	pass(0, nz - 1, 1)
	pass(nz - 1, 0, -1)
end

local function inside(outline: { vector }, x: number, z: number): boolean
	local result = false
	local n = #outline
	for i, a in outline do
		local b = outline[i % n + 1]
		if (a.z > z) ~= (b.z > z) and x < (b.x - a.x) * (z - a.z) / (b.z - a.z) + a.x then
			result = not result
		end
	end
	return result
end

local function toSegment(px: number, pz: number, a: vector, b: vector): number
	local dx, dz = b.x - a.x, b.z - a.z
	local t = math.clamp(((px - a.x) * dx + (pz - a.z) * dz) / math.max(dx * dx + dz * dz, 1e-9), 0, 1)
	return math.sqrt((a.x + dx * t - px) ^ 2 + (a.z + dz * t - pz) ^ 2)
end

local function pavement(land: Land, net: RoadTypes.Network)
	local reach = 14
	for _, road in net.roads do
		local t = road.surface
		local walk = road.class.sidewalk
		local count = math.ceil(t.length / STEP)
		for i = 0, count do
			local s = t.length * i / count
			local center = RoadSurface.at(t, s, 0)
			local side = RoadSurface.at(t, s, 1)
			local rx, rz = side.x - center.x, side.z - center.z
			local size = math.sqrt(rx * rx + rz * rz)
			rx /= size
			rz /= size
			local left, right = RoadSurface.widths(t, s)
			rectangle(land, center.x, center.z, rx, rz, math.max(left, right) + reach, STEP * 1.1, function(index, u)
				local d = math.max(0, if u < 0 then -u - left else u - right)
				near(land.road, index, d)
				if d < walk + 0.6 then
					buffer.writeu8(land.flags, index, bit32.bor(buffer.readu8(land.flags, index), Land.TAKEN))
				end
			end)
		end
	end
	local outlines: { { vector } } = {}
	for _, node in net.nodes do
		table.insert(outlines, node.outline)
	end
	for _, lot in net.plan.lots do
		local outline = {}
		for i, p in RoadNetwork.lotOutline(lot) do
			outline[i] = vector.create(p[1], 0, p[2])
		end
		table.insert(outlines, outline)
	end
	for _, outline in outlines do
		if #outline < 3 then
			continue
		end
		local low, high = vector.one * math.huge, vector.one * -math.huge
		for _, p in outline do
			low, high = vector.min(low, p), vector.max(high, p)
		end
		local middle, half = (low + high) / 2, (high - low) / 2
		rectangle(land, middle.x, middle.z, 1, 0, half.x + reach, half.z + reach, function(index)
			local x = land.x0 + (index % land.nx + 0.5) * STEP
			local z = land.z0 + (index // land.nx + 0.5) * STEP
			local d = 0
			if not inside(outline, x, z) then
				d = math.huge
				for i, a in outline do
					d = math.min(d, toSegment(x, z, a, outline[i % #outline + 1]))
				end
			end
			near(land.road, index, d)
			if d < 0.6 then
				buffer.writeu8(land.flags, index, bit32.bor(buffer.readu8(land.flags, index), Land.TAKEN))
			end
		end)
	end
end

local function corridors(land: Land, net: RoadTypes.Network)
	for _, corridor in net.corridors do
		local river = corridor.kind == "river"
		local reach = corridor.halfWidth + (if river then 60 else 2.5)
		local count = math.ceil(corridor.alignment.length / 3)
		for i = 0, count do
			local s = corridor.alignment.length * i / count
			local x, z = Alignment.point(corridor.alignment, s)
			local dx, dz = Alignment.forward(Alignment.state(corridor.alignment, s).heading)
			rectangle(land, x, z, -dz, dx, reach, 2.6, function(index, u)
				if river then
					near(land.river, index, math.abs(u) - corridor.halfWidth)
				else
					buffer.writeu8(land.flags, index, bit32.bor(buffer.readu8(land.flags, index), Land.TAKEN))
				end
			end)
		end
	end
end

local GROWN = { verge = true, wire = true }

-- Everything built, seen from above
local function built(land: Land, primitives: { Primitives.Primitive })
	for _, p in primitives do
		if p.group == "marking" or GROWN[p.style] then
			if p.style == "wire" then
				local half = p.back * (p.size.z / 2)
				local a, b = p.position - half, p.position + half
				markLine(land, Land.WIRE, a.x, a.z, b.x, b.z, 0.5)
			end
			continue
		end
		local edges: { vector } = { p.right * p.size.x, p.up * p.size.y, p.back * p.size.z }
		local ax, az, longest = 1, 0, 0
		for _, edge in edges do
			local size = math.sqrt(edge.x * edge.x + edge.z * edge.z)
			if size > longest then
				ax, az, longest = edge.x / size, edge.z / size, size
			end
		end
		local half, depth = 0, 0
		for _, edge in edges do
			half += math.abs(edge.x * ax + edge.z * az) / 2
			depth += math.abs(edge.z * ax - edge.x * az) / 2
		end
		if p.style == "barrier_collider" then -- without margin, a car passes close to its end
			Land.mark(land, Land.RAIL, p.position.x, p.position.z, ax, az, half, STEP / 2)
		end
		Land.mark(land, Land.TAKEN, p.position.x, p.position.z, ax, az, half + 1.2, depth + 1.2)
	end
end

-- Middle of the lane next to the edge, driving towards rising (way = 1) or falling s
local function lane(road: RoadTypes.Road, s: number, way: number): vector
	local class = road.class
	if class.backward == 0 then
		return (RoadSurface.at(road.surface, s, 0))
	end
	-- Left-hand traffic
	return (RoadSurface.at(road.surface, s, -way * (class.median / 2 + class.laneWidth / 2)))
end

local function sight(land: Land, net: RoadTypes.Network, primitives: { Primitives.Primitive })
	for _, road in net.roads do
		local length, ahead = road.surface.length, SIGHT[road.class.id]
		for s = 0, length, 3 do
			for _, way in { 1, -1 } do
				local to = math.clamp(s + way * ahead, 0, length)
				local a, b = lane(road, s, way), lane(road, to, way)
				markLine(land, Land.SIGHT, a.x, a.z, b.x, b.z, 1.2)
			end
		end
	end
	local housings: { vector } = {}
	for _, p in primitives do
		if p.style == "signal_housing" then
			table.insert(housings, p.position)
		end
	end
	for _, node in net.nodes do
		if #node.arms < 2 then
			continue
		end
		for i, arm in node.arms do
			local edge = net.edges[arm.edge]
			local road = net.roads[edge.road]
			local from = if arm.atStart then edge.s0 else edge.s1
			local away = if arm.atStart then 1 else -1
			local function onArm(distance: number): vector
				return lane(road, math.clamp(from + away * distance, 0, road.surface.length), -away)
			end
			local eye = onArm(arm.stopLine + 2.5)
			for k, other in node.arms do
				if k ~= i then
					local otherEdge = net.edges[other.edge]
					local otherRoad = net.roads[otherEdge.road]
					local at = if other.atStart then otherEdge.s0 else otherEdge.s1
					local way = if other.atStart then 1 else -1
					for d = 12, SIGHT[otherRoad.class.id], 4 do
						local s = math.clamp(at + way * d, 0, otherRoad.surface.length)
						local target = lane(otherRoad, s, -way)
						markLine(land, Land.SIGHT, eye.x, eye.z, target.x, target.z, 1.2)
					end
				end
			end
			for _, housing in housings do
				if vector.magnitude(housing - node.position) < 40 then
					for _, d in { 18, 30, 45, 60, 80 } do
						local p = onArm(arm.stopLine + d)
						markLine(land, Land.SIGHT, p.x, p.z, housing.x, housing.z, 1.2)
					end
				end
			end
			if node.control == "level_crossing" then
				for _, corridor in net.corridors do
					if corridor.kind == "rail" then
						local at = Alignment.nearest(corridor.alignment, node.position.x, node.position.z)
						for d = -100, 100, 4 do
							local s = math.clamp(at + d, 0, corridor.alignment.length)
							local x, z = Alignment.point(corridor.alignment, s)
							markLine(land, Land.SIGHT, eye.x, eye.z, x, z, 1.2)
						end
					end
				end
			end
		end
	end
end

local function runouts(land: Land, net: RoadTypes.Network)
	for _, road in net.roads do
		local behind = RUNOUT[road.class.id]
		for s = 0, road.surface.length, 2 do
			local hx, hz = Alignment.forward(Alignment.state(road.alignment, s).heading)
			for _, way in { 1, -1 } do
				local p = lane(road, s, way)
				for _, turn in { -0.03, 0, 0.03 } do
					local dx = (hx * math.cos(turn) - hz * math.sin(turn)) * way
					local dz = (hz * math.cos(turn) + hx * math.sin(turn)) * way
					local out = 0
					for t = 2, TANGENT, 1.6 do
						local index = Land.index(land, p.x + dx * t, p.z + dz * t)
						-- At a flat angle a car is beside the road for long before it is away from it.
						local off = buffer.readf32(land.road, index * 4)
						if off > 0 and (out == 0 or off < 1.5) then
							out = t
						end
						if out > 0 then
							local flags = buffer.readu8(land.flags, index)
							if t > out + behind or bit32.btest(flags, Land.RAIL) then
								break
							end
							buffer.writeu8(land.flags, index, bit32.bor(flags, Land.RUNOUT))
						end
					end
				end
			end
		end
	end
end

-- Windows in the forest: the car park at the summit, and the outside of bends of the pass above falling ground.
local function views(land: Land, net: RoadTypes.Network, ground: Ground.Ground)
	local station: RoadTypes.Node? = net.nodeById.station
	local town = if station then station.position else vector.zero
	local function add(eye: vector, dx: number, dz: number, angle: number, reach: number, fall: number)
		local size = math.sqrt(dx * dx + dz * dz)
		table.insert(land.views, {
			eye = eye,
			dx = dx / size,
			dz = dz / size,
			cosine = math.cos(math.rad(angle)),
			reach = reach,
			fall = fall,
		})
	end
	for _, lot in net.plan.lots do
		local node = net.nodeById[lot.node]
		if node.position.y - town.y > 100 then
			for _, share in { -0.4, 0, 0.4 } do
				local eye = vector.create(lot.x + share * lot.width, node.position.y + EYE, lot.z)
				add(eye, town.x - eye.x, town.z - eye.z, 48, 230, 0.045)
			end
		end
	end
	for _, road in net.roads do
		if road.class.id ~= "pass" then
			continue
		end
		local last = -math.huge
		for s = 20, road.surface.length - 20, 4 do
			local state = Alignment.state(road.alignment, s)
			if math.abs(state.curvature) < 1 / 48 or s - last < 90 then
				continue
			end
			-- Positive curvature turns one way: outside is where a car going straight on ends up.
			local before, after = RoadSurface.at(road.surface, s - 12, 0), RoadSurface.at(road.surface, s + 12, 0)
			local p = RoadSurface.at(road.surface, s, 0)
			local ox, oz = 2 * p.x - before.x - after.x, 2 * p.z - before.z - after.z
			local size = math.sqrt(ox * ox + oz * oz)
			if size > 0.5 then
				local dx, dz = ox / size, oz / size
				if p.y - Ground.height(ground, p.x + dx * 60, p.z + dz * 60) > 9 then
					add(p + vector.create(0, EYE, 0), dx, dz, 38, 130, 0.02)
					last = s
				end
			end
		end
	end
end

local function covers(land: Land, net: RoadTypes.Network, ground: Ground.Ground)
	local COVER = Land.COVER
	local nx, nz = land.nx, land.nz
	local h, gx, gz = ground.heights, ground.nx, ground.nz
	local lane0 = net.roadById.old_lane
	local grove: { vector } = {} -- bamboo along the lower half of the old lane
	if lane0 then
		local reach: number = lane0.surface.length * 0.62
		for s = 60, reach, 6 do
			table.insert(grove, (RoadSurface.at(lane0.surface, s, 0)))
		end
	end
	local kinds: { [number]: number } = {}
	local function stand(x: number, z: number, y: number): number
		-- Nearest of the scattered centres: plantations have straight edges
		local ci, cj = x // STAND, z // STAND
		local best, bi, bj = math.huge, 0, 0
		for i = ci - 1, ci + 1 do
			for j = cj - 1, cj + 1 do
				local px = (i + 0.15 + 0.7 * chance(i, j, 1)) * STAND
				local pz = (j + 0.15 + 0.7 * chance(i, j, 2)) * STAND
				local d = (px - x) ^ 2 + (pz - z) ^ 2
				if d < best then
					best, bi, bj = d, i, j
				end
			end
		end
		local key = (bi + 512) * 1024 + bj + 512
		local kind = kinds[key]
		if not kind then
			local draw = chance(bi, bj, 3)
			local cedars = if y > 170 then 0.3 else 0.5
			kind = if draw < cedars then COVER.cedar elseif draw < 0.91 then COVER.mixed else COVER.clearing
			kinds[key] = kind
		end
		return kind
	end
	for j = 0, nz - 1, 2 do
		for i = 0, nx - 1, 2 do
			local x, z = land.x0 + (i + 1) * STEP, land.z0 + (j + 1) * STEP
			local gi = math.clamp(math.round((x - ground.x0) / ground.step), 3, gx - 4)
			local gj = math.clamp(math.round((z - ground.z0) / ground.step), 3, gz - 4)
			local a = gj * gx + gi + 1
			local sx = (h[a + 3] - h[a - 3]) / (6 * ground.step)
			local sz = (h[a + 3 * gx] - h[a - 3 * gx]) / (6 * ground.step)
			local slope = math.sqrt(sx * sx + sz * sz)
			local y = h[a]
			local wild = slope + 0.03 * math.noise(x / 70, 5.5, z / 70) + math.max(y - FIELD_TOP, 0) * 0.02
			local kind = COVER.meadow
			if wild > STEEP then
				kind = stand(x, z, y)
				if slope > 0.03 and y < 60 then
					for _, p in grove do
						if (p.x - x) ^ 2 + (p.z - z) ^ 2 < (26 + 9 * math.noise(x / 25, 1.5, z / 25)) ^ 2 then
							kind = COVER.bamboo
							break
						end
					end
				end
			end
			for dj = 0, 1 do
				for di = 0, 1 do
					if i + di < nx and j + dj < nz then
						local index = (j + dj) * nx + i + di
						local flags = buffer.readu8(land.flags, index)
						local road = buffer.readf32(land.road, index * 4)
						local river = buffer.readf32(land.river, index * 4)
						local here = kind
						if river < 7 then
							here = if river < 3.5 + 3 * math.noise(x / 40, 9.1, z / 40)
								then COVER.shingle
								else COVER.meadow
						elseif river < 16 then
							here = COVER.meadow
						end
						if road < 3.2 or bit32.btest(flags, Land.TAKEN + Land.PLOT) then
							here = COVER.lawn
						end
						buffer.writeu8(land.cover, index, here)
					end
				end
			end
		end
	end
end

-- `primitives`: the built world, `plots`: ground that belongs to a building
function Land.build(
	net: RoadTypes.Network,
	ground: Ground.Ground,
	primitives: { Primitives.Primitive },
	plots: { Plots.Plot }
): Land
	local nx, nz = (ground.nx - 1) * 2, (ground.nz - 1) * 2
	local count = nx * nz
	local land: Land = {
		x0 = ground.x0,
		z0 = ground.z0,
		nx = nx,
		nz = nz,
		road = buffer.create(count * 4),
		river = buffer.create(count * 4),
		flags = buffer.create(count),
		cover = buffer.create(count),
		views = {},
	}
	for i = 0, count - 1 do
		buffer.writef32(land.road, i * 4, FAR)
		buffer.writef32(land.river, i * 4, FAR)
	end
	pavement(land, net)
	spread(land, land.road)
	corridors(land, net)
	built(land, primitives)
	for _, plot in plots do
		local r = plot.rect
		Land.mark(land, Land.PLOT, r.x, r.z, r.rx, r.rz, r.halfWidth + 0.8, r.halfDepth + 0.8)
	end
	sight(land, net, primitives)
	runouts(land, net)
	views(land, net, ground)
	covers(land, net, ground)
	return land
end

return table.freeze(Land)
