--!strict
--!native
--[[
	The control room of one server: shares the units among the cases and tells every unit where to drive and how. It
	knows `Observations` and the poses of its own units, nothing else (see Perception). It acts on what was seen REACTION ago.

	Host, 10 times a second:
	  observations = Perception.observe(...)
	  Dispatcher.step(world, time, dt, observations, poses)
	  world.enters   units that want to come on duty: put them there as soon as Perception.hidden allows, and from then on
	                 name their pose in `poses`. A unit without a pose is not on the road
	  world.goals    one per unit on the road, for its driver
	  world.leaving  units that may be taken away once hidden
	  world.blocks   roadblocks; the strip works only while `ready` is set
	  world.cases.events   for the players concerned, and to charge them
	Deterministic for equal inputs and seed.
]]
local Cases = require("./Cases")
local EmergencyConfig = require("./EmergencyConfig")
local EmergencyTypes = require("./EmergencyTypes")
local Knowledge = require("./Knowledge")
local RoadClasses = require("../roads/RoadClasses")
local Roadblock = require("./Roadblock")
local Rng = require("../../core/Rng")
local Search = require("./Search")
local Signals = require("../traffic/Signals")
local Streets = require("./Streets")

type Spot = EmergencyTypes.Spot
type Pose = EmergencyTypes.Pose
type Goal = EmergencyTypes.Goal

export type Role = "lead" | "second" | "block" | "post"
type Unit = {
	id: number,
	state: "off" | "entering" | "duty" | "leaving",
	since: number, -- of the state
	station: number,
	pose: Pose?,
	spot: Spot,
	case: Cases.Case?,
	role: Role,
	freeSince: number,
	target: Spot?, -- patrol, search and post: where to
	chosenAt: number,
	stayUntil: number,
	behind: { track: number, since: number, passing: boolean }?, -- the car right before it
}
export type Config = {
	seed: number,
	stations: { EmergencyTypes.Post },
	limit: number?, -- units on the server
	patrol: number?, -- of them always on the road
}
export type World = {
	streets: Streets.Streets,
	cases: Cases.Cases,
	units: { Unit },
	enters: { { unit: number, position: vector, heading: number } },
	leaving: { [number]: boolean },
	goals: { Goal },
	blocks: { [number]: Roadblock.Block }, -- by unit
	_stations: { { station: EmergencyTypes.Post, spot: Spot } },
	_patrol: number,
	_rng: Rng.Rng,
	_looked: { [number]: number }, -- by edge: time a unit was last there
	_sharedAt: number,
	_queue: { EmergencyTypes.Observations }, -- on the way from the eye to the pedal
	_now: number, -- time of the observations the decisions rest on
	_cars: { Car }, -- in view then
	_searcher: number, -- one unit chooses a new street in one step
}
type Car = { track: number, position: vector, heading: number, speed: number, spot: Spot, side: number, node: number? } -- node: is in this junction

local Dispatcher = {}

local PATROL = 0.9
local SEARCH_PACE = 1.2
local GAP, QUEUE = 10, 14 -- m from a car, m between two units
local READ_GAP = 7 -- m from middle to middle, to read the plate of a standing car in any weather
-- 1 / (m/s2): what a unit needs more road to stop than the best brakes it may follow (7 against 13 m/s2)
local GAP_BRAKES = 1 / 14 - 1 / 26
local STANDING = 1 -- m/s, slower than this a car stands
local STAND_REACH = 14 -- m
local LOOK = 160 -- m of its way a unit looks at
local BEHIND = 9 -- m past a car until the unit moves back into its lane
local PASS_AFTER = 4 -- s behind a standing car, then past it with room
local PASS_REACH = 24 -- m before it
local NEAR = 40 -- m
local PASS_CLEAR = 60 -- m without anybody else on the road
local PASS_SIDE = 2.9 -- m from car to car, middle to middle
local PASS_WIDTH = 5.4 -- m of pavement it needs
local TURN_CLEAR = 9 -- m around a unit that turns round
local AROUND_AFTER = 12 -- s behind a car nobody can pass, then another way
local YIELD_TIME, YIELD_REACH = 4, 60 -- s until a car is at the junction, m of the unit to it
local STAY = 5 -- s a unit stays when the case about a car beside it is closed
local STAY_REACH = 45 -- m
local CARE_GAP = 50 -- m
local SHARE = 0.5 -- s between two assignments
local ENTER_AWAY = 20 -- s by road from the last known place, at least
local ENTER_PATIENCE = 10 -- s until another station is tried
local BROKEN = 60 -- s until a lost unit is replaced
local IDLE = 25 -- s without a case until an additional unit goes home
local ARRIVED = 30 -- m
local TARGET_TIME = 40 -- s for one street, then the next
local POST_AHEAD = 1 -- junctions after the next one

