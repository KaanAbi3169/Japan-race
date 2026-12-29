--!strict
--!native
--!optimize 2
--[[
	Civilian traffic of one server: a small population of kinematic vehicles on the lane graph around the players.
	Pure and deterministic: the same seed, times, viewers and obstacles give the same world.

	  local world = Traffic.new(net, { seed = 1 })
	  Traffic.step(world, sharedTime, dt, viewers, obstacles)   -- 10 to 20 Hz
	  world.vehicles   read-only poses for the Roblox side, or TrafficCodec.encode
	  world.events     "hit": the vehicle has left the simulation. Build a physical body from event.vehicle, pass that
	                   body as an obstacle from now on, and call Traffic.forget(world, id) when it is cleaned up.
	  Traffic.setClosed(world, edges)                           -- a race; {} opens everything again

	A step has two phases: every driver decides on the state before the step, then everybody moves.
	Vehicles accelerate and brake within the limits of their kind and never jump.
]]
local Driver = require("./Driver")
local Junction = require("./Junction")
local LaneGraph = require("./LaneGraph")
local Occupancy = require("./Occupancy")
local Population = require("./Population")
local Rng = require("../../core/Rng")
local RoadTypes = require("../roads/RoadTypes")
local Signals = require("./Signals")
local TrafficTypes = require("./TrafficTypes")

export type World = TrafficTypes.World
export type Vehicle = TrafficTypes.Vehicle
export type Obstacle = TrafficTypes.Obstacle
export type HitEvent = TrafficTypes.HitEvent
export type Options = {
	seed: number?,
	cap: number?,
	perPlayer: number?,
	spawnNear: number?,
	spawnFar: number?,
	despawn: number?,
	services: { Signals.Service }?,
}

local Traffic = {}

local MAX_STEP = 0.1 -- s, longer steps are divided
local MAX_TIME = 0.5 -- s, simulated at most per call
local TOUCH = 0.1 -- m, boxes this close count as touching
local SWEEP = 2 -- m of relative motion between two samples of the hit test
local CONTACT_STEPS, CONTACT_TIME = 3, 0.29 -- overlap with a car that has an id: steps in a row, s
local HIT_SPEED = 1 -- m/s, closing speed below which contact is no hit
local BACK_SPEED = 0.6 -- m/s
local TURN_RADIUS = 4 -- m, tightest turn while steering around something
local SIDE_ACCEL = 3 -- m/s2 while changing lanes
local JUMP = 5 -- s, leap of the shared clock from which on unseen vehicles start afresh
local BLOCKING_ARMS = 2 -- closed arms from which on a race passes through a junction

function Traffic.new(net: RoadTypes.Network, options: Options?): World
	local o: Options = options or {}
	local graph = LaneGraph.new(net)
	local slots, weights = Population.slots(graph)
	local config: TrafficTypes.Config = {
		seed = o.seed or 1,
		cap = math.clamp(o.cap or 24, 0, 200),
		perPlayer = o.perPlayer or 12,
		spawnNear = o.spawnNear or 180,
		spawnFar = o.spawnFar or 330,
		despawn = o.despawn or 390,
		services = o.services,
	}
	assert(config.spawnNear < config.spawnFar and config.spawnFar < config.despawn, "spawnNear < spawnFar < despawn")
	local world: World = {
		config = config,
		graph = graph,
		program = Signals.new(net, o.services),
		rng = Rng.new(config.seed),
		time = 0,
		vehicles = {},
		events = {},
		released = {},
		releasedCount = 0,
		occupancy = Occupancy.new(graph.count),
		claims = table.create(graph.count, 0),
		pledged = table.create(graph.laneCount, 0),
		wetness = 0,
		grip = 1,
		pace = 1,
		caution = 1,
		sole = {},
		standing = {},
		closed = {},
		anyClosed = false,
		blockedNode = {},
		avoid = table.create(graph.laneCount, false),
		exitCost = table.create(graph.laneCount, 0),
		slots = slots,
		slotWeights = weights,
		nextId = 1,
		stats = { spawned = 0, removed = 0, hits = 0, resolved = 0 },
	}
	return world
end

