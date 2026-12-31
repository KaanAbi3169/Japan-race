--!strict
--!native
--[[
	Visible shape of a damaged car, derived from its compact dent list. Pure: every client that knows the list and the
	mesh computes the same vertices. Only + - * / sqrt, floor and comparisons are used, no sin, exp or random numbers
	whose last digits could differ between devices.

	Each dent is a chain of shears, one direction at a time:
	  1. press:  along the push. A flat contact face, creased edges, linear crumple zone behind it.
	  2. buckle: sheet that got shorter folds outwards, up or sideways.
	Along its own direction a shear never overtakes itself (slope below 1), so the chain is one-to-one: nothing folds
	through anything else. The step of a point is also limited to a share of its distance to what must stay whole
	(cabin, wheels), so no point can ever get in there.
	See docs/vehicle-design/deformation.md.
]]
local DamageTypes = require("./Types")
local Profile = require("./Profile")

type Dent = DamageTypes.Dent

export type Wheel = { x: number, y: number, z: number, halfWidth: number, radius: number }

export type Guard = {
	low: vector, -- cabin box, body frame
	high: vector,
	wheels: { Wheel },
	lamps: { Profile.Box }, -- glass does not crumple: around these the surface is pressed, but not creased
	plates: { Profile.Box }, -- number plates: move as one flat piece
	halfWidth: number,
	groundY: number,
	height: number,
	centerZ: number,
	clearance: number, -- body-frame y: nothing is pushed below it
}

type Push = {
	dent: number, -- its place in the list
	position: vector,
	direction: vector,
	across: vector, -- horizontal, along the contact face
	along: vector, -- the other way along the face, mostly up
	depth: number,
	plateau: number, -- m around the contact that is pressed flat
	reach: number, -- m, nothing happens from here on
	length: number, -- m of car that crumples behind the contact
	lamps: { vector }, -- seen along the push: middle x, y, and z along it
	lampSizes: { vector }, -- half size x, y, and z along the push
	upright: number, -- 1 = push from ahead, behind or the side, 0 = from above or below
	seed: number,
}

-- A number plate with its frame: everything inside the box moves by `way`, plus `tilt` (z per m of x and y).
type Plate = { low: vector, high: vector, center: vector, way: vector, tilt: vector }

export type Shape = { guard: Guard, pushes: { Push }, plates: { Plate } }

export type Mesh = {
	positions: { vector },
	normals: { vector },
	uvs: { vector },
	indices: { { number } }, -- 1-based
	normalIndices: { { number } }?, -- nil = the same as indices
	center: vector, -- of the positions, mesh frame
}

local Deformation = {}

local SLOPE = 0.6 -- steepest compression: 1 m of car keeps at least 0.4 m
local WHEEL_ROOM = 0.05 -- m around the tire for steering and travel
-- Per direction x, y, z of the push: deepest visible dent and crumple zone, m
local LIMIT = vector.create(0.28, 0.12, 0.66)
local LENGTH = vector.create(0.45, 0.30, 1.35)
local CREASE = 0.45 -- share of the depth by which the pressed face is uneven
local HURT = 0.3 -- m, way of a surface that counts as fully damaged
local NEEDLE = 0.03 -- height by length of a face
local CREASED = 0.97 -- cosine; a corner that differs more from its neighbours is a crease
local CALM = 0.15 -- m, transition of the creases around a lamp
local ELASTIC = 0.05 -- compression without folds
local TENT = 0.33 -- height of the one big fold per length and compression
local CRUMPLE = 0.2 -- m, height of the small folds at full compression

local LONG = 0.25 -- m; a longer edge is split where it would have to bend
local BEND = 0.008 -- m
local ROUNDS = 4 -- of splitting in halves
local PLATE_ROOM = vector.create(0.09, 0.03, 0.07) -- around a plate: frame and screws
local TILT = 0.35 -- of a plate at most
local STANDOFF = 0.06 -- m that a plate may stand off the dented metal

-- Upper bound for the way of any single point through one dent, m
Deformation.MAX_STEP = 0.8

