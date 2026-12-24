--!strict
--[[
	Simulated behaviour per class. The ranges come from what road cars of comparable mass, power,
	drive layout and tires typically achieve; VEHICLE_DESIGN_BIBLE.md section 4 gives the reasoning.
	Physical limits (energy, friction, power balance) are checked on top of the ranges.
]]
local Catalog = require("../src/vehicles/Catalog")
local Performance = require("../src/vehicles/Performance")
local ProvingGround = require("../src/vehicles/ProvingGround")
local SpecAnalysis = require("../src/vehicles/SpecAnalysis")
local T = require("./support/T")

type Range = { number }
type Expectation = { to100: Range, braking: Range, lateral: Range, top: Range, rating: string }

-- s, m, g, km/h
local expected: { [string]: Expectation } = {
	starter = { to100 = { 11, 15 }, braking = { 44, 52 }, lateral = { 0.72, 0.85 }, top = { 150, 180 }, rating = "E" },
	city = { to100 = { 9.5, 12.5 }, braking = { 40, 47 }, lateral = { 0.78, 0.92 }, top = { 170, 195 }, rating = "D" },
	sport = { to100 = { 5.3, 6.9 }, braking = { 36, 41 }, lateral = { 0.88, 1.02 }, top = { 240, 280 }, rating = "B" },
	muscle = { to100 = { 4.5, 6.0 }, braking = { 37, 42 }, lateral = { 0.85, 0.99 }, top = { 275, 310 }, rating = "B" },
	performance_sedan = {
		to100 = { 3.3, 4.3 },
		braking = { 37, 42 },
		lateral = { 0.85, 0.99 },
		top = { 300, 350 },
		rating = "A",
	},
	exotic = { to100 = { 3.0, 4.0 }, braking = { 30, 35 }, lateral = { 1.0, 1.2 }, top = { 315, 350 }, rating = "S" },
	track = { to100 = { 3.2, 4.4 }, braking = { 27, 33 }, lateral = { 1.05, 1.35 }, top = { 215, 250 }, rating = "A" },
}

local results: { [string]: Performance.Result } = {}

