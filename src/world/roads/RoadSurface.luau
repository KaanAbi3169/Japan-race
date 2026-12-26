--!strict
--!native
--!optimize 2
--[[
	The drivable surface as numbers, and the only code wheel rays need.

	Every road is a table of stations with cubic Hermite interpolation in between:
	  height(s, u) = Y(s) + B(s) * u - C(s) * f(u)
	Y = centre line height, B = cross slope (superelevation or junction plane), C = crown, f = |u| with a rounded ridge,
	u = metres right of the centre line, seen in the direction of rising s.
	Inside a junction B and Y describe exactly the plane of the node and C is 0. All roads of a node and its corner
	areas therefore share one plane: there is nothing to step over.

	Interface for the ground query of a car (see `cast`): one `Hint` per car, kept between calls. Without a usable hint
	the grid finds all roads near the point; the highest surface not above the asking point wins, which separates a
	bridge from the road below it.
]]
local PhysicsTypes = require("../../physics/Types")

export type Table = {
	step: number, -- m between stations
	count: number, -- number of intervals
	length: number,
	data: { number }, -- STRIDE numbers per station
}
-- A flat polygon on the plane of a node: junction corners and paved lots.
export type Area = {
	node: number, -- index of the node
	surface: PhysicsTypes.SurfaceId,
	xs: { number },
	zs: { number },
	x: number, -- point of the plane
	y: number,
	z: number,
	slopeX: number, -- dy/dx
	slopeZ: number, -- dy/dz
}
export type SurfaceRange = { from: number, to: number, surface: PhysicsTypes.SurfaceId }
export type Field = {
	tables: { Table },
	surfaces: { PhysicsTypes.SurfaceId },
	surfaceRanges: { { SurfaceRange } },
	areas: { Area },
	cells: { [number]: { number } }, -- road, station, road, station ...
	areaCells: { [number]: { number } },
}
-- Where the last hit was. road = 0: unknown. Area hits set `area` and keep the last road.
export type Hint = { road: number, s: number, u: number, area: number }

local RoadSurface = {}

local STRIDE = 13
local X, Z, TX, TZ, K, Y, DY, B, DB, C, DC, LEFT, RIGHT = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13
local CELL = 16 -- m
local CELLS = 8192 -- per direction
local ABOVE = 0.6 -- m, a surface this far above the asking point still counts (wheel pressed into the ground)
local BELOW = 2.5 -- m, beyond this the hint is not trusted and bridges are looked for again
local ROUNDING = 1 -- m, equals RoadClasses.CROWN_ROUNDING

RoadSurface.STRIDE = STRIDE
RoadSurface.CELL = CELL
RoadSurface.FIELDS = table.freeze({
	x = X,
	z = Z,
	tx = TX,
	tz = TZ,
	curvature = K,
	y = Y,
	dy = DY,
	bank = B,
	dbank = DB,
	crown = C,
	dcrown = DC,
	left = LEFT,
	right = RIGHT,
})

