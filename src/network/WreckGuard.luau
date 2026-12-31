--!strict
--[[
	A driver's machine moves the wreck he just hit, so the server checks that the wreck behaves like one: it is as fast
	as what pushed it at most and does not jump. Distance is paid from a credit, because motion arrives in bursts. Pure.
]]
local WreckGuard = {}

export type State = { position: vector, bound: number, credit: number }

local SLACK = 5 -- m/s
local PUSH = 1.3 -- a light car hit by a heavy one leaves faster than the heavy one came
local FRICTION = 3 -- m/s^2, slower than any sliding wreck
local JUMP = 3 -- m, the place on the driver's screen differs from the server's
local LATENCY = 0.5 -- s of motion that may arrive at once
local GRAVITY = 9.81

-- speed: the fastest of those that met, m/s
function WreckGuard.new(position: vector, speed: number): State
	local bound = speed * PUSH + SLACK
	return { position = position, bound = bound, credit = JUMP + bound * LATENCY }
end

-- What another wreck at this speed counts as a pusher: it passes on its own speed and no more, so that two wrecks can
-- never drive each other up.
function WreckGuard.passedOn(speed: number): number
	return math.max(0, (speed - SLACK) / PUSH)
end

-- pusher: speed of the fastest car close to the wreck. False: nothing that happened explains this motion.
function WreckGuard.step(state: State, position: vector, speed: number, pusher: number, dt: number): boolean
	local moved = vector.magnitude(position - state.position)
	if not (moved < 1e6) or not (speed < 1e6) then
		return false
	end
	local drop = state.position.y - position.y
	local bound = if drop > 0
		then math.sqrt(state.bound * state.bound + 2 * GRAVITY * drop)
		else state.bound - FRICTION * dt
	bound = math.max(bound, pusher * PUSH + SLACK)
	local credit = math.min(state.credit + bound * dt, JUMP + bound * LATENCY)
	if moved > credit or speed > bound + SLACK then
		return false
	end
	state.position, state.bound, state.credit = position, bound, credit - moved
	return true
end

return table.freeze(WreckGuard)