function Deformation.guard(profile: Profile.Profile, lamps: { Profile.Box }?, plates: { Profile.Box }?): Guard
	local w, h, l = profile.halfWidth, profile.height, 2 * profile.halfLength
	local wheels: { Wheel } = {}
	for i, box in profile.wheels do
		wheels[i] = {
			x = box.center.x,
			y = box.center.y,
			z = box.center.z,
			halfWidth = box.half.x + WHEEL_ROOM,
			radius = box.half.y + WHEEL_ROOM,
		}
	end
	return {
		low = vector.create(-0.68 * w, profile.groundY + 0.15 * h, profile.centerZ - 0.17 * l),
		high = vector.create(0.68 * w, profile.groundY + 0.86 * h, profile.centerZ + 0.24 * l),
		wheels = wheels,
		lamps = lamps or {},
		plates = plates or {},
		halfWidth = w,
		groundY = profile.groundY,
		height = h,
		centerZ = profile.centerZ,
		clearance = profile.groundY + 0.12 * h,
	}
end

-- m to the nearest thing that must stay whole; 0 inside
function Deformation.room(guard: Guard, point: vector): number
	local px, py, pz = point.x, point.y, point.z
	local low, high = guard.low, guard.high
	local x = math.max(low.x - px, px - high.x, 0)
	local y = math.max(low.y - py, py - high.y, 0)
	local z = math.max(low.z - pz, pz - high.z, 0)
	local nearest = x * x + y * y + z * z
	for _, wheel in guard.wheels do
		local dy, dz = py - wheel.y, pz - wheel.z
		local radial = math.max(math.sqrt(dy * dy + dz * dz) - wheel.radius, 0)
		local axial = math.max(math.abs(px - wheel.x) - wheel.halfWidth, 0)
		nearest = math.min(nearest, radial * radial + axial * axial)
	end
	return math.sqrt(nearest)
end

local function blend(direction: vector, values: vector): number
	local d = direction * direction
	return d.x * values.x + d.y * values.y + d.z * values.z
end

local function finite(...: number): boolean
	for i = 1, select("#", ...) do
		if not (math.abs((select(i, ...))) < 100) then
			return false -- also NaN
		end
	end
	return true
end

function Deformation.shape(guard: Guard, dents: { Dent }): Shape
	local pushes: { Push } = {}
	for number, dent in dents do
		local raw = vector.create(dent.dx, dent.dy, dent.dz)
		local size = vector.magnitude(raw)
		local real = finite(dent.x, dent.y, dent.z, dent.depth, dent.radius)
		if real and size > 0.5 and size < 2 and dent.depth > 0 and dent.radius > 0 then
			local direction = raw / size
			local limit = blend(direction, LIMIT)
			-- Close to the depth while it is small, never beyond the limit
			local ratio = dent.depth / limit
			local depth = dent.depth / math.sqrt(1 + ratio * ratio)
			local flat = math.sqrt(direction.x * direction.x + direction.z * direction.z)
			local across = if flat > 0.1
				then vector.create(direction.z, 0, -direction.x) / flat
				else vector.create(1, 0, 0)
			-- DamageModel: radius = 0.25 + 0.35 * width of the contact + 0.5 * depth
			local plateau = math.max(0.06, 0.4 * (dent.radius - 0.25 - 0.5 * dent.depth) / 0.35)
			local position = vector.create(dent.x, dent.y, dent.z)
			local along = vector.cross(direction, across)
			local lamps: { vector }, lampSizes: { vector } = {}, {}
			for i, lamp in guard.lamps do
				local offset = lamp.center - position
				lamps[i] =
					vector.create(vector.dot(offset, across), vector.dot(offset, along), vector.dot(offset, direction))
				local half = lamp.half
				lampSizes[i] = vector.create(
					vector.dot(half, vector.abs(across)),
					vector.dot(half, vector.abs(along)),
					vector.dot(half, vector.abs(direction))
				)
			end
			table.insert(pushes, {
				dent = number,
				position = position,
				direction = direction,
				across = across,
				along = along,
				lamps = lamps,
				lampSizes = lampSizes,
				depth = depth,
				plateau = plateau,
				reach = math.max(dent.radius, plateau + 0.12 + 0.9 * depth),
				length = math.max(blend(direction, LENGTH), depth / SLOPE),
				upright = flat * flat,
				seed = 7.31 * dent.x + 3.17 * dent.y + 5.73 * dent.z,
			})
		end
	end
	local shape: Shape = { guard = guard, pushes = pushes, plates = {} }
	for i, box in guard.plates do
		shape.plates[i] = Deformation.plate(shape, box)
	end
	return shape
