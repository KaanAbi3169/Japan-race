--!strict
--!native
--!optimize 2
--[[
	Who may enter a junction. A vehicle needs a CLAIM on its link before it crosses the stop line and keeps it until its
	tail has left the link. Conflicting links are never claimed at the same time, and nobody gets a claim without room
	behind the junction. So vehicles neither meet in a junction nor stand in one because of a queue.
	Until a vehicle holds a claim it can always stop at the line; the claim is checked again as long as it still can.
]]
local LaneGraph = require("./LaneGraph")
local Signals = require("./Signals")
local TrafficTypes = require("./TrafficTypes")

type World = TrafficTypes.World
type Vehicle = TrafficTypes.Vehicle

local Junction = {}

local STAND_OBSTACLE = 4.5 -- m, distance kept behind players, see Driver
local QUEUE_GAP = 2.5 -- m per vehicle in a queue
local MARGIN = 1.5 -- s between the tail of one and the front of the other
local STARVING = 25 -- s of standing after which the others let a vehicle in, whatever the signs say
local PLAYER_BRAKE = 5 -- m/s2 expected from a player who has to give way

local NOBODY: { Vehicle } = table.freeze({}) :: any

function Junction.claim(world: World, v: Vehicle, k: number)
	local graph = world.graph
	local link = v.path[k]
	local to = graph.links[link - graph.laneCount].to
	world.claims[link] += 1
	world.pledged[to] += v.body.length + QUEUE_GAP
	v.held[k] = true
end

-- The front has reached the lane behind the junction: it is counted there from now on.
function Junction.entered(world: World, v: Vehicle, k: number)
	local graph = world.graph
	local to = graph.links[v.path[k] - graph.laneCount].to
	world.pledged[to] = math.max(world.pledged[to] - v.body.length - QUEUE_GAP, 0)
end

function Junction.release(world: World, v: Vehicle, k: number)
	if v.held[k] then
		if v.at <= k then
			Junction.entered(world, v, k)
		end
		world.claims[v.path[k]] -= 1
		v.held[k] = false
	end
end

-- Is there a place for the whole vehicle on the lane behind the junction, whatever the others do?
local function room(world: World, v: Vehicle, to: number, own: boolean, crossing: boolean): boolean
	local list = world.occupancy
	local limit = world.graph.lanes[to].stop
	local entry = list.head[to]
	while entry ~= 0 do
		if list.obstacle[entry] ~= 0 and list.vehicle[entry] ~= v then
			local speed = list.speed[entry]
			if list.low[entry] < 1.1 and list.high[entry] > -1.1 then
				limit =
					math.min(limit, list.rear[entry] - STAND_OBSTACLE + (if speed > 2 then speed * speed / 16 else 0))
			end
		end
		entry = list.following[entry]
	end
	local free = limit - world.pledged[to]
	if own then
		free += v.body.length + QUEUE_GAP
	end
	entry = list.head[to]
	while entry ~= 0 do
		local other = list.vehicle[entry]
		if other and other ~= v and list.obstacle[entry] == 0 and list.rear[entry] < limit then
			free -= other.body.length + QUEUE_GAP
			-- Nobody may come to a halt on the tracks, not even for a moment
			if crossing and list.rear[entry] < v.body.length + QUEUE_GAP and other.speed < 3 then
				return false
			end
		end
		entry = list.following[entry]
	end
	return free > v.body.length + 1
end

-- Seconds until the tail has left the link.
local function clearTime(v: Vehicle, distance: number, target: number): number
	local a = v.body.accel * 0.8
	local speed = v.speed
	if speed >= target then
		return distance / target
	end
	local ramp = (target * target - speed * speed) / (2 * a)
	if ramp > distance then
		return (math.sqrt(speed * speed + 2 * a * distance) - speed) / a
	end
	return (target - speed) / a + (distance - ramp) / target
end

local function goesFirst(a: LaneGraph.LinkData, b: LaneGraph.LinkData, equal: boolean): boolean?
	if a.link.rank ~= b.link.rank then
		return a.link.rank < b.link.rank
	end
	if equal then
		-- a comes from the left of b when it drives towards b's right-hand side
		local cross = a.dx * -b.dz + a.dz * b.dx
		if math.abs(cross) > 0.5 then
			return cross > 0
		end
	end
	return nil
