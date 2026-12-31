--!strict
--!native
--[[
	Snapshot of the traffic near one player for an UnreliableRemoteEvent at about 10 Hz. Every snapshot is complete:
	a lost one does not matter, and a vehicle that is missing has gone. MAX_VEHICLES keeps a snapshot below the
	1000 byte limit of unreliable events.

	Little-endian. Header: u8 version, u8 count, f64 time (shared clock, s). Then per vehicle, 13 bytes:
	  u8  id
	  u8  kind (3 bits) | colour (3 bits) | indicator (2 bits)
	  u16 x, u16 z  (0.05 m from -1638.4 m)     u16 y  (0.01 m from -50 m)
	  u16 heading (1/65536 turn)                i8 pitch, i8 roll  (0.002 rad)
	  u8  speed (7 bits, 0.25 m/s) | brake (1 bit)
]]
local TrafficTypes = require("./TrafficTypes")
local VehicleKinds = require("./VehicleKinds")

export type State = {
	id: number,
	kind: number,
	colour: number,
	position: vector,
	heading: number,
	pitch: number,
	roll: number,
	speed: number,
	brake: boolean,
	indicator: number,
}
export type Snapshot = { time: number, vehicles: { State } }

local TrafficCodec = {}

local VERSION = 1
local HEADER = 10
local SIZE = 13
local ORIGIN = -1638.4 -- m
local GRID = 0.05 -- m
local LOW = -50 -- m
local TILT = 0.002 -- rad
local SPEED = 0.25 -- m/s
local TURN = 2 * math.pi

TrafficCodec.SEND_RATE = 10 -- Hz
TrafficCodec.HEADER = HEADER
TrafficCodec.SIZE = SIZE
TrafficCodec.MAX_VEHICLES = 72

local function quantize(value: number, low: number, high: number): number
	return if value == value then math.clamp(math.round(value), low, high) else 0
end

-- `scratch` keeps the vehicles in range between calls so that nothing but the buffer is allocated.
local scratch: { TrafficTypes.Vehicle } = {}

--[[
	Vehicles within `radius` of `center`, or all without a centre; the first MAX_VEHICLES of them.
	Send the result at once: it is a buffer of its own.
]]
function TrafficCodec.encode(time: number, vehicles: { TrafficTypes.Vehicle }, center: vector?, radius: number?): buffer
	local count = 0
	local reach = (radius or math.huge) ^ 2
	for _, v in vehicles do
		if center then
			local dx, dz = v.position.x - center.x, v.position.z - center.z
			if dx * dx + dz * dz > reach then
				continue
			end
		end
		if count == TrafficCodec.MAX_VEHICLES then
			break
		end
		count += 1
		scratch[count] = v
	end
	local b = buffer.create(HEADER + count * SIZE)
	buffer.writeu8(b, 0, VERSION)
	buffer.writeu8(b, 1, count)
	buffer.writef64(b, 2, time)
	for i = 1, count do
		local v = scratch[i]
		local at = HEADER + (i - 1) * SIZE
		local p = v.position
		buffer.writeu8(b, at, v.id)
		buffer.writeu8(b, at + 1, (v.kind - 1) + (v.colour - 1) * 8 + v.indicator * 64)
		buffer.writeu16(b, at + 2, quantize((p.x - ORIGIN) / GRID, 0, 65535))
		buffer.writeu16(b, at + 4, quantize((p.z - ORIGIN) / GRID, 0, 65535))
		buffer.writeu16(b, at + 6, quantize((p.y - LOW) / 0.01, 0, 65535))
		buffer.writeu16(b, at + 8, quantize(v.heading / TURN % 1 * 65536, 0, 65536) % 65536)
		buffer.writei8(b, at + 10, quantize(v.pitch / TILT, -127, 127))
		buffer.writei8(b, at + 11, quantize(v.roll / TILT, -127, 127))
		buffer.writeu8(b, at + 12, quantize(v.speed / SPEED, 0, 127) + (if v.brake then 128 else 0))
	end
	table.clear(scratch) -- do not keep removed vehicles alive
	return b
end

-- nil for anything that is not a well-formed snapshot.
function TrafficCodec.decode(payload: unknown): Snapshot?
	if type(payload) ~= "buffer" then
		return nil
	end
	local b = payload :: buffer
	local size = buffer.len(b)
	if size < HEADER or buffer.readu8(b, 0) ~= VERSION then
		return nil
	end
	local count = buffer.readu8(b, 1)
	local time = buffer.readf64(b, 2)
	if count > TrafficCodec.MAX_VEHICLES or size ~= HEADER + count * SIZE or time ~= time or math.abs(time) > 1e12 then
		return nil
	end
	local vehicles: { State } = {}
	local seen: { [number]: boolean } = {}
	for i = 1, count do
		local at = HEADER + (i - 1) * SIZE
		local id = buffer.readu8(b, at)
		local look = buffer.readu8(b, at + 1)
		local kind, colour = bit32.band(look, 7) + 1, bit32.band(bit32.rshift(look, 3), 7) + 1
		local indicator = bit32.rshift(look, 6)
		if id == 0 or seen[id] or indicator > 2 or not VehicleKinds.KINDS[kind] or not VehicleKinds.COLOURS[colour] then
			return nil
		end
		seen[id] = true
		local motion = buffer.readu8(b, at + 12)
		vehicles[i] = {
			id = id,
			kind = kind,
			colour = colour,
			position = vector.create(
				ORIGIN + buffer.readu16(b, at + 2) * GRID,
				LOW + buffer.readu16(b, at + 6) * 0.01,
				ORIGIN + buffer.readu16(b, at + 4) * GRID
			),
			heading = buffer.readu16(b, at + 8) / 65536 * TURN,
			pitch = buffer.readi8(b, at + 10) * TILT,
			roll = buffer.readi8(b, at + 11) * TILT,
			speed = bit32.band(motion, 127) * SPEED,
			brake = motion >= 128,
			indicator = indicator,
		}
	end
	return { time = time, vehicles = vehicles }
end

return table.freeze(TrafficCodec)
