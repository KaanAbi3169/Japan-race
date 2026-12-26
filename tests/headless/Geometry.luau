--!nonstrict
--!native
--[[
	Headless stand-in, NOT Roblox: exact rays, spheres and closest points against boxes, wedges and cylinders (studs).
	Mesh parts are treated as their bounding box. Lookup: uniform grid in the ground plane.
]]
local Geometry = {}

export type Shape = {
	part: any,
	kind: "Block" | "Wedge" | "Cylinder",
	half: vector,
	p: vector,
	r: vector,
	u: vector,
	b: vector,
	low: vector,
	high: vector,
	cells: { number }?, -- nil = in the list of large shapes
	mark: number,
}

local CELL = 40
local dot, create, abs = vector.dot, vector.create, math.abs

function Geometry.place(shape: any, cf: any, size: vector)
	shape.p, shape.r, shape.u, shape.b = cf._p, cf._r, cf._u, cf._b
	shape.half = size / 2
	local reach = vector.abs(shape.r) * shape.half.x
		+ vector.abs(shape.u) * shape.half.y
		+ vector.abs(shape.b) * shape.half.z
	shape.low, shape.high = shape.p - reach, shape.p + reach
end

function Geometry.newIndex(): any
	return { cells = {}, large = {}, dynamic = {}, stamp = 0 }
end

function Geometry.insert(index: any, shape: Shape)
	local x0, x1 = shape.low.x // CELL, shape.high.x // CELL
	local z0, z1 = shape.low.z // CELL, shape.high.z // CELL
	if (x1 - x0 + 1) * (z1 - z0 + 1) > 400 then
		index.large[shape] = true
		shape.cells = nil
		return
	end
	local cells = {}
	for x = x0, x1 do
		for z = z0, z1 do
			local key = x * 65536 + z
			local list = index.cells[key]
			if not list then
				list = {}
				index.cells[key] = list
			end
			list[shape] = true
			table.insert(cells, key)
		end
	end
	shape.cells = cells
end

function Geometry.remove(index: any, shape: Shape)
	index.large[shape] = nil
	index.dynamic[shape] = nil
	for _, key in shape.cells or {} do
		index.cells[key][shape] = nil
	end
	shape.cells = nil
end

-- All shapes whose bounding box touches low..high
-- Do the boxes of two shapes overlap? Separating axes.
function Geometry.overlap(a: any, b: any): boolean
	local between = b.p - a.p
	local function apart(axis: vector): boolean
		if dot(axis, axis) < 1e-9 then
			return false
		end
		local function reach(s: any): number
			return s.half.x * abs(dot(s.r, axis)) + s.half.y * abs(dot(s.u, axis)) + s.half.z * abs(dot(s.b, axis))
		end
		return abs(dot(between, axis)) > reach(a) + reach(b)
	end
	local mine, other = { a.r, a.u, a.b }, { b.r, b.u, b.b }
	for i = 1, 3 do
		if apart(mine[i]) or apart(other[i]) then
			return false
		end
		for k = 1, 3 do
			if apart(vector.cross(mine[i], other[k])) then
				return false
			end
		end
	end
	return true
end

function Geometry.near(index: any, low: vector, high: vector): { Shape }
	index.stamp += 1
	local stamp, out = index.stamp, {}
	local function test(shape: Shape)
		if shape.mark ~= stamp then
			shape.mark = stamp
			local a, b = shape.low, shape.high
			if a.x <= high.x and b.x >= low.x and a.y <= high.y and b.y >= low.y and a.z <= high.z and b.z >= low.z then
				table.insert(out, shape)
			end
		end
	end
	for shape in index.large do
		test(shape)
	end
	for shape in index.dynamic do
		test(shape)
	end
	for x = low.x // CELL, high.x // CELL do
		for z = low.z // CELL, high.z // CELL do
			local list = index.cells[x * 65536 + z]
			if list then
				for shape in list do
					test(shape)
				end
			end
		end
	end
	return out
end

local function toLocal(s: Shape, v: vector): vector
	return create(dot(s.r, v), dot(s.u, v), dot(s.b, v))
end

local function toWorld(s: Shape, v: vector): vector
	return s.r * v.x + s.u * v.y + s.b * v.z
end

