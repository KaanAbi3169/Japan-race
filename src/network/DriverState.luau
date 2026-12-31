--!strict
--[[
	Compact presentation state of a car (client -> server -> other clients). It drives visuals of
	remote cars. The server also feeds rpm and engine temperature into progressive engine wear,
	where a false value can only spare or harm the sender's own engine; nothing else of value may
	be derived from it.
	Layout: u16 sequence, i8 steer, u8 throttle, u8 brake, i8 gear, u16 rpm, u8 flags,
	u8 engine temperature (degC) = 10 bytes.
]]
local DriverState = {}

export type DriverState = {
	sequence: number,
	steer: number, -- -1..1 of full lock
	throttle: number,
	brake: number,
	gear: number,
	rpm: number,
	engineTemperature: number, -- degC, 0..255
	handbrake: boolean,
	lights: boolean,
}

DriverState.SIZE = 10
DriverState.SEND_RATE = 15 -- Hz
local MAX_GEAR = 12

function DriverState.encode(state: DriverState): buffer
	local b = buffer.create(DriverState.SIZE)
	local function round(x: number, lo: number, hi: number): number
		return if x == x then math.clamp(math.round(x), lo, hi) else 0
	end
	buffer.writeu16(b, 0, state.sequence % 65536)
	buffer.writei8(b, 2, round(state.steer * 127, -127, 127))
	buffer.writeu8(b, 3, round(state.throttle * 255, 0, 255))
	buffer.writeu8(b, 4, round(state.brake * 255, 0, 255))
	buffer.writei8(b, 5, round(state.gear, -1, MAX_GEAR))
	buffer.writeu16(b, 6, round(state.rpm, 0, 65535))
	buffer.writeu8(b, 8, (if state.handbrake then 1 else 0) + (if state.lights then 2 else 0))
	buffer.writeu8(b, 9, round(state.engineTemperature, 0, 255))
	return b
end

-- Accepts anything a client may send; nil = malformed.
function DriverState.decode(payload: unknown): DriverState?
	if type(payload) ~= "buffer" then
		return nil
	end
	local b = payload :: buffer
	if buffer.len(b) ~= DriverState.SIZE then
		return nil
	end
	local gear, steer, flags = buffer.readi8(b, 5), buffer.readi8(b, 2), buffer.readu8(b, 8)
	if gear < -1 or gear > MAX_GEAR or steer < -127 or flags > 3 then
		return nil
	end
	return {
		sequence = buffer.readu16(b, 0),
		steer = steer / 127,
		throttle = buffer.readu8(b, 3) / 255,
		brake = buffer.readu8(b, 4) / 255,
		gear = gear,
		rpm = buffer.readu16(b, 6),
		engineTemperature = buffer.readu8(b, 9),
		handbrake = bit32.band(flags, 1) ~= 0,
		lights = bit32.band(flags, 2) ~= 0,
	}
end

-- Unreliable events arrive out of order; true when `sequence` is newer (with wrap-around).
function DriverState.isNewer(sequence: number, last: number): boolean
	local delta = (sequence - last) % 65536
	return delta > 0 and delta < 32768
end

return table.freeze(DriverState)
