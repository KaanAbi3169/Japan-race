--!strict
--[[
	Server-side plausibility check for client-owned cars (pure, SI).

	Replicated motion arrives late and in bursts, so nothing is judged from a single sample:
	distance and speed gain are paid from credits that refill with time and hold `latency`
	seconds. Excess becomes a score that decays; reactions are graded:
	  watch   -> log only
	  correct -> put the car back to the last trusted place
	  hold    -> correct and let the server own the car for a moment
	There is deliberately no kick or ban: collisions, lag and bugs also look strange.
]]
local PhysicsTypes = require("../physics/Types")

local MovementValidator = {}

export type Limits = {
	topSpeed: number, -- m/s of this vehicle, simulated or measured
	maxGain: number, -- m/s^2, strongest plausible gain of speed
	latency: number, -- s of motion that may arrive at once
	bounds: number, -- m, half extent of the world
	floor: number, -- m, below this the car fell out of the world
}

export type Action = "none" | "watch" | "correct" | "hold"
export type Verdict = { action: Action, reason: string?, score: number }

export type State = {
	limits: Limits,
	position: vector?,
	speed: number,
	recentSpeed: number, -- decaying maximum
	time: number,
	distanceCredit: number,
	gainCredit: number,
	score: number,
	cleanTime: number,
	trusted: vector?, -- last place confirmed by TRUST_TIME seconds of clean driving
	candidate: vector?,
	expected: vector?,
	graceUntil: number,
	corrections: number,
}

local SCORE_WATCH, SCORE_CORRECT, SCORE_HOLD = 1, 3, 6
local SCORE_DECAY = 0.3 -- 1/s
local TRUST_TIME = 1
local GRACE = 1 -- s after a server teleport until old packets are gone
local DISTANCE_SLACK = 4 -- m

function MovementValidator.defaultLimits(topSpeed: number): Limits
	return { topSpeed = topSpeed, maxGain = 16, latency = 0.6, bounds = 1000, floor = -20 }
end

-- Speed at which peak crank power equals air drag: no gearing or tire can beat it on the level.
function MovementValidator.topSpeedBound(spec: PhysicsTypes.VehicleSpec): number
	local power = 0
	for _, point in spec.engine.torqueCurve do
		power = math.max(power, point[1] * math.pi / 30 * point[2])
	end
	power *= 1 + spec.engine.maxBoost * spec.engine.boostGain
	return (2 * power / (1.2 * spec.aero.dragArea)) ^ (1 / 3)
end

function MovementValidator.new(limits: Limits): State
	return {
		limits = limits,
		speed = 0,
		recentSpeed = 0,
		time = 0,
		distanceCredit = DISTANCE_SLACK,
		gainCredit = limits.maxGain * limits.latency,
		score = 0,
		cleanTime = 0,
		graceUntil = -math.huge,
		corrections = 0,
	}
end

-- The server moved the car itself.
function MovementValidator.expectTeleport(state: State, position: vector, now: number)
	state.expected = position
	state.trusted = position
	state.candidate = position
	state.position = nil
	state.graceUntil = now + GRACE
	state.cleanTime = 0
end

local function finite(v: vector): boolean
	return vector.dot(v, v) < 1e12 -- false for NaN and infinity as well
end

function MovementValidator.sample(state: State, position: vector, velocity: vector, now: number): Verdict
	local limits = state.limits
	local penalty, reason = 0, nil :: string?
	local function violate(amount: number, why: string)
		if amount > penalty then
			reason = why
		end
		penalty += amount
	end

	if not finite(position) or not finite(velocity) then
		state.score = math.max(state.score, SCORE_CORRECT)
		return { action = "correct", reason = "non-finite", score = state.score }
	end
	if now < state.graceUntil then
		return { action = "none", score = state.score }
	end

	local speed = vector.magnitude(velocity)
	local previous = state.position
	local elapsed = if previous then now - state.time else 0
	if not previous then
		-- First sample, or first one after a teleport: it must be near the expected place.
		local expected = state.expected
		if expected and vector.magnitude(position - expected) > limits.topSpeed * (GRACE + limits.latency) + 10 then
			violate(SCORE_CORRECT, "ignored teleport")
		end
		state.time = now
		state.speed, state.recentSpeed = speed, speed
		state.distanceCredit = DISTANCE_SLACK + speed * limits.latency
		state.gainCredit = limits.maxGain * limits.latency
	else
		local dt = elapsed
		if dt <= 0 then
			return { action = "none", score = state.score }
		end
		state.time = now
		state.score = math.max(0, state.score - SCORE_DECAY * dt)

		state.recentSpeed = math.max(speed, state.recentSpeed - limits.maxGain * dt)
		-- 1.25: replicated velocity may lag behind; + 1 m/s lets the slack recover at standstill.
		local pace = state.recentSpeed * 1.25
		state.distanceCredit =
			math.min(state.distanceCredit + (pace + 1) * dt, DISTANCE_SLACK + pace * (limits.latency + dt))
		local moved = vector.magnitude(position - previous)
		if moved > state.distanceCredit then
			-- 20 m too far is reason enough for a correction.
			violate(math.min((moved - state.distanceCredit) / 20 * SCORE_CORRECT, SCORE_CORRECT), "teleport")
			state.distanceCredit = 0
		else
			state.distanceCredit -= moved
		end

		state.gainCredit = math.min(state.gainCredit + limits.maxGain * dt, limits.maxGain * limits.latency + 2)
		local gain = speed - state.speed
		if gain > state.gainCredit then
			-- Being hit by another car can cause this once, so a single event only counts little.
			violate(math.min((gain - state.gainCredit) / 10, 1.2), "speed gain")
			state.gainCredit = 0
		elseif gain > 0 then
			state.gainCredit -= gain
		end
		state.speed = speed

		local ceiling = limits.topSpeed * 1.15 + 5
		if speed > ceiling then
			violate(math.min((speed - ceiling) / ceiling * 20, 8) * dt + 0.2 * dt, "speed")
		end
	end

	if
		position.y < limits.floor
		or math.abs(position.x) > limits.bounds
		or math.abs(position.z) > limits.bounds
		or position.y > 500
	then
		violate(SCORE_CORRECT, "out of bounds")
	end

	state.position = position
	if penalty > 0 then
		state.score += penalty
		state.cleanTime = 0
		state.candidate = nil
	else
		state.cleanTime += elapsed
		if state.score < SCORE_WATCH then
			if not state.candidate then
				state.candidate = position
				state.cleanTime = 0
			elseif state.cleanTime >= TRUST_TIME then
				state.trusted = state.candidate
				state.candidate = position
				state.cleanTime = 0
			end
		end
	end

	local action: Action = "none"
	if penalty > 0 then
		if state.score >= SCORE_HOLD then
			action = "hold"
		elseif state.score >= SCORE_CORRECT then
			action = "correct"
		elseif state.score >= SCORE_WATCH then
			action = "watch"
		end
		if action == "hold" or action == "correct" then
			state.corrections += 1
		end
	end
	return { action = action, reason = reason, score = state.score }
end

return table.freeze(MovementValidator)
