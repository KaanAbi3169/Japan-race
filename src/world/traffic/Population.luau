--!strict
--!native
--[[
	How many vehicles there are and where. Vehicles appear and vanish only out of sight: further than `spawnNear` from
	every viewer. Density follows the road class. Decisions use the seeded generator only.
]]
local Driver = require("./Driver")
local Junction = require("./Junction")
local LaneGraph = require("./LaneGraph")
local Occupancy = require("./Occupancy")
local TrafficTypes = require("./TrafficTypes")
local VehicleKinds = require("./VehicleKinds")

type World = TrafficTypes.World
type Vehicle = TrafficTypes.Vehicle

local Population = {}

local SLOT = 20 -- m between possible places
local TRIES = 12 -- per step
local STUCK = 90 -- s without moving after which an unseen vehicle is replaced
local MAX_ID = 240 -- the rest of a byte belongs to the police, see server/PoliceHost

function Population.slots(graph: LaneGraph.LaneGraph): ({ number }, { number })
	local slots: { number }, weights: { number } = {}, {}
	local sum = 0
	for i, lane in graph.lanes do
		if lane.used then
			for s = 12, lane.stop - 25, SLOT do
				table.insert(slots, i)
				table.insert(slots, s)
				sum += VehicleKinds.DENSITY[lane.class]
				table.insert(weights, sum)
			end
		end
	end
	return slots, weights
end

local function distance(a: vector, b: vector): number
	local dx, dz = a.x - b.x, a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

local function nearest(viewers: { vector }, p: vector): number
	local best = math.huge
	for _, viewer in viewers do
		best = math.min(best, distance(viewer, p))
	end
	return best
end

local function freshId(world: World): number
	while true do
		local id = world.nextId
		world.nextId = id % MAX_ID + 1
		local used = world.released[id] == true
		for _, v in world.vehicles do
			used = used or v.id == id
		end
		if not used then
			return id
		end
	end
end

