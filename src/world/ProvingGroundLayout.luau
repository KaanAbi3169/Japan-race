--!strict
--[[
	Proving ground "Ashigawa Test Centre" as data. SI units, same frame as the simulation
	(+X right, +Y up, -Z forward). `generate()` is pure and deterministic: the server turns the
	primitives into parts, the client uses the same analytic surfaces for its wheel contacts.
]]
local PhysicsTypes = require("../physics/Types")
local Primitives = require("./Primitives")
local Profile = require("./Profile")
local Track = require("./Track")

type SurfaceId = PhysicsTypes.SurfaceId
type Primitive = Primitives.Primitive

local Layout = {}

export type Rect = { x0: number, x1: number, z0: number, z1: number }

export type Element = {
	id: string,
	kind: "pad" | "strip",
	rect: Rect,
	style: string,
	surface: SurfaceId,
	water: number?,
	profile: Profile.Profile?, -- strips start at z1 and run towards -Z
	facet: number?, -- m, tessellation length of the profile
	fill: boolean?, -- embankment below raised parts
}

export type Station = { id: string, position: vector, heading: number }

export type SurfacePoint = { position: vector, normal: vector }

export type Layout = {
	track: Track.Track,
	elements: { Element },
	stations: { Station },
	primitives: { Primitive },
	elementById: { [string]: Element },
	bounds: number, -- half extent, m
}

local QUARTER_MILE = 402.336
local GRASS_LEVEL = -0.03
local SLAB = 0.4
local MARK = 0.004 -- thickness visible above the road

Layout.OVAL = {
	id = "oval",
	width = 14,
	straight = 900,
	radius = 250,
	transition = 200,
	bank = math.rad(28),
}
Layout.QUARTER_MILE = QUARTER_MILE
Layout.DRAG_START_Z = 300
Layout.BRAKE_START_Z = 60
Layout.SKIDPAD = { center = vector.create(60, 0, 100), radius = 50 }

local APRON_Z0, APRON_Z1 = 330, 390

local function rect(x0: number, x1: number, z0: number, z1: number): Rect
	return { x0 = x0, x1 = x1, z0 = z0, z1 = z1 }
end

local function buildElements(innerEdge: number): { Element }
	local function hill(id: string, x: number, grade: number, curve: number): Element
		return {
			id = id,
			kind = "strip",
			rect = rect(x, x + 12, APRON_Z0 - 290, APRON_Z0),
			style = "asphalt",
			surface = "asphalt",
			profile = Profile.hill(290, 20, grade, 5, curve),
			facet = 2,
			fill = true,
		}
	end
	return {
		-- The apron joins every test lane and both oval straights.
		{
			id = "apron",
			kind = "pad",
			rect = rect(-innerEdge, innerEdge, APRON_Z0, APRON_Z1),
			style = "asphalt",
			surface = "asphalt",
		},
		{
			id = "dragstrip",
			kind = "pad",
			rect = rect(-228, -212, -500, APRON_Z0),
			style = "asphalt_new",
			surface = "asphalt",
		},
		{
			id = "brake_lane",
			kind = "pad",
			rect = rect(-190, -176, -300, APRON_Z0),
			style = "asphalt_new",
			surface = "asphalt",
		},
		{
			id = "slalom",
			kind = "pad",
			rect = rect(-150, -126, -70, APRON_Z0),
			style = "asphalt",
			surface = "asphalt",
		},
		hill("slope_5", -100, 0.05, 20),
		hill("slope_10", -86, 0.10, 20),
		hill("slope_20", -72, 0.20, 16),
		{
			id = "rough_road",
			kind = "strip",
			rect = rect(-40, -28, 130, APRON_Z0),
			style = "asphalt_worn",
			surface = "asphalt",
			facet = 0.5,
			profile = Profile.new(200, nil, {
				{ from = 15, to = 65, amplitude = 0.02, wavelength = 2.5, fade = 5 }, -- washboard
				{ from = 80, to = 180, amplitude = 0.08, wavelength = 10, fade = 10 }, -- body heave
			}),
		},
		{
			id = "gravel",
			kind = "pad",
			rect = rect(0, 20, 210, APRON_Z0),
			style = "gravel",
			surface = "gravel",
		},
		{ id = "snow", kind = "pad", rect = rect(24, 44, 210, APRON_Z0), style = "snow", surface = "snow" },
		{ id = "ice", kind = "pad", rect = rect(48, 68, 210, APRON_Z0), style = "ice", surface = "ice" },
		{
			id = "wet",
			kind = "pad",
			rect = rect(72, 92, 210, APRON_Z0),
			style = "asphalt_wet",
			surface = "asphalt",
			water = 1.5,
		},
		{
			id = "skidpad_road",
			kind = "pad",
			rect = rect(100, 110, 165, APRON_Z0),
			style = "asphalt",
			surface = "asphalt",
		},
		{
			id = "skidpad",
			kind = "pad",
			rect = rect(-5, 125, 35, 165),
			style = "asphalt_new",
			surface = "asphalt",
		},
		{
			id = "crash_lane",
			kind = "pad",
			rect = rect(140, 160, 130, APRON_Z0),
			style = "concrete",
			surface = "concrete",
		},
		{
			id = "rollover",
			kind = "pad",
			rect = rect(180, 210, 210, APRON_Z0),
			style = "concrete",
			surface = "concrete",
		},
	}
