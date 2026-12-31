--!strict
-- Contacts between cars nobody reports about: shapes that are close and a leap of a velocity.
local Footprint = require("../src/shared/Footprint")
local T = require("./support/T")
local TouchWatch = require("../src/network/TouchWatch")

local NORTH = vector.create(0, 0, -1)

local function shape(x: number, z: number, heading: number?): Footprint.Footprint
	return { position = vector.create(x, 0, z), heading = heading or 0, halfWidth = 0.9, halfLength = 2.2 }
end

-- Notes a velocity towards the north for each step of 0.1 s
local function drive(watch: TouchWatch.Watch, id: number, speeds: { number })
	for i, speed in speeds do
		TouchWatch.note(watch, id, i / 10, NORTH * speed)
	end
end

T.test("the velocity before the leap, not the one after and not the fastest", function()
	local watch = TouchWatch.new()
	drive(watch, 1, { 20, 19, 18, 6, 5 })
	local velocity, leapt = TouchWatch.before(watch, 1, NORTH)
	T.truthy(leapt)
	T.near(vector.dot(velocity, NORTH), 18, 1e-6)
	-- Hard braking: 13 m/s2
	drive(watch, 2, { 20, 18.7, 17.4, 16.1, 14.8 })
	velocity, leapt = TouchWatch.before(watch, 2, NORTH)
	T.truthy(not leapt)
	T.near(vector.dot(velocity, NORTH), 14.8, 1e-5)
	-- A leap across the line says nothing about it
	drive(watch, 3, { 20, 20 })
	TouchWatch.note(watch, 3, 0.3, NORTH * 20 + vector.create(8, 0, 0))
	T.truthy(not select(2, TouchWatch.before(watch, 3, NORTH)))
	T.equal(select(2, TouchWatch.before(watch, 99, NORTH)), false)
end)

T.test("old samples and moved cars are forgotten", function()
	local watch = TouchWatch.new()
	drive(watch, 1, { 20, 2, 2, 2, 2, 2, 2, 2, 2, 2 })
	T.truthy(not select(2, TouchWatch.before(watch, 1, NORTH)), "that was 0.8 s ago")
	drive(watch, 2, { 20, 2 })
	TouchWatch.forget(watch, 2)
	TouchWatch.note(watch, 2, 0.3, vector.zero)
	T.truthy(not select(2, TouchWatch.before(watch, 2, NORTH)))
	TouchWatch.sweep(watch, 9)
	T.equal(next(watch.samples), nil)
end)

T.test("the normal is the side that was hit, not the line between the middles", function()
	-- Beside each other and 3 m apart lengthwise: they scrape along
	local side = TouchWatch.normal(shape(0, 0), shape(1.75, -3))
	T.near(side.x, 1, 1e-6)
	T.near(side.z, 0, 1e-6)
	-- One behind the other with an offset
	local front = TouchWatch.normal(shape(0, 0), shape(0.8, -4.3))
	T.near(front.z, -1, 1e-6)
	-- And the other way round
	T.near(TouchWatch.normal(shape(0.8, -4.3), shape(0, 0)).z, 1, 1e-6)
end)

T.test("a touch needs both, closeness and a leap, and is told once", function()
	local watch = TouchWatch.new()
	drive(watch, 1, { 15, 15, 8 })
	drive(watch, 2, { 5, 5, 11 })
	local a, b = { id = 1, shape = shape(0, 0) }, { id = 2, shape = shape(0, -4.8) }
	local touch = assert(TouchWatch.touch(watch, a, b, 0.3))
	T.near(vector.dot(touch.own, NORTH), 15, 1e-6)
	T.near(vector.dot(touch.other, NORTH), 5, 1e-6)
	T.near(touch.toward.z, -1, 1e-6)
	T.equal(TouchWatch.touch(watch, a, b, 0.4), nil, "the same one again")
	T.truthy(TouchWatch.touch(watch, a, b, 1.5), "a second later it is another one")
	T.equal(TouchWatch.touch(watch, a, { id = 3, shape = shape(0, -9) }, 0.3), nil, "too far away")
	local above = shape(0, -4.8)
	above.position += vector.create(0, 5, 0)
	T.equal(TouchWatch.touch(watch, a, { id = 4, shape = above }, 0.3), nil, "on the bridge")
	-- Bumper to bumper at the lights
	local calm = TouchWatch.new()
	drive(calm, 1, { 0, 0 })
	drive(calm, 2, { 0, 0 })
	T.equal(TouchWatch.touch(calm, a, b, 0.2), nil)
end)

T.test("who pushes whom, and what a push explains", function()
	local rear, front = shape(0, 0), shape(0, -4.6)
	T.truthy(TouchWatch.pushes(rear, NORTH * 8, front, NORTH * 8), "steady, without a leap")
	T.truthy(not TouchWatch.pushes(front, NORTH * 8, rear, NORTH * 8), "the one in front pushes nobody")
	T.truthy(not TouchWatch.pushes(rear, NORTH * 8, front, NORTH * 12), "who drives away is not pushed")
	T.truthy(not TouchWatch.pushes(rear, NORTH * 0.5, front, vector.zero), "leaning at the lights")
	T.truthy(not TouchWatch.pushes(rear, NORTH * 8, shape(0, -6), NORTH * 8), "a gap between them")
	local watch = TouchWatch.new()
	T.equal(TouchWatch.shoved(watch, 1, 0, 9), nil)
	TouchWatch.shove(watch, 1, 0, 8, 2)
	T.equal(TouchWatch.shoved(watch, 1, 1, 20), 8, "his own engine is not the push")
	T.equal(TouchWatch.shoved(watch, 1, 2.1, 8), nil, "it ends")
	-- A blow: he takes up the speed in a moment
	TouchWatch.shove(watch, 1, 10, 0, 6)
	T.equal(TouchWatch.shoved(watch, 1, 10.1, 12), 12)
	T.equal(TouchWatch.shoved(watch, 1, 12, 25), 12)
	local chain = TouchWatch.new()
	local excused = 0
	for i = 0, 599 do
		if i % 50 == 0 then
			TouchWatch.strike(chain, 1, i / 10, 6, 6)
		end
		excused += if TouchWatch.shoved(chain, 1, i / 10, 10) then 1 else 0
		TouchWatch.sweep(chain, i / 10)
	end
	T.between(excused, 200, 310, "half of the time at most")
	-- A slower push after it does not keep the speed of the blow for ever
	TouchWatch.shove(watch, 1, 15, 3, 2)
	T.near(TouchWatch.shoved(watch, 1, 15.5, 3) or -1, 3, 1e-6)
	TouchWatch.forget(watch, 1)
	T.equal(TouchWatch.shoved(watch, 1, 15.5, 3), nil)
end)

T.finish()