end

-- 0..1..0 with period 1; its kinks are the creases
local function zigzag(x: number): number
	return math.abs(2 * (x - math.floor(x)) - 1)
end

-- Position seen along the push: beside it (two directions) and along it
local function seen(push: Push, point: vector): (number, number, number)
	local offset = point - push.position
	return vector.dot(offset, push.across), vector.dot(offset, push.along), vector.dot(offset, push.direction)
end

-- Share of the push that arrives this far beside the contact
local function spread(push: Push, a: number, b: number): number
	local side = math.sqrt(a * a + b * b)
	if side <= push.plateau then
		return 1
	elseif side >= push.reach then
		return 0
	end
	local v = (side - push.plateau) / (push.reach - push.plateau)
	return (1 - v) * (1 - v) * (1 + v)
end

-- Folds at a point: how much the sheet is squeezed there and the height of the small folds.
local function folding(push: Push, a: number, b: number, t: number): (number, number)
	-- The sheet is squeezed evenly all along the crumple zone.
	local squeeze = math.min(push.depth * spread(push, a, b) / push.length, SLOPE) - ELASTIC
	if squeeze <= 0 or t >= push.length then
		return 0, 0
	end
	squeeze *= push.upright
	local ahead = math.max(t, 0) / push.length
	local small = CRUMPLE * squeeze * (1 - ahead * ahead)
	for i, lamp in push.lamps do
		local size = push.lampSizes[i]
		-- The lamp itself has been pushed, by `depth` or, close to a wheel, by less.
		local moved = push.depth * (1 - math.max(lamp.z, 0) / push.length)
		local along = math.max(lamp.z + 0.4 * moved - size.z - t, t - lamp.z - moved - size.z)
		local distance = math.max(math.abs(a - lamp.x) - size.x, math.abs(b - lamp.y) - size.y, along, 0)
		small = math.min(small, 0.4 * distance)
	end
	return squeeze, small
end

