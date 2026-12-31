--!strict
--[[
	What a skill of 0..1 means, down to Skill.LEAST for a learner against whom a beginner can win. It only changes what the driver does with the car: how much of the grip he dares to
	use, where he brakes, how exactly he drives, how fast he reacts. The car stays the same.
]]
export type Skill = {
	level: number,
	grip: number, -- share of the sideways grip he plans with
	brake: number, -- share of the braking he plans with: lower = earlier braking point
	line: number, -- 0 = middle of the road, 1 = ideal line
	wander: number, -- m, slow drift around the own line
	throttle: number, -- pedal on straights
	launch: number, -- s from green to the pedal, never under Skill.LEAST_LAUNCH
	form: number, -- standard deviation of grip and braking from race to race, share
	feel: number, -- the same from corner to corner, of the speed
	reaction: number, -- s until he acts on what another car does
	mistakes: number, -- chance per corner
	room: number, -- m he leaves beside another car
}

local Skill = {}

Skill.LEAST = -0.6
Skill.LEAST_LAUNCH = 0.2 -- s, nobody reacts faster to a lamp

-- Judgement, tuned against the reference times of src/race/Events.luau with tools/world/racing_ai_matrix.luau.
local AT_0: Skill = {
	level = 0,
	grip = 0.5,
	brake = 0.4,
	line = 0.4,
	wander = 0.35,
	throttle = 0.88,
	launch = 0.6,
	form = 0.034,
	feel = 0.015,
	reaction = 0.45,
	mistakes = 0.14,
	room = 1,
}
local AT_1: Skill = {
	level = 1,
	grip = 0.88,
	brake = 0.82,
	line = 1,
	wander = 0.05,
	throttle = 1,
	launch = 0.28,
	form = 0.03,
	feel = 0.008,
	reaction = 0.2,
	mistakes = 0.012,
	room = 0.8,
}

function Skill.of(level: number): Skill
	assert(level == level, "skill is not a number")
	local t = math.clamp(level, Skill.LEAST, 1)
	local out: any = {}
	for key, low in AT_0 :: any do
		out[key] = low + ((AT_1 :: any)[key] - low) * t
	end
	return out
end

return table.freeze(Skill)
