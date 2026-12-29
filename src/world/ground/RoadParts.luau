--!strict
--[[
	Everything solid and painted along the roads of a network, as primitives (pure, metres): pavement, junctions, lots,
	sidewalks, verges down to the terrain, bridges, the gallery on the pass, guard rails, paint, and the railway.

	Wheels do not feel these parts, they use the exact surface (RoadSurface.cast). Facets only have to look right and to
	carry the body of a car; they stay within TOLERANCE of the exact surface. A box cannot follow a twisted or strongly
	curved piece of road: where its edge would stand out from the next one by more than SEAM the piece is made of
	triangles that share their corners with the neighbours.
	Nothing but paint and pavement may lie on a road, a junction or a lot; tests/world_ground.spec.luau looks everywhere.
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
local SEAM = 0.012 -- m
local OVERLAP = 0.3 -- m
local LIP = 0.015 -- m a part may reach over the edge of the pavement
local JOINT = 0.01 -- m both halves of a road reach over the crown
local HIDDEN = 0.35 -- m of junction floor below a sidewalk
local PAVEMENT = 0.45 -- m thick
local LONGEST = 30 -- m
local PAINT = 0.015 -- m above the road
local KERB = 0.15 -- m
local DROP = 0.02 -- m, kerb in front of a driveway
local RAMP = 1.2 -- m, from there up to the full kerb
local SIDEWALK = 2.5 -- m, around junctions in the town
local VERGE, VERGE_DROP = 3, 1.2 -- m, ends safely below the terrain
local RAIL_GAP = 0.45 -- m from the paved edge to the guard rail
local RAIL_NEEDED = 2.4 -- m of drop within RAIL_LOOK that calls for a guard rail
local RAIL_LOOK = 12 -- m beside the edge
local BEND = 0.1 -- m the edge of the road may bend within one part of the verge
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

-- A piece of pavement: the plane through `point`, or two planes on both sides of the line from `point` along `fold`.
type Face = { point: vector, normal: vector, fold: vector?, other: vector? }
-- One interval between two stations; `right` is missing where one piece covers the whole width.
type Facet = { s1: number, left: Face?, right: Face? }

local function heightOn(face: Face, x: number, z: number): number
	local p, n = face.point, face.normal
	local dx, dz = x - p.x, z - p.z
	local fold, other = face.fold, face.other
	if fold and other and fold.x * dz - fold.z * dx < 0 then
		n = other
	end
	return p.y - (n.x * dx + n.z * dz) / n.y
end

local function upNormal(a: vector, b: vector, c: vector): vector
	local n = vector.normalize(vector.cross(b - a, c - a))
	return if n.y < 0 then -n else n
end

-- An outer edge of the pavement seen from above: a point on it and the horizontal unit vector away from the road.
type Rim = { at: vector, outward: vector }

local function newRim(a: vector, b: vector, inside: vector): Rim
	local d = vector.normalize(vector.create(b.x - a.x, 0, b.z - a.z))
	local outward = vector.create(-d.z, 0, d.x)
	return { at = a, outward = if vector.dot(inside - a, outward) > 0 then -outward else outward }
end

-- Does any of the points stick out of the pavement? Something would stand above the verge there and catch a car.
local function sticksOut(rims: { Rim }, points: { vector }): boolean
	for _, rim in rims do
		for _, p in points do
			if vector.dot(p - rim.at, rim.outward) > LIP then
				return true
			end
		end
	end
	return false
end

--[[
	Triangle p, q, corner (nearly a right angle at the corner) as one wedge that covers it and reaches at most OVERLAP
	past it, in its own plane and never over a rim; two exact wedges where that is not enough.
]]
local function addTriangle(
	out: Out,
	style: string,
	p: vector,
	q: vector,
	corner: vector,
	thickness: number,
	rims: { Rim }
)
	local normal = upNormal(p, q, corner)
	local best: Primitive? = nil
	local least = OVERLAP
	for _, ends in { { p, q }, { q, p } } do
		local along = ends[1] - corner
		local length = vector.magnitude(along)
		local back = along / length
		local d = ends[2] - corner
		local x = vector.dot(d, back)
		local up = d - back * x
		local height = vector.magnitude(up)
		up /= height
		local foot, reach = corner, math.abs(x)
		if x < 0 then
			foot += back * x
			length -= x
		elseif x < length / 2 then
			local grown = height / (1 - x / length)
			reach = grown - height
			height = grown
		else
			continue
		end
		if reach < least and not sticksOut(rims, { foot, foot + back * length, foot + up * height }) then
			least = reach
			-- Solid at the bottom (the side foot - ends[1]) and at the back; the right angle is at the foot
			best = (
				{
					shape = "wedge",
					group = "surface",
					style = style,
					position = foot + (back * length + up * height) / 2 - normal * (thickness / 2),
					right = vector.cross(up, -back),
					up = up,
					back = -back,
					size = vector.create(thickness, height, length),
				} :: any
			) :: Primitive
		end
	end
	if best then
		table.insert(out, best)
	else
		for _, part in Primitives.triangle(style, p, q, corner, thickness) do
			table.insert(out, part)
		end
	end
end

-- Pavement between the lateral positions ua (left) and ub (right), given at both stations.
local function addPanel(
	out: Out,
	road: RoadTypes.Road,
	s0: number,
	s1: number,
	ua: { number },
	ub: { number },
	thickness: number
): Face?
	local a0, a1 = surfaceAt(road, s0, ua[1]), surfaceAt(road, s1, ua[2])
	local b0, b1 = surfaceAt(road, s0, ub[1]), surfaceAt(road, s1, ub[2])
	local style, surface = road.class.style, surfaceId(road)
	local box = strip(out, "surface", style, a0, a1, b0, b1, thickness, surface)
	if not box then
		return nil
	end
	local face: Face = { point = box.position + box.up * (box.size.y / 2), normal = box.up }
	local l0, r0 = RoadSurface.widths(road.surface, s0)
	local rims: { Rim } = {}
	if ua[1] < 1e-3 - l0 then
		table.insert(rims, newRim(a0, a1, b0))
	end
	if ub[1] > r0 - 1e-3 then
		table.insert(rims, newRim(b0, b1, a0))
	end
	local worst = 0
	local x, z = box.right * (box.size.x / 2), box.back * (box.size.z / 2)
	if sticksOut(rims, { face.point - x - z, face.point - x + z, face.point + x - z, face.point + x + z }) then
		worst = math.huge
	end
	for _, p in { a0, a1, b0, b1 } do
		worst = math.max(worst, math.abs(heightOn(face, p.x, p.z) - p.y))
		-- A corner outside of the box leaves a crack
		local d = p - face.point
		if
			math.abs(vector.dot(d, box.back)) > box.size.z / 2 + 0.005
			or math.abs(vector.dot(d, box.right)) > box.size.x / 2 + 0.05
		then
			worst = math.huge
		end
	end
	-- The box is as long as its longer edge; at the shorter one it reaches into the neighbours.
	for _, edge in { { a0, a1 } :: { any }, { b0, b1 } :: { any } } do
		local first, last = edge[1] :: vector, edge[2] :: vector
		local spare = (box.size.z - vector.magnitude(last - first)) / 2
		if spare > 0.05 then
			local side = if first == a0 then ua else ub
			for _, p in { surfaceAt(road, s0 - spare, side[1]), surfaceAt(road, s1 + spare, side[2]) } do
				worst = math.max(worst, heightOn(face, p.x, p.z) - p.y)
			end
		end
	end
	if worst <= SEAM then
		return face
	end
	table.remove(out)
	-- Of the two ways to fold the piece the one closer to the road in the middle
	local middle = surfaceAt(road, (s0 + s1) / 2, (ua[1] + ua[2] + ub[1] + ub[2]) / 4).y
	local p, q, left, right = a0, b1, a1, b0
	if math.abs((a1.y + b0.y) / 2 - middle) < math.abs((a0.y + b1.y) / 2 - middle) then
		p, q, left, right = b0, a1, a0, b1
	end
	local first = #out + 1
	addTriangle(out, style, p, q, left, thickness, rims)
	addTriangle(out, style, p, q, right, thickness, rims)
	for i = first, #out do
		out[i].surface, out[i].smooth = surface, SMOOTH
	end
	local fold = q - p
	local d = right - p
	local one, two = upNormal(p, q, right), upNormal(p, q, left)
	if fold.x * d.z - fold.z * d.x < 0 then
		one, two = two, one
	end
	return { point = p, normal = one, fold = fold, other = two }
end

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
	-- Superelevated curves are flat across, a straight road has a crown.
	local share = l0 / (l0 + r0)
	local flat = math.abs(a0.y + (b0.y - a0.y) * share - c0.y) < 0.015
		and math.abs(a1.y + (b1.y - a1.y) * share - c1.y) < 0.015
	if flat then
		return { s1 = s1, left = addPanel(out, road, s0, s1, { -l0, -l1 }, { r0, r1 }, thickness) }
	end
	return {
		s1 = s1,
		left = addPanel(out, road, s0, s1, { -l0, -l1 }, { JOINT, JOINT }, thickness),
		right = addPanel(out, road, s0, s1, { -JOINT, -JOINT }, { r0, r1 }, thickness),
	}
end

-- Walls of bridges and galleries, guard rails. side = -1 left, 1 right.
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

-- A lowered stretch of a sidewalk: level with the road from `from` to `to`, ramps outside of that.
type Drop = { start: number, from: number, to: number, finish: number, deck: RoadTypes.Driveway }

local function deckHeight(deck: RoadTypes.Driveway, p: vector): number
	local across = deck.right - deck.left
	local n = vector.cross(across, deck.back)
	return deck.left.y - (n.x * (p.x - deck.left.x) + n.z * (p.z - deck.left.z)) / n.y
end

-- Seen from above, with `margin` around it
local function onDeck(deck: RoadTypes.Driveway, p: vector, margin: number): boolean
	local function share(axis: vector): (number, number)
		local size = math.sqrt(axis.x * axis.x + axis.z * axis.z)
		return ((p.x - deck.left.x) * axis.x + (p.z - deck.left.z) * axis.z) / size, size
	end
	local x, width = share(deck.right - deck.left)
	local z, depth = share(deck.back)
	return x > -margin and x < width + margin and z > -margin and z < depth + margin
end

-- Driveways behind the sidewalk of a road, in its direction
local function dropsOf(road: RoadTypes.Road, side: number, driveways: { RoadTypes.Driveway }): { Drop }
	local result: { Drop } = {}
	if road.class.sidewalk == 0 then
		return result
	end
	for _, deck in driveways do
		local middle = (deck.left + deck.right) / 2
		local s, distance = Alignment.nearest(road.alignment, middle.x, middle.z)
		local outward = rightAt(road, s) * side
		local center = surfaceAt(road, s, 0)
		local left, right = RoadSurface.widths(road.surface, s)
		local gap = distance - (if side < 0 then left else right) - road.class.sidewalk
		if
			math.abs(gap) < 0.4
			and vector.dot(middle - center, outward) > 0
			and vector.dot(vector.normalize(deck.back), outward) > 0.9
		then
			local a: number = Alignment.nearest(road.alignment, deck.left.x, deck.left.z)
			local b: number = Alignment.nearest(road.alignment, deck.right.x, deck.right.z)
			a, b = math.min(a, b), math.max(a, b)
			-- A narrow entrance needs its whole width, a wide one has room for the ramps
			local inside = if b - a > 4 * RAMP then RAMP else 0
			table.insert(result, {
				start = a - RAMP + inside,
				from = a + inside,
				to = b - inside,
				finish = b + RAMP - inside,
				deck = deck,
			})
		end
	end
	table.sort(result, function(p: Drop, q: Drop): boolean
		return p.from < q.from
	end)
	for i = 2, #result do
		local p: Drop, q: Drop = result[i - 1], result[i]
		if q.start < p.finish then
			local between = (p.to + q.from) / 2
			p.finish, q.start = between, between
		end
	end
	return result
end

-- Sidewalk between the kerb a0-a1 and the rear edge b0-b1; a ramp is twisted and gets folded.
local function addSidewalk(out: Out, a0: vector, a1: vector, b0: vector, b1: vector)
	local box = strip(out, "surface", "sidewalk", a0, a1, b0, b1, 0.5)
	if not box then
		return
	end
	local top = box.position + box.up * (box.size.y / 2)
	local worst = 0
	for _, p in { a0, a1, b0, b1 } do
		worst = math.max(worst, math.abs(vector.dot(p - top, box.up)))
	end
	if worst > 0.006 then
		table.remove(out)
		local rims = { newRim(a0, a1, b0) }
		-- From the low end at the road to the far end at the back
		if a0.y > a1.y then
			addTriangle(out, "sidewalk", a1, b0, a0, 0.5, rims)
			addTriangle(out, "sidewalk", a1, b0, b1, 0.5, rims)
		else
			addTriangle(out, "sidewalk", a0, b1, a1, 0.5, rims)
			addTriangle(out, "sidewalk", a0, b1, b0, 0.5, rims)
		end
	end
end

--[[
	Sidewalk and verge along one side of an edge. They follow the edge of the road, not the joints of the pavement, so a
	straight piece needs one part. In front of a driveway the sidewalk falls from the driveway to a kerb of DROP.
]]
local function addBorder(out: Out, road: RoadTypes.Road, list: { number }, side: number, drops: { Drop })
	local first, last = list[1], list[#list]
	local function edge(s: number): (vector, vector)
		local left, right = RoadSurface.widths(road.surface, s)
		return surfaceAt(road, s, if side < 0 then -left else right), rightAt(road, s) * side
	end
	local stops = { first, last }
	local function stop(s: number)
		if s > first + 0.05 and s < last - 0.05 then
			table.insert(stops, s)
		end
	end
	for _, drop in drops do
		stop(drop.start)
		stop(drop.from)
		stop(drop.to)
		stop(drop.finish)
	end
	for _, structure in road.structures do
		stop(structure.from)
		stop(structure.to)
	end
	table.sort(stops)
	local walk = road.class.sidewalk
	-- Can one part follow the edge? Second result: how far the edge bends away from it, towards the road.
	local function straight(a: number, b: number, bend: number): (boolean, number)
		local p, q = edge(a), edge(b)
		local d = q - p
		local flat = vector.normalize(vector.create(d.x, 0, d.z))
		local steps = math.max(4, math.ceil((b - a) / 1.5))
		local inward = 0
		local outward = 0
		local away = select(2, edge(a))
		away = if away.x * -flat.z + away.z * flat.x > 0
			then vector.create(-flat.z, 0, flat.x)
			else vector.create(flat.z, 0, -flat.x)
		for i = 1, steps - 1 do
			local m = edge(a + (b - a) * i / steps) - p
			local along = (m.x * flat.x + m.z * flat.z) / math.sqrt(d.x * d.x + d.z * d.z)
			local aside = m.x * away.x + m.z * away.z
			inward = math.max(inward, -aside)
			outward = math.max(outward, aside)
			local width: number = inward + outward
			if width > bend or math.abs(m.y - d.y * along) > (if bend > BEND then 0.03 else 0.012) then
				return false, 0
			end
		end
		return true, inward
	end
	local function piece(style: string, a: vector, b: vector, c: vector, d: vector, thickness: number): Primitive?
		if side < 0 then
			a, b, c, d = c, d, a, b
		end
		return strip(out, "surface", style, a, b, c, d, thickness)
	end
	-- Visits pieces of the border that are straight enough, cut at drops and structures
	local function along(
		bend: number,
		visit: (s0: number, s1: number, inward: number, drop: Drop?, open: boolean) -> ()
	)
		local i, s1 = 1, first
		while i < #stops do
			local s0 = s1
			local size = math.min(stops[i + 1] - s0, LONGEST)
			while size > 1 and not straight(s0, s0 + size, bend) do
				size *= 0.9
			end
			s1 = s0 + size
			if stops[i + 1] - s1 < 0.3 then
				i += 1
				s1 = stops[i]
			end
			local structure = structureAt(road, (s0 + s1) / 2)
			if structure or s1 - s0 < 0.02 then
				continue
			end
			local lowered: Drop? = nil
			local middle = (s0 + s1) / 2
			for _, drop in drops do
				if middle > drop.start and middle < drop.finish then
					lowered = drop
				end
			end
			local _, inward = straight(s0, s1, math.huge)
			visit(s0, s1, inward, lowered, lowered ~= nil and middle > lowered.from and middle < lowered.to)
		end
	end
	if walk == 0 then
		along(BEND, function(s0, s1, inward)
			local p0, o0 = edge(s0)
			local p1, o1 = edge(s1)
			-- Begins below the pavement, so that no gap opens in a curve
			inward += 0.01
			local verge = piece(
				"verge",
				p0 - o0 * inward - Y * 0.02,
				p1 - o1 * inward - Y * 0.02,
				p0 + o0 * VERGE - Y * VERGE_DROP,
				p1 + o1 * VERGE - Y * VERGE_DROP,
				0.5
			)
			if verge then
				verge.surface = "grass"
			end
		end)
		return
	end
	along(0.04, function(s0, s1, _, lowered)
		local p0, o0 = edge(s0)
		local p1, o1 = edge(s1)
		local r0, r1 = p0 + o0 * walk, p1 + o1 * walk
		-- No gap between road and kerb where the road bends: neither of them follows it exactly. The same everywhere, so
		-- that the faces of the kerb meet: an end that stands out would stop a car that slides along it.
		p0, p1 = p0 - o0 * 0.05, p1 - o1 * 0.05
		if lowered then
			-- The front edge of the driveway is straight, the road need not be: end below it
			r0, r1 = r0 + o0 * 0.3, r1 + o1 * 0.3
			local drop: Drop = lowered
			local function heights(s: number, p: vector, r: vector): (vector, vector)
				local share = if s < drop.from
					then (s - drop.start) / math.max(drop.from - drop.start, 0.01)
					elseif s > drop.to then (drop.finish - s) / math.max(drop.finish - drop.to, 0.01)
					else 1
				share = math.clamp(share, 0, 1)
				local rear = deckHeight(drop.deck, r) - 0.01 - p.y
				return p + Y * (KERB + (DROP - KERB) * share), r + Y * (KERB + 0.03 + (rear - KERB - 0.03) * share)
			end
			local a0, b0 = heights(s0, p0, r0)
			local a1, b1 = heights(s1, p1, r1)
			addSidewalk(out, a0, a1, b0, b1)
		else
			piece("sidewalk", p0 + Y * KERB, p1 + Y * KERB, r0 + Y * (KERB + 0.03), r1 + Y * (KERB + 0.03), 0.5)
		end
	end)
	-- Grass bank behind the sidewalk, except where a driveway lies
	along(3 * BEND, function(s0, s1, inward, _, open)
		if open then
			return
		end
		local p0, o0 = edge(s0)
		local p1, o1 = edge(s1)
		inward += 0.01
		local bank = piece(
			"sidewalk",
			p0 + o0 * (walk - inward) + Y * (KERB - 0.01),
			p1 + o1 * (walk - inward) + Y * (KERB - 0.01),
			p0 + o0 * (walk + VERGE) - Y * VERGE_DROP,
			p1 + o1 * (walk + VERGE) - Y * VERGE_DROP,
			0.5
		)
		if bank then
			bank.surface = "grass"
		end
	end)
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
			for _, face in { below or other, other or below } do
				rise = math.max(rise, heightOn(face, p.x, p.z) - p.y)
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

-- Height of a road, junction or lot at a point, if there is one near this height.
local function floorAt(net: RoadTypes.Network, p: vector): number?
	local y = RoadSurface.sample(net.field, p.x, p.y + 1.5, p.z, RoadSurface.newHint())
	return if y and math.abs(y - p.y) < 2 then y else nil
end

local function within(outline: { vector }, p: vector): boolean
	local result = false
	local a = outline[#outline]
	for _, b in outline do
		if (a.z > p.z) ~= (b.z > p.z) and p.x < (b.x - a.x) * (p.z - a.z) / (b.z - a.z) + a.x then
			result = not result
		end
		a = b
	end
	return result
end

-- Without every other point of the kerb arcs: the floor then reaches a little below the sidewalk. Not at driveways,
-- where the sidewalk is no higher than the floor.
local function coarse(outline: { vector }, driveways: { RoadTypes.Driveway }): { vector }
	local result: { vector } = {}
	local n = #outline
	local dropped = false
	for i, p in outline do
		local before, after = outline[(i - 2) % n + 1], outline[i % n + 1]
		local d = after - before
		local length = math.sqrt(d.x * d.x + d.z * d.z)
		-- Distance of the point from the straight line between its neighbours, positive if the line lies outside
		local off = if length > 0 then (d.x * (p.z - before.z) - d.z * (p.x - before.x)) / length else 0
		dropped = not dropped and i > 1 and off > 0.005 and off < HIDDEN
		for _, deck in driveways do
			dropped = dropped and not onDeck(deck, p, SIDEWALK + VERGE)
		end
		if not dropped then
			table.insert(result, p)
		end
	end
	return result
end

-- Where a road ends at an obtuse angle, its outer corner lies beside the junction floor: pave it.
local function addRoadEnd(out: Out, net: RoadTypes.Network, node: RoadTypes.Node, arm: RoadTypes.Arm)
	local edge = net.edges[arm.edge]
	local road = net.roads[edge.road]
	local s0 = if arm.atStart then edge.s0 else edge.s1 - arm.trim
	local s1 = s0 + arm.trim
	for _, side in { -1, 1 } do
		local from, to, depth = math.huge, -math.huge, 0
		for k = 0, math.ceil(arm.trim * 2) do
			local s = math.min(s0 + k / 2, s1)
			local left, right = RoadSurface.widths(road.surface, s)
			local limit = if side < 0 then left else right
			for inset = 0.1, limit, 0.1 do
				if within(node.outline, surfaceAt(road, s, side * (limit - inset))) then
					break
				end
				from, to, depth = math.min(from, s), math.max(to, s), math.max(depth, inset)
			end
		end
		if to > from then
			from, to, depth = math.max(from - 0.5, s0), math.min(to + 0.5, s1), depth + 0.2
			local l0, r0 = RoadSurface.widths(road.surface, from)
			local l1, r1 = RoadSurface.widths(road.surface, to)
			local outer = if side < 0 then { -l0, -l1 } else { r0, r1 }
			local inner = { outer[1] - side * depth, outer[2] - side * depth }
			local first = #out + 1
			if side < 0 then
				addPanel(out, road, from, to, outer, inner, PAVEMENT)
			else
				addPanel(out, road, from, to, inner, outer, PAVEMENT)
			end
			for i = first, #out do
				out[i].position -= Y * 0.004 -- just below the floor it overlaps
			end
			addBorder(out, road, { from, to }, side, {})
		end
	end
end

local function addJunction(out: Out, net: RoadTypes.Network, node: RoadTypes.Node, driveways: { RoadTypes.Driveway })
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
	for _, arm in node.arms do
		addRoadEnd(out, net, node, arm)
	end
	local floor = if town then coarse(node.outline, driveways) else node.outline
	for i, a in floor do
		local b = floor[i % #floor + 1]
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
	end
	-- The rim beside the floor, in order
	type Piece =
		{ p: vector, q: vector, outward: vector, reach: number, deck: number?, ends: { number? }, arc: boolean }
	local pieces: { Piece } = {}
	for i, a in node.outline do
		local b = node.outline[i % n + 1]
		local c = node.outline[(i + 1) % n + 1]
		-- Is the next piece part of the same kerb arc?
		local bend = vector.cross(vector.normalize(b - a), vector.normalize(c - b)).y
		local arc = math.abs(bend) > 0.02 and math.abs(bend) < 0.6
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
			-- How far the strip beside the kerb may reach from a point of the outline before it meets other pavement
			local function room(p: vector): number
				for distance = 0.1, SIDEWALK + VERGE, 0.25 do
					if floorAt(net, p + outward * distance) then
						return distance - 0.1
					end
				end
				return SIDEWALK + VERGE
			end
			local reaching: { RoadTypes.Driveway } = {}
			for _, deck in driveways do
				if vector.magnitude((deck.left + deck.right + deck.back) / 2 - middle - node.position) < 40 then
					table.insert(reaching, deck)
				end
			end
			-- Height over the road of a driveway behind the sidewalk between two points, or below its verge
			-- lowest, and where it begins
			local function drivewayAt(p: vector, q: vector): (number?, number?)
				local lowest: number? = nil
				local front: number? = nil
				local nearest = math.huge
				for _, deck in reaching do
					local into = vector.normalize(vector.create(deck.back.x, 0, deck.back.z))
					for k = 0, 4 do
						local from = p + (q - p) * (k / 4)
						for distance = 0, SIDEWALK + VERGE, 0.25 do
							local at = from + outward * distance
							local ahead = from + into * distance
							-- The verge soon falls below the driveway
							local usual = if distance < SIDEWALK
								then KERB + 0.03
								else KERB - (distance - SIDEWALK) * (KERB + VERGE_DROP) / VERGE
							local walk = distance <= SIDEWALK + 0.3
							if onDeck(deck, at, 0.05) then
								local y = deckHeight(deck, at) - (p.y + q.y) / 2
								if walk and distance < nearest then
									nearest, front = distance, y
								end
								if walk or usual > y - 0.01 then
									lowest = math.min(lowest or y, y)
								end
							elseif walk and onDeck(deck, ahead, 0.05) then
								local y = deckHeight(deck, ahead) - (p.y + q.y) / 2
								if distance < nearest then
									nearest, front = distance, y
								end
								lowest = math.min(lowest or y, y)
							end
						end
					end
				end
				return lowest, front
			end
			local crossed = drivewayAt(a, b) ~= nil
			local count = math.max(1, math.ceil(vector.magnitude(d) / 1.3))
			local free: { number } = {}
			local whole = true
			for k = 0, 2 * count do
				-- Not in the corner itself: the pavement of the next arm begins there
				free[k] = room(a + d * math.clamp(k / (2 * count), 0.02, 0.98))
				whole = whole and free[k] >= SIDEWALK + VERGE
			end
			if whole and not crossed then
				count = 1
			end
			for k = 0, count - 1 do
				local p, q = a + d * (k / count), a + d * ((k + 1) / count)
				local deck = if crossed and town then drivewayAt(p, q) else nil
				table.insert(pieces, {
					p = p,
					q = q,
					outward = outward,
					reach = if whole then SIDEWALK + VERGE else math.min(free[2 * k], free[2 * k + 1], free[2 * k + 2]),
					deck = deck,
					-- A driveway may slope along the road
					ends = if deck
						then { select(2, drivewayAt(p, p)) or deck, select(2, drivewayAt(q, q)) or deck }
						else {},
					arc = arc,
				})
			end
		end
	end
	local skipped = false
	for i, piece in pieces do
		local p, q, outward, reach = piece.p, piece.q, piece.outward, piece.reach
		local function ring(kind: string, from: number, to: number, y0: number, y1: number, wider: number)
			if to > reach then
				y1 = y0 + (y1 - y0) * (reach - from) / (to - from)
				to = reach
			end
			if to - from < 0.1 then
				return
			end
			local more = (q - p) * wider
			local part = strip(
				out,
				"surface",
				kind,
				p - more + outward * from + Y * y0,
				q + more + outward * from + Y * y0,
				p - more + outward * to + Y * y1,
				q + more + outward * to + Y * y1,
				0.4
			)
			if part and kind == "verge" then
				part.surface = "grass"
			end
		end
		if not town then
			ring("verge", 0, VERGE, -0.02, -VERGE_DROP, 0)
			continue
		end
		local deck = piece.deck
		-- A neighbour that is lowered makes this piece a ramp
		local function neighbour(offset: number, at: vector): number?
			local other = pieces[(i - 1 + offset) % #pieces + 1]
			local near = vector.magnitude((if offset < 0 then other.q else other.p) - at) < 0.05
			return if near then other.ends[if offset < 0 then 2 else 1] else nil
		end
		local function heights(level: number?): (number, number)
			if level then
				-- No kerb in front of a driveway and nothing on it
				return if level > 2 * DROP then DROP else -0.005, level - 0.01
			end
			return KERB, KERB + 0.03
		end
		local wide = math.min(reach, SIDEWALK)
		if wide > 0.1 then
			local y0, z0 = heights(piece.ends[1] or neighbour(-1, p))
			local y1, z1 = heights(piece.ends[2] or neighbour(1, q))
			local share = wide / SIDEWALK
			local rear = outward * wide
			addSidewalk(
				out,
				p + Y * y0,
				q + Y * y1,
				p + rear + Y * (y0 + (z0 - y0) * share),
				q + rear + Y * (y1 + (z1 - y1) * share)
			)
		end
		local whole = reach >= SIDEWALK + VERGE and not deck
		if deck then
			ring("verge", SIDEWALK, SIDEWALK + VERGE, math.min(deck - 0.03, KERB), -VERGE_DROP, 0)
		elseif not whole then
			ring("verge", SIDEWALK, SIDEWALK + VERGE, KERB, -VERGE_DROP, 0)
		elseif not skipped then
			-- Behind the sidewalk of a corner the verges of the arc overlap: every other one is enough
			ring("verge", SIDEWALK, SIDEWALK + VERGE, KERB - 0.03, -VERGE_DROP, if piece.arc then 0.3 else 0)
		end
		skipped = whole and piece.arc and not skipped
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

-- `driveways`: where cars leave the road over the sidewalk, see Town.driveways. Without them every kerb has full height.
function RoadParts.generate(net: RoadTypes.Network, ground: Ground.Ground, driveways: { RoadTypes.Driveway }?): Out
	local out: Out = {}
	local decks: { RoadTypes.Driveway } = driveways or {}
	local drops: { [string]: { { Drop } } } = {}
	for _, road in net.roads do
		drops[road.id] = { dropsOf(road, -1, decks), dropsOf(road, 1, decks) }
	end
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		local list = stations(road, edge.s0 + edge.trim0, edge.s1 - edge.trim1)
		local facets: { Facet } = {}
		for i = 1, #list - 1 do
			facets[i] = addPavement(out, road, ground, list[i], list[i + 1])
			addSide(out, road, ground, list[i], list[i + 1], -1)
			addSide(out, road, ground, list[i], list[i + 1], 1)
		end
		addBorder(out, road, list, -1, drops[road.id][1])
		addBorder(out, road, list, 1, drops[road.id][2])
		addPaint(out, net, edge, list, facets)
	end
	for _, node in net.nodes do
		addJunction(out, net, node, decks)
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