--[[
	One dent. Every shear asks for the coordinates of the point as it is by then: the way along one direction depends on
	the position across it, never on where the point came from. That keeps the whole chain one-to-one.
]]
local function press(guard: Guard, push: Push, point: vector): vector
	local a, b, t = seen(push, point)
	local weight = if t < push.length then spread(push, a, b) else 0
	if weight == 0 then
		return point
	end
	local seed = push.seed
	-- 0 at a lamp, in front of it and behind it: creases of the face must not depend on t.
	local rough = 1
	for i, lamp in push.lamps do
		local size = push.lampSizes[i]
		rough = math.min(rough, math.max(math.abs(a - lamp.x) - size.x, math.abs(b - lamp.y) - size.y, 0) / CALM)
	end
	local crease = 0.4 * zigzag(1.5 * a + 0.7 * b + seed)
		+ 0.35 * zigzag(-1.7 * a + 2.9 * b + 1.7 * seed)
		+ 0.25 * zigzag(4.1 * a - 2.3 * b + 2.9 * seed)
	local dull = CREASE * (0.5 + rough * (crease - 0.5))
	local pressed = push.depth * weight * (1 - math.max(t, 0) / push.length) * (1 - dull)
	-- A door soon reaches the limit; without creases in the limit itself it would be smooth.
	local limit = SLOPE * Deformation.room(guard, point) * (1 - math.abs(push.direction.x) * dull)
	local moved = math.min(pressed, limit)
	local result = point + push.direction * moved
	if result.y < point.y and result.y < guard.clearance then
		result = vector.create(result.x, math.min(point.y, guard.clearance), result.z)
	end
	if push.upright < 0.05 then
		return result
	end

	-- Up: nothing at the sill, all of it at the bonnet
	local a2, b2, t2 = seen(push, result)
	local squeeze, small = folding(push, a2, b2, t2)
	if squeeze == 0 then
		return result
	end
	local rise = math.clamp(((result.y - guard.groundY) / guard.height - 0.35) / 0.3, 0, 1)
	local tent = math.max(0, 1 - math.abs(t2 / push.length - 0.6) / 0.4)
	local up = rise
		* (
			TENT * squeeze * push.length * tent * (1 - 0.3 * zigzag(1.2 * a2 + seed))
			+ small * zigzag(3.4 * t2 + 1.3 * a2 + seed)
			+ 0.6 * small * zigzag(5.3 * t2 - 3.1 * a2 + 1.3 * seed)
		)
	result += vector.create(0, math.min(up, SLOPE * Deformation.room(guard, result)), 0)

	-- Across: outwards, so that it does not depend on the side of the car
	local a3, b3, t3 = seen(push, result)
	local _, fold = folding(push, a3, b3, t3)
	local across = push.across
	local far = (result.x * across.x + (result.z - guard.centerZ) * across.z)
		/ (guard.halfWidth * math.abs(across.x) + 2 * guard.halfWidth * math.abs(across.z))
	local out = math.clamp(2 * far, -1, 1)
		* fold
		* (zigzag(3.9 * t3 + 1.7 * b3 + seed) + 0.6 * zigzag(5.9 * t3 - 3.7 * b3 + 2.1 * seed))
	local room = SLOPE * Deformation.room(guard, result)
	return result + across * math.clamp(out, -room, room)
end

-- `point` in the body frame, see Profile.meshOrigin
function Deformation.displace(shape: Shape, point: vector): vector
	for _, push in shape.pushes do
		point = press(shape.guard, push, point)
	end
	return point
end

-- The flat piece that fits best to what the metal behind the plate does
function Deformation.plate(shape: Shape, box: Profile.Box): Plate
	local ways: { vector } = {}
	local sum, tiltX, tiltY = vector.zero, 0, 0
	for i = -2, 2 do
		for j = -1, 1 do
			local point = box.center + vector.create(i / 2 * box.half.x, j * box.half.y, 0)
			local way = Deformation.displace(shape, point) - point
			table.insert(ways, way)
			sum += way
			tiltX += way.z * i
			tiltY += way.z * j
		end
	end
	local mean = sum / #ways
	-- Least squares over the 5 x 3 points
	local tilt = vector.create(
		math.clamp(tiltX / 30 * 2 / box.half.x, -TILT, TILT),
		math.clamp(tiltY / 10 / box.half.y, -TILT, TILT),
		0
	)
	-- Outwards until no metal shows in front of it
	local outwards = if box.center.z < shape.guard.centerZ then -1 else 1
	local lift, at = 0, 0
	for i = -2, 2 do
		for j = -1, 1 do
			at += 1
			local flat = mean.z + tilt.x * i / 2 * box.half.x + tilt.y * j * box.half.y
			lift = math.max(lift, outwards * (ways[at].z - flat))
		end
	end
	return {
		low = box.center - box.half - PLATE_ROOM,
		high = box.center + box.half + PLATE_ROOM,
		center = box.center,
		way = vector.create(mean.x, math.max(mean.y, 0), mean.z + outwards * math.min(lift, STANDOFF)),
		tilt = tilt,
	}
end

