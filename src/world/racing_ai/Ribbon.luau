--!strict
--!native
--[[
	The road of one race as a ribbon: evenly spaced stations with a reference point, its direction and the room to both
	edges of the pavement a race car may use. Built once per event; every opponent of the race shares it.

	Roads are closed for a race, so both lanes count. Where a median separates the directions the ribbon stays on the
	own side. d = metres right of the reference point, seen in driving direction.
]]
local Alignment = require("../roads/Alignment")
local Junctions = require("../roads/Junctions")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")
local Routes = require("../roads/Routes")
local Track = require("../Track")

export type Ribbon = {
	id: string,
	closed: boolean,
	step: number, -- m between stations
	count: number,
	xs: { number },
	ys: { number },
	zs: { number },
	tx: { number }, -- driving direction, unit
	tz: { number },
	left: { number }, -- m from the reference point to the paved edge
	right: { number },
	bank: { number }, -- dy/dd
	curvature: { number }, -- 1/m, + = left
	start: number, -- distance of the start line from station 1
	finish: number, -- on a circuit one lap after the start
	ownLanes: boolean, -- everybody stays beside the others (drag strip)
}
type Raw = {
	x: { number },
	y: { number },
	z: { number },
	left: { number },
	right: { number },
	bank: { number },
}

local Ribbon = {}

local STEP = 2 -- m
local FINE = 0.5 -- m between the raw points the stations are taken from
local RUN_OUT = 245 -- m of road after the finish of a sprint; Events closes 250 m to traffic
local PROBE = 0.25 -- m, search for the edge of a junction

local function newRaw(): Raw
	return { x = {}, y = {}, z = {}, left = {}, right = {}, bank = {} }
end

local function add(raw: Raw, p: vector, left: number, right: number, bank: number)
	local n = #raw.x
	if n > 0 then
		local dx, dz = p.x - raw.x[n], p.z - raw.z[n]
		if dx * dx + dz * dz < 0.01 then
			return
		end
	end
	table.insert(raw.x, p.x)
	table.insert(raw.y, p.y)
	table.insert(raw.z, p.z)
	table.insert(raw.left, left)
	table.insert(raw.right, right)
	table.insert(raw.bank, bank)
end

-- Evenly spaced stations from raw points; tangents and curvature follow from the stations themselves.
local function resample(id: string, raw: Raw, closed: boolean, start: number, finish: number, ownLanes: boolean): Ribbon
	local n = #raw.x
	assert(n >= 8, `{id}: ribbon without length`)
	local along = table.create(n + 1, 0)
	local last = if closed then n + 1 else n
	for i = 2, last do
		local a, b = i - 1, (i - 1) % n + 1
		along[i] = along[a] + math.sqrt((raw.x[b] - raw.x[a]) ^ 2 + (raw.z[b] - raw.z[a]) ^ 2)
	end
	local length = along[last]
	local intervals = math.floor(length / STEP + 0.5)
	local step = length / intervals
	local count = if closed then intervals else intervals + 1
	local out: Ribbon = {
		id = id,
		closed = closed,
		step = step,
		count = count,
		xs = table.create(count, 0),
		ys = table.create(count, 0),
		zs = table.create(count, 0),
		tx = table.create(count, 0),
		tz = table.create(count, 0),
		left = table.create(count, 0),
		right = table.create(count, 0),
		bank = table.create(count, 0),
		curvature = table.create(count, 0),
		start = start,
		finish = finish,
		ownLanes = ownLanes,
	}
	local k = 1
	for i = 1, count do
		local s = math.min((i - 1) * step, length)
		while k < last - 1 and along[k + 1] < s do
			k += 1
		end
		local a, b = k, k % n + 1
		local f = (s - along[k]) / (along[k + 1] - along[k])
		local function mix(values: { number }): number
			return values[a] + (values[b] - values[a]) * f
		end
		out.xs[i], out.ys[i], out.zs[i] = mix(raw.x), mix(raw.y), mix(raw.z)
		out.left[i], out.right[i], out.bank[i] =
			math.min(raw.left[a], raw.left[b]), math.min(raw.right[a], raw.right[b]), mix(raw.bank)
	end
	local function at(i: number): number
		return if closed then (i - 1) % count + 1 else math.clamp(i, 1, count)
	end
	for i = 1, count do
		local a, b = at(i - 1), at(i + 1)
		local dx, dz = out.xs[b] - out.xs[a], out.zs[b] - out.zs[a]
		local size = math.sqrt(dx * dx + dz * dz)
		out.tx[i], out.tz[i] = dx / size, dz / size
	end
	for i = 1, count do
		local a, b = at(i - 2), at(i + 2)
		local turn =
			math.atan2(out.tz[a] * out.tx[b] - out.tx[a] * out.tz[b], out.tx[a] * out.tx[b] + out.tz[a] * out.tz[b])
		out.curvature[i] = turn / (4 * step)
	end
	return out