-- Puts a vehicle on a lane, front bumper at s. nil if the place is taken or too close to the stop line.
function Population.place(world: World, segment: number, s: number, kind: number, speed: number?): Vehicle?
	local graph, list = world.graph, world.occupancy
	local lane = graph.lanes[segment]
	local body = VehicleKinds.KINDS[kind]
	local limit = LaneGraph.laneSpeed(lane, s) * 0.9
	if not lane.used or s < body.length + 1 then
		return nil
	end
	local start = math.min(speed or limit, limit, math.sqrt(2 * body.comfort * math.max(lane.stop - s - 8, 0)))
	local entry = list.head[segment]
	while entry ~= 0 do
		local gap = if list.front[entry] > s
			then list.rear[entry] - s
			else s - body.length - list.front[entry] - list.speed[entry] * 2
		if gap < 6 + start * 2 then
			return nil
		end
		entry = list.following[entry]
	end
	if world.pledged[segment] > 0 and s < 60 then
		return nil
	end
	local rng = world.rng
	local v: Vehicle = {
		id = freshId(world),
		kind = kind,
		colour = body.colours[rng:int(1, #body.colours)],
		position = vector.zero,
		heading = 0,
		pitch = 0,
		roll = 0,
		speed = start,
		brake = false,
		indicator = 0,
		body = body,
		path = { segment },
		held = { false },
		at = 1,
		s = s,
		side = 0,
		sideGoal = 0,
		slope = 0.3,
		oldLane = 0,
		lead = 0,
		passEnd = 0,
		sole = 0,
		askUntil = 0,
		pace = rng:range(0.86, 1.06),
		headway = rng:range(1, 1.8),
		patience = rng:range(4, 8),
		nextSpeed = start,
		crowded = false,
		asking = false,
		backing = false,
		accel = 0,
		still = 0,
		blockedBy = 0,
		changeAfter = 0,
		first = false,
		toLine = math.huge,
		nextLink = 0,
		blockedLink = 0,
		tryRoute = 0,
		contacts = {},
		waiting = "none",
		gone = false,
	}
	Driver.planRoute(world, v)
	table.insert(world.vehicles, v)
	Occupancy.addVehicle(graph, list, v)
	return v
end

-- Takes a vehicle out of the simulation and gives its claims back.
function Population.remove(world: World, index: number)
	local v = world.vehicles[index]
	for k = #v.path, 1, -1 do
		Junction.release(world, v, k)
	end
	Junction.unlock(world, v)
	v.gone = true
	table.remove(world.vehicles, index)
end

-- jumped: the shared clock has leapt, signals and trains with it. What nobody sees starts afresh.
function Population.cull(world: World, viewers: { vector }, jumped: boolean)
	local config = world.config
	for i = #world.vehicles, 1, -1 do
		local v = world.vehicles[i]
		local away = nearest(viewers, v.position)
		local segment = v.path[v.at]
		local leave = away > config.despawn or v.gone
		if not leave and away > config.spawnNear then
			local stuck = not jumped and v.still > STUCK
			world.stats.resolved += if stuck then 1 else 0
			leave = jumped or stuck or (segment <= world.graph.laneCount and world.avoid[segment])
		end
		if leave then
			Population.remove(world, i)
			world.stats.removed += 1
		end
	end
end

local function pickKind(world: World, lane: LaneGraph.LaneData): number
	local total = 0
	for _, kind in VehicleKinds.KINDS do
		total += if VehicleKinds.fits(kind, lane.class) then kind.share else 0
	end
	local pick = world.rng:next() * total
	for i, kind in VehicleKinds.KINDS do
		pick -= if VehicleKinds.fits(kind, lane.class) then kind.share else 0
		if pick < 0 then
			return i
		end
	end
	return 1
end

local function around(world: World, viewer: vector): number
	local count = 0
	for _, v in world.vehicles do
		count += if distance(v.position, viewer) < world.config.despawn then 1 else 0
	end
	return count
end

function Population.fill(world: World, viewers: { vector })
	local config = world.config
	if #viewers == 0 then
		return
	end
	-- The viewer with the fewest vehicles around gets the next one
	local share = math.min(config.perPlayer, math.ceil(config.cap / #viewers))
	local who, fewest = 0, math.huge
	for i, viewer in viewers do
		local count = around(world, viewer)
		if count < fewest then
			who, fewest = i, count
		end
	end
	if fewest >= share then
		return
	end
	local viewer = viewers[who]
	if #world.vehicles + world.releasedCount >= config.cap then
		-- Full: take one that nobody sees from a place that has more than its share
		for i, v in world.vehicles do
			if nearest(viewers, v.position) > config.spawnNear and distance(v.position, viewer) > config.despawn then
				local rich = true
				for _, other in viewers do
					if distance(other, v.position) < config.despawn and around(world, other) <= share then
						rich = false
					end
				end
				if rich then
					Population.remove(world, i)
					world.stats.removed += 1
					break
				end
			end
		end
		return
	end
	local graph, weights = world.graph, world.slotWeights
	for _ = 1, TRIES do
		local pick = world.rng:next() * weights[#weights]
		local low, high = 1, #weights
		while low < high do
			local middle = (low + high) // 2
			if weights[middle] > pick then
				high = middle
			else
				low = middle + 1
			end
		end
		local segment, s = world.slots[2 * low - 1], world.slots[2 * low]
		if world.avoid[segment] then
			continue
		end
		local lane = graph.lanes[segment]
		local p = LaneGraph.point(graph, segment, s, 0)
		if distance(p, viewer) > config.spawnFar or nearest(viewers, p) < config.spawnNear + 5 then
			continue
		end
		if Population.place(world, segment, s, pickKind(world, lane)) then
			world.stats.spawned += 1
			return
		end
	end
end

return table.freeze(Population)