--[[
	Closes exactly these edges (indices of Network.edges, for example of Routes.Route.legs) and opens all others.
	Vehicles on them leave by the shortest way; others turn off before, or wait at the barrier of a junction the closed
	route passes through.
]]
function Traffic.setClosed(world: World, edges: { number })
	local graph = world.graph
	local net = graph.net
	table.clear(world.closed)
	table.clear(world.blockedNode)
	world.anyClosed = #edges > 0
	for _, index in edges do
		assert(net.edges[index], `unknown edge {index}`)
		world.closed[index] = true
	end
	for i, node in net.nodes do
		local count = 0
		for _, arm in node.arms do
			count += if world.closed[arm.edge] then 1 else 0
		end
		world.blockedNode[i] = count >= BLOCKING_ARMS
	end
	local avoid, cost = world.avoid, world.exitCost
	for i, lane in graph.lanes do
		avoid[i] = world.closed[lane.lane.edge] == true
		cost[i] = if avoid[i] then math.huge else 0
	end
	-- Open lanes that only lead to a barrier
	local changed = world.anyClosed
	while changed do
		changed = false
		for i, lane in graph.lanes do
			if lane.used and not avoid[i] then
				local open = false
				if not world.blockedNode[lane.node] then
					for _, link in lane.next do
						open = open or not avoid[graph.links[link - graph.laneCount].to]
					end
				end
				if not open then
					avoid[i], cost[i] = true, 200 -- m, detour accepted to stay away from it
					changed = true
				end
			end
		end
	end
	changed = world.anyClosed
	while changed do
		changed = false
		for i, lane in graph.lanes do
			if world.closed[lane.lane.edge] then
				for _, link in lane.next do
					local total = cost[graph.links[link - graph.laneCount].to] + graph.length[i]
					if total < cost[i] - 1e-6 then
						cost[i] = total
						changed = true
					end
				end
			end
		end
	end
	for _, v in world.vehicles do
		Driver.forgetRoute(world, v)
		Driver.planRoute(world, v)
	end
end

-- Rain: 0 = dry, 1 = soaked road. Drivers go slower and keep more distance, and brakes hold less. Change it gradually.
function Traffic.setWetness(world: World, wetness: number)
	local w = if wetness == wetness then math.clamp(wetness, 0, 1) else 0
	world.wetness = w
	world.grip = 1 - 0.3 * w
	world.pace = 1 - 0.15 * w
	world.caution = 1 + 0.4 * w
end

-- Point `back` metres behind the front bumper on the way it has come.
local function axle(graph: LaneGraph.LaneGraph, v: Vehicle, back: number, side: number): (vector, vector)
	local k, s = v.at, v.s - back
	while s < 0 and k > 1 do
		k -= 1
		s += graph.length[v.path[k]]
	end
	return LaneGraph.point(graph, v.path[k], s, side)
end

local function setPose(graph: LaneGraph.LaneGraph, v: Vehicle)
	local body = v.body
	local overhang = (body.length - body.wheelbase) / 2
	local lead = v.lead
	local front, up = axle(graph, v, overhang, v.side + lead)
	local rear = axle(graph, v, overhang + body.wheelbase, v.side - lead)
	local d = front - rear
	local flat = math.sqrt(d.x * d.x + d.z * d.z)
	v.position = (front + rear) * 0.5
	v.heading = math.atan2(-d.x, -d.z)
	v.pitch = math.atan2(d.y, flat)
	-- Right-hand side of the vehicle against the surface normal
	v.roll = -math.asin(math.clamp((up.x * -d.z + up.z * d.x) / flat, -1, 1))
end

