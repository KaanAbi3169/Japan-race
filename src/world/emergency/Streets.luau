--!strict
--!native
--[[
	The road graph as an officer knows it: WAYS (a street in one direction, edge * 2 along rising s, edge * 2 - 1
	against it), travel times between all of them and the speed bends allow. Built once per map; only
	the barriers of a race change it (`close`).
	Turning round in the street is possible anywhere and costs TURN seconds.
]]
local Alignment = require("../roads/Alignment")
local EmergencyTypes = require("./EmergencyTypes")
local LaneGraph = require("../traffic/LaneGraph")
local RoadNetwork = require("../roads/RoadNetwork")
local RoadTypes = require("../roads/RoadTypes")

export type Exit = { way: number, link: number, movement: RoadTypes.Movement }
export type Way = {
	index: number,
	edge: number,
	length: number, -- m between the two junction areas
	limit: number, -- m/s
	lane: number, -- next to the kerb
	opposite: number?, -- nil in a one-way street
	node: number, -- at its end
	group: number, -- signal group there
	stop: number, -- m to the stop line
	exits: { Exit },
	noStop: { { from: number, to: number } }, -- level crossings and tunnels: nobody is asked to stand there
	bend: { number }, -- m, root of the radius every STEP metres: speed there = bend * sqrt(lateral acceleration)
}
export type Streets = {
	graph: LaneGraph.LaneGraph,
	ways: { [number]: Way }, -- one-way streets leave gaps
	list: { Way },
	after: { [number]: { [number]: number } }, -- s from the end of a way to the start of another
	first: { [number]: { [number]: number } }, -- exit to take there, 0 = turn round
	closed: { [number]: boolean }, -- edges, for an organised race
	blocked: { [number]: boolean }, -- junctions a race passes through
	stale: number, -- rows of `after` and `first` that do not know the present barriers yet
}
type Spot = EmergencyTypes.Spot

local Streets = {}

Streets.STEP = 5 -- m
Streets.TURN = 8 -- s
Streets.SHUT = 600 -- s a way through a barrier costs: only where there is no other, and nobody drives it
local REACHES = { 15, 50 } -- m to look for a street
local LINK = 2 -- s, a junction
local CROSSING = 15 -- m beside the tracks
local PORTAL = 10 -- m before and behind a tunnel

-- Is the way through this exit closed for a race?
function Streets.barred(streets: Streets, from: Way, exit: Exit): boolean
	return streets.blocked[from.node] == true or streets.closed[streets.ways[exit.way].edge] == true
end

-- An exit nobody has closed, straight on if there is one; 0 = none
function Streets.onward(streets: Streets, way: Way): number
	local best = 0
	for i, exit in way.exits do
		if exit.way ~= way.opposite and not Streets.barred(streets, way, exit) then
			best = if best == 0 or exit.movement == "straight" then i else best
		end
	end
	return best
end

local function search(streets: Streets, from: Way)
	local after: { [number]: number }, first: { [number]: number } = {}, {}
	local open: { [number]: number }, via: { [number]: number } = {}, {}
	local function offer(way: number, cost: number, exit: number)
		if not after[way] and cost < (open[way] or math.huge) then
			open[way], via[way] = cost, exit
		end
	end
	local function expand(way: Way, cost: number, exit: number?)
		for i, item in way.exits do
			local shut = if Streets.barred(streets, way, item) then Streets.SHUT else 0
			offer(item.way, cost + LINK + shut, exit or i)
		end
		if way.opposite then
			offer(way.opposite, cost + Streets.TURN, exit or 0)
		end
	end
	expand(from, 0)
	while true do
		local best, cost = 0, math.huge
		for index, c in open do
			if c < cost or (c == cost and index < best) then
				best, cost = index, c
			end
		end
		if best == 0 then
			break
		end
		open[best] = nil
		after[best], first[best] = cost, via[best]
		local way = streets.ways[best]
		expand(way, cost + way.length / way.limit, via[best])
	end
	streets.after[from.index], streets.first[from.index] = after, first
end

function Streets.new(graph: LaneGraph.LaneGraph): Streets
	local net = graph.net
	local streets: Streets =
		{ graph = graph, ways = {}, list = {}, after = {}, first = {}, closed = {}, blocked = {}, stale = 0 }
	local function index(lane: RoadTypes.Lane): number
		return lane.edge * 2 - (if lane.direction > 0 then 0 else 1)
	end
	for _, lane in net.lanes do
		if lane.order ~= 1 then
			continue
		end
		local data = graph.lanes[lane.index]
		local edge = net.edges[lane.edge]
		local road = net.roads[edge.road]
		local way: Way = {
			index = index(lane),
			edge = lane.edge,
			length = graph.length[lane.index],
			limit = lane.limit,
			lane = lane.index,
			opposite = nil,
			node = data.node,
			group = 1,
			stop = data.stop,
			exits = {},
			noStop = {},
			bend = {},
		}
		for _, arm in net.nodes[way.node].arms do
			if arm.edge == edge.index and arm.atStart == (lane.direction < 0) then
				way.group = arm.signalGroup
			end
		end
		if net.nodes[way.node].control == "level_crossing" then
			table.insert(way.noStop, { from = way.length - CROSSING, to = way.length })
		end
		if net.nodes[if lane.direction > 0 then edge.from else edge.to].control == "level_crossing" then
			table.insert(way.noStop, { from = 0, to = CROSSING })
		end
		for _, structure in road.structures do
			local a = (structure.from - data.base) * lane.direction
			local b = (structure.to - data.base) * lane.direction
			local from, to = math.min(a, b) - PORTAL, math.max(a, b) + PORTAL
			if structure.kind == "tunnel" and to > 0 and from < way.length then
				table.insert(way.noStop, { from = from, to = to })
			end
		end
		for i = 0, math.ceil(way.length / Streets.STEP) do
			local s = data.base + lane.direction * math.min(i * Streets.STEP, way.length)
			table.insert(
				way.bend,
				1 / math.sqrt(math.max(math.abs(Alignment.state(road.alignment, s).curvature), 1e-4))
			)
		end
		streets.ways[way.index] = way
		table.insert(streets.list, way)
	end
	for _, way in streets.list do
		local other = if way.index % 2 == 0 then way.index - 1 else way.index + 1
		way.opposite = if streets.ways[other] then other else nil
	end
	for i, link in net.links do
		local way, into = streets.ways[index(net.lanes[link.from])], index(net.lanes[link.to])
		local known = false
		for _, exit in way.exits do
			known = known or exit.way == into
		end
		if not known then
			table.insert(way.exits, { way = into, link = i, movement = link.movement })
		end
	end
	for _, way in streets.list do
		search(streets, way)
	end
	return streets
