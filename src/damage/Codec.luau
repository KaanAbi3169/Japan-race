--!strict
--[[
	Binary format for replication and persistence, little-endian, 109 + 11 bytes per dent
	(max. 241 with 12 dents). Half a quantisation step is the largest round-trip error.

	  u8  version                    u8 x20 zones (5 mm)
	  u8 x4 glass, x4 lights, x2 mirrors, x9 parts, x6 scratches (1/255)
	  u16 x7 health (1/65535)
	  4 wheels: i16 toe, i16 camber (1e-5 rad), u8 brake, u8 damper, u16 inflation, u8 leak, u8 attached
	  u16 coolant, frame, frameHistory      u8 dent count
	  dents: i16 x3 position (1 cm), i8 x3 direction (1/127), u8 depth, u8 radius (5 mm)
	  u16 CRC-16/CCITT over everything before it
]]
local DamageTypes = require("./Types")
local State = require("./State")

type DamageState = DamageTypes.DamageState

local Codec = {}

local BASE_SIZE = 109
local DENT_SIZE = 11
local ANGLE_UNIT = 1e-5
local LENGTH_UNIT = DamageTypes.DENT_LENGTH_UNIT

Codec.BASE_SIZE = BASE_SIZE
Codec.DENT_SIZE = DENT_SIZE
Codec.MAX_SIZE = BASE_SIZE + DENT_SIZE * DamageTypes.MAX_DENTS

local function crc16(data: buffer, length: number): number
	local crc = 0xFFFF
	for i = 0, length - 1 do
		crc = bit32.bxor(crc, bit32.lshift(buffer.readu8(data, i), 8))
		for _ = 1, 8 do
			if bit32.btest(crc, 0x8000) then
				crc = bit32.band(bit32.bxor(bit32.lshift(crc, 1), 0x1021), 0xFFFF)
			else
				crc = bit32.band(bit32.lshift(crc, 1), 0xFFFF)
			end
		end
	end
	return crc
end

local function writeDent(data: buffer, at: number, dent: DamageTypes.Dent)
	for i, value in { dent.x, dent.y, dent.z } do
		buffer.writei16(data, at + 2 * i - 2, math.round(value / DamageTypes.DENT_POSITION_UNIT))
	end
	for i, value in { dent.dx, dent.dy, dent.dz } do
		buffer.writei8(data, at + 5 + i, math.round(value * 127))
	end
	buffer.writeu8(data, at + 9, math.round(dent.depth / LENGTH_UNIT))
	buffer.writeu8(data, at + 10, math.round(dent.radius / LENGTH_UNIT))
end

-- nil = out of range
local function readDent(data: buffer, at: number): DamageTypes.Dent?
	local unit, limit = DamageTypes.DENT_POSITION_UNIT, DamageTypes.DENT_POSITION_LIMIT + 1e-9
	local dent: DamageTypes.Dent = {
		x = buffer.readi16(data, at) * unit,
		y = buffer.readi16(data, at + 2) * unit,
		z = buffer.readi16(data, at + 4) * unit,
		dx = buffer.readi8(data, at + 6) / 127,
		dy = buffer.readi8(data, at + 7) / 127,
		dz = buffer.readi8(data, at + 8) / 127,
		depth = buffer.readu8(data, at + 9) * LENGTH_UNIT,
		radius = buffer.readu8(data, at + 10) * LENGTH_UNIT,
	}
	local valid = math.max(math.abs(dent.x), math.abs(dent.y), math.abs(dent.z)) <= limit
		and math.max(math.abs(dent.dx), math.abs(dent.dy), math.abs(dent.dz)) <= 1 + 1e-9
		and dent.depth > 0
		and dent.depth <= DamageTypes.MAX_CRUSH + 1e-9
		and dent.radius > 0
		and dent.radius <= DamageTypes.MAX_DENT_RADIUS + 1e-9
	return if valid then dent else nil
end

