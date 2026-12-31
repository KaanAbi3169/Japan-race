--!strict
--[[
	Server-side plausibility check for client-owned cars (pure, SI).

	Replicated motion arrives late and in bursts, so nothing is judged from a single sample:
	distance and speed gain are paid from credits that refill with time and hold `latency`
	seconds. Excess becomes a score that decays; reactions are graded:
	  watch   -> log only
	  correct -> put the car back to the last trusted place
	  hold    -> correct and let the server own the car for a moment (third correction within
	             about a minute, or a very high score)
	The state belongs to the player's visit, not to the car: a new car is a teleport (`rebase`).
	There is deliberately no kick or ban: collisions, lag and bugs also look strange.
]]
local PhysicsTypes = require("../physics/Types")

local MovementValidator = {}

export type Limits = {
	topSpeed: number, -- m/s of this vehicle, simulated or measured
	maxGain: number, -- m/s^2, strongest plausible gain of speed
	latency: number, -- s of motion that may arrive at once
	low: vector, -- m, a car outside of this box has left the world
	high: vector,
}

-- What the server found out around the sample; everything is optional.
export type View = {
	peakSpeed: number?, -- m/s, highest speed seen since the previous sample
	spin: number?, -- rad/s
	airborne: boolean?, -- nothing solid below the car
	blocked: boolean?, -- a barrier lies between the previous and this position
	nearCar: boolean?, -- another car was close in the last seconds
	pushSpeed: number?, -- m/s, fastest car that was close
}

export type Action = "none" | "watch" | "correct" | "hold"
export type Verdict = { action: Action, reason: string?, score: number }

export type State = {
	limits: Limits,
	position: vector?,
	accepted: vector?, -- newest position without any objection since the last teleport; nil until there is one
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
	placedAt: number?, -- time of the last teleport, until the first sample after it
	corrections: number,
	strikes: number, -- recent corrections, forgotten slowly
	velocity: vector,
	frozenTime: number, -- s the replicated motion has been bit-identical
	catchUpAt: number, -- time of the last forgiven catch-up jump
	airTime: number,
	airClock: number, -- s since `airHeight` was noted
	airHeight: number,
	spinning: number, -- consecutive samples
}

local SCORE_WATCH, SCORE_CORRECT, SCORE_HOLD = 1, 3, 6
local SCORE_DECAY = 0.3 -- 1/s
local TRUST_TIME = 1
local SCORE_AFTER_CORRECTION = 1.5
local STRIKES_HOLD = 3
local STRIKE_DECAY = 1 / 25 -- 1/s
local GRACE = 1 -- s after a server teleport until old packets are gone
local STALE = 0.7 -- s after a teleport in which packets from the old place are still expected
local PLACEMENT_RADIUS = 30 -- m a car can be pushed during the grace period
local PLACEMENT_SLACK = 6 -- m and m/s, for a car that settles, rolls or slides after being placed
local DISTANCE_SLACK = 4 -- m
local CATCH_UP_PAUSE = 10 -- s between two forgiven connection freezes
local CATCH_UP_LIMIT = 3 -- s, longest freeze that is forgiven
local MAX_SPIN = 25 -- rad/s, tumbling cars reach about 10
local AIR_TIME = 3 -- s; from any honest jump a car falls at more than 15 m/s by then
local AIR_WINDOW = 0.5 -- s
local MIN_DESCENT = 8 -- m/s
local PUSH = 1.3 -- a light car hit by a heavy one leaves faster than the heavy one came

function MovementValidator.defaultLimits(topSpeed: number, low: vector, high: vector): Limits
	return { topSpeed = topSpeed, maxGain = 16, latency = 0.8, low = low, high = high }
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
		strikes = 0,
		velocity = vector.zero,
		frozenTime = 0,
		catchUpAt = -math.huge,
		airTime = 0,
		airClock = 0,
		airHeight = 0,
		spinning = 0,
	}
end

-- The player got another car. Score, strikes and pauses stay.
function MovementValidator.rebase(state: State, limits: Limits, position: vector, now: number)
	state.limits = limits
	MovementValidator.expectTeleport(state, position, now)
end

-- The server moved the car itself.
function MovementValidator.expectTeleport(state: State, position: vector, now: number)
	state.expected = position
	state.trusted = position
	state.candidate = position
	state.position, state.accepted = nil, nil
	state.placedAt = now
	state.graceUntil = now + GRACE
	state.cleanTime = 0
	state.frozenTime, state.airTime, state.airClock, state.spinning = 0, 0, 0, 0
end

local function finite(v: vector): boolean
	return vector.dot(v, v) < 1e12 -- false for NaN and infinity as well
end

local function outside(limits: Limits, p: vector): boolean
	return vector.clamp(p, limits.low, limits.high) ~= p
end

-- Adds the penalty to the score and picks the reaction.
local function judge(state: State, penalty: number, reason: string?): Verdict
	if penalty <= 0 then
		return { action = "none", score = state.score }
	end
	state.score += penalty
	state.cleanTime = 0
	state.candidate = nil
	local score = state.score
	local action: Action = if score >= SCORE_WATCH then "watch" else "none"
	if score >= SCORE_CORRECT then
		state.corrections += 1
		state.strikes += 1
		action = if score >= SCORE_HOLD or state.strikes >= STRIKES_HOLD then "hold" else "correct"
		-- The correction settles the matter; what remains makes repetition count sooner.
		state.score = SCORE_AFTER_CORRECTION
	end
	return { action = action, reason = reason, score = score }
end