end

type Piece = { road: RoadTypes.Road, direction: number, from: number, to: number } -- s0 and s1 in driving direction

-- Usable range of u on a road in one direction: up to the median, else the whole width.
local function range(road: RoadTypes.Road, direction: number, s: number): (number, number)
	local left, right = RoadSurface.widths(road.surface, s)
	local half = road.class.median / 2
	if half > 0 then
		if direction > 0 then
			return -left, -half
		end
		return half, right
	end
	return -left, right
end

local function roadPoint(
	raw: Raw?,
	road: RoadTypes.Road,
	direction: number,
	s: number
): (vector, vector, number, number)
	local low, high = range(road, direction, s)
	local u = (low + high) / 2
	local p = RoadSurface.at(road.surface, s, u)
	local half = (high - low) / 2
	if raw then
		local a, b = RoadSurface.relief(road.surface, s, low), RoadSurface.relief(road.surface, s, high)
		add(raw, p, half, half, (b - a) / (high - low) * direction)
	end
	local tx, tz = Alignment.forward(Alignment.state(road.alignment, s).heading)
	return p, vector.create(tx * direction, 0, tz * direction), half, half
end

--[[
	Way through a junction from one road to another. The edges are searched on the pavement itself, so that kerb arcs
	count as they are; other arms open to the side are cut off at the width of the two roads.
]]
local function turn(raw: Raw, net: RoadTypes.Network, a: Piece, b: Piece)
	local p0, dir0, half0 = roadPoint(nil, a.road, a.direction, a.to)
	local p3, dir3, half3 = roadPoint(nil, b.road, b.direction, b.from)
	local p1, p2 = Junctions.controls(p0, dir0, p3, dir3)
	local n = math.max(4, math.ceil(vector.magnitude(p3 - p0) / FINE))
	local hint = RoadSurface.newHint()
	for i = 1, n - 1 do
		local t = i / n
		local p = Junctions.bezier(p0, p1, p2, p3, t)
		local ahead = Junctions.bezier(p0, p1, p2, p3, t + 0.01) - Junctions.bezier(p0, p1, p2, p3, t - 0.01)
		local size = math.sqrt(ahead.x * ahead.x + ahead.z * ahead.z)
		local nx, nz = -ahead.z / size, ahead.x / size
		local most = half0 + (half3 - half0) * t
		local function height(d: number): number?
			return (RoadSurface.sample(net.field, p.x + nx * d, p.y + 1, p.z + nz * d, hint))
		end
		local function room(side: number): number
			local d = 0
			while d + PROBE <= most and height(side * (d + PROBE)) do
				d += PROBE
			end
			return d
		end
		local y = height(0)
		assert(y, `the way through a junction leaves the pavement at {p}`)
		local left, right = room(-1), room(1)
		local slope = ((height(1) or y) - (height(-1) or y)) / 2
		add(raw, vector.create(p.x, y, p.z), left, right, slope)
	end
end

