--!strict
--!native
--[[
	A car bound to the lanes of the road graph: the driver of units that are far away and unseen, and of whole pursuits in
	the CLI. It keeps to what a car on tires can do (FIGURES, below the simulated catalogue car named there) but knows no
	other cars, no grip and no damage. Near players a unit needs the full vehicle physics instead.
]]
local EmergencyTypes = require("./EmergencyTypes")
local LaneGraph = require("../traffic/LaneGraph")
local Streets = require("./Streets")

type Spot = EmergencyTypes.Spot
export type Figures = { accel: number, top: number, brake: number, lateral: number } -- m/s2, m/s, m/s2, m/s2
export type Car = {
	way: number,
	along: number,
	exit: number, -- chosen exit at the end of the way, 0 = none yet
	link: number, -- 0 = on a way, otherwise in this link ...
	linkAlong: number, -- ... at this distance
	speed: number,
	side: number, -- m right of its present lane
	lane: number,
	aside: number, -- m right of the kerb lane while it passes a standing car
	turning: number, -- s until it has turned round, 0 = drives
	figures: Figures,
	position: vector,
	heading: number,
}

local LaneDriver = {}

local BARRIER = 4 -- m from the middle of the unit to the line where a street is closed for a race

-- tsurugane_setsuna_rs in src/vehicles/PerformanceData: 100 km/h in 6.05 s, 39.2 m to stop, 0.93 g, 76 m/s
LaneDriver.FIGURES = table.freeze({ accel = 4.2, top = 60, brake = 7, lateral = 6 }) :: Figures
local EASE = 2.5 -- m/s sideways
local HARDEST = 13 -- m/s2, the best brakes in the catalogue
local STEPS = 0.2 -- s until a decision reaches the wheels
local PASSING = 5 -- m/s past a standing car
local LOOK = 45 -- m before a junction in which it takes the lane for its way on
local TRAFFIC_LATERAL = 2.2 -- m/s2 behind LinkData.speed

local function setPose(car: Car, streets: Streets.Streets)
	local graph = streets.graph
	if car.link > 0 then
		local segment, length = graph.laneCount + car.link, graph.length[graph.laneCount + car.link]
		local p = LaneGraph.point(graph, segment, car.linkAlong, car.side)
		local a = LaneGraph.point(graph, segment, math.max(car.linkAlong - 0.5, 0), 0)
		local b = LaneGraph.point(graph, segment, math.min(car.linkAlong + 0.5, length), 0)
		car.position, car.heading = p, math.atan2(a.x - b.x, a.z - b.z)
	else
		car.position = (LaneGraph.point(graph, car.lane, car.along, car.side))
		car.heading = select(2, Streets.place(streets, { way = car.way, along = car.along }))
	end
end

function LaneDriver.new(streets: Streets.Streets, spot: Spot, speed: number?, figures: Figures?): Car
	local car: Car = {
		way = spot.way,
		along = spot.along,
		exit = 0,
		link = 0,
		linkAlong = 0,
		speed = speed or 0,
		side = 0,
		lane = streets.ways[spot.way].lane,
		aside = 0,
		turning = 0,
		figures = figures or LaneDriver.FIGURES,
		position = vector.zero,
		heading = 0,
	}
	setPose(car, streets)
	return car
end

