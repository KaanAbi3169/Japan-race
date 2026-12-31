--!strict
-- Angles of the cockpit, calculated by hand, and the tables of the seven delivered cars.
local Cockpit = require("../src/roblox/Cockpit")
local T = require("./support/T")

local function entry(source: string, stop: number, zero: number, full: number): Cockpit.Entry
	return { part = source, source = source, axis = { 0, 0, 1 }, rest = 0, stop = stop, zero = zero, full = full }
end

local SWEEP = -4.7124 -- 270 degrees clockwise
local TABLE = {
	entry("rpm", SWEEP, 0, 8000),
	entry("speed", SWEEP, 0, 300),
	entry("brake", 0.17, 0, 1),
	entry("coolant", SWEEP, 40, 120),
	entry("steer", -1, 0, 1),
}

local function values(rpm: number, speed: number, brake: number, coolant: number, steer: number): Cockpit.Values
	return Cockpit.values({
		rpm = rpm,
		speed = speed,
		boost = 0,
		engineTemperature = coolant,
		throttle = 0,
		brake = brake,
		steerAngle = steer,
	}, 0)
end

local function shown(v: Cockpit.Values?): { number }
	local cockpit = Cockpit.new(TABLE)
	cockpit:step(v, 1 / 60)
	return cockpit.angles
end

T.test("idle: 1000 of 8000 rpm is an eighth of 270 degrees, everything else at its zero", function()
	local a = shown(values(1000, 0, 0, 40, 0))
	T.near(a[1], -0.58905, 1e-5)
	T.near(a[2], 0, 1e-9)
	T.near(a[3], 0, 1e-9)
	T.near(a[4], 0, 1e-9)
	T.near(a[5], 0, 1e-9)
end)

T.test("red line, 100 km/h, half brake, 80 degrees", function()
	local a = shown(values(7200, -100 / 3.6, 0.5, 80, 0))
	T.near(a[1], -4.24116, 1e-5) -- 0.9 of the sweep
	T.near(a[2], -1.5708, 1e-5) -- a third, also backwards
	T.near(a[3], 0.085, 1e-9)
	T.near(a[4], -2.3562, 1e-5) -- half of 40 to 120
end)

T.test("full lock: 38 degrees at the wheels are 456 at the steering wheel, right = clockwise", function()
	T.near(shown(values(0, 0, 0, 0, math.rad(38)))[5], -math.rad(456), 1e-9)
	T.near(shown(values(0, 0, 0, 0, -math.rad(38)))[5], math.rad(456), 1e-9)
end)

T.test("needles stop at both ends of their scale", function()
	local a = shown(values(12000, 500 / 3.6, 2, 20, 0))
	T.near(a[1], SWEEP, 1e-9)
	T.near(a[2], SWEEP, 1e-9)
	T.near(a[3], 0.17, 1e-9)
	T.near(a[4], 0, 1e-9)
end)

T.test("damping does not depend on the frame rate; the steering wheel is not damped", function()
	local ends = {}
	for _, rate in { 30, 144 } do
		local cockpit = Cockpit.new(TABLE)
		cockpit:step(values(0, 0, 0, 40, 0), 1 / rate)
		for _ = 1, rate // 6 do
			cockpit:step(values(8000, 0, 0, 40, 0.1), 1 / rate)
		end
		T.near(cockpit.angles[5], -1.2, 1e-9)
		table.insert(ends, cockpit.angles[1] / SWEEP)
	end
	T.near(ends[1], 1 - math.exp(-Cockpit.RATE * 5 / 30), 1e-9)
	T.near(ends[2], 1 - math.exp(-Cockpit.RATE * 24 / 144), 1e-9)
end)

T.test("respawn and leaving the view: no sweep", function()
	local cockpit = Cockpit.new(TABLE)
	cockpit:step(values(1000, 0, 0, 80, 0), 1 / 60)
	cockpit:reset()
	cockpit:step(values(8000, 0, 0, 80, 0), 1 / 60)
	T.near(cockpit.angles[1], SWEEP, 1e-9)
	T.truthy(cockpit:step(nil, 1 / 60), "goes to rest")
	for _, angle in cockpit.angles do
		T.equal(angle, 0)
	end
	T.truthy(not cockpit:step(nil, 1 / 60), "nothing left to do")
	cockpit:step(values(4000, 0, 0, 80, 0), 1 / 60)
	T.near(cockpit.angles[1], SWEEP / 2, 1e-9)
end)

T.test("a car without a table has nothing that moves", function()
	local cockpit = Cockpit.new({})
	T.truthy(not cockpit:step(values(4000, 10, 1, 90, 1), 1 / 60))
	T.equal(#cockpit.angles, 0)
end)

local PerformanceData = require("../src/vehicles/PerformanceData")

-- Untyped: generated modules.
local load = require :: any
local EXPECTED: { [string]: string } = {
	kobune_hiyori_1600 = "rpm speed",
	kobune_tomari = "speed",
	tsurugane_yoiyami_rs = "boost rpm speed",
	ridgemark_saltpan_70 = "coolant rpm speed",
	veltrani_falcetta = "coolant rpm speed",
	shiranami_isoshigi = "",
	kaltenrode_markgraf_v8 = "",
}
for id, dials in EXPECTED do
	T.test(`{id}: every row moves a part, the scales fit the car`, function()
		local manifest = load("../src/roblox/meshes/" .. id)
		local spec = load("../src/vehicles/catalog/" .. id)
		local parts: { [string]: boolean }, found: { string }, seen: { [string]: boolean } = {}, {}, {}
		for _, part in manifest.parts do
			parts[part.name] = true
		end
		for _, row in manifest.cockpit do
			T.truthy(parts[row.part], row.part)
			seen[row.source] = true
			if row.source == "speed" then
				local top = (PerformanceData :: any)[id].result.topSpeed * 3.6
				T.truthy(row.full > top, "speedometer ends below the top speed")
			end
			if row.source == "rpm" then
				T.truthy(row.full >= spec.engine.limiterRpm, "rev counter ends below the limiter")
			elseif row.source == "boost" then
				T.truthy(row.full > spec.engine.maxBoost, "boost gauge too short")
			end
		end
		for _, source in { "boost", "coolant", "rpm", "speed" } do
			if seen[source] then
				table.insert(found, source)
			end
		end
		T.equal(table.concat(found, " "), dials)
		for _, source in { "steer", "throttle", "brake", "clutch" } do
			T.truthy(seen[source], source)
		end
	end)
end

T.finish()