-- Number plates of a mesh: the large flat faces at the ends of the car
function Deformation.plates(mesh: Mesh, origin: vector): { Profile.Box }
	local result: { Profile.Box } = {}
	for _, outwards in { -1, 1 } do
		local low, high = vector.one * math.huge, vector.one * -math.huge
		for _, corner in mesh.indices do
			local a, b, c = mesh.positions[corner[1]], mesh.positions[corner[2]], mesh.positions[corner[3]]
			local longest = math.max(vector.magnitude(a - b), vector.magnitude(b - c), vector.magnitude(c - a))
			if longest > LONG and a.z * outwards > 0 then
				low = vector.min(low, vector.min(a, b, c))
				high = vector.max(high, vector.max(a, b, c))
			end
		end
		if low.x <= high.x then
			table.insert(result, { center = (low + high) / 2 + mesh.center + origin, half = (high - low) / 2 })
		end
	end
	return result
end

-- Pieces that lie completely in the space of a plate move with it.
local function holdPlates(shape: Shape, indices: { { number } }, twin: { number }, old: { vector }, new: { vector })
	for _, plate in shape.plates do
		if plate.way == vector.zero and plate.tilt == vector.zero then
			continue
		end
		local inside: { [number]: boolean } = {}
		local any = false
		for i, p in old do
			if twin[i] == i and vector.clamp(p, plate.low, plate.high) == p then
				inside[i], any = true, true
			end
		end
		local again = any
		while again do
			again = false
			for _, corner in indices do
				local a, b, c = twin[corner[1]], twin[corner[2]], twin[corner[3]]
				if (inside[a] or inside[b] or inside[c]) and not (inside[a] and inside[b] and inside[c]) then
					inside[a], inside[b], inside[c] = nil, nil, nil
					again = true
				end
			end
		end
		for i in inside do
			local p = old[i]
			new[i] = p + plate.way + vector.create(0, 0, vector.dot(plate.tilt, p - plate.center))
		end
	end
end

-- Does the face lie on its back, or did it become much more of a needle than it was?
local function spoilt(a: vector, b: vector, c: vector, a2: vector, b2: vector, c2: vector): boolean
	local before, after = vector.cross(b - a, c - a), vector.cross(b2 - a2, c2 - a2)
	if vector.dot(before, after) < 0 then
		return true
	end
	local function slimness(normal: vector, u: vector, v: vector, w: vector): number
		local longest = math.max(vector.dot(u, u), vector.dot(v, v), vector.dot(w, w))
		return if longest > 0 then vector.magnitude(normal) / longest else 0
	end
	local now = slimness(after, b2 - a2, c2 - b2, a2 - c2)
	return now < NEEDLE and now < 0.4 * slimness(before, b - a, c - b, a - c)
end

--[[
	Numbers (in shape.pushes) of the dents that can reach a part (a sphere in the body frame), in order. The others do
	not change it, so a part is up to date as long as these stay the same.
]]
function Deformation.touching(shape: Shape, center: vector, radius: number): { number }
	local result = {}
	for i, push in shape.pushes do
		local offset = center - push.position
		local t = vector.dot(offset, push.direction)
		if t - radius < push.length and vector.magnitude(offset - push.direction * t) - radius < push.reach then
			table.insert(result, i)
			radius += Deformation.MAX_STEP -- it may have moved that far
		end
	end
	return result
end

function Deformation.only(shape: Shape, chosen: { number }): Shape
	local pushes: { Push } = {}
	for _, i in chosen do
		table.insert(pushes, shape.pushes[i])
	end
	return { guard = shape.guard, pushes = pushes, plates = shape.plates }
end