local function bendAt(way: Streets.Way, along: number, lateral: number): number
	return way.bend[math.clamp(along // Streets.STEP + 1, 1, #way.bend)] * math.sqrt(lateral)
end

-- Highest speed from which every bend up to the end of the way after this one can still be taken
local function safeSpeed(car: Car, streets: Streets.Streets): number
	local figures = car.figures
	local way = streets.ways[car.way]
	local reach = car.speed * car.speed / (2 * figures.brake) + 10
	local best = math.huge
	local offset = 0
	local function linkSpeed(link: number): number
		local data = streets.graph.links[link]
		return if data.link.movement == "straight"
			then figures.top
			else data.speed * math.sqrt(figures.lateral / TRAFFIC_LATERAL)
	end
	local function limit(speed: number, distance: number)
		best = math.min(best, math.sqrt(speed * speed + 2 * figures.brake * math.max(distance, 0)))
	end
	if car.link > 0 then
		limit(linkSpeed(car.link), 0)
		offset = streets.graph.length[streets.graph.laneCount + car.link] - car.linkAlong
	else
		for along = car.along, way.length, Streets.STEP do
			if along - car.along > reach then
				return best
			end
			limit(bendAt(way, along, figures.lateral), along - car.along)
		end
		offset = way.length - car.along
		local exit = way.exits[car.exit]
		if not exit then
			limit(0, offset)
			return best
		end
		limit(linkSpeed(exit.link), offset)
		offset += streets.graph.length[streets.graph.laneCount + exit.link]
		way = streets.ways[exit.way]
	end
	for along = 0, way.length, Streets.STEP do
		if offset + along > reach then
			break
		end
		limit(bendAt(way, along, figures.lateral), offset + along)
	end
	return best
end

local function turnRound(car: Car, streets: Streets.Streets)
	local way = streets.ways[car.way]
	local other = way.opposite
	if other then
		car.way, car.along, car.exit = other, way.length - car.along, 0
		car.lane, car.side = streets.ways[other].lane, 0
	end
end

--[[
	One step. `speed`: wanted; `stopIn`: m to a point where it has to stand, `arrive` its speed there; `car.exit` has to
	be chosen by the caller, without it the car stops at the end of its way. `round`: stop and turn round.
]]
function LaneDriver.advance(
	car: Car,
	streets: Streets.Streets,
	dt: number,
	speed: number,
	stopIn: number,
	arrive: number,
	round: boolean?
)
	local figures = car.figures
	if car.turning > 0 then
		car.turning -= dt
		if car.turning <= 0 then
			car.turning = 0
			turnRound(car, streets)
			setPose(car, streets)
		end
		return
	end
	local wish = math.min(speed, figures.top, safeSpeed(car, streets))
	local react = car.speed * dt
	wish = math.min(wish, math.sqrt(arrive * arrive + 2 * figures.brake * 0.8 * math.max(stopIn - react, 0)))
	if round and car.link == 0 then
		wish = 0
	end
	local accel = figures.accel * math.max(1 - car.speed / figures.top, 0)
	local before = car.speed
	car.speed = math.clamp(wish, math.max(car.speed - figures.brake * dt, 0), car.speed + accel * dt)
	if round and car.link == 0 and car.speed < 0.1 then
		car.turning = Streets.TURN - 2 -- the rest is braking and driving off
		return
	end
	local move = (before + car.speed) / 2 * dt
	local graph = streets.graph
	if car.link == 0 then
		local way = streets.ways[car.way]
		local wanted = way.lane
		local exit = way.exits[car.exit]
		if exit and way.length - car.along < LOOK then
			wanted = graph.links[exit.link].from
		end
		if wanted ~= car.lane then
			local lanes = graph.net.lanes
			car.side += (lanes[car.lane].u - lanes[wanted].u) * lanes[wanted].direction
			car.lane = wanted
		end
		car.along += move
		if car.along >= way.length then
			if exit then
				car.link, car.linkAlong = exit.link, car.along - way.length
			else
				car.along, car.speed = way.length, 0
			end
		end
	else
		car.linkAlong += move
		local length = graph.length[graph.laneCount + car.link]
		if car.linkAlong >= length then
			car.way = streets.ways[car.way].exits[car.exit].way
			car.along, car.lane = car.linkAlong - length, graph.links[car.link].to
			car.link, car.exit = 0, 0
		end
	end
	local ease = if car.speed < 0.3 then 0 else EASE * dt
	car.side += math.clamp(car.aside - car.side, -ease, ease)
	setPose(car, streets)
end

--[[
	Highest speed from which a unit can still stop behind the car ahead if that one begins to brake as hard as tires can.
	The picture is REACTION old, but so is the place it is measured to: he has at least his braking distance beyond it.
]]
function LaneDriver.safe(brake: number, ahead: EmergencyTypes.Ahead): number
	local free = ahead.meters - ahead.gap + ahead.speed ^ 2 / (2 * HARDEST)
	local slack = brake * STEPS
	return math.max(math.sqrt(math.max(slack * slack + 2 * brake * free, 0)) - slack, 0)
end

local function lengthTo(streets: Streets.Streets, from: Spot, to: Spot): number
	if from.way == to.way and to.along >= from.along then
		return to.along - from.along
	end
	local meters = streets.ways[from.way].length - from.along
	local way = from.way
	for _ = 1, 60 do
		local exit = streets.ways[way].exits[streets.first[way][to.way] or 0]
		if not exit then
			return meters
		end
		meters += streets.graph.length[streets.graph.laneCount + exit.link]
		way = exit.way
		if way == to.way then
			return meters + to.along
		end
		meters += streets.ways[way].length
	end
	return meters
end

-- Drives a unit to its goal by the quickest way.
function LaneDriver.follow(car: Car, streets: Streets.Streets, goal: EmergencyTypes.Goal, dt: number)
	if goal.behaviour == "stand" then
		LaneDriver.advance(car, streets, dt, 0, 0, 0)
		return
	end
	if not goal.turn then
		car.turning = 0 -- somebody comes: stays in its lane
	end
	local rest, round
	if car.link > 0 then
		local into = streets.ways[car.way].exits[car.exit].way
		rest = streets.graph.length[streets.graph.laneCount + car.link]
			- car.linkAlong
			+ lengthTo(streets, { way = into, along = 0 }, goal.spot)
		round = false
	else
		local spot = { way = car.way, along = car.along }
		if goal.spot.way ~= car.way or goal.spot.along < car.along then
			local way = streets.ways[car.way]
			car.exit = streets.first[car.way][goal.spot.way] or 0
			-- Too late to brake for a turn: it takes it at the next chance
			if car.exit == 0 and way.length - car.along < car.speed * car.speed / 10 and #way.exits > 0 then
				car.exit = 1
			end
			if car.exit == 0 and goal.onward then
				car.exit = Streets.onward(streets, way)
			end
		elseif car.exit == 0 then
			car.exit = if #streets.ways[car.way].exits > 0 then 1 else 0
		end
		rest = lengthTo(streets, spot, goal.spot)
		local back = goal.turn and select(2, Streets.travel(streets, spot, goal.spot))
		-- Right behind him or just past him on the same street: braking is enough
		round = back and not (goal.gap > 0 and goal.spot.way == car.way and car.along - goal.spot.along < 5)
	end
	local speed, ahead = goal.speed, goal.ahead
	car.aside = 0
	if ahead and ahead.aside then
		speed, car.aside = math.min(speed, PASSING), ahead.aside
		round = false
	elseif ahead then
		speed = math.min(speed, LaneDriver.safe(car.figures.brake, ahead))
	end
	local stopIn, arrive = rest - goal.gap, goal.arrive
	local way = streets.ways[car.way]
	local exit = if car.link == 0 then way.exits[car.exit] else nil
	if exit and not streets.closed[way.edge] and Streets.barred(streets, way, exit) then
		local line = way.stop - BARRIER - car.along
		if line < stopIn then
			stopIn, arrive = line, 0
		end
	end
	if round and goal.wait then
		speed, round = 0, false
	end
	LaneDriver.advance(car, streets, dt, speed, stopIn, arrive, round)
end

return table.freeze(LaneDriver)