function Dispatcher.new(streets: Streets.Streets, program: Signals.Program, config: Config): World
	local world: World = {
		streets = streets,
		cases = Cases.new(streets, program),
		units = {},
		enters = {},
		leaving = {},
		goals = {},
		blocks = {},
		_stations = {},
		_patrol = config.patrol or 2,
		_rng = Rng.new(config.seed):fork("dispatcher"),
		_looked = {},
		_sharedAt = -math.huge,
		_queue = {},
		_now = -math.huge,
		_cars = {},
		_searcher = 0,
	}
	for _, station in config.stations do
		local spot = Streets.locate(streets, station.position, station.heading)
		assert(spot, "a station lies on a street")
		table.insert(world._stations, { station = station, spot = spot })
	end
	assert(#world._stations > 0, "the service needs a station")
	for id = 1, config.limit or 6 do
		local station = (id - 1) % #world._stations + 1
		table.insert(
			world.units,
			{
				id = id,
				state = "off",
				since = -math.huge,
				station = station,
				pose = nil,
				spot = world._stations[station].spot,
				case = nil,
				role = "lead",
				freeSince = 0,
				target = nil,
				chosenAt = -math.huge,
				stayUntil = -math.huge,
				behind = nil,
			} :: Unit
		)
	end
	return world
end

local function setState(unit: Unit, state: any, time: number)
	unit.state, unit.since = state, time
end

local function release(world: World, unit: Unit, time: number)
	unit.case, unit.target, unit.freeSince = nil, nil, time
	world.blocks[unit.id] = nil
end

local function assign(world: World, unit: Unit, case: Cases.Case)
	if unit.case ~= case then
		unit.case, unit.target = case, nil
		world.blocks[unit.id] = nil
	end
end

local function driving(unit: Unit): boolean
	return unit.pose ~= nil
end

local function readPoses(world: World, poses: { [number]: Pose }, time: number)
	table.clear(world.leaving)
	for _, unit in world.units do
		local pose = poses[unit.id]
		if pose then
			unit.pose = pose
			unit.spot = Streets.locate(world.streets, pose.position, pose.heading, unit.spot) or unit.spot
			world._looked[world.streets.ways[unit.spot.way].edge] = time
			if unit.state == "entering" then
				setState(unit, "duty", time)
				unit.freeSince = time
			elseif unit.state == "off" then
				setState(unit, "leaving", time) -- not ours any more
			end
		elseif unit.pose then
			unit.pose = nil
			release(world, unit, time)
			-- Went home, or is out of action: then it takes a while
			setState(unit, "off", if unit.state == "leaving" then time - BROKEN else time)
		end
		if unit.state == "leaving" then
			world.leaving[unit.id] = true
		end
	end
end

local function call(world: World, unit: Unit, near: Spot?, time: number)
	local best, cost = unit.station, math.huge
	for i, item in world._stations do
		local away = if near then Streets.travel(world.streets, item.spot, near) else (i - unit.id) % #world._stations
		if near and away < ENTER_AWAY then
			away += 1000
		end
		if Streets.isClosed(world.streets, item.spot) then
			away += 2000 -- a race is on there
		end
		if unit.state == "entering" and i == unit.station then
			away += 500 -- just tried
		end
		if away < cost then
			best, cost = i, away
		end
	end
	unit.station = best
	setState(unit, "entering", time)
end

local function mayCome(unit: Unit, time: number): boolean
	return (unit.state == "off" and time - unit.since >= BROKEN)
		or (unit.state == "entering" and time - unit.since > ENTER_PATIENCE)
end

-- Cases first by level, then by age; every one gets a unit before any gets a second.
local function share(world: World, time: number)
	local order = table.clone(world.cases.list)
	table.sort(order, function(a: Cases.Case, b: Cases.Case): boolean
		local x, y = Cases.force(a), Cases.force(b)
		return if x ~= y then x > y else a.id < b.id
	end)
	local listed: { [Cases.Case]: boolean } = {}
	for _, case in order do
		listed[case] = true
	end
	local taken: { [number]: boolean } = {}
	local short: Cases.Case? = nil
	local team: { [number]: number } = {}
	for _, unit in world.units do
		if unit.case and not listed[unit.case] then
			release(world, unit, time)
		end
	end
	for round = 1, #EmergencyConfig.TEAM do
		for _, case in order do
			if round > EmergencyConfig.TEAM[Cases.force(case)] or (round > 1 and (team[case.id] or 0) < round - 1) then
				continue
			end
			local goal = case.record.spot
			local best, cost = nil :: Unit?, math.huge
			for _, unit in world.units do
				if driving(unit) and not taken[unit.id] then
					local way = if goal then Streets.travel(world.streets, unit.spot, goal) else 0
					way += if unit.case == case then -20 elseif unit.case then 15 else 0
					if way < cost then
						best, cost = unit, way
					end
				end
			end
			if best then
				taken[best.id] = true
				team[case.id] = (team[case.id] or 0) + 1
				assign(world, best, case)
				if best.state == "leaving" then
					setState(best, "duty", time)
				end
			else
				short = short or case
			end
		end
	end
	local onDuty = 0
	for _, unit in world.units do
		onDuty += if unit.state == "duty" or unit.state == "entering" then 1 else 0
		if unit.case and not taken[unit.id] then
			release(world, unit, time)
		end
	end
	for _, unit in world.units do
		if unit.state == "entering" and mayCome(unit, time) then
			call(world, unit, if short then short.record.spot else nil, time)
		elseif (short or onDuty < world._patrol) and unit.state == "off" and mayCome(unit, time) then
			call(world, unit, if short then short.record.spot else nil, time)
			onDuty += 1
			short = nil -- one at a time
		elseif unit.state == "duty" and not unit.case and onDuty > world._patrol and time - unit.freeSince > IDLE then
			setState(unit, "leaving", time)
			unit.target = nil
			onDuty -= 1
		end
	end
end

local function roles(world: World, case: Cases.Case, time: number)
	local team: { Unit } = {}
	for _, unit in world.units do
		if unit.case == case then
			table.insert(team, unit)
		end
	end
	local spot = case.record.spot
	local cost: { [Unit]: number } = {}
	for _, unit in team do
		-- Whoever leads stays in front for small differences
		cost[unit] = (if spot then Streets.travel(world.streets, unit.spot, spot) else 0)
			- (if unit.role == "lead" then 3 else 0)
	end
	table.sort(team, function(a, b)
		return if cost[a] ~= cost[b] then cost[a] < cost[b] else a.id < b.id
	end)
	local fleeing = case.phase == "pursuit" and spot ~= nil and time >= case.careUntil
	local function free(unit: Unit): boolean -- need not get past him
		return spot ~= nil and Streets.behind(world.streets, unit.spot, spot, LOOK) == nil
	end
	for i, unit in team do
		local role: Role = if i == 1 then "lead" else "second"
		if world.blocks[unit.id] and fleeing then
			role = "block"
		elseif i >= (if case.level >= 4 then 2 else 3) and fleeing and free(unit) then
			role = if i >= 3 then "post" else "second"
			local taken = false
			for _, other in team do
				taken = taken or world.blocks[other.id] ~= nil
			end
			if case.level >= 4 and not taken and spot then
				local block = Roadblock.find(world.streets, spot, case.record.speed, unit.id, unit.spot, time)
				if block then
					world.blocks[unit.id] = block
					role = "block"
				end
			end
		end
		if role ~= "block" then
			world.blocks[unit.id] = nil
		end
		if role ~= unit.role then
			unit.role, unit.target = role, nil
		end
	end
end

local function goal(
	world: World,
	unit: Unit,
	behaviour: EmergencyTypes.Behaviour,
	spot: Spot,
	speed: number,
	arrive: number
): Goal
	local place, heading = Streets.place(world.streets, spot)
	local case = unit.case
	return {
		unit = unit.id,
		behaviour = behaviour,
		place = place,
		heading = heading,
		spot = spot,
		gap = 0,
		ahead = nil,
		turn = true,
		speed = speed,
		arrive = arrive,
		signal = if case then "siren" else "off",
		case = if case then case.id else nil,
		evidence = if case then case.record.evidence else nil,
	}
end

local function done(world: World, unit: Unit, time: number): boolean
	local target, pose = unit.target, unit.pose
	if not target or not pose or time - unit.chosenAt > TARGET_TIME or Streets.isClosed(world.streets, target) then
		return true
	end
	return vector.magnitude((Streets.place(world.streets, target)) - pose.position) < ARRIVED
end

local function limitAt(world: World, unit: Unit): number
	return world.streets.ways[unit.spot.way].limit
end

local function patrol(world: World, unit: Unit, time: number): Goal
	if done(world, unit, time) then
		local list = world.streets.list
		local best, score = unit.spot, -math.huge
		-- The street among four that was left alone longest
		for _ = 1, 4 do
			local way = list[world._rng:int(1, #list)]
			local value = math.min(time - (world._looked[way.edge] or -math.huge), 1e6)
			local middle = { way = way.index, along = way.length / 2 }
			if world.streets.closed[way.edge] or Streets.travel(world.streets, unit.spot, middle) >= Streets.SHUT then
				continue
			end
			if value > score then
				best, score = middle, value
			end
		end
		unit.target, unit.chosenAt = best, time
	end
	return goal(world, unit, "patrol", unit.target :: Spot, limitAt(world, unit) * PATROL, 5)
end

local function look(world: World, unit: Unit, case: Cases.Case, from: Spot, time: number): Goal
	if done(world, unit, time) and (world._searcher == 0 or not unit.target) then
		world._searcher = unit.id
		local others: { Spot } = {}
		for _, other in world.units do
			if other ~= unit and other.case == case then
				table.insert(others, other.target or other.spot)
			end
		end
		local age = time - case.record.evidence.observedAt
		unit.target = Search.next(world.streets, from, age, unit.spot, others, world._looked, time)
		unit.chosenAt = time
	end
	local result = goal(world, unit, "search", unit.target :: Spot, limitAt(world, unit) * SEARCH_PACE, 5)
	result.signal = "lights"
	return result
end

-- A junction ahead of him, on an arm he does not come from: the unit stands on its own lane and lets others pass.
local function postFor(world: World, unit: Unit, from: Spot): Spot?
	local streets = world.streets
	local way = streets.ways[from.way]
	for _ = 1, POST_AHEAD do
		local onward: number? = nil
		for _, exit in way.exits do
			if exit.movement == "straight" or (not onward and exit.movement ~= "turnaround") then
				onward = exit.way
			end
		end
		if not onward then
			return nil
		end
		way = streets.ways[onward]
	end
	local best, cost = nil :: Spot?, math.huge
	if streets.blocked[way.node] then
		return nil
	end
	for _, arm in streets.list do
		if arm.node == way.node and arm.edge ~= way.edge and not streets.closed[arm.edge] then
			local spot = { way = arm.index, along = math.max(arm.stop - 4, 0) }
			local time = Streets.travel(streets, unit.spot, spot)
			if time < cost then
				best, cost = spot, time
			end
		end
	end
	return best
end

-- Enough road to stop behind a car that brakes as hard as tires can, reaction included
local function gapTo(speed: number): number
	return GAP + (EmergencyConfig.REACTION + 0.2) * speed + GAP_BRAKES * speed * speed
end

-- He may be the wanted one, and his plate could not be read from the usual distance
local function mustRead(case: Cases.Case?): boolean
	return case ~= nil and case.wanted ~= nil and case.record.speed < STANDING and case.record.description.plate == nil
end

local function stand(world: World, unit: Unit): Goal
	local result = goal(world, unit, "stand", unit.spot, 0, 0)
	result.signal = if unit.case then "lights" else "off"
	return result
end

local function lineOf(streets: Streets.Streets, way: Streets.Way): vector
	return (Streets.place(streets, { way = way.index, along = way.length }))
end

--[[
	No way leads through a car: whatever the goal, the unit keeps behind the next car it knows of on its way. Past one that
	stands and is not (or no longer) his business it drives after a while, slowly and with room. The car it follows is
	never overtaken.
]]
local function mind(world: World, unit: Unit, result: Goal, time: number)
	local streets, pose = world.streets, unit.pose :: Pose
	local case = unit.case
	local next: Car?, meters = nil, math.huge
	for _, car in world._cars do
		local to = pose.position - car.position
		local comes = to.x * -math.sin(car.heading) + to.z * -math.cos(car.heading) > 0
		if vector.magnitude(to) < TURN_CLEAR + (if comes then car.speed * Streets.TURN else 0) then
			result.turn = false
		end
	end
	for _, car in world._cars do
		local away = vector.magnitude(car.position - pose.position)
		if away > LOOK + 40 then
			continue
		end
		local passing = unit.behind ~= nil and unit.behind.track == car.track and unit.behind.passing
		local ahead =
			Streets.ahead(streets, unit.spot, result.spot, car.spot, LOOK, if passing then BEHIND else 0, result.turn)
		if car.node and car.node == streets.ways[unit.spot.way].node and result.spot.way ~= unit.spot.way then
			ahead = away -- in the middle of the junction he drives to
		elseif ahead and ahead > 0 and away < NEAR then
			ahead = math.min(ahead, away) -- also exact while the unit itself is in a junction
		end
		if ahead and ahead < meters then
			next, meters = car, ahead
		end
	end
	if not next then
		unit.behind = nil
		-- Whoever comes to the same junction from another street goes first
		local way = streets.ways[unit.spot.way]
		local rest = way.length - unit.spot.along
		for _, car in world._cars do
			local other = streets.ways[car.spot.way]
			local arrives = (other.length - car.spot.along) / math.max(car.speed, STANDING)
			if
				car.speed > STANDING
				and other.node == way.node
				and other ~= way
				and arrives < YIELD_TIME
				and rest > 2
				and rest < YIELD_REACH
			then
				result.ahead = { place = lineOf(streets, way), meters = rest + GAP, speed = 0, gap = GAP, aside = nil }
			end
		end
		return
	end
	local behind = unit.behind
	if not behind or behind.track ~= next.track then
		behind = { track = next.track, since = time, passing = false }
	end
	assert(behind, "set above")
	unit.behind = behind
	local mine = case ~= nil and case.track == next.track
	if next.speed > STANDING or mine or meters > PASS_REACH + 4 then
		behind.since, behind.passing = time, behind.passing and next.speed < STANDING and not mine
	elseif time - behind.since > PASS_AFTER and not behind.passing then
		local way = streets.ways[next.spot.way]
		local net = streets.graph.net
		local class = net.roads[net.edges[way.edge].road].class
		local free = 2 * RoadClasses.halfWidth(class) >= PASS_WIDTH and not next.node
		for _, car in world._cars do
			local near = vector.magnitude(car.position - next.position) < PASS_CLEAR
			free = free and (car.track == next.track or not near or car.speed < STANDING)
			-- Two abreast leave no room
			free = free and (car.track == next.track or vector.magnitude(car.position - next.position) > 12)
		end
		for _, other in world.units do
			local theirs = other.pose
			if other ~= unit and theirs and theirs.speed > STANDING then
				free = free and vector.magnitude(theirs.position - next.position) > PASS_CLEAR
			end
		end
		behind.passing = free
		local other, target = streets.ways[unit.spot.way].opposite, unit.target
		if not free and time - behind.since > AROUND_AFTER and other and target then
			local length = streets.ways[other].length
			unit.target = { way = other, along = math.min(length - unit.spot.along + NEAR * 2, length) }
			unit.chosenAt, behind.since = time, time
		end
	end
	result.ahead = {
		place = next.position,
		meters = meters,
		speed = next.speed,
		gap = if mine and unit.role == "lead" and mustRead(case) then READ_GAP else GAP,
		aside = if behind.passing then (if next.side > PASS_SIDE / 2 then 0 else next.side + PASS_SIDE) else nil,
	}
end

local function onCase(world: World, unit: Unit, case: Cases.Case, rank: number, time: number): Goal
	local record, streets = case.record, world.streets
	local pose = unit.pose :: Pose
	local cap = math.min(limitAt(world, unit) * EmergencyConfig.PACE[Cases.force(case)], EmergencyConfig.FASTEST)
	local care = time < case.careUntil
	if care then
		cap *= EmergencyConfig.CARE
	end
	-- Beside the streets: as near as the road goes
	local from = Knowledge.guess(streets, record, time)
		or Streets.locate(streets, record.position, pose.heading)
		or unit.spot
	local seen = record.seenAt == world._now
	if seen and record.spot then
		from = record.spot
	end
	if case.phase == "search" then
		local origin = record.spot or from
		return look(world, unit, case, origin, time)
	end
	local distance = vector.magnitude(record.position - pose.position)
	local reading = rank == 0 and mustRead(case)
	if seen and record.speed < STANDING and distance < (if reading then READ_GAP + 0.5 else STAND_REACH) then
		return stand(world, unit)
	end
	local block = world.blocks[unit.id]
	if unit.role == "block" and block then
		local result = goal(world, unit, "block", block.spot, cap, 0)
		result.place, result.heading = block.place, block.heading
		return result
	elseif unit.role == "post" then
		if
			done(world, unit, time)
			and not (unit.target and distance < 150 and not Streets.isClosed(streets, unit.target))
		then
			unit.target, unit.chosenAt = postFor(world, unit, from), time
		end
		if unit.target then
			return goal(world, unit, "post", unit.target, cap, 0)
		end
	end
	local behaviour: EmergencyTypes.Behaviour = if case.phase == "stop_request"
		then "request_stop"
		elseif case.phase == "pursuit" then "pursue"
		else "respond"
	local gap = gapTo(record.speed) + rank * QUEUE + (if care then CARE_GAP else 0)
	local result = goal(world, unit, behaviour, from, cap, if seen then record.speed else 0)
	result.gap = if not seen then 0 elseif reading then READ_GAP else gap
	if not seen and record.speed > 3 then
		result.arrive = 6 -- around the corner, he may have stopped there
	end
	return result
end

local function keepBlocks(world: World, time: number)
	for id, block in world.blocks do
		local unit = world.units[id]
		local case, pose = unit.case, unit.pose
		if not case or not pose or not case.record.spot or Streets.isClosed(world.streets, block.spot) then
			world.blocks[id] = nil
			continue
		end
		local record = case.record
		local spot = record.spot :: Spot
		local way = world.streets.ways[spot.way]
		local rest = Streets.travel(world.streets, spot, block.spot, true)
		-- In time at the speed he was last seen at, never more than the first estimate allowed
		local arrival = record.evidence.observedAt + rest * way.limit / math.max(record.speed, way.limit * 1.5)
		local standing = vector.magnitude(pose.position - block.place) < 4 and pose.speed < 0.5
		local since = if standing then block.standing or time else nil
		block.standing = since
		if rest > 90 or (not block.ready and arrival - time < Roadblock.NOTICE) then
			world.blocks[id] = nil -- passed, turned off, or too late: never in front of his bumper
		elseif not block.ready and since and time - since >= Roadblock.SETUP then
			block.ready = time
		end
	end
end

-- Between the lanes of a junction a place on the graph says little.
local function junctionOf(streets: Streets.Streets, spot: Spot, side: number, position: vector): number?
	local lane = Streets.place(streets, spot)
	if vector.magnitude((lane - position) * vector.create(1, 0, 1)) - math.abs(side) < 3 then
		return nil
	end
	local way = streets.ways[spot.way]
	if spot.along > way.length / 2 then
		return way.node
	end
	local edge = streets.graph.net.edges[way.edge]
	return if way.index % 2 == 0 then edge.from else edge.to
end

function Dispatcher.step(
	world: World,
	time: number,
	dt: number,
	observations: EmergencyTypes.Observations,
	poses: { [number]: Pose }
)
	readPoses(world, poses, time)
	world._searcher = 0
	local teams: { [number]: { [number]: Pose } } = {}
	for _, unit in world.units do
		if unit.case and unit.pose then
			local team = teams[unit.case.id] or {}
			teams[unit.case.id] = team
			team[unit.id] = unit.pose
		end
	end
	table.clear(world.cases.events)
	local queue = world._queue
	if queue[1] and queue[#queue].time > time then
		table.clear(queue) -- the clock was set back
		world._now = -math.huge
	end
	local newest = queue[#queue]
	if newest and observations.time <= newest.time then
		-- Time stands still: only what is said once is kept
		table.move(observations.reports, 1, #observations.reports, #newest.reports + 1, newest.reports)
		for _, departure in observations.departures or {} do
			newest.departures = newest.departures or {}
			table.insert(newest.departures :: any, departure)
		end
	else
		table.insert(queue, observations)
	end
	local events: { Cases.Event } = {}
	while queue[1] and queue[1].time <= time - EmergencyConfig.REACTION + 1e-6 do
		local known = table.remove(queue, 1) :: EmergencyTypes.Observations
		Cases.step(
			world.cases,
			known.time,
			if world._now > 0 then math.clamp(known.time - world._now, 0, 1) else dt,
			known,
			teams
		)
		table.move(world.cases.events, 1, #world.cases.events, #events + 1, events)
		world._now = known.time
		local before: { [number]: Spot } = {}
		for _, car in world._cars do
			before[car.track] = car.spot
		end
		table.clear(world._cars)
		for _, seen in known.sightings do
			local spot, side = Streets.locate(world.streets, seen.position, seen.heading, before[seen.track])
			if spot then
				table.insert(world._cars, {
					track = seen.track,
					position = seen.position,
					heading = seen.heading,
					speed = seen.speed,
					spot = spot,
					side = side,
					node = junctionOf(world.streets, spot, side, seen.position),
				})
			end
		end
	end
	world.cases.events = events
	for _, event in events do
		if event.kind == "closed" then
			for _, unit in world.units do
				for _, car in world._cars do
					local pose = unit.pose
					if
						pose
						and car.track == event.track
						and vector.magnitude(car.position - pose.position) < STAY_REACH
					then
						unit.stayUntil = time + STAY
					end
				end
			end
		end
	end
	if time - world._sharedAt >= SHARE or #world.cases.events > 0 then
		world._sharedAt = time
		share(world, time)
		for _, case in world.cases.list do
			roles(world, case, time)
		end
	end
	keepBlocks(world, time)

	table.clear(world.goals)
	table.clear(world.enters)
	local ranks: { [number]: number } = {}
	for _, unit in world.units do
		if unit.state == "entering" then
			local station = world._stations[unit.station].station
			table.insert(world.enters, { unit = unit.id, position = station.position, heading = station.heading })
		end
		if not unit.pose then
			continue
		end
		local case = unit.case
		local result: Goal
		if case then
			local rank = 0
			if unit.role ~= "lead" then
				rank = (ranks[case.id] or 0) + 1
				ranks[case.id] = rank
			end
			result = onCase(world, unit, case, rank, time)
		elseif time < unit.stayUntil then
			result = stand(world, unit)
		elseif unit.state == "leaving" then
			local home = world._stations[unit.station].spot
			result = goal(world, unit, "return", home, limitAt(world, unit) * PATROL, 0)
		else
			result = patrol(world, unit, time)
		end
		mind(world, unit, result, time)
		table.insert(world.goals, result)
	end
end

-- The searched streets of a case for the map of the player concerned: way -> s he needed to get there.
function Dispatcher.searchArea(world: World, case: Cases.Case, time: number): { [number]: number }
	local spot = case.record.spot
	if case.phase ~= "search" or not spot then
		return {}
	end
	return Search.area(world.streets, spot, time - case.record.evidence.observedAt)
end

return table.freeze(Dispatcher)