--[[
	Faces between two vertices far apart can still end up reversed or as needles. Such a face becomes a rigid piece that
	moves by the mean of its corners; a neighbour that is spoilt by that joins the piece. Pieces only grow, so this ends.
]]
local function settle(
	guard: Guard,
	indices: { { number } },
	twin: { number },
	old: { vector },
	new: { vector },
	breathe: () -> ()
)
	local piece: { [number]: { number } } = {}
	local suspects = indices
	local around: { [number]: { { number } } }? = nil -- faces at each vertex, needed for the second round only
	while true do
		-- A list: the order must be the same on every device, or sums differ in the last digit.
		local grown: { { number } } = {}
		for k, corner in suspects do
			local a, b, c = twin[corner[1]], twin[corner[2]], twin[corner[3]]
			local still = new[a] == old[a] and new[b] == old[b] and new[c] == old[c]
			local joined = piece[a] ~= nil and piece[a] == piece[b] and piece[a] == piece[c]
			if not still and not joined and spoilt(old[a], old[b], old[c], new[a], new[b], new[c]) then
				local target = piece[a] or { a }
				piece[a] = target
				for _, i in { b, c } do
					local other = piece[i] or { i }
					if other ~= target then
						for _, member in other do
							table.insert(target, member)
							piece[member] = target
						end
					end
				end
				table.insert(grown, target)
			end
			if k % 256 == 0 then
				breathe()
			end
		end
		if #grown == 0 then
			return
		end
		local faces: { [number]: { { number } } } = around or {}
		if not around then
			for _, corner in indices do
				for _, i in corner do
					local list = faces[twin[i]]
					if list then
						table.insert(list, corner)
					else
						faces[twin[i]] = { corner }
					end
				end
			end
			around = faces
			breathe()
		end
		suspects = {}
		local done: { [{ number }]: boolean } = {}
		for _, members in grown do
			if done[members] or piece[members[1]] ~= members then
				continue -- joined another one meanwhile
			end
			done[members] = true
			local sum = vector.zero
			for _, i in members do
				sum += new[i] - old[i]
			end
			local mean = sum / #members
			for _, i in members do
				if old[i].y + mean.y < math.min(old[i].y, guard.clearance) then
					mean = vector.create(mean.x, 0, mean.z)
					break
				end
			end
			for _, i in members do
				if Deformation.room(guard, old[i] + mean) <= 0 then
					mean = vector.zero
					break
				end
			end
			for _, i in members do
				new[i] = old[i] + mean
				for _, corner in faces[i] do
					table.insert(suspects, corner)
				end
			end
			breathe()
		end
	end
end