function MovementValidator.sample(state: State, position: vector, velocity: vector, now: number, view: View?): Verdict
	local limits = state.limits
	local seen: View = view or {}
	local penalty, reason = 0, nil :: string?
	local function violate(amount: number, why: string)
		if amount > penalty then
			reason = why
		end
		penalty += amount
	end

	local dt = now - state.time
	if dt <= 0 and state.position then
		return { action = "none", score = state.score }
	end
	state.time = now
	state.score = math.max(0, state.score - SCORE_DECAY * math.clamp(dt, 0, 1))
	state.strikes = math.max(0, state.strikes - STRIKE_DECAY * math.clamp(dt, 0, 1))

	local speed = vector.magnitude(velocity)
	local peak = math.max(speed, seen.peakSpeed or 0)
	if not finite(position) or not finite(velocity) or not (peak < math.huge) then
		state.position = nil
		return judge(state, SCORE_CORRECT, "non-finite")
	end
	if outside(limits, position) and now >= state.graceUntil - GRACE + STALE then
		violate(SCORE_CORRECT, "out of bounds")
	end
	if now < state.graceUntil then
		return judge(state, penalty, reason)
	end

	local previous = state.position
	if not previous then
		-- First sample, or first one after a teleport: it must be near the expected place.
		-- The server put it down at rest, so the time since then limits distance and speed.
		local expected, placedAt = state.expected, state.placedAt
		local since = if placedAt then now - placedAt else math.huge
		local reach = math.min(PLACEMENT_RADIUS, PLACEMENT_SLACK + limits.maxGain / 2 * since * since)
		if seen.nearCar then
			reach = PLACEMENT_RADIUS -- pushed
		end
		if expected and vector.magnitude(position - expected) > reach then
			violate(SCORE_CORRECT, "ignored teleport")
		elseif placedAt and not seen.nearCar and speed > PLACEMENT_SLACK + limits.maxGain * since then
			violate(SCORE_CORRECT, "speed after placement")
		elseif seen.blocked then
			violate(SCORE_CORRECT, "barrier")
		end
		dt = 0
		state.placedAt = nil
		-- After a teleport the peak may still come from the old place.
		state.recentSpeed = if placedAt then speed else peak
		state.distanceCredit = DISTANCE_SLACK + speed * limits.latency
		state.gainCredit = limits.maxGain * limits.latency
		state.airHeight = position.y
	else
		local frozen = position == previous and velocity == state.velocity
		state.recentSpeed = math.max(peak, state.recentSpeed - limits.maxGain * dt)
		-- 1.05: replicated velocity may lag behind; + 1 m/s lets the slack recover at standstill.
		local pace = state.recentSpeed * 1.05
		state.distanceCredit =
			math.min(state.distanceCredit + (pace + 1) * dt, DISTANCE_SLACK + pace * (limits.latency + dt))
		local moved = vector.magnitude(position - previous)
		if frozen then
			state.frozenTime += dt
		else
			-- The connection stalled and catches up: the distance is real, only its timing is not.
			if moved > state.distanceCredit and state.frozenTime > 0.3 and now - state.catchUpAt > CATCH_UP_PAUSE then
				state.catchUpAt = now
				local stalled = math.min(state.frozenTime, CATCH_UP_LIMIT)
				state.distanceCredit = DISTANCE_SLACK + pace * (stalled + limits.latency / 2 + dt)
			end
			state.frozenTime = 0
		end
		if moved > state.distanceCredit then
			-- 20 m too far is reason enough for a correction.
			violate(math.min((moved - state.distanceCredit) / 20 * SCORE_CORRECT, SCORE_CORRECT), "teleport")
			state.distanceCredit = 0
		else
			state.distanceCredit -= moved
		end
		if seen.blocked then
			-- After a freeze the straight line may cut a bend, which proves nothing.
			violate(if moved < PLACEMENT_RADIUS then SCORE_CORRECT else SCORE_WATCH, "barrier")
		end

		state.gainCredit = math.min(state.gainCredit + limits.maxGain * dt, limits.maxGain * limits.latency + 2)
		local gain = speed - state.speed
		if seen.nearCar then
			-- A collision can explain the speed of what hit it.
			gain = speed - math.max(state.speed, (seen.pushSpeed or 0) * PUSH)
		end
		if gain > state.gainCredit then
			violate(math.min((gain - state.gainCredit) / 10, 1.2), "speed gain")
			state.gainCredit = 0
		elseif gain > 0 then
			state.gainCredit -= gain
		end

		local ceiling = limits.topSpeed * 1.08 + 3
		if peak > ceiling then
			violate(math.min((peak - ceiling) / ceiling * 20, 8) * dt + 0.2 * dt, "speed")
		end

		if (seen.spin or 0) > MAX_SPIN then
			state.spinning += 1
			-- One sample may be a solver glitch in a crash.
			if state.spinning >= 2 then
				violate(SCORE_CORRECT, "spin")
			end
		else
			state.spinning = 0
		end

		if not seen.airborne then
			state.airTime, state.airClock, state.airHeight = 0, 0, position.y
		elseif not frozen or speed < 1 or state.frozenTime > CATCH_UP_LIMIT then
			-- (a car on a stalled connection may be in the middle of an honest jump)
			state.airTime += dt
			state.airClock += dt
			if state.airTime <= AIR_TIME then
				state.airClock, state.airHeight = 0, position.y
			elseif state.airClock >= AIR_WINDOW then
				if state.airHeight - position.y < MIN_DESCENT * state.airClock then
					violate(SCORE_CORRECT / 2 + 0.2, "hovering")
				end
				state.airClock, state.airHeight = 0, position.y
			end
		end
	end

	state.position, state.velocity, state.speed = position, velocity, speed
	if penalty <= 0 then
		state.accepted = position
		state.cleanTime += dt
		-- Never trust a place in mid-air: a correction would restore the flight.
		if state.score < SCORE_WATCH and not seen.airborne then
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
	return judge(state, penalty, reason)
end

return table.freeze(MovementValidator)