for _, entry in Catalog.list() do
	T.test(`{entry.displayName} performs like a {entry.class} car`, function()
		local range = expected[entry.class]
		T.truthy(range, `no expectation for class {entry.class}`)
		local r = Performance.measure(entry.spec)
		results[entry.class] = r
		T.between(r.to100 or math.huge, range.to100[1], range.to100[2], "0-100 km/h")
		T.between(r.braking100, range.braking[1], range.braking[2], "100-0 km/h")
		T.between(r.lateralG, range.lateral[1], range.lateral[2], "lateral g")
		T.truthy(r.lateralLimitReached, "skidpad ended before the grip limit")
		T.between(r.topSpeed * 3.6, range.top[1], range.top[2], "top speed")
		T.equal(Performance.rating(Performance.index(r)), range.rating, `index {Performance.index(r)}`)
	end)

	T.test(`{entry.displayName} obeys energy, friction and power limits`, function()
		local spec, r = entry.spec, results[entry.class]
		local f = SpecAnalysis.figures(spec)
		local v = 100 / 3.6
		-- Kinetic energy cannot be built faster than peak power allows.
		T.truthy(r.to100 :: number > 0.5 * spec.mass * v * v / f.peakPower, "0-100 beats the energy limit")
		local grip = 1.25 * math.max(spec.frontTire.peakMuLong, spec.rearTire.peakMuLong) -- 1.25 = load factor cap
		T.truthy(r.braking100 > v * v / (2 * grip * 9.80665), "braking beats the friction limit")
		-- Top speed: tractive power at the wheels covers drag and rolling resistance.
		local function demand(speed: number): number
			local rolling = spec.frontTire.rollingResistance * spec.mass * 9.80665
			return (0.5 * 1.204 * spec.aero.dragArea * speed * speed + rolling) * speed
		end
		local available = f.peakPower * spec.gearbox.efficiency
		T.between(demand(r.topSpeed) / available, 0.75, 1.02, "share of peak power used at top speed")
	end)

	T.test(`{entry.displayName}: stored figures match a fresh simulation`, function()
		local stored, fresh = Catalog.performance(entry.id), results[entry.class]
		assert(stored, "missing")
		-- 2 %: allows small physics maintenance, catches real drift. The export tool checks exactly.
		T.near((stored.to100 :: number) / (fresh.to100 :: number), 1, 0.02, "0-100")
		T.near(stored.topSpeed / fresh.topSpeed, 1, 0.02, "top speed")
		T.near(stored.braking100 / fresh.braking100, 1, 0.02, "braking")
		T.near(stored.lateralG / fresh.lateralG, 1, 0.02, "lateral")
	end)

	T.test(`{entry.displayName}: front wheels lock first without ABS and the car stays straight`, function()
		local spec = entry.spec
		local world = ProvingGround.new(spec, { speed = 40, assists = { abs = 0, stabilityControl = 0 } })
		local front, rear = 0, 0
		ProvingGround.run(world, 20, function(w)
			w.controls.brake = math.min(1, w.controls.brake + 0.2 * w.dt)
			local wheels = w.sim.telemetry.wheels
			front = -wheels[1].slipLong / spec.frontTire.peakSlipLong
			rear = -wheels[3].slipLong / spec.rearTire.peakSlipLong
			return math.max(front, rear) >= 1
		end)
		T.truthy(front >= 1, `brakes never reach the tire limit (slip {front} of peak)`)
		T.truthy(front > rear, `rear first: front {front}, rear {rear}`)
		local stop = ProvingGround.braking(spec, 40)
		T.truthy(stop.maxYaw < math.rad(2), `yaw {math.deg(stop.maxYaw)} deg`)
	end)

	T.test(`{entry.displayName}: full power with stock cooling and clutch is sustainable`, function()
		local world = ProvingGround.new(entry.spec)
		world.controls.throttle = 1
		local slipping = 0
		ProvingGround.run(world, 120, function(w)
			if w.time > 30 and not w.sim.telemetry.shifting and w.sim.drivetrain.clutchSlip > 5 then
				slipping += w.dt
			end
			return nil
		end)
		T.truthy(world.sim.telemetry.engineTemperature < entry.spec.engine.overheatTemperature, "overheats")
		T.truthy(slipping < 1, `clutch slips for {slipping} s`)
		T.equal(world.sim.faults, 0)
	end)
end

T.test("classes really differ", function()
	local r = results
	local function faster(a: string, b: string, factor: number)
		T.truthy((r[a].to100 :: number) * factor < (r[b].to100 :: number), `{a} should out-accelerate {b} by {factor}`)
	end
	faster("city", "starter", 1.1)
	faster("sport", "city", 1.4)
	faster("exotic", "muscle", 1.2)
	-- Same power, but all-wheel drive beats rear drive off the line; slicker and lighter wins later.
	faster("performance_sedan", "muscle", 1.2)
	T.truthy((r.exotic.to200 :: number) < (r.performance_sedan.to200 :: number) * 0.9, "exotic wins above 100 km/h")
	T.truthy(r.track.lateralG > r.exotic.lateralG and r.exotic.lateralG > r.sport.lateralG, "grip ladder")
	T.truthy(r.track.topSpeed < r.sport.topSpeed, "the track car trades top speed for downforce")
	T.truthy(r.starter.rollAngle > 2.5 * r.track.rollAngle, "soft starter car rolls, track car does not")
end)

-- At 150 m every car is still limited by grip; on larger circles the track car runs out of power.
T.test("downforce: only winged cars corner much harder on a 150 m than on a 50 m radius", function()
	local function gain(id: string): number
		local spec = (Catalog.get(id) :: Catalog.Entry).spec
		local wide, tight = ProvingGround.skidpad(spec, 150), ProvingGround.skidpad(spec, 50)
		T.truthy(wide.limitReached and tight.limitReached, `{id}: power-limited`)
		return wide.lateralAccel / tight.lateralAccel
	end
	local track, exotic = gain("shiranami_isoshigi"), gain("veltrani_falcetta")
	T.truthy(track > 1.18, `track car {track}`)
	T.between(exotic, 1.1, track, "exotic")
	T.truthy(gain("kaltenrode_markgraf_v8") < 1.1, "sedan")
	T.truthy(gain("tsurugane_setsuna_rs") < 1.1, "sport")
end)

T.finish()
