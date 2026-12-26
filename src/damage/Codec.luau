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
		i16(dent.x / DamageTypes.DENT_POSITION_UNIT)
		i16(dent.y / DamageTypes.DENT_POSITION_UNIT)
		i16(dent.z / DamageTypes.DENT_POSITION_UNIT)
		for _, component in { dent.dx, dent.dy, dent.dz } do
			buffer.writei8(data, at, math.round(component * 127))
			at += 1
		end
		u8(dent.depth / LENGTH_UNIT)
		u8(dent.radius / LENGTH_UNIT)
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
	local function i8(): number
		at += 1
		return buffer.readi8(data, at - 1)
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
		local unit, limit = DamageTypes.DENT_POSITION_UNIT, DamageTypes.DENT_POSITION_LIMIT
		local dent: DamageTypes.Dent = {
			x = check(i16() * unit, limit),
			y = check(i16() * unit, limit),
			z = check(i16() * unit, limit),
			dx = check(i8() / 127, 1),
			dy = check(i8() / 127, 1),
			dz = check(i8() / 127, 1),
			depth = check(u8() * LENGTH_UNIT, DamageTypes.MAX_CRUSH),
			radius = check(u8() * LENGTH_UNIT, DamageTypes.MAX_DENT_RADIUS),
		}
		if dent.depth <= 0 or dent.radius <= 0 then
			valid = false
		end
		state.dents[i] = dent
	end
	if not valid then
		return nil, "value out of range"
	end
	return state, nil
end

return table.freeze(Codec)