local function move(world: World, v: Vehicle, dt: number)
	local graph = world.graph
	local length = graph.length
	local before = v.speed
	local way = (before + v.nextSpeed) / 2 * dt
	v.accel = (v.nextSpeed - before) / dt
	v.speed = v.nextSpeed
	v.still = if v.speed > 0.6 then 0 else v.still + dt
	v.s += if v.backing and way == 0 then -BACK_SPEED * dt else way
	while v.s > length[v.path[v.at]] do
		if v.at + 1 > #v.path then
			v.s = length[v.path[v.at]]
			break
		end
		v.s -= length[v.path[v.at]]
		if v.passEnd > 0 then
			v.passEnd = math.max(v.passEnd - length[v.path[v.at]], 0.01) -- on into the junction
		end
		if v.held[v.at] and v.path[v.at] > graph.laneCount then
			Junction.entered(world, v, v.at)
		end
		v.at += 1
	end
	-- Forget what lies behind the tail
	local behind = v.s - v.body.length
	for k = v.at - 1, 1, -1 do
		behind += length[v.path[k]]
	end
	while v.at > 1 and behind > length[v.path[1]] do
		behind -= length[v.path[1]]
		if v.held[1] then
			Junction.release(world, v, 1)
		end
		table.remove(v.path, 1)
		table.remove(v.held, 1)
		v.at -= 1
	end
	-- Sideways: the front axle goes first. A vehicle turns no faster than its steering and its tires allow.
	local wheelbase = v.body.wheelbase
	local rest = v.sideGoal - v.side
	local lead = math.sign(rest) * math.min(v.slope * wheelbase / 2, math.abs(rest))
	local turn = math.min(way / TURN_RADIUS, SIDE_ACCEL * dt / math.max(v.speed, 1)) * wheelbase / 2
	v.lead = math.clamp(lead, v.lead - turn, v.lead + turn)
	if v.side ~= v.sideGoal then
		local change = v.slope * way
		v.side = if v.side < v.sideGoal
			then math.min(v.side + change, v.sideGoal)
			else math.max(v.side - change, v.sideGoal)
	end
	if v.oldLane > 0 and math.abs(v.side) < 0.6 then
		v.oldLane = 0
	end
	Driver.planRoute(world, v)
	setPose(graph, v)

	v.brake = v.accel < -0.7 or v.speed < 0.1 or (v.brake and v.accel < -0.2)
	local signal = 0
	if v.sideGoal ~= v.side then
		signal = if v.sideGoal < v.side then 1 else 2
	else
		local segment = v.path[v.at]
		local link = 0
		if segment > graph.laneCount then
			link = segment
		elseif graph.lanes[segment].stop - v.s < 45 then
			link = v.path[v.at + 1] or 0
		end
		if link > 0 then
			local movement = graph.links[link - graph.laneCount].link.movement
			signal = if movement == "left" then 1 elseif movement == "right" then 2 else 0
		end
	end
	v.indicator = signal
end

-- Separating axes for two boxes in plan.
local function touching(
	a: vector,
	ax: number,
	az: number,
	aw: number,
	al: number,
	b: vector,
	bx: number,
	bz: number,
	bw: number,
	bl: number
): boolean
	local dx, dz = b.x - a.x, b.z - a.z
	local along = math.abs(ax * bx + az * bz)
	local across = math.abs(ax * bz - az * bx)
	return math.abs(dx * ax + dz * az) < al + bl * along + bw * across
		and math.abs(dx * az - dz * ax) < aw + bl * across + bw * along
		and math.abs(dx * bx + dz * bz) < bl + al * along + aw * across
		and math.abs(dx * bz - dz * bx) < bw + al * across + aw * along
end

local function release(world: World, index: number, obstacle: number, o: Obstacle?)
	local v = world.vehicles[index]
	local fx, fz = -math.sin(v.heading), -math.cos(v.heading)
	local flat = math.cos(v.pitch)
	local velocity = vector.create(fx * flat, math.sin(v.pitch), fz * flat) * v.speed
	Population.remove(world, index)
	world.released[v.id] = true
	world.releasedCount += 1
	world.stats.hits += 1
	table.insert(world.events, {
		kind = "hit" :: "hit",
		id = v.id,
		vehicle = v,
		obstacle = obstacle,
		obstacleId = if o then o.id else nil,
		velocity = velocity,
		closing = if o then o.velocity - velocity else vector.zero,
	})
end

-- An obstacle with an id is a car whose own screen reports what it hits; there the traffic is a little behind this
-- one, and a near miss here may be a clear miss there. So only a lasting overlap counts.
local function lasting(v: Vehicle, id: number, speed: number, dt: number): boolean
	local contact = v.contacts[id] or { steps = 0, seconds = 0, hard = false, seen = true }
	v.contacts[id] = contact
	contact.steps += 1
	contact.seconds += dt
	contact.hard = contact.hard or speed >= HIT_SPEED
	contact.seen = true
	return contact.hard and contact.steps >= CONTACT_STEPS and contact.seconds > CONTACT_TIME
end

