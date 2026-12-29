--!strict
--!native
--!optimize 2
--[[
	Who is where, rebuilt every step without allocation: a linked list of entries per segment. An entry is an interval
	along the segment and one across it. Obstacles are projected onto the network once, not once per vehicle.
]]
local LaneGraph = require("./LaneGraph")
local RoadSurface = require("../roads/RoadSurface")
local TrafficTypes = require("./TrafficTypes")

type List = TrafficTypes.Occupancy
type Vehicle = TrafficTypes.Vehicle

local Occupancy = {}

local HEIGHT = 3 -- m, an obstacle further above or below the road does not count
local DRIFT = 0.5 -- s, sideways motion of an obstacle that is anticipated
local MARGIN = 0.3 -- m

function Occupancy.new(segments: number): List
	return {
		head = table.create(segments, 0),
		following = {},
		rear = {},
		front = {},
		low = {},
		high = {},
		speed = {},
		vehicle = {},
		obstacle = {},
		count = 0,
		touched = {},
		touchedCount = 0,
	}
end

function Occupancy.clear(list: List)
	for i = 1, list.touchedCount do
		list.head[list.touched[i]] = 0
	end
	-- Do not keep removed vehicles alive
	for i = 1, list.count do
		list.vehicle[i] = false
	end
	list.count, list.touchedCount = 0, 0
end

local function add(
	list: List,
	segment: number,
	rear: number,
	front: number,
	low: number,
	high: number,
	speed: number,
	vehicle: Vehicle | false,
	obstacle: number
)
	local i = list.count + 1
	list.count = i
	local head = list.head[segment]
	if head == 0 then
		list.touchedCount += 1
		list.touched[list.touchedCount] = segment
	end
	list.following[i] = head
	list.head[segment] = i
	list.rear[i], list.front[i], list.low[i], list.high[i] = rear, front, low, high
	list.speed[i], list.vehicle[i], list.obstacle[i] = speed, vehicle, obstacle
end
Occupancy.add = add

function Occupancy.addVehicle(graph: LaneGraph.LaneGraph, list: List, v: Vehicle)
	local half = v.body.width / 2
	local low, high = math.min(v.side, v.sideGoal) - half, math.max(v.side, v.sideGoal) + half
	local front = v.s
	for k = v.at, 1, -1 do
		local rear = front - v.body.length
		add(list, v.path[k], rear, front, low, high, v.speed, v, 0)
		if rear >= 0 or k == 1 then
			break
		end
		front += graph.length[v.path[k - 1]]
	end
	if v.oldLane > 0 then
		-- Leaving a lane: v.side is measured from the new one
		local shift = graph.lanes[v.path[v.at]].lane.u - graph.lanes[v.oldLane].lane.u
		shift *= graph.lanes[v.oldLane].lane.direction
		add(list, v.oldLane, v.s - v.body.length, v.s, v.side + shift - half, v.side + shift + half, v.speed, v, 0)
	end
	if v.passEnd > 0 then
		-- On the wrong side of the road: the whole stretch is taken for oncoming traffic
		local lane = v.path[v.at]
		local opposite = if lane <= graph.laneCount then graph.lanes[lane].opposite else 0
		if opposite > 0 then
			local length = graph.length[lane]
			add(list, opposite, length - v.passEnd - 8, length - v.s + v.body.length, -2, 2, 0, v, -1)
		end
	end
end

local function finite(p: vector): boolean
	local sum = p.x + p.y + p.z
	return sum == sum and math.abs(sum) < 1e7
end

-- Heading of an obstacle and half its length; see TrafficTypes.Obstacle.
function Occupancy.shape(o: TrafficTypes.Obstacle): (number, number, number, number)
	local width, length = o.size.x / 2, o.size.z / 2
	local heading = o.heading
	if heading and heading == heading and math.abs(heading) < 1e6 then
		return -math.sin(heading), -math.cos(heading), width, length
	end
	local vx, vz = o.velocity.x, o.velocity.z
	local speed = math.sqrt(vx * vx + vz * vz)
	if speed > 1 then
		return vx / speed, vz / speed, width, length
	end
	return 0, -1, math.max(width, length), math.max(width, length)
end

function Occupancy.valid(o: TrafficTypes.Obstacle): boolean
	return finite(o.position) and finite(o.velocity) and finite(o.size)
end

