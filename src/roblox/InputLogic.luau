--!strict
--[[
	Device-independent driving input rules (pure): deadzones, digital smoothing, automatic
	brake/reverse, hill hold, automatic clutch. The Roblox side only feeds raw values in.
]]
local Types = require("../physics/Types")

local InputLogic = {}

export type Raw = {
	throttle: number, -- 0..1 "forward" pedal
	brake: number, -- 0..1 "stop / back" pedal
	steer: number, -- -1..1
	digitalPedals: boolean, -- keys: values are ramped
	digitalSteer: boolean,
	handbrake: boolean,
	clutch: boolean,
}

export type State = {
	throttle: number,
	brake: number,
	steer: number,
	reversing: boolean,
	parked: boolean, -- hill hold
	stillTime: number, -- s without pedals and without motion in any direction
	holdTime: number,
	clutch: number,
}

local PARK_SPEED = 0.3 -- m/s below which a car without pedals is held
local PARK_DELAY = 0.2 -- s; a spinning car passes through zero much faster
local PARK_LIMIT = 1 -- m/s at which the hold lets go: the car was hit or slides
local REVERSE_DELAY = 0.25 -- s standing on the brake before reverse engages
local PEDAL_RATE = 6 -- 1/s
local STEER_RATE = 3
local STEER_RETURN_RATE = 5

function InputLogic.newState(): State
	return {
		throttle = 0,
		brake = 0,
		steer = 0,
		reversing = false,
		parked = false,
		stillTime = 0,
		holdTime = 0,
		clutch = 0,
	}
end

-- Rescaled deadzone (no jump at the edge) with a progressive curve; keeps the sign.
function InputLogic.axis(value: number, deadzone: number, exponent: number): number
	if value ~= value then
		return 0
	end
	local magnitude = math.clamp((math.abs(value) - deadzone) / (1 - 2 * deadzone), 0, 1)
	return math.sign(value) * magnitude ^ exponent
end

local function approach(current: number, target: number, step: number): number
	return current + math.clamp(target - current, -step, step)
end

--[[
	Writes `out`. speed: signed forward m/s. pace: speed in any direction. gear: current gear (-1 = R).
	Automatic: holding the brake at standstill engages reverse, then the pedals swap roles, so
	the "back" pedal always moves or slows the car towards the rear. Without pedals a standing car stays where it is,
	also on a slope, until one is touched.
	Manual: reverse is one more downshift below neutral.
]]
function InputLogic.update(
	state: State,
	raw: Raw,
	shiftUp: boolean,
	shiftDown: boolean,
	automatic: boolean,
	speed: number,
	pace: number,
	gear: number,
	rpm: number,
	idleRpm: number,
	redlineRpm: number,
	dt: number,
	out: Types.Controls
)
	local pedalStep = if raw.digitalPedals then PEDAL_RATE * dt else math.huge
	state.throttle = approach(state.throttle, math.clamp(raw.throttle, 0, 1), pedalStep)
	state.brake = approach(state.brake, math.clamp(raw.brake, 0, 1), pedalStep)
	local steerTarget = math.clamp(raw.steer, -1, 1)
	if raw.digitalSteer then
		local returning = math.abs(steerTarget) < math.abs(state.steer) or steerTarget * state.steer < 0
		steerTarget = approach(state.steer, steerTarget, (if returning then STEER_RETURN_RATE else STEER_RATE) * dt)
	end
	state.steer = steerTarget

	out.steer = state.steer
	out.handbrake = if raw.handbrake then 1 else 0
	out.shiftUp = shiftUp
	out.shiftDown = shiftDown

	if automatic then
		if state.reversing then
			if state.throttle > 0.05 and state.brake < 0.05 and speed > -0.5 then
				state.reversing = false
				state.holdTime = 0
			end
		else
			local waiting = state.brake > 0.1 and state.throttle < 0.05 and math.abs(speed) < 0.5
			state.holdTime = if waiting then state.holdTime + dt else 0
			state.reversing = state.holdTime >= REVERSE_DELAY
		end
		out.reverseRequested = state.reversing
		out.clutch = 0
		local free = state.throttle < 0.05 and state.brake < 0.05
		state.stillTime = if free and pace < PARK_SPEED then state.stillTime + dt else 0
		state.parked = free and (state.stillTime >= PARK_DELAY or (state.parked and pace < PARK_LIMIT))
		if state.parked then
			out.handbrake = 1
		end
		if state.reversing then
			-- Rolling forwards (downhill): brake first.
			local forwards = speed > 0.5
			out.throttle = if forwards then 0 else state.brake
			out.brake = if forwards then state.brake else state.throttle
		else
			out.throttle = state.throttle
			out.brake = state.brake
		end
		return
	end

	state.reversing = false
	state.parked = false
	state.stillTime = 0
	state.holdTime = 0
	out.reverseRequested = shiftDown and gear == 0 and math.abs(speed) < 1
	out.throttle = state.throttle
	out.brake = state.brake
	-- Clutch aid: opens near idle so that the engine does not stall, the pedal overrides it.
	local aid = 0
	if gear ~= 0 then
		local bite = idleRpm + 0.3 * (redlineRpm - idleRpm)
		aid = 1 - math.clamp((rpm - idleRpm * 1.1) / (bite - idleRpm * 1.1), 0, 1)
	end
	state.clutch = approach(state.clutch, if raw.clutch then 1 else aid, 10 * dt)
	out.clutch = state.clutch
end

return table.freeze(InputLogic)
