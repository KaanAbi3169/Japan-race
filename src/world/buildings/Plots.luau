--!strict
--[[
	Building plots along the streets of a road network. Pure and deterministic; metres.

	A plot is a rectangle whose front line lies behind the walkway of its road: paved edge, sidewalk (or a verge of 2.5 m
	where the class has none), front line. `Site` holds everything that must stay free (carriageways with their walkway,
	junction corners, railway, river, lots) and answers exact distance questions, so street furniture uses it too.

	Order matters and is fixed: landmarks first, then businesses with large plots, then the streets from the station
	outwards. Whatever is taken stays taken.
]]
local Alignment = require("../roads/Alignment")
local RoadClasses = require("../roads/RoadClasses")
local RoadNetwork = require("../roads/RoadNetwork")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")
local Rng = require("../../core/Rng")

local Plots = {}

export type Height = (x: number, z: number) -> number
export type Zone = "centre" | "residential" | "roadside" | "rural"
export type Use =
	"shop"
	| "house"
	| "apartment"
	| "workshop"
	| "store"
	| "warehouse"
	| "parking"
	| "station"
	| "shrine"
	| "vacant"

-- Oriented rectangle seen from above. `right` runs along the front line, `back` away from the street.
export type Rect = {
	x: number, -- centre
	z: number,
	rx: number, -- unit vector `right`
	rz: number,
	halfWidth: number,
	halfDepth: number,
}
export type Plot = {
	index: number,
	use: Use,
	zone: Zone,
	road: string, -- id of the road the plot faces
	side: number, -- -1 left, 1 right of the rising arc length
	s: number, -- arc length at the middle of the front line
	front: vector, -- middle of the front line, on the ground
	facing: vector, -- unit, horizontal, from the plot to its street
	right: vector, -- unit, along the front line
	width: number,
	depth: number,
	street: number, -- height of the paved edge in front of the plot
	edges: { number }, -- the same in front of the corners at -right and +right
	walk: number, -- m, sidewalk or verge between pavement and plot
	sidewalk: boolean, -- does the road have one
	toPavement: number, -- m from the front line to the paved edge
	rect: Rect,
	open: { boolean }, -- is there open ground beside the plot: towards -right, towards +right
}

type Segment = { ax: number, az: number, bx: number, bz: number, half: number, gap: number, kind: string }
export type Site = {
	net: RoadTypes.Network,
	segments: { Segment },
	cells: { [number]: { number } },
	taken: { Rect },
}

Plots.VERGE = 2.5 -- m between paved edge and front line where the road class has no sidewalk
Plots.RAIL_GAP = 3 -- m beside the railway corridor
Plots.RIVER_GAP = 14 -- m beside the river bed
Plots.MAX_FALL = 0.6 -- m, height difference a foundation hides
Plots.DEFAULT_SEED = 36

local CELL = 32
local SEGMENT = 3 -- m
local DENSE, THIN = 90, 210 -- m from the station: up to here full density, and the distance over which it fades
local REACH = 20 -- m, largest free distance the site can answer

function Plots.walkway(class: RoadClasses.RoadClass): number
	return if class.sidewalk > 0 then class.sidewalk else Plots.VERGE
end

local function key(cx: number, cz: number): number
	return (cx + 4096) * 8192 + cz + 4096
end

local function addSegment(site: Site, segment: Segment)
	table.insert(site.segments, segment)
	local index = #site.segments
	local reach = segment.half + REACH
	for cx = (math.min(segment.ax, segment.bx) - reach) // CELL, (math.max(segment.ax, segment.bx) + reach) // CELL do
		for cz = (math.min(segment.az, segment.bz) - reach) // CELL, (math.max(segment.az, segment.bz) + reach) // CELL do
			local k = key(cx, cz)
			local cell = site.cells[k]
			if not cell then
				cell = {}
				site.cells[k] = cell
			end
			table.insert(cell, index)
		end
	end
end

