--!strict
--!native
--[[
	Horizontal alignment: straight legs between points of intersection, each corner rounded by
	transition - circular arc - transition. Curvature follows the closed-form ramp of `world/Track`, so heading and
	curvature are continuous and every leg starts and ends straight.

	Heading 0 looks along -Z, positive heading and curvature turn left. u grows to the right of the +s direction.
]]
local Alignment = {}

export type Vertex = {
	x: number,
	z: number,
	radius: number?, -- m; needed for every vertex that changes direction
	transition: number?, -- m, length of each transition
	bank: number?, -- tan of the superelevation, positive number
	widen: number?, -- m added on the inside of the arc
}
export type Curve = {
	vertex: number, -- index in the vertex list
	from: number, -- arc length where the first transition starts
	to: number,
	radius: number,
	transition: number,
	turn: number, -- rad, + = left
}
type Piece = {
	from: number,
	length: number,
	heading: number,
	k0: number,
	k1: number,
	-- 0 on straights, 1 on the arc: scales bank, widening and removal of the crown
	c0: number,
	c1: number,
	curve: Curve?,
}
export type Alignment = {
	id: string,
	length: number,
	pieces: { Piece },
	curves: { Curve },
	vertices: { Vertex },
	step: number,
	xs: { number }, -- positions every `step` metres
	zs: { number },
}
export type State = {
	heading: number,
	curvature: number,
	curveShare: number, -- 0 straight .. 1 arc
	curve: Curve?,
}

local STEP = 1 -- m, integration step

local function ramp(x: number): number
	return x * x * (3 - 2 * x)
end
Alignment.ramp = ramp

local function rampIntegral(x: number): number
	return x * x * x - 0.5 * x * x * x * x
end

function Alignment.headingOf(dx: number, dz: number): number
	return math.atan2(-dx, -dz)
end

function Alignment.forward(heading: number): (number, number)
	return -math.sin(heading), -math.cos(heading)
end

local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local function headingAt(piece: Piece, d: number): number
	local dk = piece.k1 - piece.k0
	return piece.heading + piece.k0 * d + dk * piece.length * rampIntegral(d / piece.length)
end

-- Distance from the vertex to the start of its curve.
local function tangentLength(radius: number, transition: number, turn: number): number
	local arc = turn * radius - transition
	local total = 2 * transition + arc
	local k = 1 / radius
	local n = 200
	local h = total / n
	local function heading(d: number): number
		if d <= transition then
			return k * transition * rampIntegral(d / transition)
		elseif d <= transition + arc then
			return k * (transition / 2 + d - transition)
		end
		return turn - k * transition * rampIntegral(math.max(total - d, 0) / transition)
	end
	local x, y = 0, 0
	for i = 0, n - 1 do
		local a, m, b = heading(i * h), heading((i + 0.5) * h), heading((i + 1) * h)
		x += h / 6 * (math.cos(a) + 4 * math.cos(m) + math.cos(b))
		y += h / 6 * (math.sin(a) + 4 * math.sin(m) + math.sin(b))
	end
	return math.sqrt(x * x + y * y) / (2 * math.cos(turn / 2))
end

local function pieceAt(a: Alignment, s: number): Piece
	local pieces = a.pieces
	local lo, hi = 1, #pieces
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if pieces[mid].from <= s then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return pieces[lo]
end

function Alignment.state(a: Alignment, s: number): State
	s = math.clamp(s, 0, a.length)
	local piece = pieceAt(a, s)
	local d = math.min(s - piece.from, piece.length)
	local r = ramp(d / piece.length)
	return {
		heading = headingAt(piece, d),
		curvature = piece.k0 + (piece.k1 - piece.k0) * r,
		curveShare = piece.c0 + (piece.c1 - piece.c0) * r,
		curve = piece.curve,
	}
end

