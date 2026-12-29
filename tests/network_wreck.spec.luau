--!strict
-- What the machine of a driver may do with a wreck it moves.
local T = require("./support/T")
local WreckGuard = require("../src/network/WreckGuard")

local DT = 0.1
local EAST = vector.create(1, 0, 0)

T.test("a wreck that slides, is pushed or rolls down a slope passes, also in bursts", function()
	for _, speed in { 5, 15, 40 } do
		local guard = WreckGuard.new(vector.zero, speed)
		local position, v = EAST * 1.5, speed * 1.1 -- the client's copy stands elsewhere
		local shown = position
		for i = 1, 100 do
			v = math.max(0, v - 5 * DT)
			position += EAST * v * DT
			if i % 4 == 0 then
				shown = position
			end
			T.truthy(WreckGuard.step(guard, shown, v, 0, DT), `{speed} m/s, step {i}`)
		end
	end
	local guard = WreckGuard.new(vector.zero, 5)
	local at = vector.zero
	for i = 1, 60 do
		at += EAST * 12 * DT
		T.truthy(WreckGuard.step(guard, at, 12, 12, DT), `pushed, step {i}`)
	end
	guard, at = WreckGuard.new(vector.zero, 8), vector.zero
	local rolling = 8
	for i = 1, 200 do
		rolling = math.min(rolling + 1 * DT, 25)
		at += vector.create(1, -0.12, 0) * rolling * DT
		T.truthy(WreckGuard.step(guard, at, rolling, 0, DT), `rolls down 12 %, step {i}`)
	end
	guard, at = WreckGuard.new(vector.zero, 3), vector.zero
	local fall = 0
	for i = 1, 25 do
		fall += 9.81 * DT
		at -= vector.create(0, fall * DT, 0)
		T.truthy(WreckGuard.step(guard, at, fall, 0, DT), `falls, step {i}`)
	end
end)

T.test("a wreck hit by another wreck may leave with its speed, and two of them cannot speed up", function()
	local guard = WreckGuard.new(vector.zero, 0)
	for _ = 1, 100 do
		T.truthy(WreckGuard.step(guard, vector.zero, 0, 0, DT))
	end
	T.truthy(WreckGuard.step(guard, EAST * 1.8, 18, WreckGuard.passedOn(20), DT))
	local a, b = WreckGuard.new(vector.zero, 10), WreckGuard.new(vector.zero, 10)
	local limit = a.bound
	for _ = 1, 100 do
		WreckGuard.step(a, vector.zero, 0, WreckGuard.passedOn(b.bound), DT)
		WreckGuard.step(b, vector.zero, 0, WreckGuard.passedOn(a.bound), DT)
	end
	T.truthy(a.bound <= limit and b.bound <= limit)
end)

T.test("a wreck that jumps, is thrown or carried is noticed within half a second", function()
	local function steps(speed: number, claimed: number): number
		local guard = WreckGuard.new(vector.zero, 5)
		for i = 1, 50 do
			if not WreckGuard.step(guard, EAST * speed * DT * i, claimed, 0, DT) then
				return i
			end
		end
		return 99
	end
	T.truthy(steps(30, 30) <= 1, "thrown at 30 m/s")
	T.truthy(steps(30, 0) <= 5, `carried while it claims to stand: {steps(30, 0)}`)
	T.truthy(steps(1000, 0) <= 1, "teleported")
	T.truthy(steps(8, 8) < 99, "driven around without anybody pushing")
	for _, bad in { 0 / 0, math.huge } do
		T.equal(WreckGuard.step(WreckGuard.new(vector.zero, 5), vector.create(bad, 0, 0), 0, 0, DT), false)
		T.equal(WreckGuard.step(WreckGuard.new(vector.zero, 5), vector.zero, bad, 0, DT), false)
	end
end)

T.finish()
