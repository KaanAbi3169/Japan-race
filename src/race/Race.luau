--!strict
--[[
	Referee of one race, run by the server from the positions it sees itself. Nothing is taken from clients.

	Gates must be passed in order and forwards. A sector faster than the car could possibly drive in a straight line
	disqualifies. Leaving the start area before green costs a time penalty.
	The race ends when everybody has finished or given up, a while after the first finisher, or at the time limit.
]]
local Course = require("./Course")

export type Status = "racing" | "finished" | "retired" | "disqualified"
export type Entrant = {
	id: string,
	topSpeed: number, -- m/s, bound that includes slopes and slipstream
	status: Status,
	lap: number, -- current lap, 1 = first
	gate: number, -- index of the next gate
	passed: number, -- gates passed since the start line
	lapStart: number,
	bestLap: number?,
	finishTime: number?, -- s since green, without penalty
	penalty: number, -- s
	reward: "open" | "taken",
	_grid: vector?,
	_position: vector?,
	_time: number,
	_gateTime: number,
}
export type Options = {
	laps: number,
	greenAt: number, -- server time
	timeLimit: number, -- s after green
	graceAfterFirst: number?, -- s the others get after the first finish
}
export type Race = {
	course: Course.Course,
	laps: number,
	greenAt: number,
	entrants: { Entrant },
	over: boolean,
	_deadline: number,
	_grace: number,
}
export type Standing = { place: number, id: string, status: Status, time: number?, bestLap: number?, penalty: number }

local Race = {}

Race.JUMP_START_PENALTY = 5 -- s
Race.JUMP_START_DISTANCE = 1.5 -- m
local SPEED_MARGIN = 1.15 -- network jitter on the measured sector time
local TIME_MARGIN = 0.3 -- s

function Race.new(course: Course.Course, options: Options): Race
	assert(options.laps >= 1 and options.laps % 1 == 0, "laps must be a positive integer")
	assert(course.circuit or options.laps == 1, "a sprint has one lap")
	return {
		course = course,
		laps = options.laps,
		greenAt = options.greenAt,
		entrants = {},
		over = false,
		_deadline = options.greenAt + options.timeLimit,
		_grace = options.graceAfterFirst or 60,
	}
end

function Race.find(race: Race, id: string): Entrant?
	for _, entrant in race.entrants do
		if entrant.id == id then
			return entrant
		end
	end
	return nil
end

function Race.join(race: Race, id: string, topSpeed: number)
	assert(not Race.find(race, id), "already in the race")
	assert(topSpeed > 0, "topSpeed must be positive")
	table.insert(race.entrants, {
		id = id,
		topSpeed = topSpeed,
		status = "racing" :: Status,
		lap = 1,
		gate = 1,
		passed = 0,
		lapStart = race.greenAt,
		penalty = 0,
		reward = "open" :: "open" | "taken",
		_time = 0,
		_gateTime = race.greenAt,
	})
end

local function finish(race: Race, entrant: Entrant, at: number)
	entrant.status = "finished"
	entrant.finishTime = at - race.greenAt
	race._deadline = math.min(race._deadline, at + race._grace)
end

local function pass(race: Race, entrant: Entrant, at: number)
	local course = race.course
	local gates = #course.gates
	local index = entrant.gate
	if entrant.passed > 0 then
		local distance = course.distances[if index == 1 then gates else index - 1]
		local possible = distance / (entrant.topSpeed * SPEED_MARGIN) - TIME_MARGIN
		if at - entrant._gateTime < possible then
			entrant.status = "disqualified"
			return
		end
	end
	entrant._gateTime = at
	entrant.passed += 1
	entrant.gate = index % gates + 1
	local lapsDone = (entrant.passed - 1) // gates
	if course.circuit and index == 1 and lapsDone >= 1 then
		local lapTime = at - entrant.lapStart
		entrant.bestLap = math.min(entrant.bestLap or math.huge, lapTime)
		if lapsDone >= race.laps then
			finish(race, entrant, at)
			return
		end
		entrant.lap = lapsDone + 1
	elseif not course.circuit and index == gates then
		finish(race, entrant, at)
		return
	end
	if index == 1 then
		entrant.lapStart = if entrant.passed == 1 then race.greenAt else at
	end
