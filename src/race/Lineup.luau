--!strict
--[[
	Which opponents fill the free places of a grid: car, skill and name of each. Pure and repeatable for a seed.

	Every opponent drives for the class of one entrant: against him he is placed and paid, see Rewards.against. His car
	is one of the catalogue that comes close to that class; what it is faster or slower his skill makes up for.
	The skill follows the share of races the entrants have won: a beginner meets learners, whoever wins meets better
	drivers. The prize follows the skill too, so losing on purpose does not pay.
]]
local Catalog = require("../vehicles/Catalog")
local Drivers = require("../shared/localization/Drivers")
local Events = require("./Events")
local Performance = require("../vehicles/Performance")
local Rng = require("../core/Rng")
local Skill = require("../world/racing_ai/Skill")

export type Guest = {
	car: string, -- of the catalogue, stock
	rating: Performance.Rating, -- the class he drives for
	level: number, -- 0..1, how good he is for that class
	skill: number, -- Skill.LEAST..1, with which he gets there in this car
	seed: number,
	name: string, -- localisation key
}

local Lineup = {}

local EASIEST, HARDEST = -0.4, 0.85 -- skill in the middle of a field
local FROM_BEHIND = 0.5 -- skill from which on the players start last
local SPREAD = 0.3 -- between the weakest and the strongest of a field
local CAUTION = 4 -- races that count as lost, so that a first win does not call for the best
local PACE = 0.25 -- share of the reference time between skill 0 and 1, see docs/world-design/racing-ai.md

-- Skill of the opponents for somebody with this record
function Lineup.skill(races: number, wins: number): number
	local won = math.max(wins, 0)
	local share = won / (math.max(races, won) + CAUTION)
	return EASIEST + (HARDEST - EASIEST) * share
end

-- How many of them start in front of the players: a beginner has a free road, a winner has to overtake.
function Lineup.ahead(skill: number, count: number): number
	return math.round(count * math.clamp((skill - EASIEST) / (FROM_BEHIND - EASIEST), 0, 1))
end

type Candidate = { car: string, shift: number, cost: number }

-- The two cars that suit a class best. Two at most: every further model costs each player memory.
local function carsFor(event: Events.Event, rating: Performance.Rating, wanted: number): { Candidate }
	local out: { Candidate } = {}
	local time = event.classes[rating].referenceTime
	for _, entry in Catalog.list() do
		local own = event.classes[Performance.rating(assert(Catalog.performanceIndex(entry.id)))]
		if own then
			local shift = (own.referenceTime / time - 1) / PACE
			local skill = wanted + shift
			local missing = math.max(Skill.LEAST - skill, skill - 1, 0)
			table.insert(out, { car = entry.id, shift = shift, cost = math.abs(shift) + 3 * missing })
		end
	end
	table.sort(out, function(a: Candidate, b: Candidate): boolean
		return if a.cost ~= b.cost then a.cost < b.cost else a.car < b.car
	end)
	local first, second = out[1], out[2]
	return if second and second.cost < first.cost + 0.5 then { first, second } else { first }
end

local NAMES: { string } = {}
for key in Drivers do
	table.insert(NAMES, key)
end
table.sort(NAMES)

-- ratings: of the entrants; skill: for the middle of the field. Weakest first, so that the field spreads out behind
-- the players.
function Lineup.pick(
	event: Events.Event,
	ratings: { Performance.Rating },
	skill: number,
	count: number,
	seed: number
): { Guest }
	local out: { Guest } = {}
	if #ratings == 0 or count <= 0 then
		return out
	end
	local rng = Rng.new(seed)
	local names = table.clone(NAMES)
	local classes = table.clone(ratings)
	table.sort(classes :: { string })
	local models: { [string]: { Candidate } } = {}
	for i = 1, math.min(count, #names) do
		local rating = classes[(i - 1) % #classes + 1]
		local place = if count > 1 then (i - 1) / (count - 1) - 0.5 else 0
		local own = math.clamp(skill + SPREAD * place + rng:range(-0.03, 0.03), Skill.LEAST, 1)
		local cars = models[rating] or carsFor(event, rating, skill)
		models[rating] = cars
		local car = cars[rng:int(1, #cars)]
		table.insert(out, {
			car = car.car,
			rating = rating,
			level = (own - Skill.LEAST) / (1 - Skill.LEAST),
			skill = math.clamp(own + car.shift, Skill.LEAST, 1),
			seed = rng:int(1, 2 ^ 30),
			name = table.remove(names, rng:int(1, #names)) :: string,
		})
	end
	return out
end

return table.freeze(Lineup)
