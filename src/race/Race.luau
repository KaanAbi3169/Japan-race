--!strict
--[[
	Referee of one race, run by the server from the positions it sees itself. Nothing is taken from clients.

	Gates must be passed in order and forwards. The start line counts from green on: whoever crosses it early has to
	go back, and leaving the grid early costs time as well. Better hold the cars on the grid until green.
	Being faster since green than the car could possibly drive disqualifies. The time is measured over the whole
	race, because lag shortens single sectors but never the total.
	The race ends when everybody has finished or given up, a while after the first finisher, or at the time limit.
]]
local Course = require("./Course")

export type Status = "racing" | "finished" | "retired" | "disqualified"
export type Entrant = {
	id: string,
	topSpeed: number, -- m/s on the level; SPEED_MARGIN covers slopes and slipstream
	quarterMile: number?, -- s, best simulated run of this car from standstill
	guest: boolean, -- see Race.join
	status: Status,
	lap: number, -- current lap, 1 = first
	gate: number, -- index of the next gate
	passed: number, -- gates passed since the start line
	lapStart: number,
	bestLap: number?,
	finishTime: number?, -- s since green, without penalty
	penalty: number, -- s
	missed: boolean, -- drove on without the expected gate and has to go back; for the display
	reward: "open" | "taken",
	_grid: vector?,
	_speed: number, -- m/s of the last movement before green
	_movedAt: number, -- time of that movement
	_position: vector?,
	_time: number,
	_driven: number, -- m, straight lines between the gates passed since the start line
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
export type Standing = {
	place: number, -- equal times share the better place
	id: string,
	status: Status,
	time: number?,
	bestLap: number?,
	penalty: number,
	passed: number,
}

local Race = {}

Race.JUMP_START_PENALTY = 5 -- s
Race.JUMP_START_DISTANCE = 1.5 -- m from the grid position before green
Race.JUMP_START_SPEED = 0.5 -- m/s at green, for starts too short to cover that distance
local ROCKING = 0.15 -- m a waiting car may sway; about a quarter of a second of head start stays unnoticed
local SPEED_MARGIN = 1.1
local TIME_MARGIN = 0.5 -- s, jitter of the measured time
local QUARTER_MILE = 402.336 -- m
local AVERAGE_MARGIN = 1.05 -- of the top speed over the rest: tow and slopes help, reaching it takes long
local BEST_CASE = 0.85 -- of the simulated quarter mile: tow, slope, a better start
local GAP = 0.4 -- s without a new position that count as lag
local MAX_GAP = 5 -- s; whoever is gone longer has to drive back to the missed gate
local DETOUR = 1.25 -- road between two known positions / straight line
Race.FALSE_START_DISTANCE = 8 -- m away from the grid at green: disqualified, a run-up would beat every penalty
Race.FALSE_START_SPEED = 8 -- m/s at green: the same, for a run-up timed to pass the own grid place
local STANDS_AFTER = 0.5 -- s with the same position; positions may arrive less often than `sample` is called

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

-- guest: an opponent of the server. The players may finish in peace however fast he was.
function Race.join(race: Race, id: string, topSpeed: number, quarterMile: number?, guest: boolean?)
	assert(not Race.find(race, id), "already in the race")
	assert(topSpeed > 0, "topSpeed must be positive")
	assert(not race.over, "the race is over")
	for _, other in race.entrants do
		assert(other.passed == 0, "the race has started")
	end
	table.insert(race.entrants, {
		id = id,
		topSpeed = topSpeed,
		quarterMile = quarterMile,
		guest = guest == true,
		status = "racing" :: Status,
		lap = 1,
		gate = 1,
		passed = 0,
		lapStart = race.greenAt,
		penalty = 0,
		missed = false,
		reward = "open" :: "open" | "taken",
		_time = 0,
		_driven = 0,
		_speed = 0,
		_movedAt = 0,
	})
end

local function finish(race: Race, entrant: Entrant, at: number)
	entrant.status = "finished"
	entrant.finishTime = at - race.greenAt
	if not entrant.guest then
		race._deadline = math.min(race._deadline, at + race._grace)
	end
end

local function pass(race: Race, entrant: Entrant, at: number)
	local course = race.course
	local gates = #course.gates
	local index = entrant.gate
	if entrant.passed > 0 then
		entrant._driven += course.distances[if index == 1 then gates else index - 1]
		local fastest = entrant._driven / (entrant.topSpeed * SPEED_MARGIN) - TIME_MARGIN
		local quarter = entrant.quarterMile
		if quarter and entrant._driven > QUARTER_MILE - 1 then
			local rest = math.max(0, entrant._driven - QUARTER_MILE) / (entrant.topSpeed * AVERAGE_MARGIN)
			fastest = math.max(fastest, quarter * BEST_CASE + rest)
		end
		if at - race.greenAt < fastest then
			entrant.status = "disqualified"
			return
		end
	end
	entrant.missed = false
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

--[[
	After lag the straight line between two known positions cuts corners and may miss gates the car drove through.
	Looks for the section between two gates in which the car is now; if it can have driven there through the gates
	in the time available, those gates count. Returns false when no section fits.
]]
local function catchUp(race: Race, entrant: Entrant, a: vector, b: vector, since: number, now: number): boolean
	local course = race.course
	local gates = #course.gates
	-- The straight line counts as well: a car that stands or turns round has not driven a lap.
	local reach = math.min(entrant.topSpeed * SPEED_MARGIN * (now - since), DETOUR * vector.magnitude(b - a))
	local index = entrant.gate
	local first = course.gates[index]
	if vector.dot(a - first.center, first.forward) >= 0 then
		return false -- already behind the gate without having driven through it
	end
	local path = vector.magnitude(first.center - a)
	local at = { path } -- metres driven at each gate
	for _ = 1, gates - 1 do
		local gate = course.gates[index]
		local following = course.gates[index % gates + 1]
		local rest = vector.magnitude(b - gate.center)
		if path + rest > reach + gate.halfWidth then
			return false
		end
		local isLast = not course.circuit and index == gates
		local section = following.center - gate.center
		local length = vector.magnitude(section)
		local along = math.clamp(vector.dot(b - gate.center, section) / (length * length), 0, 1)
		local aside = vector.magnitude(b - gate.center - section * along)
		if
			vector.dot(b - gate.center, gate.forward) >= 0
			and (
				isLast
				or (vector.dot(b - following.center, following.forward) < 0 and aside <= gate.halfWidth + length / 4)
			)
		then
			local total = math.max(path + rest, 1e-6)
			for _, distance in at do
				pass(race, entrant, math.max(since + (now - since) * distance / total, race.greenAt))
				if entrant.status ~= "racing" then
					break
				end
			end
			return true
		elseif isLast then
			return false
		end
		path += length
		table.insert(at, path)
		index = index % gates + 1
	end
	return false
end

-- Feed every entrant with the position the server knows, at any rate, also when it has not changed.
-- Out-of-order times are ignored.
function Race.sample(race: Race, id: string, position: vector, now: number)
	local entrant = Race.find(race, id)
	if race.over or not entrant or entrant.status ~= "racing" then
		return
	elseif position ~= position or now <= entrant._time then
		return
	end
	local previous, before = entrant._position, entrant._time
	if position == previous and now > race.greenAt then
		return -- standing or lagging; the next different position tells
	end
	entrant._position, entrant._time = position, now
	if now <= race.greenAt then
		local grid = entrant._grid or position
		entrant._grid = grid
		if entrant.penalty == 0 and vector.magnitude(position - grid) > Race.JUMP_START_DISTANCE then
			entrant.penalty = Race.JUMP_START_PENALTY
		end
		if previous and position ~= previous then
			local speed = vector.magnitude(position - previous) / (now - entrant._movedAt)
			local rolling = speed > Race.FALSE_START_SPEED or vector.magnitude(position - grid) > ROCKING
			entrant._speed, entrant._movedAt = if rolling then speed else 0, now
		elseif not previous then
			entrant._movedAt = now
		elseif now - entrant._movedAt > STANDS_AFTER then
			entrant._speed = 0
		end
	elseif
		before <= race.greenAt
		and previous
		and entrant._grid
		and (
			vector.magnitude(previous - entrant._grid) > Race.FALSE_START_DISTANCE
			or entrant._speed > Race.FALSE_START_SPEED
		)
	then
		entrant.status = "disqualified"
		return
	elseif before <= race.greenAt and entrant._speed > Race.JUMP_START_SPEED then
		entrant.penalty = Race.JUMP_START_PENALTY
	end
	if not previous then
		return
	end
	local gates = race.course.gates
	if now <= race.greenAt then
		local start = gates[1]
		if Course.crossing(start, previous, position) then
			entrant.missed = true
		elseif vector.dot(position - start.center, start.forward) < 0 then
			entrant.missed = false
		end
		return
	end
	if now - before > GAP then
		if
			entrant.passed > 0
			and now - before <= MAX_GAP
			and catchUp(race, entrant, previous, position, before, now)
		then
			return
		end
		-- After a stop the movement began recently; spreading it over the whole gap would give time away.
		before = math.max(before, now - vector.magnitude(position - previous) / (entrant.topSpeed / 2))
	end
	local expected = entrant.gate
	-- A long movement (lag) can cross several gates.
	local from = 0
	for _ = 1, #gates do
		local fraction = Course.crossing(gates[entrant.gate], previous, position)
		if not fraction or fraction < from then
			break
		end
		from = fraction
		pass(race, entrant, math.max(before + (now - before) * fraction, race.greenAt))
		if entrant.status ~= "racing" then
			break
		end
	end
	local after = gates[entrant.gate % #gates + 1]
	if entrant.gate == expected and #gates > 2 and Course.crossing(after, previous, position) then
		entrant.missed = true
	end
end

-- The server moved the car (reset, correction): the jump crosses no gate.
function Race.moved(race: Race, id: string)
	local entrant = Race.find(race, id)
	if entrant then
		entrant._position, entrant._grid, entrant._speed = nil, nil, 0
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
	local racing = #race.entrants == 0 -- an empty race waits for its time limit
	for _, entrant in race.entrants do
		racing = racing or entrant.status == "racing"
	end
	if racing and now < race._deadline then
		return false
	end
	Race.stop(race)
	return true
end

-- Ends the race now, by the present order.
function Race.stop(race: Race)
	for _, entrant in race.entrants do
		Race.retire(race, entrant.id)
	end
	race.over = true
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
	for i, entrant in order do
		local time = entrant.finishTime
		local place = i
		local previous = standings[i - 1]
		if time and previous and previous.time == time + entrant.penalty then
			place = previous.place
		end
		table.insert(standings, {
			place = place,
			id = entrant.id,
			status = entrant.status,
			time = if time then time + entrant.penalty else nil,
			bestLap = entrant.bestLap,
			penalty = entrant.penalty,
			passed = entrant.passed,
		})
	end
	return standings
end

-- Did this car make it a contest: finished, or drove at least half the distance? Idle ones do not raise the prize.
function Race.competed(race: Race, entrant: Entrant): boolean
	local gates = #race.course.gates
	local needed = (if race.course.circuit then race.laps * gates + 1 else gates) / 2
	return entrant.status == "finished" or (entrant.status ~= "disqualified" and entrant.passed >= needed)
end

function Race.competitors(race: Race): number
	local count = 0
	for _, entrant in race.entrants do
		if Race.competed(race, entrant) then
			count += 1
		end
	end
	return count
end

-- Marks the reward as paid. True exactly once per entrant, and only after the race; `early`: also for a car that
-- has finished while others still drive.
function Race.takeReward(race: Race, id: string, early: boolean?): boolean
	local entrant = Race.find(race, id)
	if not entrant or entrant.reward == "taken" then
		return false
	elseif not race.over and not (early and entrant.status == "finished") then
		return false
	end
	entrant.reward = "taken"
	return true
end

return table.freeze(Race)
