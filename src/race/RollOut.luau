--!strict
--[[
	After the finish he is still fast. For some seconds the police leave him alone, until he has slowed down once; it is
	no permit to drive on like that. Pure.
]]
local RollOut = {}

RollOut.TIME = 12 -- s
RollOut.SPEED = 12 -- m/s

-- till: what the last call returned, 0 at first. Returns whether he may drive fast now, and the new `till`.
function RollOut.permit(till: number, racing: boolean, speed: number, now: number): (boolean, number)
	if racing then
		return true, now + RollOut.TIME
	elseif speed < RollOut.SPEED then
		return false, 0
	end
	return now < till, till
end

return table.freeze(RollOut)
