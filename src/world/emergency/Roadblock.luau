--!strict
--[[
	Where one unit can narrow a road ahead of a car, and how much it leaves open. Always beside the unit is a gap on the
	paved road without tire strip, for him and for everybody else, wide enough for any car at low speed; roads too narrow for that get no roadblock.
]]
local EmergencyTypes = require("./EmergencyTypes")
local LaneGraph = require("../traffic/LaneGraph")
local RoadClasses = require("../roads/RoadClasses")
local Streets = require("./Streets")

type Spot = EmergencyTypes.Spot

export type Block = {
	unit: number,
	spot: Spot, -- of the unit
	place: vector,
	heading: number, -- of the unit, slanted across the road
	-- Along the road's cross section, m right of its middle as he comes driving
	car: { from: number, to: number },
	strip: { from: number, to: number }, -- tire deflation device, STRIP m before the unit, in his lane only
	gap: { from: number, to: number },
	expected: number, -- time he can be here at the earliest, as far as known
	standing: number?, -- time at which the unit arrived there
	ready: number?, -- time at which it stood; nil = not yet
}

local Roadblock = {}

Roadblock.GAP = 3.4 -- m; the widest car has 2.0
Roadblock.NOTICE = 6 -- s it has to stand before he can arrive
Roadblock.SETUP = 4 -- s from the arrival of the unit
Roadblock.STRIP = 6 -- m
local LENGTH, WIDTH = 4.7, 1.9 -- m, unit vehicle
local EDGE = 0.2
local SLANTS = { 90, 60, 40, 20 } -- degrees
local FROM_JUNCTION = 25 -- m
local SEEN_FROM = 70 -- m of straight road before it
local STRAIGHT = math.sqrt(120) -- root of the radius
local HORIZON = 60 -- s ahead
local EAGER = 1.5 -- he may come this much faster than the limit

--[[
	Cross section of the road for cars on this way: slant (rad), half the pavement, width of the unit across, and where the
	gap ends. nil: too narrow. With two lanes in his direction one of them stays open; otherwise everybody passes on the
	other side, as around a parked car.
]]
function Roadblock.section(streets: Streets.Streets, way: number): (number?, number, number, number)
	local net = streets.graph.net
	local class = net.roads[net.edges[streets.ways[way].edge].road].class
	local half = RoadClasses.halfWidth(class)
	local limit = if class.backward > 0 and class.forward > 1 then -class.median / 2 else half
	for _, degrees in SLANTS do
		local slant = math.rad(degrees)
		local across = LENGTH * math.sin(slant) + WIDTH * math.cos(slant)
		if limit + half - EDGE - across >= Roadblock.GAP then
			return slant, half, across, limit
		end
	end
	return nil, half, 0, limit
end

function Roadblock.at(streets: Streets.Streets, unit: number, spot: Spot, expected: number): Block?
	local slant, half, across, limit = Roadblock.section(streets, spot.way)
	if not slant then
		return nil
	end
	local graph = streets.graph
	local way = streets.ways[spot.way]
	local lane = graph.lanes[way.lane].lane
	local _, heading = Streets.place(streets, spot)
	local left = -half + EDGE
	local place = LaneGraph.point(graph, way.lane, spot.along, left + across / 2 - lane.u * lane.direction)
	local class = graph.net.roads[graph.net.edges[way.edge].road].class
	return {
		unit = unit,
		spot = spot,
		place = place,
		heading = heading - slant,
		car = { from = left, to = left + across },
		strip = { from = left, to = math.min(left + across, -class.median / 2) },
		gap = { from = left + across, to = limit },
		expected = expected,
		standing = nil,
		ready = nil,
	}
end

--[[
	A place on the way he most likely takes from `from` (straight on), that `unit` reaches early enough. `speed`: his.
]]
function Roadblock.find(
	streets: Streets.Streets,
	from: Spot,
	speed: number,
	unit: number,
	unitSpot: Spot,
	time: number
): Block?
	local spot, passed = from, 0
	for _ = 1, 8 do
		local way = streets.ways[spot.way]
		if streets.closed[way.edge] then
			return nil
		end
		local pace = math.max(speed, way.limit * EAGER)
		if Roadblock.section(streets, spot.way) then
			local clear = 0
			for i, bend in way.bend do
				local along = (i - 1) * Streets.STEP
				clear = if bend >= STRAIGHT then clear + Streets.STEP else 0
				if
					along < math.max(FROM_JUNCTION, spot.along)
					or along > way.length - FROM_JUNCTION
					or clear < SEEN_FROM
				then
					continue
				end
				local arrival = passed + (along - spot.along) / pace
				if arrival > HORIZON then
					return nil
				end
				local place = { way = way.index, along = along }
				if Streets.travel(streets, unitSpot, place) + Roadblock.SETUP + Roadblock.NOTICE < arrival then
					return Roadblock.at(streets, unit, place, time + arrival)
				end
			end
		end
		passed += (way.length - spot.along) / pace
		local onward: number? = nil
		for _, exit in way.exits do
			if exit.movement == "straight" or (not onward and exit.movement ~= "turnaround") then
				onward = exit.way
			end
		end
		if not onward or passed > HORIZON then
			return nil
		end
		spot = { way = onward, along = 0 }
	end
	return nil
end

return table.freeze(Roadblock)