end

--[[
	May v enter `link` now? distance = metres to the stop line; own = it already holds the claim.
	Returns "none" for yes, otherwise the reason to wait.
]]
function Junction.mayEnter(
	world: World,
	v: Vehicle,
	link: number,
	distance: number,
	own: boolean,
	obstacles: { TrafficTypes.Obstacle }
): TrafficTypes.Waiting
	local graph, list = world.graph, world.occupancy
	local net = graph.net
	local data = graph.links[link - graph.laneCount]
	local node = net.nodes[data.node]
	local time = world.time
	if world.anyClosed and not world.closed[graph.lanes[data.from].lane.edge] then
		if world.blockedNode[data.node] or world.closed[graph.lanes[data.to].lane.edge] then
			return "closed"
		end
	end
	local signal = node.control == "signal"
	local crossing = node.control == "level_crossing"
	if signal and Signals.aspect(world.program, data.node, data.link.signalGroup, time) ~= "green" then
		return "signal"
	end
	if crossing and Signals.barrier(world.program, data.node, time) ~= "open" then
		return "signal"
	end
	for _, other in data.conflicts do
		if world.claims[other] > 0 then
			return "conflict"
		end
	end
	local entry = list.head[link]
	while entry ~= 0 do
		if list.obstacle[entry] > 0 and list.speed[entry] < 2 then
			return "room" -- a player stands in the way
		end
		entry = list.following[entry]
	end
	if not room(world, v, data.to, own, crossing) then
		return "room"
	end

	local clear = clearTime(v, distance + data.arcs[#data.arcs] + v.body.length, math.max(data.speed, 3)) + MARGIN
	local equal = node.control == "equal"
	-- Whoever holds the claim has been let in: it does not hesitate again because of other traffic
	for _, other in if own then NOBODY else world.vehicles do
		if other == v or not other.first or not data.conflictsWith[other.nextLink] then
			continue
		end
		local theirs = graph.links[other.nextLink - graph.laneCount]
		if signal and Signals.aspect(world.program, data.node, theirs.link.signalGroup, time) ~= "green" then
			continue
		end
		local standing = other.speed < 0.3
		if standing and (other.waiting == "room" or other.waiting == "closed") then
			continue
		end
		if other.still > STARVING and other.still > v.still then
			if standing and (other.waiting == "yield" or other.waiting == "conflict") then
				return "yield" -- it has waited long enough: let it in
			end
		elseif v.still > STARVING then
			continue -- without a claim the other one can stop, and the rule above makes it do so
		end
		local before = goesFirst(theirs, data, equal)
		if before == nil then
			before = if other.still ~= v.still then other.still > v.still else other.id < v.id
		end
		if not before then
			continue
		end
		if standing then
			-- Everybody waits for somebody: whoever has lost patience goes. Claims keep it safe.
			if v.still < v.patience then
				return "yield"
			end
		elseif other.toLine / (other.speed + 1.5) < clear then
			return "yield"
		end
	end

	local late = data.link.rank == 2 or data.link.rank == 4
	for _, o in obstacles do
		local vx, vz = o.velocity.x, o.velocity.z
		local speed = math.sqrt(vx * vx + vz * vz)
		if speed < 2 or speed ~= speed then
			continue
		end
		local dx, dz = node.position.x - o.position.x, node.position.z - o.position.z
		local ahead = (dx * vx + dz * vz) / speed
		local beside = math.abs(dx * vz - dz * vx) / speed
		if not (ahead > 0 and beside < 9 and ahead < speed * clear + 10) then
			continue
		end
		local same = (vx * data.dx + vz * data.dz) / speed
		if same > 0.7 then
			continue -- same direction: car following deals with it
		end
		local oncoming = same < -0.7
		if oncoming and not late then
			continue
		end
		local gives = if signal then not oncoming else data.link.rank <= 2 and not equal and not oncoming
		if not gives or ahead - 12 < speed * speed / (2 * PLAYER_BRAKE) then
			return "yield"
		end
	end
	return "none"
end

return table.freeze(Junction)
