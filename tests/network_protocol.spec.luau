--!strict
local DriverState = require("../src/network/DriverState")
local ImpactReport = require("../src/network/ImpactReport")
local Protocol = require("../src/network/Protocol")
local RateLimiter = require("../src/network/RateLimiter")
local T = require("./support/T")

T.test("driver state survives the wire within quantisation", function()
	local payload = DriverState.encode({
		sequence = 65537,
		steer = -0.5,
		throttle = 1,
		brake = 0.25,
		gear = -1,
		rpm = 7123.4,
		engineTemperature = 92.4,
		handbrake = true,
		lights = false,
	})
	T.equal(buffer.len(payload), 10)

	local s = DriverState.decode(payload)
	assert(s)
	T.equal(s.sequence, 1)
	T.near(s.steer, -0.5, 1 / 127)
	T.equal(s.throttle, 1)
	T.near(s.brake, 0.25, 1 / 255)
	T.equal(s.gear, -1)
	T.equal(s.rpm, 7123)
	T.equal(s.engineTemperature, 92)
	T.equal(s.handbrake, true)
	T.equal(s.lights, false)
end)

T.test("hostile values are clamped on encode and rejected on decode", function()
	local s = DriverState.decode(DriverState.encode({
		sequence = 0,
		steer = 0 / 0,
		throttle = 9,
		brake = -4,
		gear = 99,
		rpm = math.huge,
		engineTemperature = -40,
		handbrake = false,
		lights = true,
	}))
	assert(s)
	T.equal(s.steer, 0)
	T.equal(s.throttle, 1)
	T.equal(s.brake, 0)
	T.equal(s.gear, 12)
	for _, junk in { nil :: any, 5, "123456789", {}, buffer.create(9), buffer.create(4000) } do
		T.equal(DriverState.decode(junk), nil)
	end
	local bad = buffer.create(10)
	buffer.writei8(bad, 5, 100)
	T.equal(DriverState.decode(bad), nil, "gear out of range")
end)

T.test("sequence comparison wraps", function()
	T.truthy(DriverState.isNewer(5, 4))
	T.truthy(DriverState.isNewer(1, 65535))
	T.truthy(not DriverState.isNewer(65535, 1))
	T.truthy(not DriverState.isNewer(7, 7))
end)

T.test("reset requests are validated", function()
	local r = Protocol.parseReset("station", 3, 5)
	assert(r)
	T.equal(r.station, 3)
	T.truthy(Protocol.parseReset("upright", nil, 5))
	for _, station in { 0, 6, 1.5, 0 / 0, math.huge, "1" :: any, {} } do
		T.equal(Protocol.parseReset("station", station, 5), nil)
	end
	T.equal(Protocol.parseReset({}, 1, 5), nil)
end)

T.test("rate limiter allows the burst, then the steady rate", function()
	local l = RateLimiter.new(10, 5, 0)
	local passed = 0
	for _ = 1, 100 do
		passed += if RateLimiter.allow(l, 0) then 1 else 0
	end
	T.equal(passed, 5)
	passed = 0
	for i = 1, 1000 do -- 100 requests per second for 10 s
		passed += if RateLimiter.allow(l, i / 100) then 1 else 0
	end
	T.between(passed, 99, 101)
	T.equal(l.rejected, 1100 - 5 - passed)
	T.equal(RateLimiter.allow(l, -5), false, "a clock running backwards creates no tokens")
end)

local half, center = vector.create(0.9, 0.6, 2.2), vector.zero

T.test("impact claims survive the wire, junk and foreign positions are rejected", function()
	local c = ImpactReport.decode(ImpactReport.encode({
		position = vector.create(0.4, -0.1, -2.2),
		normal = vector.create(0, 0, 1),
		relativeVelocity = vector.create(3, 0, -14),
	}))
	assert(c)
	T.near(c.position.z, -2.2, 1e-3)
	T.near(c.relativeVelocity.z, -14, 0.01)
	T.truthy(ImpactReport.onBody(c, half, center))
	T.equal(ImpactReport.decode(buffer.create(18)), nil, "zero normal")
	T.equal(ImpactReport.decode("x" :: any), nil)
	c.position = vector.create(0, 0, -9)
	T.truthy(not ImpactReport.onBody(c, half, center))
end)

T.test("claimed speed is limited to what the server saw of both cars", function()
	local claim =
		{ position = vector.zero, normal = vector.create(0, 0, 1), relativeVelocity = vector.create(0, 0, -200) }
	-- a parked car (0 m/s) rammed at 20 m/s
	T.near(vector.magnitude(ImpactReport.limitSpeed(claim, 0 + 20).relativeVelocity), 23, 1e-3)
end)

local DT = 1 / 20
local FORWARD, BACK = vector.create(0, 0, -1), vector.create(0, 0, 1)

