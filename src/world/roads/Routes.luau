--!strict
--[[
	Race routes over the road graph. `gates` has the shape `race/Course.new(id, circuit, gates)` expects and `grid`
	the shape of `race/Events.Place`; this package does not require src/race, which sits above it.

	`path` returns the way an obedient driver takes (own lane, links through junctions) for opponents, traffic on a
	fixed route and automated test drives. A race closes its roads, therefore gates span the whole carriageway.
]]
local Alignment = require("./Alignment")
local Junctions = require("./Junctions")
local RoadSurface = require("./RoadSurface")
local RoadTypes = require("./RoadTypes")

export type Gate = { center: vector, forward: vector, halfWidth: number, height: number }
export type Place = { position: vector, heading: number }
export type Leg = { edge: number, direction: number, from: number, to: number } -- route distances at its two nodes
export type Route = {
	id: string,
	circuit: boolean,
	legs: { Leg },
	start: number, -- distance from the first node to the start line
	finish: number, -- distance of the finish line; on a circuit one lap after the start
	length: number, -- m of one lap or run
	gates: { Gate },
	grid: { Place },
}

local Routes = {}

local GRID_ROW = 9 -- m between two cars in the same column
local GRID_FIRST = 5 -- m behind the line
local GRID_SIZE = 8
local GATE_HEIGHT = 8 -- m
local CLEAR = 6 -- m between a gate and a junction area

local function findEdge(net: RoadTypes.Network, from: number, to: number): (RoadTypes.Edge?, number)
	for _, edge in net.edges do
		local direction = if edge.from == from and edge.to == to
			then 1
			elseif edge.to == from and edge.from == to then -1
			else 0
		if direction ~= 0 then
			for _, lane in edge.lanes do
				if net.lanes[lane].direction == direction then
					return edge, direction
				end
			end
		end
	end
	return nil, 0
end

-- Arc length on the road for a distance from the first node of the leg.
local function onRoad(net: RoadTypes.Network, leg: Leg, distance: number): (RoadTypes.Road, number)
	local edge = net.edges[leg.edge]
	return net.roads[edge.road], if leg.direction > 0 then edge.s0 + distance else edge.s1 - distance
end

local function gateAt(net: RoadTypes.Network, leg: Leg, distance: number): Gate
	local road, s = onRoad(net, leg, distance)
	local dx, dz = Alignment.forward(Alignment.state(road.alignment, s).heading)
	local left, right = RoadSurface.widths(road.surface, s)
	return {
		center = (RoadSurface.at(road.surface, s, 0)),
		forward = vector.create(dx * leg.direction, 0, dz * leg.direction),
		halfWidth = math.max(left, right) + 1,
		height = GATE_HEIGHT,
	}
end