--[[
	The same mesh with more vertices along long edges that have to bend: a sill has some only at its ends. The first
	vertices stay as they were. An edge is judged by its two ends alone, so all its faces, also of other parts, agree.
]]
function Deformation.refine(shape: Shape, mesh: Mesh, origin: vector, pause: (() -> ())?): Mesh
	local offset = mesh.center + origin
	local positions, normals, uvs = mesh.positions, mesh.normals, mesh.uvs
	local short: { { number } }, long: { { number } } = {}, {}
	if #shape.pushes == 0 or mesh.normalIndices then
		return mesh
	end
	for _, corner in mesh.indices do
		local a, b, c = positions[corner[1]], positions[corner[2]], positions[corner[3]]
		local ab, bc, ca = b - a, c - b, a - c
		local longest = math.max(vector.dot(ab, ab), vector.dot(bc, bc), vector.dot(ca, ca))
		table.insert(if longest > LONG * LONG then long else short, corner)
	end
	if pause then
		pause()
	end
	local function bends(a: vector, b: vector): boolean
		if vector.magnitude(b - a) <= LONG then
			return false
		end
		if a.x > b.x or a.x == b.x and (a.y > b.y or a.y == b.y and a.z > b.z) then
			a, b = b, a
		end
		a += offset
		b += offset
		local a2, b2 = Deformation.displace(shape, a), Deformation.displace(shape, b)
		for i = 1, 3 do
			local at = i / 4
			local straight = a2 + (b2 - a2) * at
			if vector.magnitude(Deformation.displace(shape, a + (b - a) * at) - straight) > BEND then
				return true
			end
		end
		return false
	end
	local middle: { [number]: number } = {} -- of an edge; 0 = stays whole
	for _ = 1, ROUNDS do
		local count = #positions
		local function split(i: number, j: number): number
			local key = math.min(i, j) * 65536 + math.max(i, j)
			local known = middle[key]
			if known then
				return known
			end
			local result = 0
			if bends(positions[i], positions[j]) then
				if positions == mesh.positions then
					positions, normals, uvs = table.clone(positions), table.clone(normals), table.clone(uvs)
				end
				table.insert(positions, (positions[i] + positions[j]) / 2)
				local sum = normals[i] + normals[j]
				table.insert(normals, if vector.magnitude(sum) > 0.05 then vector.normalize(sum) else normals[i])
				table.insert(uvs, (uvs[i] + uvs[j]) / 2)
				result = #positions
			end
			middle[key] = result
			return result
		end
		local faces: { { number } } = {}
		for k, corner in long do
			local a, b, c = corner[1], corner[2], corner[3]
			local ab, bc, ca = split(a, b), split(b, c), split(c, a)
			if ab + bc + ca == 0 then
				table.insert(faces, corner)
			else
				-- Cut off the corners between two split edges, then the rest
				if ab == 0 and ca == 0 or bc == 0 and ab == 0 or bc == 0 and ca == 0 then
					local p, q, s, m = a, b, c, ab
					if bc > 0 then
						p, q, s, m = b, c, a, bc
					elseif ca > 0 then
						p, q, s, m = c, a, b, ca
					end
					table.insert(faces, { p, m, s })
					table.insert(faces, { m, q, s })
				elseif ab > 0 and bc > 0 and ca > 0 then
					table.insert(faces, { a, ab, ca })
					table.insert(faces, { ab, b, bc })
					table.insert(faces, { ca, bc, c })
					table.insert(faces, { ab, bc, ca })
				else
					local p, q, s, m, n = a, b, c, ab, ca -- whole edge: q to s
					if ca == 0 then
						p, q, s, m, n = b, c, a, bc, ab
					elseif ab == 0 then
						p, q, s, m, n = c, a, b, ca, bc
					end
					table.insert(faces, { p, m, n })
					table.insert(faces, { m, q, s })
					table.insert(faces, { m, s, n })
				end
			end
			if pause and k % 64 == 0 then
				pause()
			end
		end
		if #positions == count then
			break
		end
		long = faces
	end
	if positions == mesh.positions then
		return mesh
	end
	return {
		positions = positions,
		normals = normals,
		uvs = uvs,
		indices = table.move(long, 1, #long, #short + 1, short),
		center = mesh.center,
	}
end

--[[
	Deforms one part. Returns nil if no vertex moves; long edges are split first, see refine. origin: Profile.meshOrigin. pause: called now and then, may yield.
	Normals keep what the original shading had and add only the change of the surface, so untouched areas look exactly
	as before.
]]
function Deformation.mesh(shape: Shape, original: Mesh, origin: vector, pause: (() -> ())?): Mesh?
	local breathe: () -> () = pause or function() end
	local mesh = Deformation.refine(shape, original, origin, pause)
	local count = #mesh.positions
	local offset = mesh.center + origin
	local old: { vector }, new: { vector } = table.create(count, vector.zero), table.create(count, vector.zero)
	local touched = false
	for i, p in mesh.positions do
		local point = p + offset
		old[i] = point
		new[i] = Deformation.displace(shape, point)
		touched = touched or new[i] ~= point
		if i % 256 == 0 then
			breathe()
		end
	end
	if not touched then
		return nil
	end

	-- Seams of the texture double vertices. twin: the first one at the same place.
	local first: { [vector]: number } = {}
	local twin: { number } = table.create(count, 0)
	for i, p in old do
		local at = first[p] or i
		first[p] = at
		twin[i] = at
	end
	breathe()
	holdPlates(shape, mesh.indices, twin, old, new)
	settle(shape.guard, mesh.indices, twin, old, new, breathe)
	for i, at in twin do
		new[i] = new[at]
	end
	local affected: { { number } } = {}
	for _, corner in mesh.indices do
		local a, b, c = corner[1], corner[2], corner[3]
		if new[a] ~= old[a] or new[b] ~= old[b] or new[c] ~= old[c] then
			table.insert(affected, corner)
		end
	end
	breathe()

	-- Vertices at one place that were shaded alike stay alike.
	local shade: { [number]: number } = {}
	local alike: { [number]: { number } } = {}
	for _, corner in affected do
		for _, i in corner do
			if not shade[i] then
				local group = alike[twin[i]] or {}
				alike[twin[i]] = group
				local found = i
				for _, other in group do
					if vector.dot(mesh.normals[other], mesh.normals[i]) > 0.98 then
						found = other
						break
					end
				end
				if found == i then
					table.insert(group, i)
				end
				shade[i] = found
			end
		end
	end
	breathe()
	local change: { [number]: vector } = {}
	local area: { [number]: number } = {}
	local turns: { [{ number }]: vector } = {}
	local facing: { [{ number }]: vector } = {}
	for k, corner in affected do
		local a, b, c = corner[1], corner[2], corner[3]
		local before = vector.cross(old[b] - old[a], old[c] - old[a])
		local after = vector.cross(new[b] - new[a], new[c] - new[a])
		local size, sizeAfter = vector.magnitude(before), vector.magnitude(after)
		if size > 1e-9 and sizeAfter > 1e-9 then
			local turned = after / sizeAfter - before / size
			turns[corner], facing[corner] = turned, after / sizeAfter
			for _, i in corner do
				local at = shade[i]
				change[at] = (change[at] or vector.zero) + turned * size
				area[at] = (area[at] or 0) + size
			end
		end
		if k % 512 == 0 then
			breathe()
		end
	end
	local function turn(normal: vector, by: vector): vector
		local result = normal + by
		local length = vector.magnitude(result)
		return if length > 0.05 then result / length else normal
	end
	local normals = table.clone(mesh.normals)
	for i, at in shade do
		if change[at] then
			normals[i] = turn(mesh.normals[i], change[at] / area[at])
		end
	end
	-- Sheet metal breaks into flat pieces: a face that turned another way than its surroundings gets its own shading.
	local normalIndices = table.clone(mesh.normalIndices or mesh.indices)
	for k, corner in mesh.indices do
		local turned = turns[corner]
		if turned then
			local own = nil
			for at, i in corner do
				local face = facing[corner]
				local flat = turn(mesh.normals[i], turned)
				-- Folded edges are shaded at an angle to begin with: that must not end up behind the face.
				if vector.dot(flat, face) < 0.1 and vector.dot(mesh.normals[i], face - turned) >= 0 then
					flat = face
				end
				if vector.dot(flat, normals[i]) < CREASED then
					local split = own or table.clone(normalIndices[k])
					own = split
					table.insert(normals, flat)
					split[at] = #normals
				end
			end
			if own then
				normalIndices[k] = own
			end
		end
	end
	breathe()

	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, p in new do
		low, high = vector.min(low, p), vector.max(high, p)
	end
	local center = (low + high) / 2
	for i, p in new do
		new[i] = p - center
	end
	return {
		positions = new,
		normals = normals,
		uvs = mesh.uvs,
		indices = mesh.indices,
		normalIndices = normalIndices,
		center = center - origin,
	}
end

--[[
	The simple way, for box bodies and for cars whose mesh cannot be edited: a box gets shorter where it is pushed in,
	never longer. Returns its new middle and size and how hurt it is, 0..1.
]]
function Deformation.box(shape: Shape, center: vector, size: vector): (vector, vector, number)
	local half = size / 2
	local low, high, worst = center - half, center + half, 0
	local function inwards(axis: vector, u: vector, v: vector): number
		local sum = 0
		for i = -1, 1 do
			for j = -1, 1 do
				local point = center + (axis + 0.7 * i * u + 0.7 * j * v) * half
				local moved = Deformation.displace(shape, point) - point
				worst = math.max(worst, vector.magnitude(moved))
				sum += math.max(0, -vector.dot(moved, axis))
			end
		end
		return math.min(sum / 9, 0.8 * vector.dot(half, vector.abs(axis)))
	end
	local x, y, z = vector.create(1, 0, 0), vector.create(0, 1, 0), vector.create(0, 0, 1)
	low += vector.create(inwards(-x, y, z), inwards(-y, x, z), inwards(-z, x, y))
	high -= vector.create(inwards(x, y, z), inwards(y, x, z), inwards(z, x, y))
	return (low + high) / 2, high - low, math.min(worst / HURT, 1)
end

return table.freeze(Deformation)
