--!strict
--[[
	Everything solid and painted along the roads of a network, as primitives (pure, metres): pavement, junctions, lots,
	sidewalks, verges down to the terrain, bridges, the gallery on the pass, guard rails, paint, and the railway.

	Wheels do not feel these parts, they use the exact surface (RoadSurface.cast). Facets only have to look right and to
	carry the body of a car; they stay within TOLERANCE of the exact surface.
]]
local Alignment = require("../roads/Alignment")
local Ground = require("./Ground")
local PhysicsTypes = require("../../physics/Types")
local Primitives = require("../Primitives")
local RoadClasses = require("../roads/RoadClasses")
local RoadMarkings = require("../roads/RoadMarkings")
local RoadNetwork = require("../roads/RoadNetwork")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")

type Primitive = Primitives.Primitive
type Out = { Primitive }

local RoadParts = {}

RoadParts.TOLERANCE = 0.04 -- m
local PAVEMENT = 0.45 -- m thick
local LONGEST = 30 -- m
local PAINT = 0.015 -- m above the road
local KERB = 0.15 -- m
local VERGE, VERGE_DROP = 3, 1.2 -- m, ends safely below the terrain
local RAIL_GAP = 0.45 -- m from the paved edge to the guard rail
local RAIL_NEEDED = 2.4 -- m of drop within RAIL_LOOK that calls for a guard rail
local RAIL_LOOK = 12 -- m beside the edge
local PARAPET = 1.05
local GALLERY_HEIGHT = 5.4
local PIER_SPACING = 24

local Y = vector.create(0, 1, 0)
-- These parts approximate the exact road surface; wheels ask RoadSurface instead.
local SMOOTH: { id: string, hint: number } = { id = "road", hint = 0 }

--[[
	A box whose top face spans the two edges a0-a1 (left) and b0-b1 (right), all seen along the road. In curves it is as
	long as the longer edge and overlaps its neighbours on the inside.
]]
local function strip(
	out: Out,
	group: Primitives.Group,
	style: string,
	a0: vector,
	a1: vector,
	b0: vector,
	b1: vector,
	thickness: number,
	surface: PhysicsTypes.SurfaceId?
): Primitive?
	local along = (a1 + b1 - a0 - b0) / 2
	local across = (b0 + b1 - a0 - a1) / 2
	local length = math.max(vector.magnitude(a1 - a0), vector.magnitude(b1 - b0))
	if length < 0.05 or vector.magnitude(across) < 0.05 then
		return nil
	end
	local forward = vector.normalize(along)
	local up = vector.normalize(vector.cross(across, forward))
	if up.y < 0 then
		up = -up -- the edges were given the other way round
	end
	local width = vector.magnitude(across - forward * vector.dot(across, forward))
	local part = Primitives.slab(group, style, (a0 + a1 + b0 + b1) / 4, width, thickness, length + 0.02, forward, up)
	part.surface = surface
	if surface then
		part.smooth = SMOOTH
	end
	table.insert(out, part)
	return part
end

local function surfaceAt(road: RoadTypes.Road, s: number, u: number): vector
	return (RoadSurface.at(road.surface, s, u))
end

-- Horizontal unit vector to the right of the road.
local function rightAt(road: RoadTypes.Road, s: number): vector
	local dx, dz = Alignment.forward(Alignment.state(road.alignment, s).heading)
	return vector.create(-dz, 0, dx)
end

local function structureAt(road: RoadTypes.Road, s: number): RoadTypes.Structure?
	for _, structure in road.structures do
		if s > structure.from and s < structure.to then
			return structure
		end
	end
	return nil
end