function Plots.newSite(net: RoadTypes.Network): Site
	local site: Site = { net = net, segments = {}, cells = {}, taken = {} }
	for _, road in net.roads do
		local t = road.surface
		local gap = Plots.walkway(road.class)
		local count = math.ceil(t.length / SEGMENT)
		for i = 0, count - 1 do
			local s0, s1 = t.length * i / count, t.length * (i + 1) / count
			local a, b = RoadSurface.at(t, s0, 0), RoadSurface.at(t, s1, 0)
			local l0, r0 = RoadSurface.widths(t, s0)
			local l1, r1 = RoadSurface.widths(t, s1)
			addSegment(site, {
				ax = a.x,
				az = a.z,
				bx = b.x,
				bz = b.z,
				half = math.max(l0, r0, l1, r1),
				gap = gap,
				kind = "road",
			})
		end
	end
	for _, node in net.nodes do
		local n = #node.outline
		for i, a in node.outline do
			local b = node.outline[i % n + 1]
			addSegment(site, { ax = a.x, az = a.z, bx = b.x, bz = b.z, half = 0, gap = Plots.VERGE, kind = "junction" })
		end
	end
	for _, corridor in net.corridors do
		local length = corridor.alignment.length
		local count = math.ceil(length / 6)
		local gap = if corridor.kind == "rail" then Plots.RAIL_GAP else Plots.RIVER_GAP
		for i = 0, count - 1 do
			local ax, az = Alignment.point(corridor.alignment, length * i / count)
			local bx, bz = Alignment.point(corridor.alignment, length * (i + 1) / count)
			addSegment(
				site,
				{ ax = ax, az = az, bx = bx, bz = bz, half = corridor.halfWidth, gap = gap, kind = corridor.kind }
			)
		end
	end
	for _, lot in net.plan.lots do
		local outline = RoadNetwork.lotOutline(lot)
		local ax, az, bx, bz = outline[1][1], outline[1][2], outline[2][1], outline[2][2]
		local size = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		table.insert(site.taken, {
			x = lot.x,
			z = lot.z,
			rx = (bx - ax) / size,
			rz = (bz - az) / size,
			halfWidth = lot.width / 2 + 2,
			halfDepth = lot.depth / 2 + 2,
		})
	end
	return site
end

