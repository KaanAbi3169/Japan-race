--!strict
local RollOut = require("../src/race/RollOut")
local T = require("./support/T")

T.test("after a race he may roll out, but not drive on like that", function()
	local free, till = RollOut.permit(0, false, 40, 100)
	T.truthy(not free, "without a race nobody has a permit")
	free, till = RollOut.permit(till, true, 40, 100)
	T.truthy(free)
	free, till = RollOut.permit(till, false, 40, 100 + RollOut.TIME - 0.1)
	T.truthy(free, "still rolling out")
	T.truthy(not RollOut.permit(till, false, 40, 100 + RollOut.TIME + 0.1), "not for ever")
	free, till = RollOut.permit(till, false, RollOut.SPEED - 1, 103)
	T.truthy(not free)
	T.truthy(not RollOut.permit(till, false, 40, 104), "once slowed down it is over")
end)

T.finish()
