--!strict
--[[
	Prize money in yen. Everybody who finishes earns something, because a lost race has to lead to another drive.
	Racing alone pays by time against the event's reference time instead of by place.
]]
local Race = require("./Race")

export type Event = {
	purse: number, -- yen for the winner of a full field
	referenceTime: number, -- s, a clean run in a suitable car
}

local Rewards = {}

local BY_PLACE = { 1, 0.7, 0.5, 0.4, 0.32, 0.26, 0.22, 0.2 }
local FINISH_SHARE = 0.2
local FULL_FIELD = 6

function Rewards.amount(event: Event, standing: Race.Standing, starters: number): number
	local time = standing.time
	if standing.status ~= "finished" or not time then
		return 0
	end
	local share: number
	if starters <= 1 then
		-- 0.2 at 130 % of the reference time or slower, 0.6 at the reference, at most 0.8
		share = math.clamp(0.6 + (1 - time / event.referenceTime) * 4 / 3, FINISH_SHARE, 0.8)
	else
		-- Beating one car pays less than beating a full field.
		local field = 0.7 + 0.3 * math.min(1, (starters - 1) / (FULL_FIELD - 1))
		share = math.max(FINISH_SHARE, (BY_PLACE[standing.place] or FINISH_SHARE) * field)
	end
	return math.round(event.purse * share / 100) * 100
end

return table.freeze(Rewards)
