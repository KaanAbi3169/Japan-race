--!strict
--[[
	Looking for a car nobody sees. The area is every street he can have reached by road since the last knowledge; it
	grows with time. Units take the streets of it that nobody has looked at for the longest time. Routine only: nothing
	here knows more than place and time of the last knowledge.
]]
local Config = require("./EmergencyConfig")
local EmergencyTypes = require("./EmergencyTypes")
local Streets = require("./Streets")

type Spot = EmergencyTypes.Spot

local Search = {}

-- s without sight after which the search ends, by level
Search.TIME = Config.SEARCH
Search.PACE = 1.4 -- he is assumed to drive this much faster than the limits
local STALE = 45 -- s a look into a street counts
local SPREAD = 25 -- s units keep apart

--[[
	The streets he can have reached: way -> seconds he needed at his pace. `from` is the place of the last knowledge.
]]
function Search.area(streets: Streets.Streets, from: Spot, age: number): { [number]: number }
	local reached: { [number]: number } = { [from.way] = 0 }
	for _, way in streets.list do
		if way.index ~= from.way then
			local time = Streets.travel(streets, from, { way = way.index, along = 0 }) / Search.PACE
			if time <= age then
				reached[way.index] = time
			end
		end
	end
	return reached
end

--[[
	The next street for a unit: near to it, near to where he may be by now, not looked at lately, away from the
	`others`. `looked`: time of the last look by edge.
]]
function Search.next(
	streets: Streets.Streets,
	from: Spot,
	age: number,
	unit: Spot,
	others: { Spot },
	looked: { [number]: number },
	time: number
): Spot
	local best, score = from, math.huge
	local area = Search.area(streets, from, age)
	for _, way in streets.list do
		local reach = area[way.index]
		if not reach or streets.closed[way.edge] then
			continue
		end
		local spot = { way = way.index, along = way.length / 2 }
		local cost = Streets.travel(streets, unit, spot) + 0.5 * math.abs(reach - 0.6 * age)
		local since = time - (looked[way.edge] or -math.huge)
		cost += if since < STALE then 2 * (STALE - since) else 0
		for _, other in others do
			cost += math.max(0, SPREAD - Streets.travel(streets, other, spot))
		end
		if cost < score then
			best, score = spot, cost
		end
	end
	return best
end

return table.freeze(Search)
