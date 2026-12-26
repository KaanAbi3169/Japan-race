--!strict
local T = require("./support/T")
local Surfaces = require("../src/physics/Surfaces")
local Tire = require("../src/physics/Tire")
local Vehicle = require("../src/physics/Vehicle")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local tire = spec.frontTire
local env = Vehicle.defaultEnvironment()
local asphalt = Surfaces.asphalt

local function settle(vLong: number, vLat: number, omega: number, load: number, camber: number?): Tire.Result
	local state = Tire.newState(tire.optimalTemperature)
	local out: Tire.Result = { forceLong = 0, forceLat = 0, slidePower = 0, saturation = 0 }
	local grip = Tire.gripFactor(tire, state, asphalt, load, 1, 0, vLong)
	for _ = 1, 4000 do
		Tire.step(tire, state, asphalt, grip, load, vLong, vLat, omega, camber or 0, 1 / 960, out)
	end
	return out
end

T.test("curve: zero at zero, exactly 1 at the peak, tends to the slide ratio", function()
	for _, slide in { 0.6, 0.8, 0.95 } do
		T.near(Tire.curve(0, slide), 0, 1e-9)
		T.near(Tire.curve(1, slide), 1, 1e-6)
		T.truthy(Tire.curve(0.98, slide) < 1 and Tire.curve(1.05, slide) < 1, "rho = 1 must be the maximum")
		T.near(Tire.curve(1e6, slide), slide, 1e-3)
	end
end)

T.test("free rolling produces no force", function()
	local r = settle(20, 0, 20 / tire.radius, 3300)
	T.near(r.forceLong, 0, 1)
	T.near(r.forceLat, 0, 1)
end)

T.test("force opposes slip in all four directions", function()
	local v = 20
	local free = v / tire.radius
	T.truthy(settle(v, 0, free * 1.05, 3300).forceLong > 500, "driving")
	T.truthy(settle(v, 0, free * 0.95, 3300).forceLong < -500, "braking")
	T.truthy(settle(v, 1, free, 3300).forceLat < -500, "sliding right -> force left")
	T.truthy(settle(v, -1, free, 3300).forceLat > 500, "sliding left -> force right")
end)

T.test("left/right and combined-slip symmetry", function()
	local free = 20 / tire.radius
	local a, b = settle(20, 1.5, free * 1.04, 3300), settle(20, -1.5, free * 1.04, 3300)
	T.near(a.forceLong, b.forceLong, 0.5)
	T.near(a.forceLat, -b.forceLat, 0.5)
end)

T.test("peak force at nominal load, optimal temperature equals mu*Fz", function()
	local load = tire.nominalLoad
	local best = 0
	for i = 1, 60 do
		-- slip = (wR - v)/wR for a driven wheel
		local slip = i * 0.005
		best = math.max(best, settle(20, 0, 20 / (1 - slip) / tire.radius, load).forceLong)
	end
	T.near(best / load, tire.peakMuLong, 0.01)
end)

T.test("combined force never leaves the friction ellipse", function()
	local load = 3300
	for i = 0, 12 do
		for j = 0, 12 do
			local r = settle(15, j * 0.5, 15 / tire.radius * (0.4 + i * 0.1), load)
			local e = (r.forceLong / (tire.peakMuLong * load)) ^ 2 + (r.forceLat / (tire.peakMuLat * load)) ^ 2
			T.truthy(e <= 1.0001, `ellipse violated: {e}`)
		end
	end
end)

T.test("braking consumes cornering force", function()
	local free = 20 / tire.radius
	local pure = math.abs(settle(20, 2, free, 3300).forceLat)
	local combined = math.abs(settle(20, 2, free * 0.88, 3300).forceLat)
	T.truthy(combined < pure * 0.9, `{combined} vs {pure}`)
end)

T.test("locked wheel: friction exactly opposes the sliding velocity", function()
	local r = settle(10, 10, 0, 3300)
	T.near(math.abs(r.forceLat / r.forceLong), tire.peakMuLat / tire.peakMuLong, 0.05)
	T.truthy(r.forceLong < 0 and r.forceLat < 0)
	-- dissipated power = F . v
	T.near(r.slidePower, -(r.forceLong * 10 + r.forceLat * 10), 20)
end)

T.test("load sensitivity: doubling the load gives less than double force", function()
	local state = Tire.newState(80)
	local one = Tire.gripFactor(tire, state, asphalt, 3300, 1, 0, 20)
	local two = Tire.gripFactor(tire, state, asphalt, 6600, 1, 0, 20)
	T.near(two / one, 1 - tire.loadSensitivity, 1e-6)
end)

T.test("grip ordering of surfaces and conditions", function()
	local state = Tire.newState(80)
	local function g(surface: any, water: number, speed: number, inflation: number?): number
		return Tire.gripFactor(tire, state, surface, 3300, inflation or 1, water, speed)
	end
	T.truthy(g(asphalt, 0, 20) > g(asphalt, 1, 20), "wet < dry")
	T.truthy(g(asphalt, 3, 20) > g(asphalt, 3, 45) * 1.5, "hydroplaning at speed")
	T.near(g(asphalt, 0, 20), g(asphalt, 0, 60), 1e-9, "no speed effect when dry")
	T.truthy(g(Surfaces.gravel, 0, 20) > g(Surfaces.snow, 0, 20))
	T.truthy(g(Surfaces.snow, 0, 20) > g(Surfaces.ice, 0, 20))
	T.truthy(g(asphalt, 0, 20, 0) < 0.6 * g(asphalt, 0, 20), "flat tire")
	local cold, hot = Tire.newState(0), Tire.newState(200)
	T.truthy(Tire.gripFactor(tire, cold, asphalt, 3300, 1, 0, 20) < 0.95)
	T.truthy(Tire.gripFactor(tire, hot, asphalt, 3300, 1, 0, 20) < 0.85)
end)

T.test("thermal: sliding heats, resting cools to ambient, wear only grows", function()
	local state = Tire.newState(20)
	for _ = 1, 240 * 5 do
		Tire.updateThermal(tire, state, 30000, 3300, 15, env, 1 / 240)
	end
	T.between(state.surfaceTemperature, 45, 220, "5 s of 30 kW")
	T.truthy(state.wear > 0)
	local wear = state.wear
	for _ = 1, 60 * 3600 do
		Tire.updateThermal(tire, state, 0, 3300, 0, env, 1 / 60)
	end
	T.between(state.surfaceTemperature, 19, 30, "back near ambient after an hour")
	T.equal(state.wear, wear)
end)

T.finish()