local function addToLinks(
	graph: LaneGraph.LaneGraph,
	list: List,
	node: number,
	o: TrafficTypes.Obstacle,
	index: number,
	hx: number,
	hz: number,
	halfWidth: number,
	halfLength: number
)
	local x, z = o.position.x, o.position.z
	for _, k in graph.net.nodes[node].links do
		local data = graph.links[k]
		local xs, zs, arcs = data.xs, data.zs, data.arcs
		local best, bestDistance = 1, math.huge
		for i = 1, #xs do
			local dx, dz = xs[i] - x, zs[i] - z
			local d = dx * dx + dz * dz
			if d < bestDistance then
				best, bestDistance = i, d
			end
		end
		if bestDistance > 100 then
			continue
		end
		local a = math.min(best, #xs - 1)
		local tx, tz = xs[a + 1] - xs[a], zs[a + 1] - zs[a]
		local size = math.sqrt(tx * tx + tz * tz)
		tx /= size
		tz /= size
		local dx, dz = x - xs[best], z - zs[best]
		local along, across = arcs[best] + dx * tx + dz * tz, dz * tx - dx * tz
		local cosine, sine = math.abs(hx * tx + hz * tz), math.abs(hz * tx - hx * tz)
		local halfAlong = cosine * halfLength + sine * halfWidth
		local halfAcross = sine * halfLength + cosine * halfWidth
		if
			math.abs(across) - halfAcross < 1.05 + MARGIN
			and along + halfAlong > 0
			and along - halfAlong < arcs[#arcs]
		then
			local speed = o.velocity.x * tx + o.velocity.z * tz
			add(
				list,
				graph.laneCount + k,
				along - halfAlong,
				along + halfAlong,
				across - halfAcross,
				across + halfAcross,
				speed,
				false,
				index
			)
		end
	end
end

function Occupancy.addObstacle(graph: LaneGraph.LaneGraph, list: List, o: TrafficTypes.Obstacle, index: number)
	local net = graph.net
	local x, z = o.position.x, o.position.z
	local cell = RoadSurface.cellAt(net.field, x, z)
	local hx, hz, halfWidth, halfLength = Occupancy.shape(o)
	local reach = halfWidth + halfLength
	local lastRoad, lastS = 0, -1e9
	for c = 1, #cell, 2 do
		local road = cell[c]
		local surface = net.roads[road].surface
		local guess = cell[c + 1] * surface.step
		-- Stations of a cell come in runs; one projection per run is enough
		if road == lastRoad and math.abs(guess - lastS) < 30 then
			continue
		end
		local s, u, beyond, tx, tz = RoadSurface.project(surface, x, z, guess)
		if road == lastRoad and math.abs(s - lastS) < 1 then
			continue
		end
		lastRoad, lastS = road, s
		if math.abs(u) > 12 + reach or beyond > reach then
			continue
		end
		if math.abs(o.position.y - (RoadSurface.relief(surface, s, u))) > HEIGHT then
			continue
		end
		local cosine, sine = math.abs(hx * tx + hz * tz), math.abs(hz * tx - hx * tz)
		local halfAlong = cosine * halfLength + sine * halfWidth
		local halfAcross = sine * halfLength + cosine * halfWidth
		local along = o.velocity.x * tx + o.velocity.z * tz
		local drift = (o.velocity.z * tx - o.velocity.x * tz) * DRIFT
		local low = u - halfAcross + math.min(drift, 0)
		local high = u + halfAcross + math.max(drift, 0)
		for _, e in net.roads[road].edges do
			local edge = net.edges[e]
			if s + halfAlong < edge.s0 + edge.trim0 or s - halfAlong > edge.s1 - edge.trim1 then
				continue
			end
			for _, segment in edge.lanes do
				local data = graph.lanes[segment]
				local lane = data.lane
				if high < lane.u - lane.width / 2 - MARGIN or low > lane.u + lane.width / 2 + MARGIN then
					continue
				end
				local way = (s - data.base) * lane.direction
				local a, b = low - lane.u, high - lane.u
				if lane.direction < 0 then
					a, b = -b, -a
				end
				add(list, segment, way - halfAlong, way + halfAlong, a, b, along * lane.direction, false, index)
			end
		end
	end
	if #cell > 0 then
		-- Junction areas: every node nearby (roads of one node share its cell)
		local nodes = net.nodes
		for i = 1, #nodes do
			local p = nodes[i].position
			local dx, dz = p.x - x, p.z - z
			if dx * dx + dz * dz < 900 and math.abs(p.y - o.position.y) < HEIGHT + 1 then
				addToLinks(graph, list, i, o, index, hx, hz, halfWidth, halfLength)
			end
		end
	end
end

return table.freeze(Occupancy)
