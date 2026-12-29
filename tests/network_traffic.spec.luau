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

local EAST = vector.create(1, 0, 0)
local NORTH = vector.create(0, 0, -1)

local function body(position: vector, heading: number, speed: number): TrafficReport.Body
	return {
		shape = { position = position, heading = heading, halfWidth = 0.9, halfLength = 2.2 },
		velocity = Footprint.axes(heading) * speed,
	}
end

T.test("only a car that touches the vehicle where it can be may hit it", function()
	local report = { id = 1, position = HERE, heading = 0 }
	local west = -math.pi / 2 -- drives to +X
	local function ok(vehicle: TrafficReport.Body, car: TrafficReport.Body, others: { Footprint.Footprint }?): boolean
		return TrafficReport.isPlausible(report, vehicle, car, others or {})
	end
	T.equal(ok(body(HERE, 0, 0), body(HERE - NORTH * 6, 0, 10)), true, "from behind into a standing one")
	T.equal(ok(body(HERE, 0, 10), body(HERE + NORTH * 4.6, 0, 0)), true, "it drives into a standing car")
	T.equal(ok(body(HERE + NORTH * 7, 0, 14), body(HERE - EAST * 8, west, 20)), true, "it drove on meanwhile")
	T.equal(ok(body(HERE + EAST * 3, 0, 9), body(HERE + EAST * 1.7, 0.1, 14)), false, "beside its lane")
	T.equal(ok(body(HERE, 0, 12), body(HERE + EAST * 1.9, 0.15, 15)), true, "side by side")
	T.equal(ok(body(HERE, 0, 0), body(HERE - EAST * 25, west, 30)), false, "still too far to be there")
	T.equal(ok(body(HERE, 0, 0), body(HERE - EAST * 14, west, 30)), true, "a fast car")
	-- What a manipulated client would like
	T.equal(ok(body(HERE, 0, 10), body(HERE + EAST * 3.5, 0, 0)), false, "it only passes by")
	T.equal(ok(body(HERE, 0, 0), body(HERE + EAST * 1.8, 0, 0)), false, "nothing moves")
	T.equal(ok(body(HERE + NORTH * 8, 0, 0), body(HERE - NORTH * 5, 0, 10)), false, "a parked one did not move")
	T.equal(ok(body(HERE, 1.2, 0), body(HERE - NORTH * 6, 0, 10)), false, "turned across")
	T.equal(ok(body(HERE + vector.create(0, 6, 0), 0, 5), body(HERE - NORTH * 6, 0, 10)), false, "on the bridge above")
	local victim = body(HERE + NORTH * 2 + EAST, 0, 0).shape
	T.equal(ok(body(HERE, 0, 0), body(HERE - NORTH * 6, 0, 10), { victim }), false, "somebody else stands there")
	victim.position = HERE + NORTH * 6
	T.equal(ok(body(HERE, 0, 0), body(HERE - NORTH * 6, 0, 10), { victim }), true, "somebody else is close")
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
