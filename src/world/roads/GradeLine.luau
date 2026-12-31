--!strict
--[[
	Vertical alignment: straight grades between heights, joined by parabolic vertical curves. Built on
	`world/Profile`, so height and gradient are continuous.
]]
local Profile = require("../Profile")
local RoadClasses = require("./RoadClasses")

local GradeLine = {}

-- `room` limits how far the vertical curve may reach to either side of the point.
export type Point = { s: number, y: number, room: number? }
export type GradeLine = { base: number, profile: Profile.Profile, points: { Point } }

-- Vertical curves are up to this much larger than the ordinance asks for, where there is room (judgement).
local GENEROUS = 2

function GradeLine.new(id: string, points: { Point }, length: number, rule: RoadClasses.Rule): GradeLine
	local n = #points
	assert(n >= 2 and points[1].s == 0 and points[n].s == length, `{id}: heights must span the road`)
	local grades: { number } = {}
	for i = 1, n - 1 do
		assert(points[i + 1].s > points[i].s, `{id}: heights out of order at {points[i].s}`)
		grades[i] = (points[i + 1].y - points[i].y) / (points[i + 1].s - points[i].s)
	end
	local least: { number }, half: { number } = {}, {}
	for i = 1, n do
		local change = if i > 1 and i < n then grades[i] - grades[i - 1] else 0
		if math.abs(change) < 1e-5 then
			least[i], half[i] = 0, 0
		else
			local radius = if change < 0 then rule.crest else rule.sag
			least[i] = math.max(rule.verticalLength, math.abs(change) * radius) / 2
			half[i] = math.max(rule.verticalLength, math.abs(change) * radius * GENEROUS) / 2
			local room = points[i].room
			if room then
				assert(least[i] <= room, `{id}: vertical curve at {points[i].s} m reaches {least[i] - room} m too far`)
				half[i] = math.min(half[i], room)
			end
		end
	end
	-- Neighbouring curves share the room between them, but none falls below the rule.
	for i = 1, n - 1 do
		local gap = points[i + 1].s - points[i].s - 0.02
		local spare = gap - least[i] - least[i + 1]
		assert(spare >= 0, `{id}: heights at {points[i].s} and {points[i + 1].s} m need {-spare} m more distance`)
		local wish = half[i] + half[i + 1] - least[i] - least[i + 1]
		if wish > spare then
			local share = spare / wish
			half[i] = least[i] + (half[i] - least[i]) * share
			half[i + 1] = least[i + 1] + (half[i + 1] - least[i + 1]) * share
		end
	end
	local knots: { { number } } = { { 0, grades[1] } }
	for i = 2, n - 1 do
		if half[i] > 0 then
			table.insert(knots, { points[i].s - half[i], grades[i - 1] })
			table.insert(knots, { points[i].s + half[i], grades[i] })
		end
	end
	table.insert(knots, { length, grades[n - 1] })
	return { base = points[1].y, profile = Profile.new(length, knots), points = points }
end

-- height, gradient (dy/ds)
function GradeLine.at(line: GradeLine, s: number): (number, number)
	local y, grade = Profile.at(line.profile, s)
	return line.base + y, grade
end

return table.freeze(GradeLine)
