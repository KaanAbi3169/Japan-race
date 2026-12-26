--!strict
--!native
--[[
	Banked track described by curvature and bank over arc length.

	The reference line is the INNER edge (u = 0). A surface point is
	  P(s, u) = C(s) + u * (cos(bank) * right(s) + sin(bank) * Y),  0 <= u <= width
	Curvature and bank are blended with smoothstep between segments, so heading, curvature and
	bank (and the surface normal) are continuous everywhere - no step a raycast wheel could feel.

	Heading convention: yaw 0 looks along -Z, positive yaw / curvature turns left.
]]
local Track = {}

export type Segment = {
	length: number, -- m
	curvature: number, -- 1/m reached at the END of the segment, + = left
	bank: number, -- rad reached at the END, + = right (outer) edge high
}

export type Track = {
	id: string,
	width: number,
	length: number,
	closed: boolean,
	step: number,
	segments: { Segment },
	starts: { number }, -- arc length at which each segment starts
	headings: { number }, -- heading at each segment start
	samples: { vector }, -- reference line every `step` metres (n + 1 entries)
}

export type Options = {
	id: string,
	width: number,
	segments: { Segment },
	closed: boolean,
	startHeading: number?,
	startCurvature: number?,
	startBank: number?,
}

-- Closed-form ramp x^2(3-2x) and its integral.
local function ramp(x: number): number
	return x * x * (3 - 2 * x)
end
local function rampIntegral(x: number): number
	return x * x * x - 0.5 * x * x * x * x
end

function Track.forward(heading: number): vector
	return vector.create(-math.sin(heading), 0, -math.cos(heading))
end

function Track.right(heading: number): vector
	return vector.create(math.cos(heading), 0, -math.sin(heading))
end

local function wrap(track: Track, s: number): number
	if track.closed then
		return s % track.length
	end
	return math.clamp(s, 0, track.length)
end
Track.wrap = wrap

local function segmentAt(track: Track, s: number): (number, number)
	local starts = track.starts
	local lo, hi = 1, #starts
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if starts[mid] <= s then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo, s - starts[lo]
end

