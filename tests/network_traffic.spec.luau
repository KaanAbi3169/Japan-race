--!strict
-- Reports of drivers who touched a traffic vehicle, and the rectangles that decide about contact.
local Footprint = require("../src/shared/Footprint")
local T = require("./support/T")
local TrafficReport = require("../src/network/TrafficReport")

local HERE = vector.create(100, 5, -40)

T.test("a report survives the wire, anything else is refused", function()
	local got = assert(TrafficReport.decode(TrafficReport.encode({ id = 200, position = HERE, heading = -1.5 })))
	T.equal(got.id, 200)
	T.near(vector.magnitude(got.position - HERE), 0, 1e-4)
	T.near(got.heading, -1.5, 1e-6)
	for _, wrong in { 5, "x", {}, buffer.create(0), buffer.create(16), buffer.create(18) } :: { any } do
		T.equal(TrafficReport.decode(wrong), nil)
	end
	T.equal(TrafficReport.decode(nil), nil)
	for _, bad in { 0 / 0, math.huge, 1e6 } do
		T.equal(
			TrafficReport.decode(TrafficReport.encode({ id = 1, position = vector.create(bad, 0, 0), heading = 0 })),
			nil
		)
		T.equal(TrafficReport.decode(TrafficReport.encode({ id = 1, position = HERE, heading = bad })), nil)
	end
end)

T.test("only a car that can have been there may hit a vehicle", function()
	local report = { id = 1, position = HERE, heading = 0 }
	local function ok(vehicle: vector, speed: number, car: vector, carSpeed: number): boolean
		return TrafficReport.isPlausible(report, vehicle, speed, 4.6, car, carSpeed)
	end
	local east = vector.create(1, 0, 0)
	T.equal(ok(HERE, 0, HERE + east * 4, 0), true)
	T.equal(ok(HERE + east * 8, 14, HERE + east * 4, 0), true, "it drove on meanwhile")
	T.equal(ok(HERE + east * 8, 0, HERE + east * 4, 0), false, "a parked one did not")
	T.equal(ok(HERE, 0, HERE + east * 20, 30), true, "a fast car")
	T.equal(ok(HERE, 0, HERE + east * 20, 0), false, "a car far away")
	T.equal(ok(HERE, 0, HERE + east * 300, 80), false)
end)

T.test("rectangles touch exactly when they overlap", function()
	local function box(x: number, z: number, heading: number): Footprint.Footprint
		return { position = vector.create(x, 0, z), heading = heading, halfWidth = 1, halfLength = 2 }
	end
	T.equal(Footprint.touching(box(0, 0, 0), box(1.9, 0, 0), 0), true)
	T.equal(Footprint.touching(box(0, 0, 0), box(2.1, 0, 0), 0), false)
	T.equal(Footprint.touching(box(0, 0, 0), box(2.1, 0, 0), 0.1), true, "margin")
	T.equal(Footprint.touching(box(0, 0, 0), box(2.9, 0, math.pi / 2), 0), true, "crosswise it is longer")
	T.equal(Footprint.touching(box(0, 0, 0), box(0, 3.9, 0), 0), true)
	T.equal(Footprint.touching(box(0, 0, 0), box(0, 4.1, 0), 0), false)
	-- Corners that only an axis of the turned box separates
	T.equal(Footprint.touching(box(0, 0, 0), box(2.6, 3.1, math.pi / 4), 0), true)
	T.equal(Footprint.touching(box(0, 0, 0), box(2.6, 3.1, -math.pi / 4), 0), false)
end)

T.test("forward and right follow the heading of the game", function()
	local forward, right = Footprint.axes(math.pi / 2)
	T.near(vector.magnitude(forward - vector.create(-1, 0, 0)), 0, 1e-6, "left of north is west")
	T.near(vector.magnitude(right - vector.create(0, 0, -1)), 0, 1e-6)
end)

T.finish()