local function cellKey(x: number, z: number): number
	return (x // CELL + CELLS / 2) * CELLS + z // CELL + CELLS / 2
end

local EMPTY: { number } = table.freeze({}) :: any

-- Road and station numbers (alternating) near a point; for queries that look around, not for wheels.
function RoadSurface.cellAt(field: Field, x: number, z: number): { number }
	return field.cells[cellKey(x, z)] or EMPTY
end

function RoadSurface.newHint(): Hint
	return { road = 0, s = 0, u = 0, area = 0 }
end

--[[
	Foot of the perpendicular from (x, z), starting the search at s.
	Returns s, u, distance beyond the end of the road (0 inside), unit tangent x, z, curvature.
	A search that starts too far away stops before it arrives; that also counts as beyond, never as a hit.
]]
local function project(t: Table, x: number, z: number, s: number): (number, number, number, number, number, number)
	if not (math.abs(x) + math.abs(z) < 1e7) then -- written so that NaN is caught
		return s, 0, math.huge, 1, 0, 0
	end
	local data, step, last, length = t.data, t.step, t.count - 1, t.length
	local u, along, tx, tz, k = 0, 0, 0, 0, 0
	for _ = 1, 8 do
		local i = math.min(s // step, last)
		local f = s / step - i
		local a = i * STRIDE
		local b = a + STRIDE
		local f2 = f * f
		local f3 = f2 * f
		local h0, h1 = 2 * f3 - 3 * f2 + 1, 3 * f2 - 2 * f3
		local g0, g1 = (f3 - 2 * f2 + f) * step, (f3 - f2) * step
		local ax, az, atx, atz = data[a + X], data[a + Z], data[a + TX], data[a + TZ]
		local bx, bz, btx, btz = data[b + X], data[b + Z], data[b + TX], data[b + TZ]
		local dx = x - (ax * h0 + bx * h1 + atx * g0 + btx * g1)
		local dz = z - (az * h0 + bz * h1 + atz * g0 + btz * g1)
		local e = 6 * (f - f2) / step
		local e0, e1 = 1 - 4 * f + 3 * f2, 3 * f2 - 2 * f
		tx = (bx - ax) * e + atx * e0 + btx * e1
		tz = (bz - az) * e + atz * e0 + btz * e1
		local size = math.sqrt(tx * tx + tz * tz)
		tx /= size
		tz /= size
		along = dx * tx + dz * tz
		u = dz * tx - dx * tz
		local ka, kb = data[a + K], data[b + K]
		k = ka + (kb - ka) * f
		local delta = along / math.max(1 + u * k, 0.25)
		local target = s + math.clamp(delta, -20, 20)
		local clamped = math.clamp(target, 0, length)
		if clamped == s or math.abs(delta) < 1e-4 then
			s = clamped
			break
		end
		s = clamped
	end
	if math.abs(along) > 0.05 and s > 0 and s < length then
		return s, u, math.abs(along), tx, tz, k
	end
	local beyond = if (s <= 0 and along < 0) or (s >= length and along > 0) then math.abs(along) else 0
	return s, u, beyond, tx, tz, k
end
RoadSurface.project = project

-- height, dy/ds along the centre line, dy/du at (s, u)
local function relief(t: Table, s: number, u: number): (number, number, number)
	local data, step = t.data, t.step
	local i = math.min(s // step, t.count - 1)
	local f = s / step - i
	local a = i * STRIDE
	local b = a + STRIDE
	local f2 = f * f
	local f3 = f2 * f
	local h0, h1 = 2 * f3 - 3 * f2 + 1, 3 * f2 - 2 * f3
	local g0, g1 = (f3 - 2 * f2 + f) * step, (f3 - f2) * step
	local e = 6 * (f - f2) / step
	local e0, e1 = 1 - 4 * f + 3 * f2, 3 * f2 - 2 * f
	local ya, yb, dya, dyb = data[a + Y], data[b + Y], data[a + DY], data[b + DY]
	local ba, bb, dba, dbb = data[a + B], data[b + B], data[a + DB], data[b + DB]
	local bank = ba * h0 + bb * h1 + dba * g0 + dbb * g1
	local height = ya * h0 + yb * h1 + dya * g0 + dyb * g1 + bank * u
	local along = (yb - ya) * e + dya * e0 + dyb * e1 + ((bb - ba) * e + dba * e0 + dbb * e1) * u
	local ca, cb = data[a + C], data[b + C]
	if ca ~= 0 or cb ~= 0 then
		local dca, dcb = data[a + DC], data[b + DC]
		local crown = ca * h0 + cb * h1 + dca * g0 + dcb * g1
		local side = math.abs(u)
		local shape = if side < ROUNDING then u * u / (2 * ROUNDING) else side - ROUNDING / 2
		height -= crown * shape
		along -= ((cb - ca) * e + dca * e0 + dcb * e1) * shape
		bank -= crown * math.clamp(u / ROUNDING, -1, 1)
	end
	return height, along, bank
end
RoadSurface.relief = relief

-- Paved width left and right of the centre line at s.
local function widths(t: Table, s: number): (number, number)
	local data, step = t.data, t.step
	local i = math.min(s // step, t.count - 1)
	local f = s / step - i
	local a = i * STRIDE
	local l, r = data[a + LEFT], data[a + RIGHT]
	return l + (data[a + STRIDE + LEFT] - l) * f, r + (data[a + STRIDE + RIGHT] - r) * f
end
RoadSurface.widths = widths

local function normalOf(tx: number, tz: number, along: number, across: number, u: number, k: number): vector
	-- Arc length at the offset radius differs from the centre line.
	local g = along / (1 + u * k)
	return vector.normalize(vector.create(-g * tx + across * tz, 1, -g * tz - across * tx))
end

-- World position and surface normal at road coordinates (for builders).
function RoadSurface.at(t: Table, s: number, u: number): (vector, vector)
	local data, step = t.data, t.step
	s = math.clamp(s, 0, t.length)
	local i = math.min(s // step, t.count - 1)
	local f = s / step - i
	local a = i * STRIDE
	local b = a + STRIDE
	local f2 = f * f
	local f3 = f2 * f
	local h0, h1 = 2 * f3 - 3 * f2 + 1, 3 * f2 - 2 * f3
	local g0, g1 = (f3 - 2 * f2 + f) * step, (f3 - f2) * step
	local e = 6 * (f - f2) / step
	local e0, e1 = 1 - 4 * f + 3 * f2, 3 * f2 - 2 * f
	local x = data[a + X] * h0 + data[b + X] * h1 + data[a + TX] * g0 + data[b + TX] * g1
	local z = data[a + Z] * h0 + data[b + Z] * h1 + data[a + TZ] * g0 + data[b + TZ] * g1
	local tx = (data[b + X] - data[a + X]) * e + data[a + TX] * e0 + data[b + TX] * e1
	local tz = (data[b + Z] - data[a + Z]) * e + data[a + TZ] * e0 + data[b + TZ] * e1
	local size = math.sqrt(tx * tx + tz * tz)
	tx /= size
	tz /= size
	local k = data[a + K] + (data[b + K] - data[a + K]) * f
	local height, along, across = relief(t, s, u)
	return vector.create(x - tz * u, height, z + tx * u), normalOf(tx, tz, along, across, u, k)
end

local function inside(area: Area, x: number, z: number): boolean
	local xs, zs = area.xs, area.zs
	local result = false
	local j = #xs
	for i = 1, #xs do
		local zi, zj = zs[i], zs[j]
		if (zi > z) ~= (zj > z) and x < (xs[j] - xs[i]) * (z - zi) / (zj - zi) + xs[i] then
			result = not result
		end
		j = i
	end
	return result
end

local function surfaceOf(field: Field, road: number, s: number): PhysicsTypes.SurfaceId
	for _, range in field.surfaceRanges[road] do
		if s >= range.from and s < range.to then
			return range.surface
		end
	end
	return field.surfaces[road]
end

--[[
	Surface at (x, z) seen from height y: height, unit normal, material - or nil beside the road.
	Updates `hint`; afterwards hint.road, hint.s and hint.u are the road coordinates of the point (hint.area > 0:
	the point is in a junction corner or on a lot and the road coordinates are those of the call before).
]]
function RoadSurface.sample(
	field: Field,
	x: number,
	y: number,
	z: number,
	hint: Hint
): (number?, vector?, PhysicsTypes.SurfaceId?)
	local ceiling = y + ABOVE
	if hint.road > 0 then
		local t = field.tables[hint.road]
		local s, u, beyond, tx, tz, k = project(t, x, z, hint.s)
		local left, right = widths(t, s)
		if beyond == 0 and u >= -left and u <= right then
			local height, along, across = relief(t, s, u)
			if height <= ceiling and height >= y - BELOW then
				hint.s, hint.u, hint.area = s, u, 0
				return height, normalOf(tx, tz, along, across, u, k), surfaceOf(field, hint.road, s)
			end
		end
	end

	local best = -math.huge
	local normal: vector? = nil
	local surface: PhysicsTypes.SurfaceId? = nil
	local key = cellKey(x, z)
	local areas = field.areaCells[key]
	if areas then
		for _, index in areas do
			local area = field.areas[index]
			local height = area.y + (x - area.x) * area.slopeX + (z - area.z) * area.slopeZ
			if height > best and height <= ceiling and inside(area, x, z) then
				best = height
				normal = vector.normalize(vector.create(-area.slopeX, 1, -area.slopeZ))
				surface = area.surface
				hint.area = index
			end
		end
	end
	local cell = field.cells[key]
	if cell then
		local n = #cell
		local i = 1
		while i < n do
			-- One run = consecutive stations of the same road; a hairpin makes several runs.
			local road, first = cell[i], cell[i + 1]
			local t = field.tables[road]
			local data = t.data
			local nearest, distance = first, math.huge
			local previous = first
			while i < n and cell[i] == road and cell[i + 1] - previous <= 4 do
				previous = cell[i + 1]
				local dx, dz = data[previous * STRIDE + X] - x, data[previous * STRIDE + Z] - z
				local d = dx * dx + dz * dz
				if d < distance then
					nearest, distance = previous, d
				end
				i += 2
			end
			local s, u, beyond, tx, tz, k = project(t, x, z, nearest * t.step)
			if beyond == 0 then
				local left, right = widths(t, s)
				if u >= -left and u <= right then
					local height, along, across = relief(t, s, u)
					-- The margin prefers the road over an equal junction corner: it keeps the hint alive.
					if height > best - 1e-6 and height <= ceiling then
						best = height
						normal = normalOf(tx, tz, along, across, u, k)
						surface = surfaceOf(field, road, s)
						hint.road, hint.s, hint.u, hint.area = road, s, u, 0
					end
				end
			end
		end
	end
	if normal then
		return best, normal, surface
	end
	hint.road, hint.area = 0, 0
	return nil, nil, nil
end

--[[
	Ray against the road surface: distance along `direction` (unit length), normal, material; nil without a hit within
	maxDistance. Made for wheel rays, i.e. a few metres and steeper than about 45 degrees.
]]
function RoadSurface.cast(
	field: Field,
	hint: Hint,
	origin: vector,
	direction: vector,
	maxDistance: number
): (number?, vector?, PhysicsTypes.SurfaceId?)
	if direction.y > -0.5 then
		return nil, nil, nil
	end
	local px, pz = origin.x, origin.z
	local distance = 0
	local normal: vector? = nil
	local surface: PhysicsTypes.SurfaceId? = nil
	for _ = 1, 4 do
		local height, n, id = RoadSurface.sample(field, px, origin.y, pz, hint)
		if not height or not n then
			return nil, nil, nil
		end
		normal, surface = n, id
		local denominator = vector.dot(direction, n)
		distance = vector.dot(vector.create(px, height, pz) - origin, n) / denominator
		local qx, qz = origin.x + direction.x * distance, origin.z + direction.z * distance
		local move = math.abs(qx - px) + math.abs(qz - pz)
		px, pz = qx, qz
		-- Within 3 cm the tangent plane is exact to a few hundredths of a millimetre.
		if move < 0.03 then
			break
		end
	end
	if distance < 0 or distance > maxDistance then
		return nil, nil, nil
	end
	return distance, normal, surface
end

-- The same as a `Types.GroundQuery` for one car.
function RoadSurface.groundQuery(field: Field): PhysicsTypes.GroundQuery
	local hint = RoadSurface.newHint()
	return function(origin: vector, direction: vector, maxDistance: number): PhysicsTypes.GroundHit?
		local distance, normal, surface = RoadSurface.cast(field, hint, origin, direction, maxDistance)
		if distance and normal and surface then
			return { distance = distance, normal = normal, surface = surface, velocity = vector.zero }
		end
		return nil
	end
end

local function insert(cells: { [number]: { number } }, key: number): { number }
	local cell = cells[key]
	if not cell then
		cell = {}
		cells[key] = cell
	end
	return cell
end

-- Builds the grid. Costs once per district and machine; see "query cost" in tests/world_roads_drive.spec.luau.
function RoadSurface.newField(
	tables: { Table },
	surfaces: { PhysicsTypes.SurfaceId },
	surfaceRanges: { { SurfaceRange } },
	areas: { Area }
): Field
	local cells: { [number]: { number } } = {}
	for road, t in tables do
		local data = t.data
		for i = 0, t.count, 2 do
			local a = i * STRIDE
			local x, z = data[a + X], data[a + Z]
			local reach = math.max(data[a + LEFT], data[a + RIGHT]) + 2 * t.step + 1
			for cx = (x - reach) // CELL, (x + reach) // CELL do
				for cz = (z - reach) // CELL, (z + reach) // CELL do
					local nx = math.clamp(x, cx * CELL, (cx + 1) * CELL) - x
					local nz = math.clamp(z, cz * CELL, (cz + 1) * CELL) - z
					if nx * nx + nz * nz <= reach * reach then
						local cell = insert(cells, cellKey(cx * CELL, cz * CELL))
						table.insert(cell, road)
						table.insert(cell, i)
					end
				end
			end
		end
	end
	local areaCells: { [number]: { number } } = {}
	for index, area in areas do
		local x0, x1 = math.min(table.unpack(area.xs)), math.max(table.unpack(area.xs))
		local z0, z1 = math.min(table.unpack(area.zs)), math.max(table.unpack(area.zs))
		for cx = x0 // CELL, x1 // CELL do
			for cz = z0 // CELL, z1 // CELL do
				table.insert(insert(areaCells, cellKey(cx * CELL, cz * CELL)), index)
			end
		end
	end
	return {
		tables = tables,
		surfaces = surfaces,
		surfaceRanges = surfaceRanges,
		areas = areas,
		cells = cells,
		areaCells = areaCells,
	}
end

return table.freeze(RoadSurface)