function Alignment.new(id: string, vertices: { Vertex }): Alignment
	local count = #vertices
	assert(count >= 2, `{id}: at least two points`)
	local pieces: { Piece } = {}
	local curves: { Curve } = {}
	local length = 0
	local function add(size: number, heading: number, k0: number, k1: number, c0: number, c1: number, curve: Curve?)
		if size > 1e-9 then
			table.insert(
				pieces,
				{ from = length, length = size, heading = heading, k0 = k0, k1 = k1, c0 = c0, c1 = c1, curve = curve }
			)
			length += size
		end
	end
	local used = 0 -- part of the current leg already taken by the previous corner
	for i = 1, count - 1 do
		local a, b = vertices[i], vertices[i + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local leg = math.sqrt(dx * dx + dz * dz)
		local heading = Alignment.headingOf(dx, dz)
		local turn, tangent = 0, 0
		if i + 1 < count then
			local c = vertices[i + 2]
			turn = wrapAngle(Alignment.headingOf(c.x - b.x, c.z - b.z) - heading)
			local radius, transition = b.radius, b.transition
			assert(radius and transition, `{id}: point {i + 1} needs radius and transition`)
			assert(math.abs(turn) < math.rad(165), `{id}: point {i + 1} turns too far for one corner`)
			assert(
				math.abs(turn) * radius >= transition,
				`{id}: point {i + 1} turns {math.deg(turn)} deg, too little for radius {radius} and transition {transition}`
			)
			tangent = tangentLength(radius, transition, math.abs(turn))
		end
		local straight = leg - used - tangent
		assert(straight >= 0, `{id}: leg {i} to {i + 1} is {-straight} m too short for its corners`)
		add(straight, heading, 0, 0, 0, 0)
		used = tangent
		if i + 1 < count then
			local radius, transition = b.radius :: number, b.transition :: number
			local k = math.sign(turn) / radius
			local arc = math.abs(turn) * radius - transition
			local curve: Curve = {
				vertex = i + 1,
				from = length,
				to = length + 2 * transition + arc,
				radius = radius,
				transition = transition,
				turn = turn,
			}
			table.insert(curves, curve)
			add(transition, heading, 0, k, 0, 1, curve)
			add(arc, heading + k * transition / 2, k, k, 1, 1, curve)
			add(transition, heading + turn - k * transition / 2, k, 0, 1, 0, curve)
		end
	end
	local n = math.ceil(length / STEP)
	local result: Alignment = {
		id = id,
		length = length,
		pieces = pieces,
		curves = curves,
		vertices = vertices,
		step = length / n,
		xs = { vertices[1].x },
		zs = { vertices[1].z },
	}
	-- Position has no closed form: Simpson's rule per step.
	local h = result.step
	local x, z = vertices[1].x, vertices[1].z
	local ax, az = Alignment.forward(Alignment.state(result, 0).heading)
	for i = 1, n do
		local mx, mz = Alignment.forward(Alignment.state(result, (i - 0.5) * h).heading)
		local bx, bz = Alignment.forward(Alignment.state(result, i * h).heading)
		x += h / 6 * (ax + 4 * mx + bx)
		z += h / 6 * (az + 4 * mz + bz)
		result.xs[i + 1], result.zs[i + 1] = x, z
		ax, az = bx, bz
	end
	local last = vertices[count]
	assert(math.abs(x - last.x) + math.abs(z - last.z) < 0.005, `{id}: alignment misses its end point`)
	return result
end

-- Position on the centre line: Hermite between the samples with exact tangents.
function Alignment.point(a: Alignment, s: number): (number, number)
	local h = a.step
	s = math.clamp(s, 0, a.length)
	local i = math.clamp(math.floor(s / h), 0, #a.xs - 2)
	local t = s / h - i
	local ax, az = Alignment.forward(Alignment.state(a, i * h).heading)
	local bx, bz = Alignment.forward(Alignment.state(a, (i + 1) * h).heading)
	local t2, t3 = t * t, t * t * t
	local p0, p1, m0, m1 = 2 * t3 - 3 * t2 + 1, 3 * t2 - 2 * t3, (t3 - 2 * t2 + t) * h, (t3 - t2) * h
	return a.xs[i + 1] * p0 + ax * m0 + a.xs[i + 2] * p1 + bx * m1,
		a.zs[i + 1] * p0 + az * m0 + a.zs[i + 2] * p1 + bz * m1
end

-- Nearest place on the centre line: arc length, distance. Searches everything; for building, not for wheels.
function Alignment.nearest(a: Alignment, x: number, z: number): (number, number)
	local best, bestDistance = 1, math.huge
	for i = 1, #a.xs do
		local dx, dz = a.xs[i] - x, a.zs[i] - z
		local d = dx * dx + dz * dz
		if d < bestDistance then
			best, bestDistance = i, d
		end
	end
	local s = (best - 1) * a.step
	for _ = 1, 4 do
		local cx, cz = Alignment.point(a, s)
		local fx, fz = Alignment.forward(Alignment.state(a, s).heading)
		s = math.clamp(s + (x - cx) * fx + (z - cz) * fz, 0, a.length)
	end
	local cx, cz = Alignment.point(a, s)
	return s, math.sqrt((cx - x) ^ 2 + (cz - z) ^ 2)
end

return table.freeze(Alignment)
