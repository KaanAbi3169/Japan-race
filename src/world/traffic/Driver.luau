--!strict
--!native
--!optimize 2
--[[
	One driver: looks along the way, decides about junctions, lanes and obstacles, and sets the speed for this step.

	Following: Intelligent Driver Model for comfort, below a speed from which the vehicle can still stop behind its leader
	whatever that one does (exact for the integration in Traffic). Parameters: docs/world-design/traffic.md.
]]
local Junction = require("./Junction")
local LaneGraph = require("./LaneGraph")
local Occupancy = require("./Occupancy")
local Signals = require("./Signals")
local TrafficTypes = require("./TrafficTypes")
local VehicleKinds = require("./VehicleKinds")

type World = TrafficTypes.World
type Vehicle = TrafficTypes.Vehicle

local Driver = {}

local STAND = 2 -- m between bumpers in a queue
local STAND_OBSTACLE = 4.5 -- m behind anything that is not traffic; leaves room to steer out
local SIDE_GAP = 0.25 -- m
local PASS_GAP = 0.45 -- m beside a standing obstacle
local LEADER_BRAKE = 8.5 -- m/s2, hardest braking expected from others
local LOOK = 1.4 -- m/s2, deceleration that sets how far a driver looks ahead
local HOLD = 3 -- m/s2, deceleration a driver accepts to stop for a change of signal
local LINE_GAP = 0.4 -- m in front of the stop line
local PASS_SPEED = 5 -- m/s
local BACK_GAP = 3 -- m to an obstacle, needed to change lanes from a standstill
local CROWD_GAP = 3.5 -- m a vehicle leaves to one ahead that wants to roll back
local PASS_WAIT = 3 -- s behind a standing obstacle before passing it
local IDLE = 8 -- s for which a car near a stop line ignores a free way before it counts as parked
local EXCUSED = 30 -- s after which crossing traffic no longer explains why it stands there
local NEAR_LINE = 15 -- m
local PASS_LIMIT = 8 -- s of standing after which a pass is given up
local REROUTE = 15 -- s of standing before another way is tried
local TURN_FACTOR = { straight = 1.4, left = 1, right = 0.8, turnaround = 0 } :: { [string]: number }

-- Highest speed at the end of this step from which `distance` is enough to stop with deceleration b.
local function stopSpeed(distance: number, b: number, speed: number, dt: number): number
	local inner = dt * dt / 4 + 2 / b * (distance - speed * dt / 2)
	return if inner <= 0 then 0 else math.max(b * (math.sqrt(inner) - dt / 2), 0)
end

-- Next link: random, weighted by road class. Closed roads are left by the shortest way.
local function choose(world: World, v: Vehicle, from: number): number
	local graph = world.graph
	local lanes = graph.lanes
	local options = lanes[from].next
	if #options < 2 then
		return options[1] or 0
	end
	local leaving = world.anyClosed and world.closed[lanes[from].lane.edge]
	if leaving then
		local best, bestCost = 0, math.huge
		for _, link in options do
			local cost = world.exitCost[graph.links[link - graph.laneCount].to]
			if cost < bestCost then
				best, bestCost = link, cost
			end
		end
		if best > 0 then
			return best
		end
	end
	-- Two rounds: the second accepts roads that end at a barrier
	for round = 1, 3 do
		local total = 0
		local pick = if round > 1 then 0 else world.rng:next()
		for pass = 1, 2 do
			local sum = 0
			for _, link in options do
				local data = graph.links[link - graph.laneCount]
				local lane = lanes[data.to]
				local weight = VehicleKinds.DENSITY[lane.class] * TURN_FACTOR[data.link.movement]
				if not VehicleKinds.fits(v.body, lane.class) then
					weight *= 1e-6
				end
				if link == v.blockedLink then
					weight *= 1e-9 -- anything else first, even a street too narrow for a bus
				end
				if round < 3 and world.avoid[data.to] and (round == 1 or world.closed[lane.lane.edge]) then
					weight = 0
				end
				sum += weight
				if pass == 2 and weight > 0 and pick * total < sum then
					return link
				end
			end
			total = sum
		end
	end
	return options[1]