-- The edge a car takes after the finish of a sprint: straight on if there is one.
local function following(net: RoadTypes.Network, edge: number, direction: number): (number?, number?)
	local best: RoadTypes.Link? = nil
	for _, laneIndex in net.edges[edge].lanes do
		local lane = net.lanes[laneIndex]
		if lane.direction == direction then
			for _, index in lane.links do
				local link = net.links[index]
				local order = if link.movement == "straight" then 1 elseif link.movement == "left" then 2 else 3
				local bestOrder = if not best
					then 9
					elseif best.movement == "straight" then 1
					elseif best.movement == "left" then 2
					else 3
				if order < bestOrder and link.movement ~= "turnaround" then
					best = link
				end
			end
		end
	end
	if not best then
		return nil, nil
	end
	local lane = net.lanes[best.to]
	return lane.edge, lane.direction
end

function Ribbon.fromRoute(net: RoadTypes.Network, route: Routes.Route): Ribbon
	local pieces: { Piece } = {}
	local function append(edgeIndex: number, direction: number, limit: number?)
		local edge = net.edges[edgeIndex]
		local road = net.roads[edge.road]
		local previous = pieces[#pieces]
		local from = if direction > 0 then edge.s0 else edge.s1
		local to = if direction > 0 then edge.s1 else edge.s0
		if previous and previous.road == road and previous.direction == direction and previous.to == from then
			previous.to = to
		else
			table.insert(pieces, { road = road, direction = direction, from = from, to = to })
		end
		if limit then
			local piece = pieces[#pieces]
			piece.to = from + math.clamp(to - from, -limit, limit)
		end
	end
	for _, leg in route.legs do
		append(leg.edge, leg.direction)
	end
	if not route.circuit then
		local leg = route.legs[#route.legs]
		local edge, direction = leg.edge, leg.direction
		local rest = RUN_OUT - (leg.to - route.finish)
		while rest > 0 do
			local nextEdge, nextDirection = following(net, edge, direction)
			if not nextEdge or not nextDirection then
				break
			end
			edge, direction = nextEdge, nextDirection
			append(edge, direction, rest)
			rest -= net.edges[edge].s1 - net.edges[edge].s0
		end
	end

	-- Where two pieces are different roads, both end at the junction area
	local count = #pieces
	local function trimmed(piece: Piece, s: number): number
		for _, index in piece.road.edges do
			local edge = net.edges[index]
			if math.abs(edge.s0 - s) < 1e-6 then
				return edge.trim0
			elseif math.abs(edge.s1 - s) < 1e-6 then
				return edge.trim1
			end
		end
		return 0
	end
	-- Distances of the route count from its first node along the road axes; station 1 is that node or the end of its
	-- junction, so the lines are placed by position afterwards.
	local raw = newRaw()
	local closedByTurn = route.circuit
	for i, piece in pieces do
		if i > 1 or closedByTurn then
			piece.from += piece.direction * trimmed(piece, piece.from)
		end
		if i < count or closedByTurn then
			piece.to -= piece.direction * trimmed(piece, piece.to)
		end
	end
	for i, piece in pieces do
		local n = math.ceil(math.abs(piece.to - piece.from) / FINE)
		for k = 0, n do
			roadPoint(raw, piece.road, piece.direction, piece.from + (piece.to - piece.from) * k / n)
		end
		if i < count or closedByTurn then
			turn(raw, net, piece, pieces[i % count + 1])
		end
	end
	local ribbon = resample(route.id, raw, route.circuit, 0, 0, false)
	local first, final = route.gates[1], route.gates[#route.gates]
	ribbon.start = Ribbon.distance(ribbon, first.center)
	ribbon.finish = if route.circuit
		then ribbon.start + ribbon.count * ribbon.step
		else Ribbon.distance(ribbon, final.center)
	return ribbon
end

-- A closed track, one lap from `startAt`.
function Ribbon.fromTrack(track: Track.Track, startAt: number): Ribbon
	assert(track.closed, "a race track is closed")
	local raw = newRaw()
	local n = math.ceil(track.length / FINE)
	for i = 0, n - 1 do
		local s = track.length * i / n
		local _, _, bank = Track.state(track, s)
		local half = track.width / 2 * math.cos(bank)
		add(raw, Track.point(track, s, track.width / 2), half, half, math.tan(bank))
	end
	local ribbon = resample(track.id, raw, true, 0, 0, false)
	ribbon.start = Ribbon.distance(ribbon, Track.point(track, startAt, track.width / 2))
	ribbon.finish = ribbon.start + ribbon.count * ribbon.step
	return ribbon
end

-- A level strip; `before` and `after` are paved metres behind the start line and beyond the finish.
function Ribbon.strip(
	id: string,
	start: vector,
	finish: vector,
	halfWidth: number,
	before: number,
	after: number
): Ribbon
	local length = vector.magnitude(finish - start)
	local forward = (finish - start) / length
	local raw = newRaw()
	for s = -before, length + after, FINE do
		add(raw, start + forward * s, halfWidth, halfWidth, 0)
	end
	return resample(id, raw, false, before, before + length, true)
end

-- Station index of the neighbour, wrapped or clamped.
function Ribbon.at(ribbon: Ribbon, i: number): number
	local count = ribbon.count
	if ribbon.closed then
		return (i - 1) % count + 1
	end
	return if i < 1 then 1 elseif i > count then count else i
end
local at = Ribbon.at

--[[
	Ribbon coordinates of a point: station index before it, fraction 0..1 to the next one, d. With a hint the search
	walks along the road from there and never jumps to another branch of a hairpin.
]]
function Ribbon.locate(ribbon: Ribbon, x: number, z: number, hint: number?): (number, number, number)
	local xs, zs, tx, tz, step = ribbon.xs, ribbon.zs, ribbon.tx, ribbon.tz, ribbon.step
	local i: number
	if hint then
		i = hint
		for _ = 1, 60 do
			local along = (x - xs[i]) * tx[i] + (z - zs[i]) * tz[i]
			local move = if along < 0 then -1 elseif along >= step then 1 else 0
			if move == 0 then
				break
			end
			local j = at(ribbon, i + move)
			-- Between two stations on the inside of a bend the walk would swing back and forth
			if j == i or (move == -1 and (x - xs[j]) * tx[j] + (z - zs[j]) * tz[j] >= step) then
				break
			end
			i = j
		end
	else
		i = 1
		local best = math.huge
		for k = 1, ribbon.count do
			local dx, dz = x - xs[k], z - zs[k]
			local d = dx * dx + dz * dz
			if d < best then
				i, best = k, d
			end
		end
		if (x - xs[i]) * tx[i] + (z - zs[i]) * tz[i] < 0 then
			i = at(ribbon, i - 1)
		end
	end
	local dx, dz = x - xs[i], z - zs[i]
	local f = math.clamp((dx * tx[i] + dz * tz[i]) / step, 0, 1)
	-- Offset from the interpolated station with the interpolated direction
	local j = at(ribbon, i + 1)
	local ax, az = tx[i] + (tx[j] - tx[i]) * f, tz[i] + (tz[j] - tz[i]) * f
	local size = math.sqrt(ax * ax + az * az)
	local px, pz = xs[i] + (xs[j] - xs[i]) * f, zs[i] + (zs[j] - zs[i]) * f
	return i, f, ((z - pz) * ax - (x - px) * az) / size
end

-- Distance from station 1 to the foot of a point.
function Ribbon.distance(ribbon: Ribbon, position: vector): number
	local i, f = Ribbon.locate(ribbon, position.x, position.z)
	return (i - 1 + f) * ribbon.step
end

-- Point on the road at a station, d metres right of the reference.
function Ribbon.point(ribbon: Ribbon, i: number, d: number): vector
	return vector.create(
		ribbon.xs[i] - ribbon.tz[i] * d,
		ribbon.ys[i] + ribbon.bank[i] * d,
		ribbon.zs[i] + ribbon.tx[i] * d
	)
end

return table.freeze(Ribbon)