end

-- Barriers for a race. The routes follow with `refresh`; nobody drives past a barrier meanwhile either.
function Streets.close(streets: Streets, edges: { [number]: boolean }, nodes: { [number]: boolean })
	streets.closed, streets.blocked, streets.stale = table.clone(edges), table.clone(nodes), #streets.list
end

-- Finds the routes of some streets anew, spread over several steps.
function Streets.refresh(streets: Streets, count: number)
	for _ = 1, math.min(count, streets.stale) do
		search(streets, streets.list[streets.stale])
		streets.stale -= 1
	end
end

function Streets.isClosed(streets: Streets, spot: Spot): boolean
	return streets.closed[streets.ways[spot.way].edge] == true
end

--[[
	The way a car is on, by place and heading. `last`: where it was before; between two streets of a junction it still
	counts as being at the end of that one. Third result: m right of the kerb lane.
]]
function Streets.locate(streets: Streets, position: vector, heading: number, last: Spot?): (Spot?, number)
	local net = streets.graph.net
	for _, reach in REACHES do
		local lane, along, side = RoadNetwork.nearestLane(net, position, heading, reach)
		if lane then
			local index = lane.edge * 2 - (if lane.direction > 0 then 0 else 1)
			local way = streets.ways[index]
			if last and (along < 0 or along > way.length) then
				local before = streets.ways[last.way]
				for _, link in net.nodes[before.node].links do
					if net.lanes[net.links[link].to].edge == way.edge and before.length - last.along < 40 then
						return { way = last.way, along = before.length }, 0
					end
				end
			end
			local shift = (lane.u - net.lanes[way.lane].u) * lane.direction
			return { way = index, along = math.clamp(along, 0, way.length) }, side + shift
		end
	end
	return nil, 0
end

function Streets.place(streets: Streets, spot: Spot): (vector, number)
	local net = streets.graph.net
	return RoadNetwork.lanePoint(net, net.lanes[streets.ways[spot.way].lane], spot.along)
end

--[[
	Seconds by road at the speed limit, and whether to turn round first. math.huge: no way. `turned`: he cannot turn
	round where he is.
]]
function Streets.travel(streets: Streets, from: Spot, to: Spot, noTurn: boolean?): (number, boolean)
	local a, b = streets.ways[from.way], streets.ways[to.way]
	local onward
	if a == b and to.along >= from.along then
		onward = (to.along - from.along) / a.limit
	else
		onward = (a.length - from.along) / a.limit + (streets.after[a.index][b.index] or math.huge) + to.along / b.limit
	end
	if noTurn or not a.opposite then
		return onward, false
	end
	local back = Streets.TURN + Streets.travel(streets, { way = a.opposite, along = a.length - from.along }, to, true)
	return math.min(onward, back), back < onward
end

function Streets.mayStop(streets: Streets, spot: Spot?): boolean
	if spot then
		for _, zone in streets.ways[spot.way].noStop do
			if spot.along >= zone.from and spot.along <= zone.to then
				return false
			end
		end
	end
	return true
end

--[[
	m by road from a unit to a car that stands in its way to `goal`, or nil if it does not within `reach`. A car up to
	`behind` m back on the same street counts too (negative). `turn`: the unit has room to turn round first.
]]
function Streets.ahead(
	streets: Streets,
	from: Spot,
	goal: Spot,
	car: Spot,
	reach: number,
	behind: number,
	turn: boolean
): number?
	local start = from
	if turn and select(2, Streets.travel(streets, from, goal)) then
		local way = streets.ways[from.way]
		start = { way = way.opposite :: number, along = way.length - from.along }
	end
	if car.way == start.way and car.along >= start.along - behind then
		local meters = car.along - start.along
		return if meters <= reach then meters else nil
	end
	if goal.way == start.way and goal.along >= start.along then
		return nil
	end
	local way, passed = streets.ways[start.way], -start.along
	for _ = 1, 12 do
		passed += way.length
		local exit = way.exits[streets.first[way.index][goal.way] or 0] or way.exits[1]
		if not exit or passed > reach then
			return nil
		end
		passed += streets.graph.length[streets.graph.laneCount + exit.link]
		way = streets.ways[exit.way]
		if car.way == way.index then
			local meters = passed + car.along
			return if meters <= reach then meters else nil
		elseif way.index == goal.way then
			return nil
		end
	end
	return nil
end

-- m to a car that drives ahead of a unit in the same direction, on this street or the next ones he may have come through
function Streets.behind(streets: Streets, unit: Spot, car: Spot, reach: number): number?
	return Streets.ahead(streets, unit, { way = car.way, along = streets.ways[car.way].length }, car, reach, 0, false)
end

return table.freeze(Streets)