local function pointToSegment(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	local d2 = dx * dx + dz * dz
	local t = if d2 > 0 then math.clamp(((px - ax) * dx + (pz - az) * dz) / d2, 0, 1) else 0
	return math.sqrt((ax + dx * t - px) ^ 2 + (az + dz * t - pz) ^ 2)
end

-- Does the segment touch the box |x| <= w, |z| <= d? (slab method)
local function crossesBox(ax: number, az: number, bx: number, bz: number, w: number, d: number): boolean
	local t0, t1 = 0, 1
	local dx, dz = bx - ax, bz - az
	if math.abs(dx) < 1e-9 then
		if math.abs(ax) > w then
			return false
		end
	else
		local a, b = (-w - ax) / dx, (w - ax) / dx
		t0 = math.max(t0, math.min(a, b))
		t1 = math.min(t1, math.max(a, b))
	end
	if math.abs(dz) < 1e-9 then
		if math.abs(az) > d then
			return false
		end
	else
		local a, b = (-d - az) / dz, (d - az) / dz
		t0 = math.max(t0, math.min(a, b))
		t1 = math.min(t1, math.max(a, b))
	end
	return t0 <= t1
end

local function rectToSegment(r: Rect, g: Segment): number
	local ox, oz, px, pz = g.ax - r.x, g.az - r.z, g.bx - r.x, g.bz - r.z
	local ax, az = ox * r.rx + oz * r.rz, oz * r.rx - ox * r.rz
	local bx, bz = px * r.rx + pz * r.rz, pz * r.rx - px * r.rz
	local w, d = r.halfWidth, r.halfDepth
	if crossesBox(ax, az, bx, bz, w, d) then
		return 0
	end
	local best = math.huge
	for _, sx in { -w, w } do
		for _, sz in { -d, d } do
			best = math.min(best, pointToSegment(sx, sz, ax, az, bx, bz))
		end
	end
	best = math.min(best, math.sqrt(math.max(math.abs(ax) - w, 0) ^ 2 + math.max(math.abs(az) - d, 0) ^ 2))
	return math.min(best, math.sqrt(math.max(math.abs(bx) - w, 0) ^ 2 + math.max(math.abs(bz) - d, 0) ^ 2))
end

-- Separating axes: true if the rectangles come closer than `gap` (measured along the axes of either).
function Plots.overlap(a: Rect, b: Rect, gap: number): boolean
	local dx, dz = b.x - a.x, b.z - a.z
	local c, s = math.abs(a.rx * b.rx + a.rz * b.rz), math.abs(a.rx * b.rz - a.rz * b.rx)
	return math.abs(dx * a.rx + dz * a.rz) < a.halfWidth + b.halfWidth * c + b.halfDepth * s + gap
		and math.abs(dz * a.rx - dx * a.rz) < a.halfDepth + b.halfWidth * s + b.halfDepth * c + gap
		and math.abs(dx * b.rx + dz * b.rz) < b.halfWidth + a.halfWidth * c + a.halfDepth * s + gap
		and math.abs(dz * b.rx - dx * b.rz) < b.halfDepth + a.halfWidth * s + a.halfDepth * c + gap
end

local function inPolygon(outline: { vector }, x: number, z: number): boolean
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

--[[
	Is the rectangle clear of roads, corridors, lots and taken plots? `walk` false: only the pavement itself counts plus
	`margin` (poles stand on the walkway).
]]
function Plots.isFree(site: Site, r: Rect, walk: boolean, margin: number, gap: number): boolean
	local ex = math.abs(r.rx) * r.halfWidth + math.abs(r.rz) * r.halfDepth
	local ez = math.abs(r.rz) * r.halfWidth + math.abs(r.rx) * r.halfDepth
	local seen: { [number]: boolean } = {}
	for cx = (r.x - ex) // CELL, (r.x + ex) // CELL do
		for cz = (r.z - ez) // CELL, (r.z + ez) // CELL do
			for _, index in site.cells[key(cx, cz)] or {} do
				if not seen[index] then
					seen[index] = true
					local g = site.segments[index]
					local free = g.half + margin + (if walk then g.gap else 0)
					if rectToSegment(r, g) < free then
						return false
					end
				end
			end
		end
	end
	-- The middle of a wide junction corner is further from every edge than a pole is thick.
	for _, node in site.net.nodes do
		if
			math.abs(node.position.x - r.x) + math.abs(node.position.z - r.z) < 60
			and inPolygon(node.outline, r.x, r.z)
		then
			return false
		end
	end
	for _, other in site.taken do
		if math.abs(other.x - r.x) + math.abs(other.z - r.z) < 160 and Plots.overlap(r, other, gap) then
			return false
		end
	end
	return true
end

-- Highest minus lowest ground under the rectangle.
function Plots.fall(r: Rect, height: Height): (number, number)
	local low, high = math.huge, -math.huge
	for i = -1, 1 do
		for j = -1, 1 do
			local a, b = r.halfWidth * i, r.halfDepth * j
			local y = height(r.x + r.rx * a - r.rz * b, r.z + r.rz * a + r.rx * b)
			low = math.min(low, y)
			high = math.max(high, y)
		end
	end
	return low, high
end

type Size = { width: { number }, depth: { number } }
-- Frontage and depth in metres, smallest and largest. Narrow plots are the rule, deep ones the reserve behind them.
Plots.SIZES = {
	shop = { width = { 6.6, 11.2 }, depth = { 13, 19 } },
	house = { width = { 10.5, 16 }, depth = { 13, 19 } },
	apartment = { width = { 15, 21 }, depth = { 13, 18 } },
	workshop = { width = { 15, 21 }, depth = { 19, 25 } },
	store = { width = { 26, 30 }, depth = { 28, 32 } },
	warehouse = { width = { 20, 28 }, depth = { 24, 32 } },
	parking = { width = { 14, 22 }, depth = { 13, 18 } },
	station = { width = { 56, 56 }, depth = { 64, 64 } },
	shrine = { width = { 24, 24 }, depth = { 34, 34 } },
	vacant = { width = { 8, 20 }, depth = { 12, 16 } },
} :: { [Use]: Size }

-- Rectangle behind the front line at arc length s; `extra` moves it further back.
local function rectAt(
	road: RoadTypes.Road,
	side: number,
	s: number,
	width: number,
	depth: number,
	extra: number
): (Rect, vector, vector, number)
	local left, right = RoadSurface.widths(road.surface, s)
	local distance = Plots.walkway(road.class) + 0.05 + extra
	local edge = if side < 0 then left else right
	local at = RoadSurface.at(road.surface, s, side * (edge + distance))
	local center = RoadSurface.at(road.surface, s, 0)
	local facing = vector.normalize(vector.create(center.x - at.x, 0, center.z - at.z))
	local r = vector.cross(facing, vector.create(0, 1, 0))
	return {
		x = at.x - facing.x * depth / 2,
		z = at.z - facing.z * depth / 2,
		rx = r.x,
		rz = r.z,
		halfWidth = width / 2,
		halfDepth = depth / 2,
	},
		at,
		facing,
		distance
end

local function edgeHeight(road: RoadTypes.Road, side: number, s: number): number
	local at = math.clamp(s, 0, road.surface.length)
	local left, right = RoadSurface.widths(road.surface, at)
	return (RoadSurface.relief(road.surface, at, side * (if side < 0 then left else right)))
end

type Stretch = {
	road: string,
	zone: Zone,
	-- How often a plot is followed by open ground (fields, gardens) and how long that is; both grow with the
	-- distance from the station, so the town is dense in the middle and frays at its edge.
	gapChance: number,
	gap: { number },
	mix: { [Use]: number },
	sides: { number }?,
	from: number?, -- m, default whole road
	to: number?,
}

local CENTRE = { shop = 68, apartment = 6, house = 8, parking = 7, workshop = 1, vacant = 14 }
local MIXED = { shop = 30, apartment = 9, house = 36, parking = 6, workshop = 3, vacant = 16 }
local HOMES = { shop = 5, apartment = 9, house = 66, parking = 3, workshop = 2, vacant = 15 }
local LANE = { shop = 6, apartment = 3, house = 76, parking = 1, workshop = 0, vacant = 14 }
local ROADSIDE = { shop = 0, apartment = 0, house = 0, parking = 8, workshop = 36, warehouse = 40, vacant = 16 }
local FARM = { house = 1 }
-- The mix in the fixed order Rng needs
local ORDER: { Use } = { "shop", "apartment", "house", "parking", "workshop", "warehouse", "vacant" }

local STRETCHES: { Stretch } = {
	{ road = "station_street", zone = "centre", gapChance = 0.26, gap = { 4, 13 }, mix = CENTRE },
	{ road = "station_avenue", zone = "centre", gapChance = 0.26, gap = { 4, 13 }, mix = CENTRE, to = 330 },
	{ road = "market_street", zone = "centre", gapChance = 0.25, gap = { 3, 12 }, mix = CENTRE },
	{ road = "street_west", zone = "centre", gapChance = 0.35, gap = { 5, 16 }, mix = CENTRE },
	{ road = "upper_street", zone = "residential", gapChance = 0.65, gap = { 9, 34 }, mix = MIXED },
	{ road = "shrine_approach", zone = "residential", gapChance = 0.3, gap = { 4, 12 }, mix = MIXED },
	{ road = "west_street", zone = "residential", gapChance = 0.8, gap = { 14, 52 }, mix = MIXED },
	{ road = "east_street", zone = "residential", gapChance = 0.8, gap = { 14, 52 }, mix = MIXED },
	{ road = "middle_street", zone = "residential", gapChance = 0.7, gap = { 11, 40 }, mix = HOMES },
	{ road = "temple_lane", zone = "residential", gapChance = 0.5, gap = { 7, 26 }, mix = LANE },
	{ road = "south_street", zone = "residential", gapChance = 0.8, gap = { 16, 56 }, mix = HOMES },
	{ road = "north_street", zone = "residential", gapChance = 0.5, gap = { 8, 26 }, mix = HOMES },
	{ road = "alley_west", zone = "residential", gapChance = 0.6, gap = { 8, 24 }, mix = LANE },
	{ road = "alley_east", zone = "residential", gapChance = 0.6, gap = { 8, 24 }, mix = LANE },
	{ road = "yard_drive", zone = "roadside", gapChance = 1, gap = { 20, 40 }, mix = ROADSIDE },
	{ road = "bypass", zone = "roadside", gapChance = 1, gap = { 40, 110 }, mix = ROADSIDE, from = 760, to = 1760 },
	{ road = "foothill", zone = "rural", gapChance = 1, gap = { 120, 260 }, mix = FARM },
	{ road = "riverside", zone = "rural", gapChance = 1, gap = { 300, 560 }, mix = FARM },
}

-- Places the town is remembered by. `s` is only a wish; the nearest free place on that side is taken.
type Landmark = { use: Use, zone: Zone, road: string, node: string, offset: number, side: number }
local LANDMARKS: { Landmark } = {
	{ use = "station", zone = "centre", road = "station_street", node = "station", offset = 0, side = -1 },
	{ use = "shrine", zone = "residential", road = "shrine_approach", node = "shrine_temple", offset = 32, side = 1 },
	{ use = "store", zone = "centre", road = "station_avenue", node = "centre_south", offset = 40, side = -1 },
	{ use = "store", zone = "residential", road = "west_street", node = "bypass_west", offset = 45, side = 1 },
	{ use = "store", zone = "residential", road = "east_street", node = "east_upper", offset = -40, side = -1 },
	{ use = "workshop", zone = "roadside", road = "south_street", node = "west_south", offset = -70, side = -1 },
	{ use = "workshop", zone = "centre", road = "middle_street", node = "alley_middle", offset = -35, side = 1 },
	{ use = "parking", zone = "centre", road = "station_street", node = "street_station", offset = 40, side = -1 },
	{ use = "parking", zone = "centre", road = "market_street", node = "market_middle", offset = 35, side = 1 },
}

function Plots.generate(net: RoadTypes.Network, height: Height?, seed: number?): ({ Plot }, Site)
	local site = Plots.newSite(net)
	local root = Rng.new(seed or Plots.DEFAULT_SEED)
	local plots: { Plot } = {}

	-- Keep level crossings open to view: gates, signals and the queue in front of them.
	for _, node in net.nodes do
		if node.control == "level_crossing" then
			table.insert(site.taken, {
				x = node.position.x,
				z = node.position.z,
				rx = 1,
				rz = 0,
				halfWidth = 13,
				halfDepth = 13,
			})
		end
	end

	local function try(
		road: RoadTypes.Road,
		zone: Zone,
		use: Use,
		side: number,
		s: number,
		width: number,
		depth: number
	): Plot?
		local heightAt = height
		for _, extra in if zone == "rural" then { 4, 1, 8 } else { 0, 0.4, 1, 1.8 } do
			local rect, at, facing, distance = rectAt(road, side, s, width, depth, extra)
			-- Neighbours along the same street may touch at their fences; back to back they keep a strip.
			if Plots.isFree(site, rect, true, 0, 0.02) then
				local left, right = RoadSurface.widths(road.surface, s)
				local street = RoadSurface.relief(road.surface, s, side * (if side < 0 then left else right))
				local ground = street
				if heightAt then
					local low, high = Plots.fall(rect, heightAt)
					ground = heightAt(at.x, at.z)
					-- Large plots are terraces: only the buildings on them need nearly level ground.
					local allowed = Plots.MAX_FALL * math.max(1, depth / 20)
					if high - low > allowed or math.abs(street - ground) > 1.2 then
						return nil
					end
				end
				local plot: Plot = {
					index = #plots + 1,
					use = use,
					zone = zone,
					road = road.id,
					side = side,
					s = s,
					front = vector.create(at.x, ground, at.z),
					facing = facing,
					right = vector.create(rect.rx, 0, rect.rz),
					width = width,
					depth = depth,
					street = street,
					edges = {
						edgeHeight(road, side, s - side * width / 2),
						edgeHeight(road, side, s + side * width / 2),
					},
					walk = Plots.walkway(road.class),
					sidewalk = road.class.sidewalk > 0,
					toPavement = distance,
					rect = rect,
					open = { true, true },
				}
				table.insert(plots, plot)
				table.insert(site.taken, rect)
				return plot
			end
		end
		return nil
	end

	local station = net.nodeById.station
	local center = if station then station.position else vector.create(0, 0, 0)
	for i, mark in LANDMARKS do
		local road, node = net.roadById[mark.road], net.nodeById[mark.node]
		local rng = root:fork(`landmark {i}`)
		local wish = 0
		for _, at in road.nodes do
			if at.node == node.index then
				wish = at.s + mark.offset
			end
		end
		local size = Plots.SIZES[mark.use]
		local width = rng:range(size.width[1], size.width[2])
		local depth = rng:range(size.depth[1], size.depth[2])
		for step = 0, 60 do
			local s = wish + (step + 1) // 2 * (if step % 2 == 0 then 2 else -2)
			if
				s > width / 2
				and s < road.alignment.length - width / 2
				and try(road, mark.zone, mark.use, mark.side, s, width, depth)
			then
				break
			end
		end
	end

	for _, stretch in STRETCHES do
		local road = net.roadById[stretch.road]
		if not road then
			continue
		end
		local weights = {}
		for i, use in ORDER do
			weights[i] = stretch.mix[use] or 0
		end
		for _, side in stretch.sides or { -1, 1 } do
			local rng = root:fork(`{road.id} {side}`)
			local s = stretch.from or 0
			local finish = math.min(stretch.to or math.huge, road.alignment.length)
			if stretch.zone == "rural" then
				s += rng:range(0, stretch.gap[1])
			end
			while s < finish do
				local use = rng:weighted(ORDER, weights)
				local size = Plots.SIZES[use]
				local width = rng:range(size.width[1], size.width[2])
				local depth = rng:range(size.depth[1], size.depth[2])
				local placed: Plot? = nil
				-- First the wanted size, then a smaller one, then a narrow house or shop in what is left.
				for attempt = 1, 3 do
					if attempt == 2 then
						width, depth = size.width[1], size.depth[1]
					elseif attempt == 3 then
						use = if stretch.zone == "centre"
							then "shop"
							elseif stretch.zone == "roadside" then "parking"
							else "house"
						width, depth = Plots.SIZES[use].width[1], Plots.SIZES[use].depth[1]
					end
					if s + width > finish then
						continue
					end
					placed = try(road, stretch.zone, use, side, s + width / 2, width, depth)
					if placed then
						break
					end
				end
				if placed then
					s += width + 0.05
					local away = vector.magnitude(placed.front - center)
					local thin = if stretch.zone == "rural" then 0 else math.clamp((away - DENSE) / THIN, 0, 1)
					if rng:next() < stretch.gapChance + (1 - stretch.gapChance) * thin then
						s += rng:range(stretch.gap[1], stretch.gap[2]) * (1 + 1.6 * thin)
					end
				else
					s += 1
				end
			end
		end
	end
	-- Side walls that a driver can see
	for _, plot in plots do
		for i, side in { -1, 1 } do
			local r = plot.rect
			local move = side * (r.halfWidth + 2)
			local probe: Rect = {
				x = r.x + r.rx * move + plot.facing.x * r.halfDepth * 0.5,
				z = r.z + r.rz * move + plot.facing.z * r.halfDepth * 0.5,
				rx = r.rx,
				rz = r.rz,
				halfWidth = 1.5,
				halfDepth = r.halfDepth * 0.4,
			}
			for _, other in plots do
				if other.use ~= "vacant" and other.use ~= "parking" and Plots.overlap(probe, other.rect, 0) then
					plot.open[i] = false
					break
				end
			end
		end
	end
	return plots, site
end

return table.freeze(Plots)