-- Fraction 0..1 of `direction` at which the ray enters, plus the world normal. A ray that starts inside sees nothing.
function Geometry.ray(s: Shape, origin: vector, direction: vector): (number?, vector?)
	local o, d, h = toLocal(s, origin - s.p), toLocal(s, direction), s.half
	local enter, leave = -math.huge, math.huge
	local normal = vector.zero
	local function plane(n: vector, limit: number): boolean -- inside: n.x <= limit
		local speed, distance = dot(n, d), limit - dot(n, o)
		if abs(speed) < 1e-12 then
			return distance >= 0
		end
		local t = distance / speed
		if speed < 0 then
			if t > enter then
				enter, normal = t, n
			end
		else
			leave = math.min(leave, t)
		end
		return enter <= leave
	end
	if not plane(create(1, 0, 0), h.x) or not plane(create(-1, 0, 0), h.x) then
		return nil, nil
	end
	if s.kind == "Cylinder" then
		local radius = math.min(h.y, h.z)
		local a = d.y * d.y + d.z * d.z
		local b = o.y * d.y + o.z * d.z
		local c = o.y * o.y + o.z * o.z - radius * radius
		if a < 1e-12 then
			if c > 0 then
				return nil, nil
			end
		else
			local root = b * b - a * c
			if root < 0 then
				return nil, nil
			end
			root = math.sqrt(root)
			local t = (-b - root) / a
			if t > enter then
				enter = t
				normal = create(0, o.y + d.y * t, o.z + d.z * t) / radius
			end
			leave = math.min(leave, (-b + root) / a)
		end
	else
		if not plane(create(0, -1, 0), h.y) or not plane(create(0, 0, 1), h.z) then
			return nil, nil
		end
		if s.kind == "Wedge" then
			-- The slope runs from the lower front edge (-Z) to the upper back edge (+Z).
			if not plane(vector.normalize(create(0, h.z, -h.y)), 0) then
				return nil, nil
			end
		elseif not plane(create(0, 1, 0), h.y) or not plane(create(0, 0, -1), h.z) then
			return nil, nil
		end
	end
	if enter > leave or enter < 0 or enter > 1 then
		return nil, nil
	end
	return enter, toWorld(s, normal)
end

-- Signed distance (negative inside), nearest surface point and outward normal, all in world space
function Geometry.closest(s: Shape, point: vector): (number, vector, vector)
	local q, h = toLocal(s, point - s.p), s.half
	local target, outward, inside, depth = q, vector.zero, false, 0
	if s.kind == "Block" then
		target = vector.clamp(q, -h, h)
		inside = target == q
		if inside then
			local dx, dy, dz = h.x - abs(q.x), h.y - abs(q.y), h.z - abs(q.z)
			if dx <= dy and dx <= dz then
				depth, outward = dx, create(if q.x < 0 then -1 else 1, 0, 0)
			elseif dy <= dz then
				depth, outward = dy, create(0, if q.y < 0 then -1 else 1, 0)
			else
				depth, outward = dz, create(0, 0, if q.z < 0 then -1 else 1)
			end
		end
	else
		local x = math.clamp(q.x, -h.x, h.x)
		local dx, side = h.x - abs(q.x), create(if q.x < 0 then -1 else 1, 0, 0)
		local flat = create(0, q.y, q.z)
		if s.kind == "Cylinder" then
			local radius = math.min(h.y, h.z)
			local length = vector.magnitude(flat)
			local radial = if length > 1e-9 then flat / length else create(0, 1, 0)
			target = create(x, 0, 0) + radial * math.min(length, radius)
			inside = length <= radius and dx >= 0
			depth, outward = radius - length, radial
		else
			local slope = vector.normalize(create(0, h.z, -h.y))
			local above, below, behind = dot(slope, flat), -h.y - q.y, q.z - h.z
			if above <= 0 and below <= 0 and behind <= 0 then
				target, inside = create(x, q.y, q.z), dx >= 0
				depth, outward = -above, slope
				if -below < depth then
					depth, outward = -below, create(0, -1, 0)
				end
				if -behind < depth then
					depth, outward = -behind, create(0, 0, 1)
				end
			else
				local best = math.huge
				local corners = { create(0, -h.y, -h.z), create(0, -h.y, h.z), create(0, h.y, h.z) }
				for i = 1, 3 do
					local a, edge = corners[i], corners[i % 3 + 1] - corners[i]
					local near = a + edge * math.clamp(dot(flat - a, edge) / dot(edge, edge), 0, 1)
					local distance = vector.magnitude(flat - near)
					if distance < best then
						best, target = distance, near + create(x, 0, 0)
					end
				end
			end
		end
		if inside and dx < depth then
			depth, outward = dx, side
		end
	end
	if inside then
		return -depth, s.p + toWorld(s, q + outward * depth), toWorld(s, outward)
	end
	local gap = q - target
	local distance = vector.magnitude(gap)
	return distance, s.p + toWorld(s, target), if distance > 0 then toWorld(s, gap / distance) else vector.zero
end

-- Sphere tracing: fraction of `direction` at first touch. Shapes that already overlap at the start are not reported.
function Geometry.sphere(s: Shape, origin: vector, radius: number, direction: vector): (number?, vector?, vector?)
	local length = vector.magnitude(direction)
	local travelled = 0
	for step = 1, 200 do
		local distance, point, normal = Geometry.closest(s, origin + direction * (travelled / length))
		distance -= radius
		if step == 1 and distance <= 0 then
			return nil, nil, nil
		elseif distance < 1e-3 then
			return travelled / length, point, normal
		end
		travelled += distance
		if travelled > length then
			return nil, nil, nil
		end
	end
	return nil, nil, nil
end

return Geometry