end

-- Analytic height and normal of a strip at world z.
local function stripPoint(element: Element, x: number, z: number): SurfacePoint
	local height, grade = Profile.at(element.profile :: Profile.Profile, element.rect.z1 - z)
	-- Travelling towards -Z: dy/dz = -grade
	return { position = vector.create(x, height, z), normal = vector.normalize(vector.create(0, 1, grade)) }
end

--[[
	Exact surface point near `position` on the smooth surface `id`, or nil when the point has
	left that surface. The facets of the built parts only approximate this.
]]
function Layout.smoothPoint(layout: Layout, id: string, hint: number, position: vector): (SurfacePoint?, number)
	if id == layout.track.id then
		local s, u = Track.locate(layout.track, position, hint)
		if u < 0 or u > layout.track.width then
			return nil, s
		end
		return { position = Track.point(layout.track, s, u), normal = Track.normal(layout.track, s, u) }, s
	end
	local element = layout.elementById[id]
	if element and element.profile then
		local r = element.rect
		if position.x < r.x0 or position.x > r.x1 or position.z < r.z0 or position.z > r.z1 then
			return nil, hint
		end
		return stripPoint(element, position.x, position.z), hint
	end
	return nil, hint
end

--[[
	Intersection of a ray with the smooth surface, given a nearby hit on its facets.
	Returns distance and normal.
]]
function Layout.refine(
	layout: Layout,
	id: string,
	hint: number,
	origin: vector,
	direction: vector,
	distance: number
): (number?, vector?, number)
	local normal: vector? = nil
	for _ = 1, 2 do
		local point, newHint = Layout.smoothPoint(layout, id, hint, origin + direction * distance)
		hint = newHint
		if not point then
			return nil, nil, hint
		end
		local n = point.normal
		normal = n
		local along = vector.dot(direction, n)
		if math.abs(along) < 0.05 then
			return nil, nil, hint
		end
		distance = vector.dot(point.position - origin, n) / along
	end
	return distance, normal, hint
end

