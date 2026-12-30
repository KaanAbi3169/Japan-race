--!strict
--[[
	Prize money in yen. Everybody who finishes earns something, because a lost race has to lead to another drive.
	Racing alone pays by time against the event's reference time. In a field the place counts, reduced when the time
	was far off the reference, so slow friends or second accounts cannot turn a stroll into a full prize.
]]
local Race = require("./Race")

export type Event = {
	purse: number, -- yen for the winner of a full field
	referenceTime: number, -- s, a clean run in a suitable car on a dry road
	wetLoss: number?, -- share of time a soaked road costs, default 0
}

local Rewards = {}

local BY_PLACE = { 1, 0.7, 0.5, 0.4, 0.32, 0.26, 0.22, 0.2 }
local FINISH_SHARE = 0.2
local FULL_FIELD = 6
local EASY_SHARE = 0.55

-- wetness: 0 = dry, 1 = soaked
function Rewards.reference(event: Event, wetness: number): number
	return event.referenceTime * (1 + (event.wetLoss or 0) * math.clamp(wetness, 0, 1))
end

-- competitors: see Race.competitors. wetness: mean over the race
function Rewards.amount(event: Event, standing: Race.Standing, competitors: number, wetness: number?): number
	local time = standing.time
	if standing.status ~= "finished" or not time then
		return 0
	end
	local reference = Rewards.reference(event, wetness or 0)
	local share: number
	if competitors <= 1 then
		-- 0.2 at 130 % of the reference time or slower, 0.6 at the reference, at most 0.8
		share = math.clamp(0.6 + (1 - time / reference) * 4 / 3, FINISH_SHARE, 0.8)
	else
		-- Beating one car pays less than beating a full field.
		local field = 0.7 + 0.3 * math.min(1, (competitors - 1) / (FULL_FIELD - 1))
		-- full prize up to 110 % of the reference time, 40 % of it from 140 %
		local pace = math.clamp(1 - (time / reference - 1.1) * 2, 0.4, 1)
		share = math.max(FINISH_SHARE, (BY_PLACE[standing.place] or FINISH_SHARE) * field * pace)
	end
	return math.round(event.purse * share / 100) * 100
end

--[[
	Against opponents of the server (Lineup.luau). level: mean of those that competed, 0..1. Beating learners pays less
	than beating good drivers, so nobody earns by losing until he gets easy ones.
]]
function Rewards.against(
	event: Event,
	standing: Race.Standing,
	competitors: number,
	level: number,
	wetness: number?
): number
	local full = Rewards.amount(event, standing, competitors, wetness)
	return math.round(full * (EASY_SHARE + (1 - EASY_SHARE) * math.clamp(level, 0, 1)) / 100) * 100
end

return table.freeze(Rewards)