local function findHits(world: World, obstacles: { Obstacle }, dt: number)
	for _, v in world.vehicles do
		for _, contact in v.contacts do
			contact.seen = false
		end
	end
	for i, o in obstacles do
		if not Occupancy.valid(o) then
			continue
		end
		local ox, oz, width, length = Occupancy.shape(o)
		for n = #world.vehicles, 1, -1 do
			local v = world.vehicles[n]
			local body = v.body
			local d = o.position - v.position
			local reach = length + width + body.length + vector.magnitude(o.velocity) * dt
			if d.x * d.x + d.z * d.z > (reach + 6) * (reach + 6) or math.abs(d.y) > 2.5 then
				continue
			end
			local fx, fz = -math.sin(v.heading), -math.cos(v.heading)
			local rx, rz = o.velocity.x - fx * v.speed, o.velocity.z - fz * v.speed
			local speed = math.sqrt(rx * rx + rz * rz)
			local aw, al = body.width / 2, body.length / 2
			if o.id then
				if touching(v.position, fx, fz, aw, al, o.position, ox, oz, width, length) then
					if lasting(v, o.id, speed, dt) then
						release(world, n, i, o)
					end
				end
				continue
			end
			if speed < HIT_SPEED then
				continue
			end
			-- What will touch before the next step already counts. With long steps it may have passed right through.
			local travel = speed * dt
			local from = if travel > SWEEP then -1 else 0
			local samples = math.ceil((0.5 - from) * travel / SWEEP) + 1
			for k = 0, samples do
				local shift = dt * (from + (0.5 - from) * k / samples)
				local x, z = d.x + rx * shift, d.z + rz * shift
				local at = v.position + vector.create(x, 0, z)
				-- Overlap is contact wherever the centres are; beside each other only what approaches is
				local margin = if x * rx + z * rz < 0 then TOUCH else 0
				if touching(v.position, fx, fz, aw + margin, al + margin, at, ox, oz, width, length) then
					release(world, n, i, o)
					break
				end
			end
		end
	end
	for _, v in world.vehicles do
		for id, contact in v.contacts do
			if not contact.seen then
				v.contacts[id] = nil
			end
		end
	end
end

-- Hands a vehicle over to physics on request (for example after a hit a client has reported). False: unknown id.
function Traffic.release(world: World, id: number): boolean
	for i, v in world.vehicles do
		if v.id == id then
			release(world, i, 0, nil)
			return true
		end
	end
	return false
end

-- The physical body of a released vehicle is gone; its place in the population is free again.
function Traffic.forget(world: World, id: number)
	if world.released[id] then
		world.released[id] = nil
		world.releasedCount -= 1
	end
end

-- Puts one vehicle on the road, whoever watches. For tests, tools and staged scenes.
function Traffic.place(world: World, lane: number, s: number, kind: number, speed: number?): Vehicle?
	local v = Population.place(world, lane, s, kind, speed)
	if v then
		setPose(world.graph, v)
	end
	return v
end

-- Remembers for each car with an id how long it has been in the way; whoever moves starts afresh.
local function watchStanding(world: World, obstacles: { Obstacle })
	local standing, now = world.standing, world.time
	for _, o in obstacles do
		if o.id and Occupancy.valid(o) and vector.magnitude(o.velocity) < 0.5 then
			local known = standing[o.id]
			if known and vector.magnitude(known.position - o.position) < 1 then
				known.seen = now
			else
				standing[o.id] = { position = o.position, idle = 0, excused = 0, counted = now, seen = now }
			end
		end
	end
	for id, known in standing do
		if known.seen ~= now then
			standing[id] = nil
		end
	end
end

--[[
	Advances the world to `time` (shared clock, s). viewers = positions of the players, obstacles = everything solid on
	the road that is not traffic. Invalid obstacles are ignored.
]]
function Traffic.step(world: World, time: number, dt: number, viewers: { vector }, obstacles: { Obstacle })
	table.clear(world.events)
	if not (dt > 0 and time == time) then
		return
	end
	dt = math.min(dt, MAX_TIME)
	local parts = math.ceil(dt / MAX_STEP - 1e-9)
	local h = dt / parts
	local list, graph = world.occupancy, world.graph
	local jumped = world.time > 0 and math.abs(time - dt - world.time) > JUMP
	for part = 1, parts do
		world.time = time - dt + part * h
		if part == 1 then
			Population.cull(world, viewers, jumped)
		end
		Occupancy.clear(list)
		for _, v in world.vehicles do
			Occupancy.addVehicle(graph, list, v)
		end
		for i, o in obstacles do
			if Occupancy.valid(o) then
				Occupancy.addObstacle(graph, list, o, i)
			end
		end
		if part == 1 then
			Population.fill(world, viewers)
		end
		watchStanding(world, obstacles)
		for _, v in world.vehicles do
			Driver.drive(world, v, h, obstacles)
		end
		for _, v in world.vehicles do
			move(world, v, h)
		end
		if part == parts then
			findHits(world, obstacles, dt)
		end
	end
end

return table.freeze(Traffic)
