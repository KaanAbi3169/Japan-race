--!strict
--[[
	Live performance measurement (pure). Fed once per simulation step with signed speed and the
	travelled distance; results carry source = "measured" and must never be mixed with values
	from the virtual proving ground ("simulated").

	Acceleration clocks start when the car leaves standstill. Threshold crossings are
	interpolated inside the step, so results do not depend on the frame rate.
]]
local TestTimers = {}

local KMH = 1 / 3.6
TestTimers.QUARTER_MILE = 402.336

export type Results = {
	source: "measured",
	to100: number?,
	from100to200: number?,
	quarterMile: number?,
	quarterMileSpeed: number?, -- m/s
	brakeDistance: number?, -- m, 100-0 km/h, best
	lastBrakeDistance: number?,
	lastLap: number?,
	bestLap: number?,
}

export type State = {
	results: Results,
	-- acceleration run
	armed: boolean,
	running: boolean,
	time: number,
	distance: number,
	at100: number?,
	runTo100: number?,
	run100to200: number?,
	runQuarter: number?,
	-- braking run
	braking: boolean,
	brakeDistance: number,
	-- lap
	lapTime: number,
	lapValid: boolean,
	sector: number,
	progress: number?,
	previousSpeed: number,
}

function TestTimers.new(): State
	return {
		results = { source = "measured" },
		armed = false,
		running = false,
		time = 0,
		distance = 0,
		braking = false,
		brakeDistance = 0,
		lapTime = 0,
		lapValid = false,
		sector = 0,
		previousSpeed = 0,
	}
end

-- Teleports and resets abort everything that is running; results stay.
function TestTimers.abort(state: State)
	state.armed, state.running, state.braking = false, false, false
	state.lapValid, state.sector, state.progress = false, 0, nil
	state.previousSpeed = 0
end

local function best(old: number?, new: number): number
	return if old then math.min(old, new) else new
end

function TestTimers.step(state: State, speed: number, brake: number, dt: number)
	if not (dt > 0) or speed ~= speed then
		return
	end
	local results = state.results
	local previous = state.previousSpeed
	state.previousSpeed = speed
	local travelled = math.abs(previous + speed) / 2 * dt

	-- Fraction of this step that was still to go when `target` was crossed
	local function overshoot(target: number): number
		return math.clamp((speed - target) / (speed - previous), 0, 1) * dt
	end

	if math.abs(speed) < 0.05 then
		state.armed = true
		state.running = false
	elseif state.armed and speed > 0.05 then
		state.armed, state.running = false, true
		state.time, state.distance = 0, 0
		state.at100, state.runTo100, state.run100to200, state.runQuarter = nil, nil, nil, nil
		previous = math.max(previous, 0)
	elseif speed < 0 then
		state.running = false
	end

	if state.running then
		state.time += dt
		state.distance += travelled
		local v100, v200 = 100 * KMH, 200 * KMH
		if previous < v100 and speed >= v100 then
			local at = state.time - overshoot(v100)
			state.at100 = at
			if not state.runTo100 then
				state.runTo100 = at
				results.to100 = best(results.to100, at)
			end
		end
		local at100 = state.at100
		if previous < v200 and speed >= v200 and at100 and not state.run100to200 then
			local elapsed = state.time - overshoot(v200) - at100
			state.run100to200 = elapsed
			results.from100to200 = best(results.from100to200, elapsed)
		end
		if state.distance >= TestTimers.QUARTER_MILE and not state.runQuarter then
			local over = (state.distance - TestTimers.QUARTER_MILE) / math.max(speed, 1)
			local quarter = state.time - over
			state.runQuarter = quarter
			if quarter < (results.quarterMile or math.huge) then
				results.quarterMile, results.quarterMileSpeed = quarter, speed
			end
		end
	end

	local v100 = 100 * KMH
	if state.braking then
		if brake < 0.3 then
			state.braking = false
		else
			state.brakeDistance += travelled
			if speed <= 0.2 then
				state.braking = false
				results.lastBrakeDistance = state.brakeDistance
				results.brakeDistance = best(results.brakeDistance, state.brakeDistance)
			end
		end
	elseif previous > v100 and speed <= v100 and brake > 0.3 then
		state.braking = true
		-- only the part of this step below 100 km/h
		state.brakeDistance = travelled * (v100 - speed) / math.max(previous - speed, 1e-9)
	end
end

--[[
	Lap timing from track progress 0..1 (nil = off the track). The lap counts only when the
	quarters were passed in order, so reversing over the line or cutting the infield is no lap.
]]
function TestTimers.lap(state: State, progress: number?, dt: number)
	state.lapTime += dt
	local old = state.progress
	state.progress = progress
	if not progress then
		state.lapValid = false
		return
	end
	if not old then
		return
	end
	local delta = progress - old
	if delta < -0.5 then -- crossed the line forwards
		if state.lapValid and state.sector == 3 then
			state.results.lastLap = state.lapTime
			state.results.bestLap = best(state.results.bestLap, state.lapTime)
		end
		state.lapTime, state.lapValid, state.sector = 0, true, 0
	elseif delta > 0.5 then -- backwards over the line
		state.lapValid = false
	else
		local sector = math.floor(progress * 4)
		if sector == state.sector + 1 then
			state.sector = sector
		elseif sector ~= state.sector then
			state.lapValid = false
		end
	end
end

return table.freeze(TestTimers)
