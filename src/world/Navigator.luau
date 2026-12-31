--!strict
--[[
	Way to one place by road, along the lanes and links traffic uses too. The costs to the place are worked out once;
	after that every question of a driver costs next to nothing, and a missed turn leads on from where he is.
	A yard or car park with a node of its own counts as that node: whoever is in it is at its junction.
]]
local Alignment = require("./roads/Alignment")
local RoadNetwork = require("./roads/RoadNetwork")
local RoadTypes = require("./roads/RoadTypes")

export type Turn = "left" | "right" | "turnaround"
export type Advice = {
	edges: { number }, -- streets of the way, the present one first; none beside the streets and at the place
	remaining: number, -- m, beside the streets as the crow flies
	turn: Turn?, -- next junction where the way leaves straight on
	turnIn: number, -- m to it
}
-- A street in one direction. cost: m from its end to the place, by `next` (nil at the end node = there).
type Way = {
	edge: number,
	length: number,
	finish: number, -- node
	open: boolean, -- has a lane in this direction
	out: { [number]: Turn | "straight" },
	next: number?,
	cost: number,
}
type Yard = { node: number, position: vector, x: number, z: number, fx: number, fz: number, w: number, d: number }
type Fields = {
	target: vector,
	_net: RoadTypes.Network,
	_ways: { Way }, -- edge * 2 = along rising s, edge * 2 - 1 = against it
	_yards: { Yard },
	_yard: Yard?, -- the place lies in it
	_edge: number, -- otherwise its street, 0 = in a yard
	_offset: number, -- m from the start of its edge
	_advice: Advice?, -- the last one, given for a car here:
	_asked: vector,
	_way: number,
}

local Navigator = {}
Navigator.__index = Navigator
export type Navigator = typeof(setmetatable({} :: Fields, Navigator))

local REACHES = { 20, 60 } -- m to look for a street
local TURNAROUND = 200 -- m a turnaround has to save before it is worth it
local HOLD = 30 -- m the last advice stays good for in a junction
local ARRIVED = 25 -- m

local FLAT = vector.create(1, 0, 1)

local function index(edge: number, direction: number): number
	return if direction > 0 then edge * 2 else edge * 2 - 1
end

-- Nearest street: edge, m from its start
local function street(net: RoadTypes.Network, place: vector, heading: number?): (number?, number)
	for _, reach in REACHES do
		local found, along = RoadNetwork.nearestLane(net, place, heading, reach)
		if found then
			local edge = net.edges[found.edge]
			local s = if found.direction > 0 then edge.trim0 + along else edge.s1 - edge.s0 - edge.trim1 - along
			return found.edge, math.clamp(s, 0, edge.s1 - edge.s0)
		end
	end
	return nil, 0
end

local function yardAt(yards: { Yard }, place: vector): Yard?
	for _, yard in yards do
		local x, z = place.x - yard.x, place.z - yard.z
		if math.abs(x * yard.fx + z * yard.fz) <= yard.d and math.abs(z * yard.fx - x * yard.fz) <= yard.w then
			return yard
		end
	end
	return nil
end

-- m on `way` to the place if it lies ahead there
local function ahead(self: Navigator, way: number, along: number): number?
	if (way + 1) // 2 ~= self._edge then
		return nil
	end
	local rest = (if way % 2 == 0 then self._offset else self._ways[way].length - self._offset) - along
	return if rest >= 0 then rest else nil
end

