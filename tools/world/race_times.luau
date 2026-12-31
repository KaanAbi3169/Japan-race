--!strict
--[[
	Reference times for the races of the first district, for src/race/Events.luau: a point mass with the acceleration,
	grip and braking of every catalogue car (from the full simulation) drives the route as fast as those allow, then 12 %
	are added for a human on narrow roads. Prints one line per route and the time for each rating.
	Usage: luau -O2 --codegen tools/world/race_times.luau
]]
local FirstDistrict = require("../../src/world/roads/FirstDistrict")
local Performance = require("../../src/vehicles/Performance")
local ProvingGround = require("../../src/vehicles/ProvingGround")
local RoadNetwork = require("../../src/world/roads/RoadNetwork")
local Routes = require("../../src/world/roads/Routes")

local HUMAN = 1.12
local WET = 0.75 -- grip on a soaked road: 100 km/h to 0 in 52 m instead of 39 m, tests/world_weather.spec.luau
local LIMIT = 1.25 -- of the width used to widen corners: radius a driver gains over the lane centre
local RATINGS = { "E", "D", "C", "B", "A", "S", "X" }
local CENTRE = { 250, 350, 450, 550, 650, 750, 850 } -- performance index in the middle of each rating

type Car = { index: number, grip: number, brake: number, top: number, accel: { number } } -- accel per m/s

local cars: { Car } = {}
for _, spec in
	{
		require("../../src/vehicles/catalog/kobune_tomari") :: any,
		require("../../src/vehicles/catalog/kobune_hiyori_1600") :: any,
		require("../../src/vehicles/catalog/shiranami_isoshigi") :: any,
		require("../../src/vehicles/catalog/ridgemark_saltpan_70") :: any,
		require("../../src/vehicles/catalog/tsurugane_yoiyami_rs") :: any,
		require("../../src/vehicles/catalog/kaltenrode_markgraf_v8") :: any,
		require("../../src/vehicles/catalog/veltrani_falcetta") :: any,
	}
do
	local result = Performance.measure(spec)
	local accel: { number } = {}
	local world = ProvingGround.new(spec)
	ProvingGround.run(world, 1)
	world.controls.throttle = 1
	local lastSpeed, lastTime = 0, world.time
	ProvingGround.run(world, 60, function(w)
		local v = ProvingGround.speed(w)
		while v >= lastSpeed + 1 do
			accel[lastSpeed + 1] = 1 / math.max(w.time - lastTime, 1e-3)
			lastSpeed += 1
			lastTime = w.time
		end
		return nil
	end)
	-- Speeds passed within one step share its time
	for i = 2, #accel do
		accel[i] = math.min(accel[i], 12)
	end
	accel[1] = math.min(accel[1] or 3, 12)
	table.insert(cars, {
		index = Performance.index(result),
		grip = math.max(result.lateralG, result.tireGrip or 0) * 9.81 * 0.95,
		brake = (100 / 3.6) ^ 2 / (2 * result.braking100) * 0.9,
		top = result.topSpeed,
		accel = accel,
	})
end
table.sort(cars, function(a, b)
	return a.index < b.index
end)

local function lapTime(path: { vector }, circuit: boolean, car: Car, wet: number): number
	local n = #path
	local limit = table.create(n, car.top)
	for i = 1, n do
		local a = path[if i > 4 then i - 4 elseif circuit then n + i - 4 else 1]
		local b, c = path[i], path[if i + 4 <= n then i + 4 elseif circuit then i + 4 - n else n]
		local ux, uz, vx, vz = b.x - a.x, b.z - a.z, c.x - b.x, c.z - b.z
		local lu, lv = math.sqrt(ux * ux + uz * uz), math.sqrt(vx * vx + vz * vz)
		if lu > 0.1 and lv > 0.1 then
			local k = math.abs(math.atan2(ux * vz - uz * vx, ux * vx + uz * vz)) / ((lu + lv) / 2)
			limit[i] = math.min(car.top, math.sqrt(car.grip * wet * LIMIT / math.max(k, 1e-4)))
		end
	end
	for i = n - 1, 1, -1 do
		limit[i] = math.min(
			limit[i],
			math.sqrt(limit[i + 1] ^ 2 + 2 * car.brake * wet * vector.magnitude(path[i + 1] - path[i]))
		)
	end
	local peak = math.max(table.unpack(car.accel)) -- limited by the tires
	local v, t = 0, 0
	for i = 1, n - 1 do
		local d = vector.magnitude(path[i + 1] - path[i])
		local climb = 9.81 * (path[i + 1].y - path[i].y) / d
		local a = math.min(car.accel[v // 1 + 1] or 0, peak * wet) - climb
		local nextV = math.min(limit[i + 1], math.sqrt(math.max(v * v + 2 * a * d, 1)))
		t += d / math.max((v + nextV) / 2, 0.5)
		v = nextV
	end
	return t
end

local net = RoadNetwork.build(FirstDistrict)
for _, plan in FirstDistrict.routes do
	local route = Routes.build(net, plan)
	local full = Routes.path(net, route, 1)
	-- From the start line to the finish
	local path: { vector } = {}
	local passed = 0
	for i, p in full do
		if passed >= route.start and passed <= route.finish then
			table.insert(path, p)
		end
		passed += if full[i + 1] then vector.magnitude(full[i + 1] - p) else 0
	end
	if route.circuit then
		-- The path covers one round from the first node; append the way to the start line
		passed = 0
		for i, p in full do
			if passed < route.start then
				table.insert(path, p)
			end
			passed += if full[i + 1] then vector.magnitude(full[i + 1] - p) else 0
		end
	end
	local times: { number }, slower = {}, 0
	for i, car in cars do
		times[i] = lapTime(path, route.circuit, car, 1) * HUMAN
		slower += lapTime(path, route.circuit, car, WET) * HUMAN / times[i] / #cars
	end
	-- Straight line through (index, log time) of all cars: single cars are better or worse than their rating.
	local n, sx, sy, sxx, sxy = #cars, 0, 0, 0, 0
	for i, car in cars do
		local x, y = car.index, math.log(times[i])
		sx += x
		sy += y
		sxx += x * x
		sxy += x * y
	end
	local slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)
	local out: { string } = {}
	for i, wanted in CENTRE do
		out[i] = string.format("%.0f", math.exp((sy - slope * sx) / n + slope * wanted))
	end
	print(
		`{plan.id}: {math.round(route.length)} m, ratings {table.concat(RATINGS, " ")}: \{ {table.concat(out, ", ")} }, wet x{string.format(
			"%.3f",
			slower
		)}`
	)
end
for _, car in cars do
	print(`index {car.index}, grip {math.round(car.grip * 10) / 10} m/s2, top {math.round(car.top)} m/s`)
end