-- Speeds are along FORWARD. Returns the sum of inferred collisions and the last push direction.
local function observe(
	speed: (number) -> number,
	seconds: number,
	each: ((ImpactReport.SpeedWatch, number) -> ())?,
	frozen: ((number) -> boolean)?
): (number, vector?)
	local watch = ImpactReport.newWatch()
	local total, direction = 0, nil :: vector?
	for i = 0, seconds / DT do
		local t = i * DT
		if each then
			each(watch, t)
		end
		local loss, push = ImpactReport.watch(watch, FORWARD * speed(t), DT, frozen ~= nil and frozen(t))
		total += loss or 0
		direction = push or direction
	end
	return total, direction
end

local function crash(t: number): number
	return if t < 1 then 20 else 0
end

T.test("speed watch: braking is explained, a hidden crash is not", function()
	T.equal(
		observe(function(t)
			return math.max(0, 50 - 11 * t)
		end, 6),
		0
	)
	T.near(observe(crash, 3), 20, 1.5)
end)

T.test("speed watch: an applied crash is not counted twice, whichever arrives first", function()
	for _, reportAt in { 0.8, 1, 1.3 } do
		local reported = false
		local hidden = observe(crash, 4, function(watch, t)
			if t >= reportAt and not reported then
				reported = true
				ImpactReport.explain(watch, 19, BACK)
			end
		end)
		T.equal(hidden, 0, `report at {reportAt} s`)
	end
end)

T.test("attack: many small impacts explain no more than one", function()
	local hidden = observe(
		function(t)
			return if t < 1 then 50 else 0
		end,
		3,
		function(watch, t)
			if t < 1 then
				ImpactReport.explain(watch, 7, BACK)
			end
		end
	)
	T.truthy(hidden > 35, tostring(hidden))
	-- The stream goes on while the server waits for an explanation.
	hidden = observe(
		function(t)
			return if t < 1 then 25 else 0
		end,
		3,
		function(watch)
			ImpactReport.explain(watch, 5, BACK)
		end
	)
	T.near(hidden, math.sqrt(25 ^ 2 - 5 ^ 2), 1.5)
end)

T.test("honest: two crashes in a row, both reported", function()
	local hidden = observe(
		function(t)
			return if t < 1 then 40 elseif t < 1.6 then 20 else 0
		end,
		4,
		function(watch, t)
			if math.abs(t - 1.1) < 0.01 or math.abs(t - 1.7) < 0.01 then
				ImpactReport.explain(watch, 20, BACK)
			end
		end
	)
	T.equal(hidden, 0)
end)

T.test("attack: an impact from another direction does not explain a crash", function()
	for _, normal in { FORWARD, vector.create(0, 1, 0), vector.create(1, 0, 0) } do
		local hidden = observe(crash, 3, function(watch, t)
			if t < 1 then
				ImpactReport.explain(watch, 43, normal)
			end
		end)
		T.near(hidden, 20, 1.5)
	end
end)

T.test("a car that bounced back still counts as hit from the front", function()
	local hidden, push = observe(function(t)
		return if t < 1 then 20 else math.min(0, -6 + 4 * (t - 1))
	end, 3)
	T.truthy(hidden > 12)
	assert(push)
	T.truthy(vector.dot(push, BACK) > 0.9)
end)

T.test("honest: a connection that stalls while braking creates no crash", function()
	for _, freeze in { 0.3, 0.6, 1, 1.4 } do
		local function stalled(t: number): boolean
			return t > 1 and t < 1 + freeze
		end
		local hidden = observe(function(t)
			local seen = if stalled(t) then 1 else t
			return math.max(0, 60 - 11 * seen)
		end, 6, nil, stalled)
		T.equal(hidden, 0, `freeze {freeze} s`)
	end
end)

T.test("honest: a report that arrives after the crash was inferred is recognised", function()
	local checked = false
	observe(crash, 3, function(watch, t)
		if t > 1.6 and t < 2 then
			checked = true
			T.truthy(ImpactReport.isLate(watch, 20))
			T.truthy(not ImpactReport.isLate(watch, 35), "a stronger one is new")
		elseif t > 2.95 or t < 1 then
			T.truthy(not ImpactReport.isLate(watch, 20))
		end
	end)
	T.truthy(checked)
end)

T.test("a reset cannot delete a crash that is still being examined", function()
	local watch = ImpactReport.newWatch()
	for _ = 1, 10 do
		ImpactReport.watch(watch, FORWARD * 30, DT)
	end
	ImpactReport.watch(watch, vector.zero, DT)
	local loss, push = ImpactReport.settle(watch, vector.zero)
	T.near(loss, 29, 1.5)
	T.near(vector.dot(push, BACK), 1, 1e-6)
	T.truthy(ImpactReport.isLate(watch, 28), "its report comes too late and must not count again")
end)

T.finish()