-- Invalid fields are replaced as described in State.sanitize; never errors.
function Codec.encode(input: DamageState): buffer
	local state = State.sanitize(input)
	local size = BASE_SIZE + DENT_SIZE * #state.dents
	local data = buffer.create(size)
	local at = 0
	local function u8(value: number)
		buffer.writeu8(data, at, math.round(value))
		at += 1
	end
	local function u16(value: number)
		buffer.writeu16(data, at, math.round(value))
		at += 2
	end
	local function i16(value: number)
		buffer.writei16(data, at, math.round(value))
		at += 2
	end
	local function units(list: { number })
		for _, value in list do
			u8(value * 255)
		end
	end

	u8(DamageTypes.VERSION)
	for _, crush in state.zones do
		u8(crush / LENGTH_UNIT)
	end
	units(state.glass)
	units(state.lights)
	units(state.mirrors)
	units(state.parts)
	units(state.scratches)
	for _, health in state.health do
		u16(health * 65535)
	end
	for _, wheel in state.wheels do
		i16(wheel.toe / ANGLE_UNIT)
		i16(wheel.camber / ANGLE_UNIT)
		u8(wheel.brake * 255)
		u8(wheel.damper * 255)
		u16(wheel.inflation * 65535)
		u8(wheel.leak * 255)
		u8(wheel.attached)
	end
	u16(state.coolant * 65535)
	u16(state.frame * 65535)
	u16(state.frameHistory * 65535)
	u8(#state.dents)
	for _, dent in state.dents do
		writeDent(data, at, dent)
		at += DENT_SIZE
	end
	buffer.writeu16(data, at, crc16(data, at))
	return data
end

-- Returns the state, or nil and the reason. Never errors, whatever is passed in.
function Codec.decode(input: any): (DamageState?, string?)
	if type(input) ~= "buffer" then
		return nil, "not a buffer"
	end
	local data = input :: buffer
	local size = buffer.len(data)
	if size < BASE_SIZE or size > Codec.MAX_SIZE or (size - BASE_SIZE) % DENT_SIZE ~= 0 then
		return nil, "bad size"
	end
	if buffer.readu8(data, 0) ~= DamageTypes.VERSION then
		return nil, "unknown version"
	end
	if crc16(data, size - 2) ~= buffer.readu16(data, size - 2) then
		return nil, "bad checksum"
	end

	-- A matching checksum does not prove an honest sender, so ranges are still checked.
	local valid = true
	local at = 1
	local function check(value: number, limit: number): number
		if math.abs(value) > limit + 1e-9 then
			valid = false
		end
		return value
	end
	local function u8(): number
		at += 1
		return buffer.readu8(data, at - 1)
	end
	local function u16(): number
		at += 2
		return buffer.readu16(data, at - 2)
	end
	local function i16(): number
		at += 2
		return buffer.readi16(data, at - 2)
	end
	local function units(list: { number })
		for i = 1, #list do
			list[i] = u8() / 255
		end
	end

	local state = State.new()
	for i = 1, #state.zones do
		state.zones[i] = check(u8() * LENGTH_UNIT, DamageTypes.MAX_CRUSH)
	end
	units(state.glass)
	units(state.lights)
	units(state.mirrors)
	units(state.parts)
	units(state.scratches)
	for i = 1, #state.health do
		state.health[i] = u16() / 65535
	end
	for _, wheel in state.wheels do
		wheel.toe = check(i16() * ANGLE_UNIT, DamageTypes.MAX_TOE)
		wheel.camber = check(i16() * ANGLE_UNIT, DamageTypes.MAX_CAMBER)
		wheel.brake = u8() / 255
		wheel.damper = u8() / 255
		wheel.inflation = u16() / 65535
		wheel.leak = u8() / 255
		wheel.attached = check(u8(), 1)
	end
	state.coolant = u16() / 65535
	state.frame = u16() / 65535
	state.frameHistory = u16() / 65535
	if state.frameHistory < state.frame then
		valid = false
	end
	local count = u8()
	if BASE_SIZE + count * DENT_SIZE ~= size then
		return nil, "bad dent count"
	end
	for i = 1, count do
		local dent = readDent(data, at)
		at += DENT_SIZE
		if not dent then
			return nil, "value out of range"
		end
		state.dents[i] = dent
	end
	if not valid then
		return nil, "value out of range"
	end
	return state, nil
end

--[[
	The dents alone as text for an attribute of the car model: whoever sees the car, now or later, can shape it. Hex digits,
	DENT_TEXT characters per dent, at most 264.
]]
Codec.DENT_TEXT = 2 * DENT_SIZE

function Codec.dentsToText(dents: { DamageTypes.Dent }): string
	local clean = State.sanitize({ dents = dents }).dents
	local pieces = table.create(#clean * DENT_SIZE)
	local data = buffer.create(DENT_SIZE)
	for _, dent in clean do
		writeDent(data, 0, dent)
		for i = 0, DENT_SIZE - 1 do
			table.insert(pieces, string.format("%02x", buffer.readu8(data, i)))
		end
	end
	return table.concat(pieces)
end

-- nil = not such a text. Never errors, whatever is passed in.
function Codec.dentsFromText(text: any): { DamageTypes.Dent }?
	if type(text) ~= "string" or #text % Codec.DENT_TEXT ~= 0 or string.find(text, "%X") then
		return nil
	end
	local count = #text // Codec.DENT_TEXT
	if count > DamageTypes.MAX_DENTS then
		return nil
	end
	local data = buffer.create(#text // 2)
	for i = 0, buffer.len(data) - 1 do
		buffer.writeu8(data, i, tonumber(string.sub(text, 2 * i + 1, 2 * i + 2), 16) :: number)
	end
	local dents: { DamageTypes.Dent } = {}
	for i = 1, count do
		local dent = readDent(data, (i - 1) * DENT_SIZE)
		if not dent then
			return nil
		end
		dents[i] = dent
	end
	return dents
end

return table.freeze(Codec)