-- heading, curvature, bank, d(bank)/ds at arc length s
function Track.state(track: Track, s: number): (number, number, number, number)
	local i, d = segmentAt(track, wrap(track, s))
	local segment = track.segments[i]
	local previous = if i > 1 then track.segments[i - 1] else track.segments[#track.segments]
	local k0, b0 = previous.curvature, previous.bank
	if i == 1 and not track.closed then
		k0, b0 = segment.curvature, segment.bank
	end
	local x = d / segment.length
	local r = ramp(x)
	local dk = segment.curvature - k0
	local db = segment.bank - b0
	return track.headings[i] + k0 * d + dk * segment.length * rampIntegral(x),
		k0 + dk * r,
		b0 + db * r,
		db * 6 * x * (1 - x) / segment.length
end

function Track.new(options: Options): Track
	local starts, headings = {}, {}
	local length, heading = 0, options.startHeading or 0
	local count = #options.segments
	for i, segment in options.segments do
		assert(segment.length > 0, "segment length must be positive")
		starts[i], headings[i] = length, heading
		local k0 = if i > 1
			then options.segments[i - 1].curvature
			elseif options.closed then options.segments[count].curvature
			else segment.curvature
		heading += 0.5 * (k0 + segment.curvature) * segment.length
		length += segment.length
	end
	local n = math.ceil(length)
	local track: Track = {
		id = options.id,
		width = options.width,
		length = length,
		closed = options.closed,
		step = length / n,
		segments = options.segments,
		starts = starts,
		headings = headings,
		samples = {},
	}
	-- Position is the only quantity without a closed form: Simpson's rule per step.
	local h = track.step
	local x, z = 0, 0
	track.samples[1] = vector.zero
	for i = 1, n do
		local s0 = (i - 1) * h
		-- the last evaluation must not wrap to s = 0
		local s1 = math.min(s0 + h, length - 1e-9)
		local a = Track.forward((Track.state(track, s0)))
		local m = Track.forward((Track.state(track, s0 + h / 2)))
		local b = Track.forward((Track.state(track, s1)))
		x += h / 6 * (a.x + 4 * m.x + b.x)
		z += h / 6 * (a.z + 4 * m.z + b.z)
		track.samples[i + 1] = vector.create(x, 0, z)
	end
	return track
end

-- Moves the whole track (used to centre it).
function Track.translate(track: Track, offset: vector)
	for i, p in track.samples do
		track.samples[i] = p + offset
	end
end

-- Reference line position, cubic Hermite between the samples (tangents are exact).
function Track.center(track: Track, s: number): vector
	s = wrap(track, s)
	local h = track.step
	local i = math.clamp(math.floor(s / h), 0, #track.samples - 2)
	local t = s / h - i
	local p0, p1 = track.samples[i + 1], track.samples[i + 2]
	local m0 = Track.forward((Track.state(track, i * h))) * h
	local m1 = Track.forward((Track.state(track, math.min((i + 1) * h, track.length - 1e-9)))) * h
	local t2, t3 = t * t, t * t * t
	return p0 * (2 * t3 - 3 * t2 + 1) + m0 * (t3 - 2 * t2 + t) + p1 * (3 * t2 - 2 * t3) + m1 * (t3 - t2)
end

function Track.point(track: Track, s: number, u: number): vector
	local heading, _, bank = Track.state(track, s)
	return Track.center(track, s)
		+ Track.right(heading) * (u * math.cos(bank))
		+ vector.create(0, u * math.sin(bank), 0)
end

-- Exact surface normal from the partial derivatives of P(s, u).
function Track.normal(track: Track, s: number, u: number): vector
	local heading, curvature, bank, bankRate = Track.state(track, s)
	local t, n = Track.forward(heading), Track.right(heading)
	local y = vector.create(0, 1, 0)
	local cb, sb = math.cos(bank), math.sin(bank)
	local along = t * (1 + u * curvature * cb) + (y * cb - n * sb) * (u * bankRate)
	local across = n * cb + y * sb
	return vector.normalize(vector.cross(across, along))
end

--[[
	Track coordinates of a world position (only x/z are used). `hint` = nearby arc length;
	without one the whole track is searched. u < 0 is inside, u > width outside.
]]
function Track.locate(track: Track, position: vector, hint: number?): (number, number)
	local s: number
	if hint then
		s = hint
	else
		local best, bestDistance = 0, math.huge
		for i = 1, #track.samples, 10 do
			local d = track.samples[i] - position
			local distance = d.x * d.x + d.z * d.z
			if distance < bestDistance then
				best, bestDistance = i, distance
			end
		end
		s = (best - 1) * track.step
	end
	local u = 0
	for _ = 1, 8 do
		local heading, curvature, bank = Track.state(track, s)
		local d = position - Track.center(track, s)
		local t, n = Track.forward(heading), Track.right(heading)
		local along = d.x * t.x + d.z * t.z
		local across = d.x * n.x + d.z * n.z
		u = across / math.cos(bank)
		-- Arc length at the offset radius differs from the reference line.
		local delta = along / math.max(1 + across * curvature, 0.2)
		s = wrap(track, s + math.clamp(delta, -20, 20))
		if math.abs(delta) < 1e-5 then
			break
		end
	end
	return s, u
end

-- Symmetric oval: straight, spiral, constant arc, spiral - twice. Centred on the origin.
function Track.oval(options: {
	id: string,
	width: number,
	straight: number,
	radius: number,
	transition: number,
	bank: number,
}): Track
	local k = 1 / options.radius
	local arc = (math.pi - k * options.transition) / k
	assert(arc > 0, "transition too long for this radius")
	local half: { Segment } = {
		{ length = options.straight, curvature = 0, bank = 0 },
		{ length = options.transition, curvature = k, bank = options.bank },
		{ length = arc, curvature = k, bank = options.bank },
		{ length = options.transition, curvature = 0, bank = 0 },
	}
	local segments = table.clone(half)
	for _, segment in half do
		table.insert(segments, segment)
	end
	local track = Track.new({ id = options.id, width = options.width, segments = segments, closed = true })
	-- Point symmetric: the midpoint of two opposite samples is the centre.
	Track.translate(track, -(Track.center(track, 0) + Track.center(track, track.length / 2)) / 2)
	return track
end

return table.freeze(Track)