function Routes.build(net: RoadTypes.Network, plan: RoadTypes.PlanRoute): Route
	local legs: { Leg } = {}
	local total = 0
	for i = 1, #plan.nodes - 1 do
		local a, b = net.nodeById[plan.nodes[i]], net.nodeById[plan.nodes[i + 1]]
		assert(a and b, `{plan.id}: unknown node {plan.nodes[i]} or {plan.nodes[i + 1]}`)
		local edge, direction = findEdge(net, a.index, b.index)
		assert(edge, `{plan.id}: no lane leads from {a.id} to {b.id}`)
		local length = edge.s1 - edge.s0
		table.insert(legs, { edge = edge.index, direction = direction, from = total, to = total + length })
		total += length
	end
	assert(not plan.circuit or plan.nodes[1] == plan.nodes[#plan.nodes], `{plan.id}: a circuit ends where it starts`)
	local start = plan.startOffset
	local finish = if plan.circuit then total + start else total - (plan.finishOffset or 0)

	local gates: { Gate } = { gateAt(net, legs[1], start) }
	for i, leg in legs do
		local edge = net.edges[leg.edge]
		local first = if leg.direction > 0 then edge.trim0 else edge.trim1
		local last = if leg.direction > 0 then edge.trim1 else edge.trim0
		local from, to = leg.from + first + CLEAR, leg.to - last - CLEAR
		if i == 1 then
			from = math.max(from, start + CLEAR)
		end
		if not plan.circuit and i == #legs then
			to = math.min(to, finish - CLEAR)
		end
		local count = math.max(1, math.floor((to - from) / plan.spacing + 0.5))
		for k = 1, count do
			table.insert(gates, gateAt(net, leg, from + (to - from) * (k - 0.5) / count - leg.from))
		end
	end
	if not plan.circuit then
		local leg = legs[#legs]
		table.insert(gates, gateAt(net, leg, finish - leg.from))
	end

	local grid: { Place } = {}
	local leg = legs[1]
	for i = 0, GRID_SIZE - 1 do
		local distance = start - GRID_FIRST - GRID_ROW * (i // 2) - (if i % 2 == 1 then GRID_ROW / 2 else 0)
		local road, s = onRoad(net, leg, distance)
		local left, right = RoadSurface.widths(road.surface, s)
		local side = math.min(left, right) / 2 * (if i % 2 == 0 then -1 else 1) * leg.direction
		local heading = Alignment.state(road.alignment, s).heading + (if leg.direction > 0 then 0 else math.pi)
		table.insert(grid, { position = RoadSurface.at(road.surface, s, side), heading = heading })
	end
	return {
		id = plan.id,
		circuit = plan.circuit,
		legs = legs,
		start = start,
		finish = finish,
		length = finish - start,
		gates = gates,
		grid = grid,
	}
end

-- Points about every `step` metres along lanes and links, from the start of the first lane to the end of the last.
function Routes.path(net: RoadTypes.Network, route: Route, step: number): { vector }
	local count = #route.legs
	local turns = if route.circuit then count else count - 1
	local links: { [number]: RoadTypes.Link } = {}
	for i = 1, turns do
		local leg, following = route.legs[i], route.legs[i % count + 1]
		local arriving = links[i - 1]
		local best = math.huge
		for _, laneIndex in net.edges[leg.edge].lanes do
			local lane = net.lanes[laneIndex]
			if lane.direction ~= leg.direction then
				continue
			end
			for _, index in lane.links do
				local link = net.links[index]
				local target = net.lanes[link.to]
				if target.edge == following.edge and target.direction == following.direction then
					local change = if arriving then math.abs(net.lanes[arriving.to].order - lane.order) else 0
					if change < best then
						best = change
						links[i] = link
					end
				end
			end
		end
		assert(links[i], `{route.id}: no link after leg {i}`)
	end
	local points: { vector } = {}
	for i, leg in route.legs do
		local edge = net.edges[leg.edge]
		local before = if i > 1 then links[i - 1] elseif route.circuit then links[count] else nil
		local after = links[i]
		local first = if after then net.lanes[after.from].u elseif before then net.lanes[before.to].u else 0
		if before then
			first = net.lanes[before.to].u
		end
		local last = if after then net.lanes[after.from].u else first
		local road = net.roads[edge.road]
		local from = if leg.direction > 0 then edge.trim0 else edge.trim1
		local to = edge.s1 - edge.s0 - (if leg.direction > 0 then edge.trim1 else edge.trim0)
		local n = math.max(1, math.ceil((to - from) / step))
		for k = 0, n do
			local _, s = onRoad(net, leg, from + (to - from) * k / n)
			table.insert(points, (RoadSurface.at(road.surface, s, first + (last - first) * Alignment.ramp(k / n))))
		end
		if after then
			local m = math.max(2, math.ceil(after.length / step))
			for k = 1, m - 1 do
				table.insert(points, Junctions.bezier(after.p0, after.p1, after.p2, after.p3, k / m))
			end
		end
	end
	return points
end

return table.freeze(Routes)
