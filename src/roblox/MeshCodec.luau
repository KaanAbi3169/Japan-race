--!strict
--!native
--[[
	Decoder for the chunked mesh modules (ARCHITECTURE.md section 6) and the rules that map part
	names to wheels. Pure: usable in the CLI tests.
]]
local MeshCodec = {}

MeshCodec.MAX_TRIANGLES = 20000
-- The index type allows 65 535, but EditableMesh stops at 60 000 (engine reference, "Limitations").
MeshCodec.MAX_VERTICES = 60000

export type Part = {
	name: string,
	material: string,
	pivot: { [any]: number }, -- { x, y, z } as list or with keys
	vertices: number,
	triangles: number,
	chunks: { string },
}

export type Geometry = {
	positions: { vector }, -- metres, recentred on the bounding box
	normals: { vector },
	uvs: { vector }, -- z unused
	indices: { { number } }, -- triangles, 1-based
	normalIndices: { { number } }?, -- nil = the same as indices
	center: vector, -- bounding box centre in the vehicle's mesh frame
}

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function MeshCodec.base64(text: string): buffer
	local values: { [number]: number } = {}
	for i = 1, 64 do
		values[string.byte(ALPHABET, i)] = i - 1
	end
	local length = #text
	while length > 0 and string.byte(text, length) == 61 do -- "="
		length -= 1
	end
	local out = buffer.create(length * 3 // 4)
	local size = buffer.len(out)
	local at, accumulator, bits = 0, 0, 0
	for i = 1, length do
		local value = values[string.byte(text, i)]
		if not value then
			error(`invalid base64 character at {i}`, 2)
		end
		accumulator = bit32.bor(bit32.lshift(bit32.band(accumulator, 0xFFFF), 6), value)
		bits += 6
		if bits >= 8 then
			bits -= 8
			if at < size then
				buffer.writeu8(out, at, bit32.band(bit32.rshift(accumulator, bits), 0xFF))
				at += 1
			end
		end
	end
	return out
end

function MeshCodec.pivot(part: Part): vector
	local p = part.pivot :: any
	return vector.create(p.x or p[1] or 0, p.y or p[2] or 0, p.z or p[3] or 0)
end

function MeshCodec.decode(part: Part, data: buffer): Geometry
	local n, t = part.vertices, part.triangles
	if n < 3 or n > MeshCodec.MAX_VERTICES or t < 1 or t > MeshCodec.MAX_TRIANGLES then
		error(`part "{part.name}": {n} vertices / {t} triangles are outside the mesh limits`, 2)
	end
	local expected = n * 6 + n * 3 + n * 4 + t * 6
	if buffer.len(data) ~= expected then
		error(`part "{part.name}": {buffer.len(data)} bytes, expected {expected}`, 2)
	end
	local positions: { vector } = {}
	local normals: { vector } = {}
	local uvs: { vector } = {}
	local low: vector = vector.one * math.huge
	local high: vector = vector.one * -math.huge
	for i = 0, n - 1 do
		local p = vector.create(
			buffer.readi16(data, i * 6),
			buffer.readi16(data, i * 6 + 2),
			buffer.readi16(data, i * 6 + 4)
		) * 1e-4
		positions[i + 1] = p
		low = vector.min(low, p)
		high = vector.max(high, p)
		local a = n * 6 + i * 3
		local normal = vector.create(buffer.readi8(data, a), buffer.readi8(data, a + 1), buffer.readi8(data, a + 2))
		local length = vector.magnitude(normal)
		normals[i + 1] = if length > 0 then normal / length else vector.create(0, 1, 0)
		local b = n * 9 + i * 4
		uvs[i + 1] = vector.create(buffer.readu16(data, b) / 65535, buffer.readu16(data, b + 2) / 65535, 0)
	end
	local center = (low + high) / 2
	for i = 1, n do
		positions[i] -= center
	end
	local indices: { { number } } = {}
	local offset = n * 13
	for i = 0, t - 1 do
		local a = buffer.readu16(data, offset + i * 6) + 1
		local b = buffer.readu16(data, offset + i * 6 + 2) + 1
		local c = buffer.readu16(data, offset + i * 6 + 4) + 1
		if a > n or b > n or c > n then
			error(`part "{part.name}": triangle {i} refers to a missing vertex`, 2)
		end
		indices[i + 1] = { a, b, c }
	end
	return {
		positions = positions,
		normals = normals,
		uvs = uvs,
		indices = indices,
		center = center + MeshCodec.pivot(part),
	}
end

export type WheelRole = {
	corner: number, -- 1 FL, 2 FR, 3 RL, 4 RR; 0 = one shared wheel, to be placed at several corners
	axle: number?, -- of a shared wheel: 1 front, 2 rear, nil = both
	spins: boolean, -- false: steers and travels with the wheel but does not rotate (caliper)
}

local CORNERS: { { string } } = { { "fl", "1" }, { "fr", "2" }, { "rl", "3" }, { "rr", "4" } }

--[[
	nil = body part. A wheel part contains wheel/tire/tyre/rim/disc/caliper/hub in its name; the
	corner comes from a token fl/fr/rl/rr, otherwise from the pivot, otherwise it is shared: by the
	axle that a token front/rear names (`wheel_rear_tire`), or by all four corners.
]]
function MeshCodec.wheelRole(name: string, pivot: vector): WheelRole?
	local tokens: { [string]: boolean } = {}
	local wheel, fixed = false, false
	for token in string.gmatch(string.lower(name), "%a+") do
		tokens[token] = true
		if
			token == "wheel"
			or token == "tire"
			or token == "tyre"
			or token == "rim"
			or token == "disc"
			or token == "hub"
		then
			wheel = true
		elseif token == "caliper" then
			wheel, fixed = true, true
		end
	end
	if not wheel or tokens.steering or tokens.arch or tokens.spare then
		return nil
	end
	for corner, names in CORNERS do
		if tokens[names[1]] then
			return { corner = corner, spins = not fixed }
		end
	end
	if math.abs(pivot.x) > 0.3 and math.abs(pivot.z) > 0.3 then
		return { corner = (if pivot.z < 0 then 1 else 3) + (if pivot.x > 0 then 1 else 0), spins = not fixed }
	end
	local axle = if tokens.front then 1 elseif tokens.rear then 2 else nil
	return { corner = 0, axle = axle, spins = not fixed }
end

-- The corners of a shared wheel
function MeshCodec.corners(role: WheelRole): (number, number)
	if role.corner > 0 then
		return role.corner, role.corner
	elseif role.axle then
		return role.axle * 2 - 1, role.axle * 2
	end
	return 1, 4
end

-- Rows { steering angle in rad, m }, rising angles: how far a drawn wheel may rise above its designed place.
export type WheelRoom = { { number } }

--[[
	The physics lets a wheel travel to its bump stop, where some tires stand beyond the wheel opening. Only the picture
	is limited: at most the room of the design at this steering angle, never below the designed place. nil = no limit.
]]
function MeshCodec.wheelLift(room: WheelRoom?, steer: number, lift: number): number
	if not room or #room == 0 or lift <= 0 then
		return lift
	end
	local angle = math.abs(steer)
	local limit = room[#room][2]
	for i, row in room do
		if angle <= row[1] then
			local before = room[i - 1]
			local share = if before then (angle - before[1]) / (row[1] - before[1]) else 1
			limit = if before then before[2] + (row[2] - before[2]) * share else row[2]
			break
		end
	end
	return math.min(lift, limit)
end

return table.freeze(MeshCodec)