end

-- Feed every entrant with the position the server knows, at any rate. Out-of-order times are ignored.
function Race.sample(race: Race, id: string, position: vector, now: number)
	local entrant = Race.find(race, id)
	if race.over or not entrant or entrant.status ~= "racing" then
		return
	elseif position ~= position or now <= entrant._time then
		return
	end
	local previous, before = entrant._position, entrant._time
	entrant._position, entrant._time = position, now
	if now <= race.greenAt then
		local grid = entrant._grid or position
		entrant._grid = grid
		if entrant.penalty == 0 and vector.magnitude(position - grid) > Race.JUMP_START_DISTANCE then
			entrant.penalty = Race.JUMP_START_PENALTY
		end
		-- The start line itself may be crossed early, that is what the penalty is for.
	end
	if not previous then
		return
	end
	-- A long movement (lag) can cross several gates.
	local from = 0
	for _ = 1, #race.course.gates do
		local fraction = Course.crossing(race.course.gates[entrant.gate], previous, position)
		if not fraction or fraction < from then
			break
		end
		from = fraction
		pass(race, entrant, math.max(before + (now - before) * fraction, race.greenAt))
		if entrant.status ~= "racing" then
			break
		end
	end
end

-- The server moved the car (reset, correction): the jump crosses no gate.
function Race.moved(race: Race, id: string)
	local entrant = Race.find(race, id)
	if entrant then
		entrant._position = nil
	end
end

function Race.retire(race: Race, id: string)
	local entrant = Race.find(race, id)
	if entrant and entrant.status == "racing" then
		entrant.status = "retired"
	end
end

-- Returns true once, when the race ends.
function Race.step(race: Race, now: number): boolean
	if race.over then
		return false
	end
	local racing = false
	for _, entrant in race.entrants do
		racing = racing or entrant.status == "racing"
	end
	if racing and now < race._deadline then
		return false
	end
	for _, entrant in race.entrants do
		Race.retire(race, entrant.id)
	end
	race.over = true
	return true
end

-- Metres to the next gate, to order cars between the same gates.
local function remaining(race: Race, entrant: Entrant): number
	local position = entrant._position
	return if position then vector.magnitude(race.course.gates[entrant.gate].center - position) else math.huge
end

local RANK: { [Status]: number } = { finished = 1, racing = 2, retired = 2, disqualified = 3 }

-- Current order while racing, final result afterwards.
function Race.standings(race: Race): { Standing }
	local order = table.clone(race.entrants)
	table.sort(order, function(a: Entrant, b: Entrant): boolean
		local rankA, rankB = RANK[a.status], RANK[b.status]
		if rankA ~= rankB then
			return rankA < rankB
		elseif a.finishTime and b.finishTime then
			local timeA, timeB = a.finishTime + a.penalty, b.finishTime + b.penalty
			if timeA ~= timeB then
				return timeA < timeB
			end
		elseif a.passed ~= b.passed then
			return a.passed > b.passed
		else
			local restA, restB = remaining(race, a), remaining(race, b)
			if restA ~= restB then
				return restA < restB
			end
		end
		return a.id < b.id
	end)
	local standings: { Standing } = {}
	for place, entrant in order do
		local time = entrant.finishTime
		table.insert(standings, {
			place = place,
			id = entrant.id,
			status = entrant.status,
			time = if time then time + entrant.penalty else nil,
			bestLap = entrant.bestLap,
			penalty = entrant.penalty,
		})
	end
	return standings
end

-- Marks the reward as paid. True exactly once per entrant, and only after the race.
function Race.takeReward(race: Race, id: string): boolean
	local entrant = Race.find(race, id)
	if not race.over or not entrant or entrant.reward == "taken" then
		return false
	end
	entrant.reward = "taken"
	return true
end

return table.freeze(Race)