-- nil if there is no street near the place
function Navigator.new(net: RoadTypes.Network, target: vector): Navigator?
	local yards: { Yard } = {}
	for _, lot in net.plan.lots do
		local node = net.nodeById[lot.node]
		local fx, fz = Alignment.forward(lot.heading)
		table.insert(yards, {
			node = node.index,
			position = node.position,
			x = lot.x,
			z = lot.z,
			fx = fx,
			fz = fz,
			w = lot.width / 2,
			d = lot.depth / 2,
		})
	end
	local yard = yardAt(yards, target)
	local edge, offset = 0, 0
	if not yard then
		local found, s = street(net, target)
		if not found then
			return nil
		end
		edge, offset = found, s
	end

	local ways: { Way } = {}
	for _, item in net.edges do
		for _, direction in { -1, 1 } do
			local finish = if direction > 0 then item.to else item.from
			ways[index(item.index, direction)] = {
				edge = item.index,
				length = item.s1 - item.s0,
				finish = finish,
				open = false,
				out = {},
				cost = if yard and yard.node == finish
					then vector.magnitude((target - yard.position) * FLAT)
					else math.huge,
			}
		end
	end
	for _, lane in net.lanes do
		ways[index(lane.edge, lane.direction)].open = true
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
			_yards = yards,
			_yard = yard,
			_edge = edge,
			_offset = offset,
			_asked = vector.zero,
			_way = 0,
		} :: Fields,
		Navigator
	)
	-- Repeat until nothing gets shorter; the first way found is not always the best.
	local changed = true
	while changed do
		changed = false
		for _, way in ways do
			for into, movement in way.out do
				local cost = ahead(self, into, 0) or ways[into].length + ways[into].cost
				if movement == "turnaround" then
					cost += TURNAROUND
				end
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
	if not self._ways[way].open then
		return nil
	end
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
			return if item.cost < math.huge
				then { edges = edges, remaining = remaining + item.cost, turn = turn, turnIn = turnIn }
				else nil
		end
		local movement = item.out[onward]
		if movement ~= "straight" and not turn then
			turn, turnIn = movement, remaining
		end
		way = onward
	end
	return nil
end

local function ask(self: Navigator, position: vector, heading: number): Advice
	local direct = vector.magnitude((position - self.target) * FLAT)
	local free: Advice = { edges = {}, remaining = direct, turn = nil, turnIn = 0 }
	local yard = yardAt(self._yards, position)
	if yard then
		if yard == self._yard then
			return free
		end
		local best: Advice? = nil
		for i, way in self._ways do
			local edge = self._net.edges[way.edge]
			if (if i % 2 == 0 then edge.from else edge.to) == yard.node then
				local advice = follow(self, i, 0)
				if advice and (not best or advice.remaining < best.remaining) then
					best = advice
				end
			end
		end
		if best then
			local out = vector.magnitude((position - yard.position) * FLAT)
			best.remaining += out
			best.turnIn += if best.turn then out else 0
		end
		self._way = 0
		return best or free
	end

	local found, s = street(self._net, position, heading)
	if not found then
		return free
	end
	local edge = self._net.edges[found]
	local length = edge.s1 - edge.s0
	-- The way he faces, whatever side of the street he is on
	local fx, fz = Alignment.forward(heading)
	local tx, tz = Alignment.forward(Alignment.state(self._net.roads[edge.road].alignment, edge.s0 + s).heading)
	local direction = if fx * tx + fz * tz >= 0 then 1 else -1
	local way = index(found, direction)
	local last = self._advice
	if
		last
		and (way + 1) // 2 ~= (self._way + 1) // 2 -- on the same street he has turned round
		and (s < edge.trim0 or s > length - edge.trim1)
		and vector.magnitude(position - self._asked) < HOLD
	then
		return last -- between the streets of a junction: any of them may be the nearest
	end
	self._way = way
	local along = if direction > 0 then s else length - s
	local advice = follow(self, way, along)
	local back = follow(self, index(found, -direction), length - along)
	if back and (not advice or back.remaining + TURNAROUND < advice.remaining) then
		return { edges = back.edges, remaining = back.remaining, turn = "turnaround", turnIn = 0 }
	end
	return advice or free
end

function Navigator.advise(self: Navigator, position: vector, heading: number): Advice
	local before, way = self._advice, self._way
	local advice = ask(self, position, heading)
	if advice ~= before or way ~= self._way then
		self._asked = position
	end
	self._advice = advice
	return advice
end

function Navigator.hasArrived(self: Navigator, position: vector): boolean
	local yard = self._yard
	return (yard ~= nil and yardAt(self._yards, position) == yard)
		or vector.magnitude((position - self.target) * FLAT) < ARRIVED
end

return table.freeze(Navigator)
