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
	T.truthy(ImpactReport.bound(c, half, center, 20))
	T.equal(ImpactReport.decode(buffer.create(18)), nil, "zero normal")
	T.equal(ImpactReport.decode("x" :: any), nil)
	c.position = vector.create(0, 0, -9)
	T.equal(ImpactReport.bound(c, half, center, 20), nil)
end)

T.test("claimed speed is limited to what the server saw", function()
	local c = ImpactReport.bound(
		{ position = vector.zero, normal = vector.create(0, 0, 1), relativeVelocity = vector.create(0, 0, -200) },
		half,
		center,
		20
	)
	assert(c)
	T.near(vector.magnitude(c.relativeVelocity), 23, 1e-3)
end)

local function observe(watch: ImpactReport.SpeedWatch, speeds: (number) -> number, seconds: number): number
	local total = 0
	for i = 0, seconds * 20 do
		total += ImpactReport.watch(watch, speeds(i / 20), 1 / 20) or 0
	end
	return total
end

T.test("speed watch: braking is explained, a hidden crash is not", function()
	local function braking(t: number): number
		return math.max(0, 50 - 11 * t)
	end
	T.equal(observe(ImpactReport.newWatch(), braking, 6), 0)
	local function crash(t: number): number
		return if t < 1 then 20 else 0
	end
	T.near(observe(ImpactReport.newWatch(), crash, 3), 20, 1.5)
end)

T.test("speed watch: a reported crash is not counted twice, whichever arrives first", function()
	local claim =
		{ position = vector.zero, normal = vector.create(0, 0, 1), relativeVelocity = vector.create(0, 0, -19) }
	for _, reportAt in { 0.8, 1.2 } do
		local watch = ImpactReport.newWatch()
		local hidden, reported = 0, false
		for i = 0, 80 do
			local t = i / 20
			if t >= reportAt and not reported then
				reported = true
				ImpactReport.explain(watch, claim)
			end
			hidden += ImpactReport.watch(watch, if t < 1 then 20 else 0, 1 / 20) or 0
		end
		T.equal(hidden, 0, `report at {reportAt} s`)
	end
end)

T.finish()