-- Outer guard rail: visible beam and posts, plus a thick invisible collider so that fast cars
-- cannot tunnel through it, and a wall that closes the embankment.
local function addBarrier(track: Track.Track, out: { Primitive })
	local width = track.width
	local s = 0
	for index, segment in track.segments do
		local previous = track.segments[if index > 1 then index - 1 else #track.segments]
		local straight = segment.curvature == 0 and previous.curvature == 0
		local count = math.ceil(segment.length / if straight then 300 else 8)
		local h = segment.length / count
		for i = 1, count do
			local s0 = s + (i - 1) * h
			local s1 = if index == #track.segments and i == count then track.length - 1e-6 else s0 + h
			local p0, p1 = Track.point(track, s0, width), Track.point(track, s1, width)
			local up = Track.normal(track, (s0 + s1) / 2, width)
			local edge = (p0 + p1) / 2
			local forward = vector.normalize(p1 - p0)
			local outward = vector.normalize(vector.cross(forward, up))
			local length = vector.magnitude(p1 - p0) + 0.05
			local function add(style: string, height: number, across: number, size: vector)
				local position = edge + up * height + outward * across
				table.insert(out, Primitives.newBox("barrier", style, position, size, forward, up))
			end
			add("rail", 0.62, 0.25, vector.create(0.1, 0.34, length))
			add("barrier_collider", 0.9, 0.7, vector.create(1, 2.2, length))
			if edge.y > 0.5 then
				local top = edge.y - 0.1
				table.insert(
					out,
					Primitives.newBox(
						"barrier",
						"concrete_wall",
						vector.create(edge.x, (top + GRASS_LEVEL) / 2, edge.z) + outward * 0.1,
						vector.create(0.3, top - GRASS_LEVEL, length),
						forward
					)
				)
			end
		end
		s += segment.length
	end
	local posts = math.floor(track.length / 12)
	for i = 0, posts - 1 do
		local at = i * track.length / posts
		local up = Track.normal(track, at, width)
		local heading = Track.state(track, at)
		local position = Track.point(track, at, width) + up * 0.35 + Track.right(heading) * 0.36
		table.insert(
			out,
			Primitives.newBox(
				"barrier",
				"rail_post",
				position,
				vector.create(0.12, 0.9, 0.12),
				Track.forward(heading),
				up
			)
		)
	end
end

local function addOval(track: Track.Track, out: { Primitive })
	local width = track.width
	local function add(p: Primitive)
		table.insert(out, p)
	end
	local s = 0
	for index, segment in track.segments do
		local previous = track.segments[if index > 1 then index - 1 else #track.segments]
		local straight = segment.curvature == 0 and previous.curvature == 0
		local constant = segment.curvature == previous.curvature and segment.bank == previous.bank
		local count = if straight then math.ceil(segment.length / 300) else math.ceil(segment.length / 4)
		local h = segment.length / count
		for i = 1, count do
			local s0 = s + (i - 1) * h
			local s1 = if index == #track.segments and i == count then track.length - 1e-6 else s0 + h
			local mid = (s0 + s1) / 2
			local surfaceParts: { Primitive } = {}
			local p00, p10 = Track.point(track, s0, 0), Track.point(track, s1, 0)
			local p01, p11 = Track.point(track, s0, width), Track.point(track, s1, width)
			if constant then
				-- Planar trapezoid. A box as long as the outer edge covers it; its surplus at the
				-- inner edge dives below the neighbours because a banked turn is concave.
				local forward = vector.normalize(p10 - p00)
				local outward = vector.normalize((p01 + p11) - (p00 + p10))
				surfaceParts[1] = Primitives.slab(
					"surface",
					"asphalt",
					(p00 + p01 + p10 + p11) / 4,
					vector.magnitude((p01 + p11) - (p00 + p10)) / 2,
					SLAB,
					math.max(vector.magnitude(p11 - p01), vector.magnitude(p10 - p00)),
					forward,
					vector.normalize(vector.cross(outward, forward))
				)
			else
				local strips = 2
				for j = 1, strips do
					local u0, u1 = width * (j - 1) / strips, width * j / strips
					local a, b = Track.point(track, s0, u0), Track.point(track, s0, u1)
					local c, d = Track.point(track, s1, u0), Track.point(track, s1, u1)
					for _, p in Primitives.triangle("asphalt", a, b, c, SLAB) do
						table.insert(surfaceParts, p)
					end
					for _, p in Primitives.triangle("asphalt", b, d, c, SLAB) do
						table.insert(surfaceParts, p)
					end
				end
			end
			for _, p in surfaceParts do
				p.surface = "asphalt"
				p.smooth = { id = track.id, hint = mid }
				add(p)
			end

			-- Inner edge line and red/white kerb along the turns.
			local chord = vector.magnitude(p10 - p00)
			local heading = Track.state(track, mid)
			local normal = Track.normal(track, mid, 0.3)
			local forward = Track.forward(heading)
			add(
				Primitives.slab(
					"marking",
					"line_white",
					Track.point(track, mid, 0.3) + normal * MARK * 2,
					0.15,
					0.03,
					chord,
					forward,
					normal
				)
			)
			if not straight then
				local kerb = Primitives.slab(
					"surface",
					if i % 2 == 0 then "kerb_red" else "kerb_white",
					(p00 + p10) / 2 - Track.right(heading) * 0.4,
					0.8,
					0.3,
					chord,
					forward
				)
				kerb.surface = "concrete"
				add(kerb)
			end
		end
		s += segment.length
	end

	-- Two dashed lane lines, 4 m every 16 m.
	local dashes = math.floor(track.length / 16)
	for lane = 1, 2 do
		local u = width * lane / 3
		for i = 0, dashes - 1 do
			local at = i * track.length / dashes + 2
			local normal = Track.normal(track, at, u)
			add(
				Primitives.slab(
					"marking",
					"line_white",
					Track.point(track, at, u) + normal * MARK * 2,
					0.12,
					0.03,
					4,
					Track.forward((Track.state(track, at))),
					normal
				)
			)
		end
	end
end

local function addElement(element: Element, out: { Primitive })
	local r = element.rect
	local width, cx = r.x1 - r.x0, (r.x0 + r.x1) / 2
	if element.kind == "pad" then
		-- Parts are limited to 2048 studs (573 m) per axis.
		local count = math.ceil((r.z1 - r.z0) / 400)
		local columns = math.ceil(width / 400)
		local h, w = (r.z1 - r.z0) / count, width / columns
		for column = 1, columns do
			for i = 1, count do
				local p = Primitives.slab(
					"surface",
					element.style,
					vector.create(r.x0 + (column - 0.5) * w, 0, r.z0 + (i - 0.5) * h),
					w,
					SLAB,
					h
				)
				p.surface = element.surface
				p.water = element.water
				table.insert(out, p)
			end
		end
		return
	end
	local length = r.z1 - r.z0
	local count = math.ceil(length / (element.facet or 2))
	local h = length / count
	for i = 1, count do
		local za, zb = r.z1 - (i - 1) * h, r.z1 - i * h
		local a, b = stripPoint(element, cx, za).position, stripPoint(element, cx, zb).position
		local forward = vector.normalize(b - a)
		local p = Primitives.slab(
			"surface",
			element.style,
			(a + b) / 2,
			width,
			SLAB,
			vector.magnitude(b - a),
			forward,
			vector.normalize(vector.cross(vector.create(1, 0, 0), forward))
		)
		p.surface = element.surface
		p.smooth = { id = element.id, hint = 0 }
		table.insert(out, p)
		local top = math.min(a.y, b.y) - 0.1
		if element.fill and top > 0.2 then
			table.insert(
				out,
				Primitives.newBox(
					"barrier",
					"embankment",
					vector.create(cx, (top + GRASS_LEVEL) / 2, (za + zb) / 2),
					vector.create(width, top - GRASS_LEVEL, h)
				)
			)
		end
	end
end

local function flatLine(out: { Primitive }, style: string, x: number, z: number, width: number, length: number)
	local count = math.ceil(length / 400)
	local h = length / count
	for i = 1, count do
		local at = vector.create(x, MARK, z - length / 2 + (i - 0.5) * h)
		table.insert(out, Primitives.slab("marking", style, at, width, 0.03, h))
	end
end

local function sign(out: { Primitive }, text: string, x: number, z: number, big: boolean?)
	local w, h, y = 1.6, 0.8, 1.6
	if big then
		w, h, y = 6, 1.6, 3.2
	end
	local board = Primitives.newBox("prop", "sign", vector.create(x, y, z), vector.create(w, h, 0.12))
	board.text = text
	table.insert(out, board)
	for side = -1, 1, 2 do
		table.insert(
			out,
			Primitives.newBox(
				"prop",
				"pole",
				vector.create(x + side * w * 0.4, (y - h / 2) / 2, z),
				vector.create(0.1, y - h / 2, 0.1)
			)
		)
	end
end

local function addFurniture(layout: Layout, out: { Primitive })
	local by = layout.elementById
	local function edges(id: string)
		local r = by[id].rect
		for _, x in { r.x0 + 0.3, r.x1 - 0.3 } do
			flatLine(out, "line_white", x, (r.z0 + r.z1) / 2, 0.15, r.z1 - r.z0)
		end
	end
	for _, id in { "dragstrip", "brake_lane", "slalom", "crash_lane", "wet" } do
		edges(id)
	end
	local function across(id: string, z: number, style: string, width: number)
		local r = by[id].rect
		flatLine(out, style, (r.x0 + r.x1) / 2, z, r.x1 - r.x0 - 0.6, width)
	end

	-- Dragstrip: start, 100 m boards, quarter mile
	local drag = by.dragstrip.rect
	local dragX = (drag.x0 + drag.x1) / 2
	for z = drag.z0 + 6, Layout.DRAG_START_Z - 6, 12 do
		flatLine(out, "line_white", dragX, z, 0.12, 4)
	end
	across("dragstrip", Layout.DRAG_START_Z, "line_white", 0.4)
	across("dragstrip", Layout.DRAG_START_Z - QUARTER_MILE, "line_yellow", 0.6)
	sign(out, "1/4", drag.x1 + 3, Layout.DRAG_START_Z - QUARTER_MILE)
	for d = 100, 700, 100 do
		if d ~= 400 then
			sign(out, `{d} m`, drag.x1 + 3, Layout.DRAG_START_Z - d)
		end
	end

	-- Brake lane: gate and 10 m ruler
	local brake = by.brake_lane.rect
	across("brake_lane", Layout.BRAKE_START_Z, "line_yellow", 0.6)
	for d = 10, 200, 10 do
		across("brake_lane", Layout.BRAKE_START_Z - d, "line_white", if d % 50 == 0 then 0.4 else 0.12)
		if d % 20 == 0 then
			sign(out, `{d} m`, brake.x1 + 2, Layout.BRAKE_START_Z - d)
		end
	end

	-- Slalom: 12 delineator posts, 18 m apart (visual markers, no collision)
	local slalomX = (by.slalom.rect.x0 + by.slalom.rect.x1) / 2
	for i = 0, 11 do
		local z = 180 - i * 18
		local post: Primitive = {
			shape = "cylinder",
			group = "prop",
			style = "delineator",
			position = vector.create(slalomX, 0.4, z),
			right = vector.create(0, 1, 0),
			up = vector.create(-1, 0, 0),
			back = vector.create(0, 0, 1),
			size = vector.create(0.8, 0.14, 0.14),
		}
		table.insert(out, post)
		flatLine(out, "line_yellow", slalomX, z, 0.6, 0.6)
	end

	-- Skidpad: R50 measuring line, dashed 4 m lane on both sides
	local center = Layout.SKIDPAD.center
	for _, ring in { { 50, 1 }, { 46, 2 }, { 54, 2 } } do
		local radius, every = ring[1], ring[2]
		local count = 90
		for i = 0, count - 1, every do
			local angle = 2 * math.pi * i / count
			local radial = vector.create(math.cos(angle), 0, math.sin(angle))
			table.insert(
				out,
				Primitives.slab(
					"marking",
					if every == 1 then "line_yellow" else "line_white",
					center + radial * radius + vector.create(0, MARK, 0),
					0.15,
					0.03,
					2 * radius * math.sin(math.pi / count) + 0.02,
					vector.create(-radial.z, 0, radial.x)
				)
			)
		end
	end

	-- Crash lane: full wall on the left half, 0.4 m pole on the right half
	local crash = by.crash_lane.rect
	local wallZ = crash.z0 + 4
	table.insert(
		out,
		Primitives.newBox("barrier", "crash_wall", vector.create(crash.x0 + 5, 1.5, wallZ), vector.create(10, 3, 2))
	)
	local pole: Primitive = {
		shape = "cylinder",
		group = "barrier",
		style = "crash_pole",
		position = vector.create(crash.x0 + 15, 1.5, wallZ),
		right = vector.create(0, 1, 0),
		up = vector.create(-1, 0, 0),
		back = vector.create(0, 0, 1),
		size = vector.create(3, 0.4, 0.4),
	}
	table.insert(out, pole)

	-- Rollover: one-sided ramp under the left wheels, 9 m long, 1.1 m high. `back` of a wedge
	-- is its high end, so it points along the travel direction -Z.
	local rollX = (by.rollover.rect.x0 + by.rollover.rect.x1) / 2
	local ramp: Primitive = {
		shape = "wedge",
		group = "surface",
		style = "ramp",
		surface = "concrete" :: SurfaceId,
		position = vector.create(rollX - 0.75, 0.55, 280),
		right = vector.create(-1, 0, 0),
		up = vector.create(0, 1, 0),
		back = vector.create(0, 0, -1),
		size = vector.create(1.1, 1.1, 9),
	}
	table.insert(out, ramp)

	for _, element in layout.elements do
		if element.id ~= "apron" and element.id ~= "skidpad" then
			local r = element.rect
			sign(out, "station." .. element.id, r.x1 + 4, r.z1 - 6, true)
		end
	end

	-- Light masts around the apron, the skidpad and along the dragstrip
	for _, p in
		{
			{ -200, 394 },
			{ -100, 394 },
			{ 0, 394 },
			{ 100, 394 },
			{ 200, 394 },
			{ -8, 32 },
			{ 128, 32 },
			{ -8, 168 },
			{ 128, 168 },
			{ -205, 200 },
			{ -205, 50 },
			{ -205, -100 },
			{ -205, -250 },
			{ -205, -400 },
		}
	do
		table.insert(out, Primitives.newBox("prop", "mast", vector.create(p[1], 7, p[2]), vector.create(0.3, 14, 0.3)))
		table.insert(
			out,
			Primitives.newBox("prop", "lamp", vector.create(p[1], 14, p[2]), vector.create(1.6, 0.3, 1.6))
		)
	end
end

local function buildStations(layout: Layout): { Station }
	local list: { Station } = {}
	local function add(id: string, x: number, z: number, heading: number?)
		table.insert(list, { id = id, position = vector.create(x, 0, z), heading = heading or 0 })
	end
	local function centre(id: string): number
		local r = layout.elementById[id].rect
		return (r.x0 + r.x1) / 2
	end
	add("apron", -15, 360)
	-- Front bumper on the start line
	add("dragstrip", centre("dragstrip"), Layout.DRAG_START_Z + 2.5)
	local start = Track.point(layout.track, 160, layout.track.width / 2)
	add("oval", start.x, start.z)
	add("brake_lane", centre("brake_lane"), 322)
	add("skidpad", Layout.SKIDPAD.center.x + Layout.SKIDPAD.radius, Layout.SKIDPAD.center.z)
	add("slalom", centre("slalom"), 322)
	for _, id in { "slope_5", "slope_10", "slope_20", "rough_road", "gravel", "snow", "ice", "wet" } do
		add(id, centre(id), 336)
	end
	add("crash_lane", layout.elementById.crash_lane.rect.x0 + 5, 322)
	add("rollover", centre("rollover"), 325)
	return list
end

function Layout.generate(): Layout
	local track = Track.oval(Layout.OVAL)
	local innerEdge = track.samples[1].x
	local elements = buildElements(innerEdge)
	local byId: { [string]: Element } = {}
	for _, element in elements do
		byId[element.id] = element
	end
	local primitives: { Primitive } = {}
	local layout: Layout = {
		track = track,
		elements = elements,
		stations = {},
		primitives = primitives,
		elementById = byId,
		bounds = 1000,
	}
	layout.stations = buildStations(layout)

	-- Grass base in tiles below everything else
	for ix = -1, 1 do
		for iz = -2, 1 do
			local tile =
				Primitives.slab("surface", "grass", vector.create(ix * 500, GRASS_LEVEL, (iz + 0.5) * 500), 500, 2, 500)
			tile.surface = "grass"
			table.insert(primitives, tile)
		end
	end
	addOval(track, primitives)
	addBarrier(track, primitives)
	for _, element in elements do
		addElement(element, primitives)
	end
	addFurniture(layout, primitives)
	return layout
end

return table.freeze(Layout)