end

function Driver.planRoute(world: World, v: Vehicle)
	local path = v.path
	while #path < v.at + 4 do
		local last = path[#path]
		if last > world.graph.laneCount then
			table.insert(path, world.graph.links[last - world.graph.laneCount].to)
		else
			local link = choose(world, v, last)
			if link == 0 then
				v.gone = true -- cannot happen on lanes marked `used`
				return
			end
			table.insert(path, link)
		end
		table.insert(v.held, false)
	end
end

-- Forgets the way behind the last junction it has a claim for.
function Driver.forgetRoute(world: World, v: Vehicle)
	local keep = v.at
	if v.path[keep] > world.graph.laneCount then
		keep += 1
	end
	while v.held[keep + 1] do
		keep += 2
	end
	for k = #v.path, keep + 1, -1 do
		v.path[k] = nil
		v.held[k] = nil
	end
end

local function approach(from: number, goal: number, change: number): number
	return if from < goal then math.min(from + change, goal) else math.max(from - change, goal)
end

-- Lateral extent and far end of what stands ahead; things close behind one another count as one. Nothing or something
-- moving: low > high.
local function standingAhead(world: World, v: Vehicle, segment: number, from: number): (number, number, number)
	local list = world.occupancy
	local low, high, zone = math.huge, -math.huge, from
	for _ = 1, 4 do
		local entry = list.head[segment]
		while entry ~= 0 do
			if list.obstacle[entry] > 0 and list.front[entry] > v.s and list.rear[entry] < zone + v.body.length + 9 then
				if math.abs(list.speed[entry]) > 0.5 then
					return math.huge, -math.huge, from
				end
				zone = math.max(zone, list.front[entry])
				low = math.min(low, list.low[entry])
				high = math.max(high, list.high[entry])
			end
			entry = list.following[entry]
		end
	end
	return low, high, zone
end

-- Does the car ahead stand there for good? A driver waits near a stop line for good reasons, and so does whoever has a
-- queue in front of him. Without an id there is no driver: a wreck.
local function parked(
	world: World,
	v: Vehicle,
	gap: number,
	index: number,
	obstacles: { TrafficTypes.Obstacle },
	dt: number
): boolean
	local id = obstacles[index].id
	if not id then
		return true
	end
	local segment, list = v.path[v.at], world.occupancy
	local low, high, zone = standingAhead(world, v, segment, v.s + gap)
	local known = world.standing[id]
	if high < low or not known then
		return false
	end
	if world.graph.lanes[segment].stop - zone > NEAR_LINE then
		return true -- a queue between it and the line keeps the others from passing anyway
	end
	local entry = list.head[segment]
	while entry ~= 0 do
		if list.vehicle[entry] and list.vehicle[entry] ~= v and list.rear[entry] > zone - 1 then
			return false
		end
		entry = list.following[entry]
	end
	if known.counted ~= world.time then
		known.counted = world.time
		local reason = Junction.excused(world, segment)
		if reason == "none" then
			known.idle += dt
		elseif reason == "traffic" then
			known.excused += dt
		end
	end
	return known.idle > IDLE or known.idle + known.excused > EXCUSED
end

-- Steer around standing obstacles, over the opposite lane if it is free for long enough. Returns the gap it needs to
-- steer out if it stands too close, otherwise 0.
local function tryPass(world: World, v: Vehicle, gap: number, obstacles: { TrafficTypes.Obstacle }): number
	local graph, list = world.graph, world.occupancy
	local segment = v.path[v.at]
	local lane = graph.lanes[segment]
	local half, length = v.body.width / 2, v.body.length
	local low, high, zone = standingAhead(world, v, segment, v.s + gap)
	if high < low then
		return 0
	end
	local edge = lane.lane.width / 2 + 0.1
	local goal: number = low - half - PASS_GAP
	local opposite: number = 0
	if goal - half < -edge then
		goal = high + half + PASS_GAP
		if goal + half > edge then
			opposite = lane.opposite
			if opposite == 0 or goal + half > edge + graph.lanes[opposite].lane.width then
				return 0
			end
		end
	end
	local back = zone + length + 1.5
	-- At most as far sideways as forward, plus what it keeps when it stops
	local aside = if goal > v.side then goal - v.side else v.side - goal
	local need = aside - PASS_GAP + SIDE_GAP + 0.3
	if gap < need then
		return need
	end
	-- No room to get back before the line: straight on into the junction
	local through = back + 8 > lane.stop
	local entry = list.head[segment]
	while entry ~= 0 do
		local other = list.vehicle[entry]
		if other and other ~= v and list.rear[entry] > v.s and list.rear[entry] < back + length + 8 then
			return 0
		end
		entry = list.following[entry]
	end
	if through then
		Junction.ask(world, v, v.at + 1)
	end
	if opposite > 0 then
		local duration = (back - v.s) / (PASS_SPEED * 0.6) + 3
		local total = graph.length[segment]
		local from, to = total - back - 8, total - v.s + length
		entry = list.head[opposite]
		while entry ~= 0 do
			local front, rear = list.front[entry], list.rear[entry]
			if list.vehicle[entry] ~= v and rear < to and front + list.speed[entry] * duration + 8 > from then
				return 0
			end
			entry = list.following[entry]
		end
		if world.pledged[opposite] > 0 then
			return 0
		end
		for _, o in obstacles do
			local dx, dz = v.position.x - o.position.x, v.position.z - o.position.z
			local distance = math.sqrt(dx * dx + dz * dz)
			local toward = dx * o.velocity.x + dz * o.velocity.z
			local speed = vector.magnitude(o.velocity)
			if speed > 2 and toward > 0 and distance < 30 + speed * duration then
				return 0
			end
		end
	end
	if through and not Junction.claimAll(world, v, v.at + 1, lane.stop - v.s, obstacles) then
		return 0
	end
	v.sideGoal = goal
	v.slope = math.clamp(math.abs(goal - v.side) / math.max(gap - 0.3, 0.5), 0.3, 1)
	v.passEnd = back
	v.still = 0
	if opposite > 0 then
		-- Book the stretch at once: vehicles later in this step must see it
		Occupancy.add(
			list,
			opposite,
			graph.length[segment] - back - 8,
			graph.length[segment] - v.s + length,
			-2,
			2,
			0,
			v,
			-1
		)
	end
	return 0
end

-- Too close behind an obstacle to steer around it: is there room to roll back?
local function mayBack(world: World, v: Vehicle, gap: number, upTo: number): boolean
	local rear = v.s - v.body.length
	if gap > upTo or rear < 1 then
		return false
	end
	local list = world.occupancy
	local entry = list.head[v.path[v.at]]
	while entry ~= 0 do
		if list.vehicle[entry] ~= v and list.rear[entry] < rear and list.front[entry] > rear - 0.8 then
			return false
		end
		entry = list.following[entry]
	end
	return true
end

-- Gives a pass up that does not get on, for example because somebody has stopped in the way.
local function giveUp(world: World, v: Vehicle)
	v.still = 0
	Junction.unlock(world, v)
	if v.path[v.at] > world.graph.laneCount then
		return -- inside the junction: the claim stays, the others go round it
	end
	Junction.release(world, v, v.at + 1)
	local list = world.occupancy
	local entry = list.head[v.path[v.at]]
	while entry ~= 0 do
		local ahead = list.front[entry] > v.s - v.body.length and list.rear[entry] < v.s
		if list.obstacle[entry] > 0 and ahead and list.low[entry] < 1.2 and list.high[entry] > -1.2 then
			return -- beside the obstacle: on this side it stays
		end
		entry = list.following[entry]
	end
	v.sideGoal, v.passEnd = 0, 0
end

-- Returns true if it has to wait beside a car that has driven off.
local function watchPass(world: World, v: Vehicle): boolean
	if v.still > PASS_LIMIT then
		giveUp(world, v)
		if v.passEnd == 0 then
			return false
		end
	end
	if v.sideGoal == 0 then
		if math.abs(v.side) < 0.1 then
			v.passEnd = 0
			Junction.unlock(world, v)
		end
		return false
	end
	local list = world.occupancy
	local entry = list.head[v.path[v.at]]
	local needed = v.path[v.at] > world.graph.laneCount -- in the junction: up to the planned end
	local beside, wait = false, false
	while entry ~= 0 do
		local rear, moving = list.rear[entry], list.speed[entry] >= 1
		if
			list.obstacle[entry] > 0
			and list.front[entry] > v.s - v.body.length - 1
			and list.low[entry] < 1.2
			and list.high[entry] > -1.2
		then
			if rear < v.s + 0.5 then
				-- If it drives off now: let it go, then fall in behind
				beside, wait = true, wait or moving
			end
			needed = needed or (rear < v.passEnd and not moving)
		end
		entry = list.following[entry]
	end
	if not beside and (v.s >= v.passEnd or not needed) then
		v.sideGoal, v.slope = 0, 0.45
		v.passEnd = math.min(v.passEnd, v.s)
	end
	return wait
end

-- Distance for the change is there, and nobody has to brake for it.
local function laneFree(world: World, v: Vehicle, target: number): boolean
	local list = world.occupancy
	local entry = list.head[target]
	while entry ~= 0 do
		-- What stands at the edge of that lane is no obstacle in it
		local half = v.body.width / 2 + SIDE_GAP
		local beside = list.obstacle[entry] > 0 and (list.low[entry] > half or list.high[entry] < -half)
		if list.vehicle[entry] ~= v and not beside then
			local speed = list.speed[entry]
			if list.front[entry] > v.s - v.body.length / 2 then
				if list.rear[entry] - v.s < 6 + v.speed + math.max(v.speed - speed, 0) * 3 then
					return false
				end
			elseif v.s - v.body.length - list.front[entry] < 6 + speed + math.max(speed - v.speed, 0) * 4 then
				return false
			end
		end
		entry = list.following[entry]
	end
	return true
end

local function tryChange(world: World, v: Vehicle, leadGap: number, leadSpeed: number, wanted: number, blocked: boolean)
	local graph = world.graph
	local segment = v.path[v.at]
	local lane = graph.lanes[segment]
	if (lane.left == 0 and lane.right == 0) or v.held[v.at + 1] or v.passEnd > 0 then
		return
	end
	if v.s < v.body.length + 5 then
		return
	end
	if
		lane.stop - v.s < 45 + 5 * v.speed
		and not (blocked and v.speed < 3 and lane.stop - v.s > 6 and leadGap > BACK_GAP)
	then
		return
	end
	local slow = leadGap < 50 and leadSpeed < wanted - 2.5
	local target = if slow then (if lane.right > 0 then lane.right else lane.left) else lane.left
	if target == 0 or (not slow and world.time < v.changeAfter + 8) then
		return
	end
	if world.pledged[target] > 0 and v.s < v.body.length + 60 then
		return -- somebody is about to come out of the junction onto that lane
	end
	if not laneFree(world, v, target) then
		return
	end
	if not slow then
		-- Back to the left only if that lane is free ahead
		local list = world.occupancy
		local entry = list.head[target]
		while entry ~= 0 do
			if list.front[entry] > v.s and list.rear[entry] - v.s < 90 then
				return
			end
			entry = list.following[entry]
		end
	end
	local shift = (lane.lane.u - graph.lanes[target].lane.u) * lane.lane.direction
	Driver.forgetRoute(world, v)
	v.path[v.at] = target
	-- The tail may still be on the link before; v.s > length rules that out
	v.oldLane = segment
	v.side, v.sideGoal = shift, 0
	v.slope = math.clamp(1 / math.max(v.speed, 0.1), 0.06, 0.5)
	if slow and leadSpeed < 1 then
		v.slope = math.clamp(math.abs(shift) / math.max(leadGap - 1, 1), v.slope, 1)
	end
	v.changeAfter = world.time + 6
	Driver.planRoute(world, v)
	local half = v.body.width / 2
	local low, high = math.min(shift, 0) - half, math.max(shift, 0) + half
	Occupancy.add(world.occupancy, target, v.s - v.body.length, v.s, low, high, v.speed, v, 0)
end

function Driver.drive(world: World, v: Vehicle, dt: number, obstacles: { TrafficTypes.Obstacle })
	local graph, list = world.graph, world.occupancy
	local laneCount, length = graph.laneCount, graph.length
	local path, body, speed = v.path, v.body, v.speed
	local half = body.width / 2 + SIDE_GAP
	local here = path[v.at]

	local wait = v.passEnd > 0 and watchPass(world, v)
	local brake, pace = body.brake * world.grip, v.pace * world.pace

	-- Speed wanted here
	local reference
	local wanted
	if here <= laneCount then
		local lane = graph.lanes[here]
		reference = LaneGraph.laneSpeed(lane, v.s)
		wanted = if reference < lane.limit * 0.98
			then math.min(reference * body.corner, lane.limit) * pace
			else lane.limit * pace
	else
		wanted = graph.links[here - laneCount].speed * body.corner * pace
	end
	if v.passEnd > 0 then
		wanted = if wait then 0.1 else math.min(wanted, PASS_SPEED)
	end

	local cap = math.huge -- from curves and stop lines
	local leadGap, leadSpeed, leadObstacle = math.huge, 0, 0
	local leadVehicle: Vehicle | false = false
	local distance = -v.s -- from the front bumper to the start of the segment
	local horizon = speed * speed / (2 * LOOK) + 2 * speed + 25
	v.first, v.nextLink, v.toLine, v.waiting, v.blockedBy = false, 0, math.huge, "none", 0

	local function meet(entry: number, gap: number, low: number, high: number)
		if gap < leadGap then
			local side = approach(v.side, v.sideGoal, v.slope * math.max(gap, 0))
			if side - half < high and side + half > low then
				leadGap, leadSpeed = gap, list.speed[entry]
				leadVehicle, leadObstacle = list.vehicle[entry], list.obstacle[entry]
			end
		end
	end

	-- Curves on the whole way in sight, whoever drives ahead: it may be gone when they come
	local reach = length[here] - v.s
	for k = v.at + 1, #path do
		if reach > horizon then
			break
		end
		local segment = path[k]
		local entrySpeed = if segment <= laneCount
			then graph.lanes[segment].profile[1]
			else graph.links[segment - laneCount].speed
		entrySpeed *= math.min(body.corner, 1) * pace
		local ahead = math.max(reach - speed * dt, 0)
		cap = math.min(cap, math.sqrt(entrySpeed * entrySpeed + 2 * LaneGraph.SLOWING * ahead))
		reach += length[segment]
	end

	for k = v.at, #path do
		local segment = path[k]
		local current = k == v.at
		local entry = list.head[segment]
		while entry ~= 0 do
			if list.vehicle[entry] ~= v and (not current or list.front[entry] > v.s) then
				meet(entry, distance + list.rear[entry], list.low[entry], list.high[entry])
			end
			entry = list.following[entry]
		end
		if segment > laneCount then
			-- A vehicle turning off from the same lane is still in the way at first
			local data = graph.links[segment - laneCount]
			for i, sibling in data.siblings do
				entry = list.head[sibling]
				while entry ~= 0 do
					local other = list.vehicle[entry]
					if other and other ~= v and list.rear[entry] < data.shared[i] then
						if not current or list.front[entry] > v.s then
							meet(entry, distance + list.rear[entry], -1, 1)
						end
					end
					entry = list.following[entry]
				end
			end
		else
			local lane = graph.lanes[segment]
			if current and v.oldLane > 0 then
				local shift = (graph.lanes[v.oldLane].lane.u - lane.lane.u) * lane.lane.direction
				entry = list.head[v.oldLane]
				while entry ~= 0 do
					if list.vehicle[entry] ~= v and list.front[entry] > v.s then
						meet(entry, distance + list.rear[entry], list.low[entry] + shift, list.high[entry] + shift)
					end
					entry = list.following[entry]
				end
			end
			if current and v.passEnd > 0 and lane.opposite > 0 then
				-- Somebody comes towards it on the opposite lane
				local other = graph.lanes[lane.opposite].lane
				local shift = (other.u - lane.lane.u) * lane.lane.direction
				entry = list.head[lane.opposite]
				while entry ~= 0 do
					local gap = length[segment] - list.front[entry] - v.s
					if list.vehicle[entry] ~= v and gap > -body.length then
						local low, high = shift - list.high[entry], shift - list.low[entry]
						local before = leadGap
						meet(entry, gap, low, high)
						if leadGap < before then
							leadSpeed = -leadSpeed
						end
					end
					entry = list.following[entry]
				end
			end
			local toLine = distance + lane.stop
			if toLine >= 0 then
				local link = path[k + 1]
				if not link then
					break
				end
				local first = true
				if leadGap < toLine then
					local leader = leadVehicle
					first = false
					if leader and leadObstacle == 0 then
						if leader.path[leader.at] ~= segment then
							first = true
						else
							first = leader.s >= lane.stop or leader.held[leader.at + 1] == true
						end
					end
				end
				v.first, v.nextLink, v.toLine = first, link, toLine
				if v.held[k + 1] then
					-- Passing into a junction it has for itself, it is on the wrong side: on, whatever changes
					if v.sole == 0 then
						local needs = speed * speed / 2
						if needs / HOLD <= toLine then
							-- With somebody in front who does not go, the claim would only keep others out
							local answer: TrafficTypes.Waiting = if first
								then Junction.mayEnter(world, v, link, toLine, true, obstacles)
								else "behind"
							if answer ~= "none" then
								Junction.release(world, v, k + 1)
								v.waiting = answer
							end
						elseif needs / (brake * 0.8) <= toLine then
							-- Slower than planned: do not roll over the line after the signal has turned red
							local node = graph.net.nodes[lane.node]
							local group = graph.links[link - laneCount].link.signalGroup
							if
								(
									node.control == "signal"
									and Signals.aspect(world.program, lane.node, group, world.time) == "red"
								)
								or (
									node.control == "level_crossing"
									and Signals.barrier(world.program, lane.node, world.time) == "closed"
								)
							then
								Junction.release(world, v, k + 1)
								v.waiting = "signal"
							end
						end
					end
				elseif not first then
					v.waiting = "behind"
				elseif toLine < speed * speed / (2 * body.comfort) + 1.5 * speed + 6 then
					local answer = Junction.mayEnter(world, v, link, toLine, false, obstacles)
					v.waiting = answer
					if answer == "none" then
						if v.passEnd + 8 <= lane.stop or not current then
							Junction.claim(world, v, k + 1)
						else
							Junction.claimAll(world, v, k + 1, toLine, obstacles) -- still beside an obstacle
						end
					end
				end
				if not v.held[k + 1] then
					local planned = stopSpeed(toLine - LINE_GAP, body.comfort, speed, dt)
					if planned < speed - body.comfort * 1.5 * dt then
						-- Lost the claim late: harder, up to the physical limit if need be
						planned = stopSpeed(toLine - LINE_GAP / 2, brake * 0.8, speed, dt)
						planned = math.max(planned, 0)
						local steady = speed - speed * speed / (2 * math.max(toLine - LINE_GAP, 0.1)) * dt
						planned = math.min(planned, math.max(steady, 0))
					end
					cap = math.min(cap, planned)
					break
				end
				v.first, v.nextLink, v.toLine = false, 0, math.huge
			end
		end
		if leadGap < math.huge then
			break
		end
		distance += length[segment]
		if distance > horizon then
			break
		end
	end

	-- Free road
	local a = body.accel
	local accel
	if speed <= wanted then
		local r = speed / wanted
		accel = a * (1 - r * r * r * r)
	else
		accel = -math.min(speed - wanted, body.comfort)
	end
	local result = math.huge
	if leadGap < math.huge then
		local obstacle = leadObstacle > 0
		local gap = leadGap
		if leadSpeed < 0 then
			-- Comes towards us: a second of its way is lost
			gap += leadSpeed
			leadSpeed = 0
		end
		local stand = if obstacle then STAND_OBSTACLE else STAND
		if v.passEnd > 0 then
			stand = 1.5
		end
		local dynamic = speed * v.headway * world.caution
			+ speed * (speed - leadSpeed) / (2 * math.sqrt(a * body.comfort))
		local ratio = (stand + math.max(dynamic, 0)) / math.max(gap, 0.1)
		accel = math.min(accel, a * (1 - ratio * ratio))
		result = stopSpeed(gap - 0.5 + leadSpeed * leadSpeed / (2 * LEADER_BRAKE), brake * 0.95, speed, dt)
		if obstacle and leadGap < 15 then
			v.blockedBy = leadObstacle
		end
	end
	result = math.min(result, speed + accel * dt, cap)
	v.nextSpeed = math.max(result, speed - brake * dt, 0)

	-- Decisions for the next steps
	v.backing, v.crowded = false, false
	local parkedCar = false
	if leadObstacle > 0 and math.abs(leadSpeed) < 0.5 and here <= laneCount then
		parkedCar = parked(world, v, leadGap, leadObstacle, obstacles, dt)
	end
	if leadVehicle and leadObstacle == 0 and speed == 0 and leadGap < CROWD_GAP and leadVehicle.crowded then
		-- The one ahead stands too close to an obstacle and needs some room
		v.nextSpeed = 0
		v.backing = here <= laneCount and mayBack(world, v, leadGap, CROWD_GAP)
		v.crowded = not v.backing
	end
	if leadObstacle > 0 and speed == 0 and v.still > PASS_WAIT and v.passEnd == 0 and v.side ~= v.sideGoal then
		-- Caught at the corner of an obstacle while changing lanes: back, then steer harder
		v.slope = 1
		v.backing = here <= laneCount and mayBack(world, v, leadGap, 2 * BACK_GAP)
	end
	if here <= laneCount and v.oldLane == 0 then
		if parkedCar and speed < 0.3 and v.still > PASS_WAIT and v.passEnd == 0 and leadGap < 10 then
			local need = tryPass(world, v, leadGap, obstacles)
			if v.passEnd > 0 then
				v.backing = false
			elseif speed == 0 then
				local neighbour = graph.lanes[here].left > 0 or graph.lanes[here].right > 0
				if neighbour then
					need = math.max(need, BACK_GAP)
				end
				v.backing = v.backing or mayBack(world, v, leadGap, need)
				v.crowded = leadGap < need and not v.backing
			end
		end
		if v.passEnd == 0 and v.side == 0 then
			tryChange(world, v, leadGap, leadSpeed, wanted, parkedCar)
		end
		if
			v.still > REROUTE
			and (v.first or (parkedCar and v.waiting == "room"))
			and world.time > v.tryRoute
			and v.waiting ~= "signal"
		then
			v.tryRoute = world.time + REROUTE
			v.blockedLink = v.nextLink
			Driver.forgetRoute(world, v)
			Driver.planRoute(world, v)
			v.blockedLink = 0
		end
	end
	Junction.stopAsking(world, v)
end

return table.freeze(Driver)