-- Stations of an edge that also contain the ends of its bridges and tunnels.
local function stations(road: RoadTypes.Road, from: number, to: number): { number }
	local cuts = { from }
	for _, structure in road.structures do
		for _, s in { structure.from, structure.to } do
			if s > from + 0.5 and s < to - 0.5 then
				table.insert(cuts, s)
			end
		end
	end
	table.insert(cuts, to)
	table.sort(cuts)
	local result: { number } = { from }
	for i = 1, #cuts - 1 do
		local part = RoadNetwork.stations(road, cuts[i], cuts[i + 1], RoadParts.TOLERANCE, LONGEST)
		table.move(part, 2, #part, #result + 1, result)
	end
	return result
end

local function surfaceId(road: RoadTypes.Road): PhysicsTypes.SurfaceId
	return road.class.surface
end

-- The parts of one interval between two stations; `right` is missing where one box covers the whole width.
type Facet = { s1: number, left: Primitive?, right: Primitive? }

local function addPavement(out: Out, road: RoadTypes.Road, ground: Ground.Ground, s0: number, s1: number): Facet
	local l0, r0 = RoadSurface.widths(road.surface, s0)
	local l1, r1 = RoadSurface.widths(road.surface, s1)
	local a0, a1 = surfaceAt(road, s0, -l0), surfaceAt(road, s1, -l1)
	local b0, b1 = surfaceAt(road, s0, r0), surfaceAt(road, s1, r1)
	local c0, c1 = surfaceAt(road, s0, 0), surfaceAt(road, s1, 0)
	-- Where the terrain falls away in front of a bridge the road stands on a solid foot.
	local gap = 0
	for _, p in { a0, a1, b0, b1 } do
		gap = math.max(gap, p.y - Ground.height(ground, p.x, p.z))
	end
	local thickness = if gap > 1.2 and not structureAt(road, (s0 + s1) / 2) then gap + 0.5 else PAVEMENT
	local style = road.class.style
	-- Superelevated curves are flat across, a straight road has a crown.
	local share = l0 / (l0 + r0)
	local flat = math.abs(a0.y + (b0.y - a0.y) * share - c0.y) < 0.015
		and math.abs(a1.y + (b1.y - a1.y) * share - c1.y) < 0.015
	if flat then
		return { s1 = s1, left = strip(out, "surface", style, a0, a1, b0, b1, thickness, surfaceId(road)) }
	end
	return {
		s1 = s1,
		left = strip(out, "surface", style, a0, a1, c0, c1, thickness, surfaceId(road)),
		right = strip(out, "surface", style, c0, c1, b0, b1, thickness, surfaceId(road)),
	}
end

-- What lies beside the pavement. side = -1 left, 1 right.
local function addSide(out: Out, road: RoadTypes.Road, ground: Ground.Ground, s0: number, s1: number, side: number)
	local middle = (s0 + s1) / 2
	local structure = structureAt(road, middle)
	local function edge(s: number): (vector, vector)
		local left, right = RoadSurface.widths(road.surface, s)
		return surfaceAt(road, s, if side < 0 then -left else right), rightAt(road, s) * side
	end
	local p0, o0 = edge(s0)
	local p1, o1 = edge(s1)
	local function beside(
		style: string,
		group: Primitives.Group,
		from: number,
		to: number,
		y0: number,
		y1: number,
		t: number
	)
		local function place(p: vector, o: vector, distance: number, y: number): vector
			return p + o * distance + Y * y
		end
		local i0, i1 = place(p0, o0, from, y0), place(p1, o1, from, y0)
		local j0, j1 = place(p0, o0, to, y1), place(p1, o1, to, y1)
		if side < 0 then
			i0, i1, j0, j1 = j0, j1, i0, i1
		end
		return strip(out, group, style, i0, i1, j0, j1, t)
	end

	local start = 0
	if structure and structure.kind == "bridge" then
		beside("concrete_wall", "barrier", 0, 0.35, PARAPET, PARAPET, PARAPET + RoadClasses.DECK)
		return
	elseif structure then
		beside("concrete_wall", "barrier", 0.1, 0.6, GALLERY_HEIGHT, GALLERY_HEIGHT, GALLERY_HEIGHT + 1.5)
		return
	elseif road.class.sidewalk > 0 then
		start = road.class.sidewalk
		beside("sidewalk", "surface", 0, start, KERB, KERB + 0.03, 0.5)
	end
	local verge = beside(
		if start > 0 then "sidewalk" else "verge",
		"surface",
		start,
		start + VERGE,
		if start > 0 then KERB else -0.02,
		-VERGE_DROP,
		0.5
	)
	if verge then
		verge.surface = "grass"
	end

	-- Guard rail where the ground drops
	if road.class.id == "street" or road.class.id == "main" or road.class.id == "alley" then
		return
	end
	local out0 = (p0 + p1) / 2 + (o0 + o1) / 2 * RAIL_LOOK
	local drop = (p0.y + p1.y) / 2 - Ground.height(ground, out0.x, out0.z)
	if drop > RAIL_NEEDED then
		local at = start + RAIL_GAP
		beside("rail", "prop", at, at + 0.1, 0.78, 0.78, 0.34)
		-- Thick and invisible, so that no car is fast enough to pass through it between two frames
		beside("barrier_collider", "barrier", at, at + 1.2, 1, 1, 1.8)
		local across = o0 * (at + 0.2)
		table.insert(
			out,
			Primitives.newBox(
				"prop",
				"rail_post",
				p0 + across + Y * 0.2,
				vector.create(0.14, 1.1, 0.14),
				rightAt(road, s0)
			)
		)
	end
end

local function addBridge(out: Out, road: RoadTypes.Road, ground: Ground.Ground, bridge: RoadTypes.Structure)
	local list = RoadNetwork.stations(road, bridge.from, bridge.to, 0.1, LONGEST)
	for i = 1, #list - 1 do
		local function corners(s: number): (vector, vector)
			local left, right = RoadSurface.widths(road.surface, s)
			local down = -Y * (PAVEMENT + 0.02)
			return surfaceAt(road, s, -left) + down, surfaceAt(road, s, right) + down
		end
		local a0, b0 = corners(list[i])
		local a1, b1 = corners(list[i + 1])
		strip(out, "barrier", "concrete_wall", a0, a1, b0, b1, RoadClasses.DECK - PAVEMENT)
	end
	local length = bridge.to - bridge.from
	local count = math.max(1, math.floor(length / PIER_SPACING))
	for i = 0, count do
		local s = bridge.from + length * i / count
		local ends = i == 0 or i == count
		local p = surfaceAt(road, s, 0)
		local low = math.min(Ground.height(ground, p.x, p.z), p.y - 2) - 1.5
		local top = p.y - RoadClasses.DECK + 0.05
		if top - low > 0.5 then
			local left, right = RoadSurface.widths(road.surface, s)
			local width = if ends then left + right + 0.6 else (left + right) * 0.6
			local size = vector.create(width, top - low, if ends then 1.2 else 1)
			local forward = vector.cross(Y, rightAt(road, s))
			-- The abutment carries the first metre of the deck, not the opening below it.
			table.insert(
				out,
				Primitives.newBox("barrier", "concrete_wall", vector.create(p.x, (top + low) / 2, p.z), size, forward)
			)
		end
	end
end

local function addGallery(out: Out, road: RoadTypes.Road, gallery: RoadTypes.Structure)
	local list = RoadNetwork.stations(road, gallery.from, gallery.to, 0.1, 10)
	for i = 1, #list - 1 do
		local function corners(s: number): (vector, vector)
			local left, right = RoadSurface.widths(road.surface, s)
			local o = rightAt(road, s)
			local c = surfaceAt(road, s, 0) + Y * (GALLERY_HEIGHT + 0.5)
			return c - o * (left + 0.8), c + o * (right + 0.8)
		end
		local a0, b0 = corners(list[i])
		local a1, b1 = corners(list[i + 1])
		strip(out, "barrier", "concrete_wall", a0, a1, b0, b1, 0.5)
		if i % 2 == 1 then
			local s = (list[i] + list[i + 1]) / 2
			table.insert(
				out,
				Primitives.newBox(
					"prop",
					"lamp",
					surfaceAt(road, s, 0) + Y * (GALLERY_HEIGHT - 0.08),
					vector.create(0.3, 0.12, 1.4),
					vector.cross(Y, rightAt(road, s))
				)
			)
		end
	end
end

local function addPaint(out: Out, net: RoadTypes.Network, edge: RoadTypes.Edge, list: { number }, facets: { Facet })
	local road = net.roads[edge.road]
	local lines, bars = RoadMarkings.edge(net, edge)
	local function lateral(line: RoadMarkings.Line, s: number): number
		local left, right = RoadSurface.widths(road.surface, s)
		return line.offset + (if line.reference == "left" then -left elseif line.reference == "right" then right else 0)
	end
	local function paint(style: string, s0: number, s1: number, a0: number, b0: number, a1: number, b1: number)
		-- On the plane of the facet below, so that paint is neither hidden nor floating
		local middle, index = (s0 + s1) / 2, 1
		while index < #facets and facets[index].s1 < middle do
			index += 1
		end
		local facet = facets[index]
		local side = (a0 + b0 + a1 + b1) / 4
		local below = if side < 0.4 then facet.left else nil
		local other = if side > -0.4 then facet.right or facet.left else nil -- the centre line lies on both
		local function at(s: number, u: number): vector
			local p = surfaceAt(road, s, u)
			local rise = -math.huge
			for _, box in { below or other, other or below } do
				local top = box.position + box.up * (box.size.y / 2)
				rise = math.max(rise, vector.dot(top - p, box.up) / box.up.y)
			end
			return p + Y * (rise + PAINT)
		end
		strip(out, "marking", style, at(s0, a0), at(s1, a1), at(s0, b0), at(s1, b1), 0.05)
	end
	for _, line in lines do
		local style = if line.color == "yellow" then "line_yellow" else "line_white"
		local half = line.width / 2
		local function piece(s0: number, s1: number)
			local u0, u1 = lateral(line, s0), lateral(line, s1)
			paint(style, s0, s1, u0 - half, u0 + half, u1 - half, u1 + half)
		end
		if line.dash > 0 then
			for s = line.from, line.to - line.dash, line.dash + line.gap do
				piece(s, s + line.dash)
			end
		else
			-- On the facets of the pavement, so that paint and road stay parallel
			for i = 1, #list - 1 do
				local s0, s1 = math.max(list[i], line.from), math.min(list[i + 1], line.to)
				if s1 - s0 > 0.1 then
					piece(s0, s1)
				end
			end
		end
	end
	for _, bar in bars do
		if bar.kind == "stop_line" then
			paint("line_white", bar.from, bar.to, bar.left, bar.right, bar.left, bar.right)
		else
			for u = bar.left + 0.2, bar.right - 0.45, 0.9 do
				paint("line_white", bar.from, bar.to, u, u + 0.45, u, u + 0.45)
			end
		end
	end
end

local function addJunction(out: Out, net: RoadTypes.Network, node: RoadTypes.Node)
	local n = #node.outline
	if n < 3 then
		return
	end
	local style, town = "asphalt", false
	local best = 0
	for _, arm in node.arms do
		local class = net.roads[net.edges[arm.edge].road].class
		if arm.halfWidth > best then
			best, style = arm.halfWidth, class.style
		end
		town = town or class.sidewalk > 0 or class.id == "street" or class.id == "alley"
	end
	for i, a in node.outline do
		local b = node.outline[i % n + 1]
		if
			vector.magnitude(b - a) > 0.02
			and vector.magnitude(vector.cross(a - node.position, b - node.position)) > 0.01
		then
			for _, part in Primitives.triangle(style, node.position, a, b, PAVEMENT) do
				part.surface = "asphalt"
				part.smooth = SMOOTH
				table.insert(out, part)
			end
		end
		-- Kerb corners: everything of the outline that is not the mouth of an arm
		local middle = (a + b) / 2 - node.position
		local mouth = false
		for _, arm in node.arms do
			local distance = middle.x * arm.dx + middle.z * arm.dz
			local aside = math.abs(middle.x * -arm.dz + middle.z * arm.dx)
			mouth = mouth or (math.abs(distance - arm.trim) < 0.4 and aside < arm.halfWidth + 0.4)
		end
		local d = b - a
		if not mouth and vector.magnitude(d) > 0.05 then
			-- clockwise seen from above: outside is to the left of the way
			local outward = vector.normalize(vector.create(d.z, 0, -d.x))
			if vector.dot(outward, middle) < 0 then
				outward = -outward
			end
			local flat = if town then 2.5 else 0
			local function ring(kind: string, from: number, to: number, y0: number, y1: number)
				local part = strip(
					out,
					"surface",
					kind,
					a + outward * from + Y * y0,
					b + outward * from + Y * y0,
					a + outward * to + Y * y1,
					b + outward * to + Y * y1,
					0.4
				)
				if part and kind == "verge" then
					part.surface = "grass"
				end
			end
			if flat > 0 then
				ring("sidewalk", 0, flat, KERB, KERB + 0.03)
			end
			ring("verge", flat, flat + VERGE, if town then KERB else -0.02, -VERGE_DROP)
		end
	end
end

local function addLot(out: Out, net: RoadTypes.Network, lot: RoadTypes.PlanLot)
	local node = net.nodeById[lot.node]
	local corners: { vector } = {}
	for _, point in RoadNetwork.lotOutline(lot) do
		local x, z = point[1], point[2]
		local y = node.position.y + (x - node.position.x) * node.slopeX + (z - node.position.z) * node.slopeZ
		table.insert(corners, vector.create(x, y - 0.004, z)) -- just below the road that crosses it
	end
	local a, b, c, d = corners[1], corners[2], corners[3], corners[4]
	strip(out, "surface", "asphalt_worn", a, b, d, c, PAVEMENT, lot.surface)
	local center = (a + b + c + d) / 4
	for i, p in corners do
		local q = corners[i % 4 + 1]
		local outward = (p + q) / 2 - center
		outward = vector.normalize(vector.create(outward.x, 0, outward.z))
		local part = strip(
			out,
			"surface",
			"verge",
			p - Y * 0.02,
			q - Y * 0.02,
			p + outward * VERGE - Y * VERGE_DROP,
			q + outward * VERGE - Y * VERGE_DROP,
			0.4
		)
		if part then
			part.surface = "grass"
		end
	end
end

local function addRailway(out: Out, net: RoadTypes.Network, ground: Ground.Ground, corridor: RoadTypes.Corridor)
	local alignment = corridor.alignment
	local step = 20
	local count = math.ceil(alignment.length / step)
	local hint = RoadSurface.newHint()
	for i = 1, count do
		local s0, s1 = (i - 1) / count * alignment.length, i / count * alignment.length
		local function at(s: number, u: number, y: number): vector
			local x, z = Alignment.point(alignment, s)
			local dx, dz = Alignment.forward(Alignment.state(alignment, s).heading)
			return vector.create(x - dz * u, RoadNetwork.corridorHeight(corridor, s) + y, z + dx * u)
		end
		if Ground.isTunnel(ground.plan, at(s0, 0, 0).x) then
			continue
		end
		local x0, x1 = at(s0 - step, 0, 0).x, at(s1 + step, 0, 0).x
		if Ground.isTunnel(ground.plan, x0) or Ground.isTunnel(ground.plan, x1) then
			-- Portal: two walls, a lintel and darkness behind them
			local outward = if at(s0, 0, 0).x < 0 then s0 else s1
			local along = vector.normalize(at(s1, 0, 0) - at(s0, 0, 0))
			for _, u in { -4.6, 4.6 } do
				local size = vector.create(3, 9, 2)
				table.insert(out, Primitives.newBox("barrier", "concrete_wall", at(outward, u, 2.5), size, along))
			end
			local lintel = vector.create(12, 2.4, 2)
			table.insert(out, Primitives.newBox("barrier", "concrete_wall", at(outward, 0, 7), lintel, along))
			local dark = vector.create(7, 8, 0.4)
			table.insert(out, Primitives.newBox("barrier", "tunnel", at(outward, 0, 2.5), dark, along))
		end
		-- The ballast stops at level crossings, the rails lie flush in the road there.
		local crossing = false
		for k = 0, 10 do
			local p = at(s0 + (s1 - s0) * k / 10, 0, 0)
			local y = RoadSurface.sample(net.field, p.x, p.y + 0.6, p.z, hint)
			crossing = crossing or (y ~= nil and math.abs(y - p.y) < 1.5)
		end
		if not crossing then
			local bed = strip(
				out,
				"surface",
				"ballast",
				at(s0, -2.4, -0.18),
				at(s1, -2.4, -0.18),
				at(s0, 2.4, -0.18),
				at(s1, 2.4, -0.18),
				0.6
			)
			if bed then
				bed.surface = "gravel"
			end
		end
		for _, u in { -0.5335, 0.5335 } do -- 1067 mm gauge
			local y = if crossing then 0.01 else 0
			strip(
				out,
				"marking",
				"rail",
				at(s0, u - 0.04, y),
				at(s1, u - 0.04, y),
				at(s0, u + 0.04, y),
				at(s1, u + 0.04, y),
				0.2
			)
		end
	end
end

function RoadParts.generate(net: RoadTypes.Network, ground: Ground.Ground): Out
	local out: Out = {}
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		local list = stations(road, edge.s0 + edge.trim0, edge.s1 - edge.trim1)
		local facets: { Facet } = {}
		for i = 1, #list - 1 do
			facets[i] = addPavement(out, road, ground, list[i], list[i + 1])
			addSide(out, road, ground, list[i], list[i + 1], -1)
			addSide(out, road, ground, list[i], list[i + 1], 1)
		end
		addPaint(out, net, edge, list, facets)
	end
	for _, node in net.nodes do
		addJunction(out, net, node)
	end
	for _, lot in net.plan.lots do
		addLot(out, net, lot)
	end
	for _, road in net.roads do
		for _, structure in road.structures do
			if structure.kind == "bridge" then
				addBridge(out, road, ground, structure)
			else
				addGallery(out, road, structure)
			end
		end
	end
	for _, corridor in net.corridors do
		if corridor.kind == "rail" then
			addRailway(out, net, ground, corridor)
		end
	end
	return out
end

return table.freeze(RoadParts)
