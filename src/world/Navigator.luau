--!strict
--[[
	Way to one place by road, along the lanes and links traffic uses too. The costs to the place are worked out once;
	after that every question of a driver costs next to nothing, and a missed turn leads on from where he is.
]]
local RoadNetwork = require("./roads/RoadNetwork")
local RoadTypes = require("./roads/RoadTypes")

export type Turn = "left" | "right" | "turnaround"
export type Advice = {
	edges: { number }, -- streets of the way, the present one first
	remaining: number, -- m
	turn: Turn?, -- next junction where the way leaves straight on
	turnIn: number, -- m to it
}
-- A street in one direction. cost: m from its end to the place, by `next`.
type Way = { edge: number, length: number, out: { [number]: Turn | "straight" }, next: number?, cost: number }
type Fields = {
	target: vector,
	_net: RoadTypes.Network,
	_ways: { Way }, -- edge * 2 = along rising s, edge * 2 - 1 = against it
	_edge: number,
	_offset: number, -- m from the start of its edge
	_advice: Advice?,
	_way: number,
}

local Navigator = {}
Navigator.__index = Navigator
export type Navigator = typeof(setmetatable({} :: Fields, Navigator))

local REACHES = { 20, 60, 200 } -- m to look for a street around a car park
local TURNAROUND = 200 -- m a turnaround may save before it is not worth it
local WRONG_SIDE = 40 -- m, for a place across the street

local function index(edge: number, direction: number): number
	return if direction > 0 then edge * 2 else edge * 2 - 1
end

local function lane(net: RoadTypes.Network, place: vector, heading: number?): (RoadTypes.Lane?, number)
	for _, reach in REACHES do
		local found, along = RoadNetwork.nearestLane(net, place, heading, reach)
		if found then
			local edge = net.edges[found.edge]
			return found, along + (if found.direction > 0 then edge.trim0 else edge.trim1)
		end
	end
	return nil, 0
end

-- m on `way` to the place if it lies ahead there
local function ahead(self: Navigator, way: number, along: number): number?
	if (way + 1) // 2 ~= self._edge then
		return nil
	end
	local up = way % 2 == 0
	local rest = (if up then self._offset else self._ways[way].length - self._offset) - along
	return if rest >= 0 then rest else nil
end

-- nil if there is no street near the place
function Navigator.new(net: RoadTypes.Network, target: vector): Navigator?
	local found, along = lane(net, target)
	if not found then
		return nil
	end
	local ways: { Way } = {}
	for _, edge in net.edges do
		for _, direction in { -1, 1 } do
			ways[index(edge.index, direction)] =
				{ edge = edge.index, length = edge.s1 - edge.s0, out = {}, cost = math.huge }
		end
	end
	for _, link in net.links do
		local from, to = net.lanes[link.from], net.lanes[link.to]
		local out, into = ways[index(from.edge, from.direction)].out, index(to.edge, to.direction)
		if out[into] ~= "straight" then
			out[into] = link.movement
		end
	end
	local self = setmetatable(
		{
			target = target,
			_net = net,
			_ways = ways,
			_edge = found.edge,
			_offset = if found.direction > 0 then along else ways[index(found.edge, 1)].length - along,
			_way = 0,
		} :: Fields,
		Navigator
	)
	local side = index(found.edge, found.direction)
	local function through(way: number): number
		local rest = ahead(self, way, 0)
		if rest then
			return rest + (if way == side then 0 else WRONG_SIDE)
		end
		return ways[way].length + ways[way].cost
	end
	-- A few hundred ways: repeat until nothing gets shorter.
	local changed = true
	while changed do
		changed = false
		for _, way in ways do
			for into, movement in way.out do
				local cost = through(into) + (if movement == "turnaround" then TURNAROUND else 0)
				if cost < way.cost - 1e-6 then
					way.cost, way.next, changed = cost, into, true
				end
			end
		end
	end
	return self
end

-- Every way on, from `along` m after the start of `way`
local function follow(self: Navigator, way: number, along: number): Advice?
	local edges: { number } = {}
	local remaining, turn, turnIn = 0, nil :: Turn?, 0
	for _ = 1, #self._ways do
		local item = self._ways[way]
		table.insert(edges, item.edge)
		local rest = ahead(self, way, along)
		if rest then
			return { edges = edges, remaining = remaining + rest, turn = turn, turnIn = turnIn }
		end
		remaining += math.max(0, item.length - along)
		along = 0
		local onward = item.next
		if not onward then
			return nil
		end
		local movement = item.out[onward]
		if movement ~= "straight" and not turn then
			turn, turnIn = movement, remaining
		end
		way = onward
	end
	return nil
end

-- For a car at a place with a heading. nil if no street is near or none leads there.
function Navigator.advise(self: Navigator, position: vector, heading: number): Advice?
	local found, along = lane(self._net, position, heading)
	if not found then
		return self._advice
	end
	local length = self._ways[index(found.edge, 1)].length
	local edge = self._net.edges[found.edge]
	local trim0, trim1 = edge.trim0, edge.trim1
	if found.direction < 0 then
		trim0, trim1 = trim1, trim0
	end
	local way = index(found.edge, found.direction)
	if self._advice and way ~= self._way and (along < trim0 or along > length - trim1) then
		return self._advice -- between the streets of a junction: any of them may be the nearest
	end
	local advice = follow(self, way, math.clamp(along, 0, length))
	local back = follow(self, index(found.edge, -found.direction), math.clamp(length - along, 0, length))
	if back and (not advice or back.remaining + TURNAROUND < advice.remaining) then
		advice = { edges = back.edges, remaining = back.remaining, turn = "turnaround", turnIn = 0 }
	end
	self._advice, self._way = advice, way
	return advice
end

return table.freeze(Navigator)
