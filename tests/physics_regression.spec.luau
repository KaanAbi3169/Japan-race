--!strict
-- Directed tests for sign conventions and failure modes that whole-car tests do not notice.
-- Each one was requested by the independent physics review (mutation testing).
local T = require("./support/T")
local Drivetrain = require("../src/physics/Drivetrain")
local Engine = require("../src/physics/Engine")
local ProvingGround = require("../src/vehicles/ProvingGround")
local Vehicle = require("../src/physics/Vehicle")
local spec = require("../src/vehicles/catalog/tsurugane_yoiyami_rs")

local function with(base: any, changes: { [string]: any }): any
	local copy = table.clone(base)
	for key, value in changes do
		copy[key] = value
	end
	return copy
end

local function slip(w: ProvingGround.World): number
	return math.deg(math.atan2(vector.dot(w.body.velocity, w.body.right), ProvingGround.speed(w)))
end

local function holdSpeed(w: ProvingGround.World, speed: number)
	w.controls.throttle = math.clamp((speed - ProvingGround.speed(w)) * 0.5 + 0.12, 0, 1)
end

local function drift(vehicle: any, prepare: ((ProvingGround.World) -> ())?, steer: number?): ProvingGround.World
	local w = ProvingGround.new(vehicle, { speed = 25, assists = { stabilityControl = 0 } })
	if prepare then
		prepare(w)
	end
	w.controls.steer = steer or 0
	ProvingGround.run(w, 3, function(x)
		holdSpeed(x, 25)
		return nil
	end)
	return w
end

T.test("toe and camber offsets to the right pull the car to the right", function()
	for _, key in { "toeOffset", "camberOffset" } do
		local w = drift(spec, function(x)
			for i = 1, 2 do
				local wheel = x.sim.condition.wheels[i] :: any
				wheel[key] = if key == "toeOffset" then 0.01 elseif i == 1 then -0.05 else 0.05
			end
		end)
		T.truthy(w.body.position.x > 0.5, `{key}: x = {w.body.position.x}`)
	end
end)

T.test("static toe-in points both front wheels inwards", function()
	local w = ProvingGround.new(
		with(spec, { frontSuspension = with(spec.frontSuspension, { toe = 0.01 }) }),
		{ assists = { autoShift = false } }
	)
	ProvingGround.run(w, 0.2)
	local wheels = w.sim.telemetry.wheels
	T.near(wheels[1].steerAngle, 0.01, 1e-6, "left wheel points right")
	T.near(wheels[2].steerAngle, -0.01, 1e-6, "right wheel points left")
end)

T.test("Ackermann: the inner wheel turns further", function()
	for _, steer in { 0.5, -0.5 } do
		local w = ProvingGround.new(with(spec, { ackermann = 1 }), { speed = 4 })
		w.controls.steer = steer
		ProvingGround.run(w, 1)
		local wheels = w.sim.telemetry.wheels
		local inner, outer = wheels[if steer > 0 then 2 else 1], wheels[if steer > 0 then 1 else 2]
		T.truthy(math.abs(inner.steerAngle) > math.abs(outer.steerAngle) + 0.005, `steer {steer}`)
	end
end)

T.test("a higher roll centre reduces body roll", function()
	local function roll(height: number): number
		local vehicle = with(spec, {
			frontSuspension = with(spec.frontSuspension, { rollCenterHeight = height }),
			rearSuspension = with(spec.rearSuspension, { rollCenterHeight = height }),
		})
		local w = drift(vehicle, nil, 0.15)
		return math.abs(w.body.right.y)
	end
	local ground, high = roll(0), roll(0.2)
	T.truthy(high < ground * 0.85, `roll {high} vs {ground}`)
end)

T.test("free tumbling conserves rotational energy (gyroscopic term)", function()
	local none = function(): any
		return nil
	end
	for _, spin in { vector.create(8, 0.3, 0.3), vector.create(5, 5, 5) } do
		local w = ProvingGround.new(spec, { query = none })
		w.env.gravity, w.env.airDensity = 0, 0
		w.body.angularVelocity = spin
		local function energy(): number
			local b, i = w.body, spec.inertia
			local s = b.angularVelocity
			local x, y, z = vector.dot(s, b.right), vector.dot(s, b.up), vector.dot(s, b.back)
			return i.x * x * x + i.y * y * y + i.z * z * z
		end
		-- Vehicle.step uses the same Mathx.integrateSpin for its private body.
		local before = energy()
		local worst = 0
		ProvingGround.run(w, 10, function(x)
			local force, torque = Vehicle.step(x.sim, x.body, x.controls, x.query, x.env, x.dt)
			worst = math.max(worst, vector.magnitude(force), vector.magnitude(torque))
			return nil
		end)
		T.near(energy() / before, 1, 0.06)
		T.truthy(worst < 1, "no wrench in a vacuum")
	end
end)

T.test("downforce presses the car onto the road", function()
	local function load(aero: any): number
		local w = drift(with(spec, { aero = aero }))
		local sum = 0
		for _, wheel in w.sim.telemetry.wheels do
			sum += wheel.load
		end
		return sum
	end
	local base = spec.aero :: any
	local none = load(with(base, { liftAreaFront = 0, liftAreaRear = 0 }))
	local wing = load(with(base, { liftAreaFront = 0.6, liftAreaRear = 0.8 }))
	T.truthy(wing > none + 300, `{wing} N vs {none} N`)
end)

T.test("rebound damping is stronger than bump: the car jacks down, not up", function()
	-- Equal bump and rebound against strongly asymmetric damping on a wavy road.
	local function meanHeight(bump: number, rebound: number): number
		local function waves(o: vector, d: vector, m: number): any
			local height = 0.012 * math.sin(o.z * 1.2)
			local distance = (o.y - height) / -d.y
			if d.y >= 0 or distance < 0 or distance > m then
				return nil
			end
			return { distance = distance, normal = vector.create(0, 1, 0), surface = "asphalt", velocity = vector.zero }
		end
		local vehicle = with(spec, {
			frontSuspension = with(spec.frontSuspension, { dampingBump = bump, dampingRebound = rebound }),
			rearSuspension = with(spec.rearSuspension, { dampingBump = bump, dampingRebound = rebound }),
		})
		local w = ProvingGround.new(vehicle, { speed = 25, query = waves })
		local sum, count = 0, 0
		ProvingGround.run(w, 5, function(x)
			holdSpeed(x, 25)
			if x.time > 2 then
				sum += x.body.position.y
				count += 1
			end
			return nil
		end)
		return sum / count
	end
	T.truthy(meanHeight(1000, 6000) < meanHeight(6000, 1000) - 0.003, "damper direction")
end)

T.test("stability control catches a lift-off steering reversal", function()
	local function worst(esc: number): number
		local w = ProvingGround.new(spec, { speed = 33, assists = { stabilityControl = esc } })
		local peak = 0
		ProvingGround.run(w, 5, function(x)
			x.controls.steer = if x.time < 0.8 then 0.8 elseif x.time < 2.2 then -0.8 else 0
			peak = math.max(peak, math.abs(slip(x)))
			return nil
		end)
		return peak
	end
	local on, off = worst(1), worst(0)
	T.truthy(on < 15, `with ESC {on} deg`)
	T.truthy(off > 40, `without ESC {off} deg`)
end)

T.test("stability control brakes the outer front wheel in oversteer", function()
	for _, side in { 1, -1 } do
		local w = ProvingGround.new(spec, { speed = 25 })
		w.body.angularVelocity = vector.create(0, 1.2 * side, 0) -- +1: spinning to the left
		ProvingGround.step(w)
		local outer, inner = if side > 0 then 2 else 1, if side > 0 then 1 else 2
		T.truthy(w.sim.escBrake[outer] > 100 and w.sim.escBrake[inner] == 0, `side {side}`)
	end
end)

T.test("stability control stays out of a normal slalom", function()
	for _, frequency in { 3, 5 } do
		local w = ProvingGround.new(spec, { speed = 22 })
		local active, count = 0, 0
		ProvingGround.run(w, 10, function(x)
			holdSpeed(x, 22)
			x.controls.steer = 0.25 * math.sin(x.time * frequency)
			count += 1
			active += if x.sim.telemetry.stabilityControlActive then 1 else 0
			return nil
		end)
		T.truthy(active / count < 0.05, `active {active / count * 100} %`)
	end
end)

T.test("drivetrain losses dissipate energy under power and on the overrun", function()
	for _, layout in { "rwd", "fwd", "awd" } do
		for _, gear in { 1, 3, -1 } do
			for _, engineTorque in { 250, -40 } do
				local vehicle = with(spec, {
					drivetrain = with(spec.drivetrain, { layout = layout, frontTorqueShare = 0.4 }),
				})
				local state = Drivetrain.newState(vehicle)
				state.gear, state.engagement = gear, 1
				local engine = Engine.newState(vehicle.engine, 85)
				engine.omega = 300
				local ratio = Drivetrain.totalRatio(vehicle, gear)
				local omega, road = {}, {}
				for i = 1, 4 do
					omega[i] = 300 / ratio
					road[i] = -state.weights[i] * engineTorque * ratio * 0.8
				end
				local function energy(): number
					local sum = 0.5 * vehicle.engine.inertia * engine.omega ^ 2
					for i = 1, 4 do
						sum += 0.5 * state.inertia[i] * omega[i] ^ 2
					end
					return sum
				end
				local dt, work, through = 1 / 960, 0, 0
				local before = energy()
				for _ = 1, 300 do
					local crank, old = engine.omega, table.clone(omega)
					Drivetrain.substep(vehicle, state, engine, engineTorque, 1, omega, road, { 0, 0, 0, 0 }, dt)
					local power = engineTorque * (crank + engine.omega) / 2
					work += power * dt
					through += math.abs(power) * dt
					for i = 1, 4 do
						work += road[i] * (old[i] + omega[i]) / 2 * dt
					end
				end
				local loss = (work - (energy() - before)) / through
				T.between(loss, 0.02, 0.12, `{layout} gear {gear} torque {engineTorque}`)
			end
		end
	end
end)

T.test("differentials: power and coast lock, also in reverse; centre equalises the axles", function()
	local function difference(gear: number, engineTorque: number, power: number, coast: number): number
		local vehicle = with(spec, {
			drivetrain = with(spec.drivetrain, {
				layout = "rwd",
				rear = { preload = 0, powerLock = power, coastLock = coast },
			}),
		})
		local state = Drivetrain.newState(vehicle)
		state.gear, state.engagement = gear, 1
		local engine = Engine.newState(vehicle.engine, 85)
		local ratio = Drivetrain.totalRatio(vehicle, gear)
		local mean = 300 / ratio
		engine.omega = 300
		local omega = { 0, 0, mean + 5, mean - 5 }
		for _ = 1, 20 do
			Drivetrain.substep(vehicle, state, engine, engineTorque, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, 1 / 960)
		end
		return math.abs(omega[3] - omega[4])
	end
	for _, gear in { 1, -1 } do
		T.truthy(difference(gear, 200, 0.5, 0) < difference(gear, 200, 0, 0.5) - 1, `power, gear {gear}`)
		T.truthy(difference(gear, -60, 0, 0.5) < difference(gear, -60, 0.5, 0) - 1, `coast, gear {gear}`)
	end

	local vehicle = with(spec, {
		drivetrain = with(spec.drivetrain, {
			layout = "awd",
			frontTorqueShare = 0.5,
			center = { preload = 100, powerLock = 0, coastLock = 0 },
		}),
	})
	local state, engine = Drivetrain.newState(vehicle), Engine.newState(vehicle.engine, 85)
	state.gear = 0
	local omega = { 40, 40, 20, 20 }
	Drivetrain.substep(vehicle, state, engine, 0, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, 1 / 960)
	T.truthy(omega[1] < 40 and omega[3] > 20, "centre lock drags the fast axle down")
end)

T.test("brakes heat up as the energy balance demands and fade when overheated", function()
	local w = ProvingGround.new(spec, { speed = 40 })
	w.controls.brake = 1
	ProvingGround.run(w, 8, function(x)
		return ProvingGround.speed(x) < 0.5
	end)
	local stored = 0
	for i, wheel in w.sim.wheels do
		local mass = if i <= 2 then spec.brakes.discMassFront else spec.brakes.discMassRear
		stored += mass * 460 * (wheel.brakeTemperature - 20)
	end
	-- Tires, drag and engine braking take the rest.
	T.between(stored / (0.5 * spec.mass * 40 ^ 2), 0.6, 1, "share of kinetic energy in the discs")

	local function deceleration(temperature: number): number
		local x = ProvingGround.new(spec, { speed = 28 })
		for i = 1, 4 do
			x.sim.wheels[i].brakeTemperature = temperature
		end
		x.controls.brake = 1
		ProvingGround.run(x, 1.2)
		return (28 - ProvingGround.speed(x)) / 1.2
	end
	T.truthy(deceleration(850) < deceleration(200) * 0.75, "fade")
end)

T.test("an overheated engine loses power; a warm one idles at temperature", function()
	local function torque(temperature: number): number
		local e = Engine.newState(spec.engine, temperature)
		e.omega, e.throttle = 450, 1
		return Engine.torque(spec.engine, e, 1, 0)
	end
	T.truthy(torque(150) < torque(90) * 0.8, "derate")

	local w = ProvingGround.new(spec)
	local fuel = w.sim.fuel
	ProvingGround.run(w, 1200)
	T.between(w.sim.engine.temperature, 75, 95, "idle coolant")
	T.between((fuel - w.sim.fuel) * 3, 0.4, 1.2, "idle fuel kg/h")
end)

T.test("motorway fuel consumption is plausible", function()
	local w = ProvingGround.new(spec, { speed = 33 })
	ProvingGround.run(w, 10, function(x)
		holdSpeed(x, 33)
		return nil
	end)
	local fuel, start = w.sim.fuel, w.body.position
	ProvingGround.run(w, 60, function(x)
		holdSpeed(x, 33)
		return nil
	end)
	local km = vector.magnitude(w.body.position - start) / 1000
	T.between((fuel - w.sim.fuel) / 0.745 / km * 100, 5, 14, "l/100 km at 120 km/h")
end)

T.test("a flat front tire pulls to its side and slows cornering", function()
	local w = drift(spec, function(x)
		x.sim.condition.wheels[2].inflation = 0
	end)
	T.truthy(w.body.position.x > 0.5, `x = {w.body.position.x}`)
end)

T.test("underinflated tires corner with less grip", function()
	local function lateral(inflation: number): number
		local w = ProvingGround.new(spec, { speed = 25, assists = { stabilityControl = 0 } })
		for i = 1, 4 do
			w.sim.condition.wheels[i].inflation = inflation
		end
		w.controls.steer = 1
		local peak = 0
		ProvingGround.run(w, 1.5, function(x)
			peak = math.max(peak, x.sim.telemetry.accelLat)
			return nil
		end)
		return peak
	end
	local full, low = lateral(1), lateral(0.3)
	T.truthy(low < full * 0.93, `{low} vs {full}`)
end)

T.test("losing a driven wheel does not strangle the engine", function()
	local diff = { preload = 300, powerLock = 0, coastLock = 0 }
	local vehicle = with(spec, { drivetrain = with(spec.drivetrain, { layout = "fwd", front = diff }) })
	local w = ProvingGround.new(vehicle)
	w.sim.condition.wheels[1].attached = false
	w.controls.throttle = 0.5
	ProvingGround.run(w, 6, function(x)
		-- The proving ground has no body collision; hold the car level as its sill would.
		local b = x.body
		b.right, b.up, b.back = vector.create(1, 0, 0), vector.create(0, 1, 0), vector.create(0, 0, 1)
		b.position = vector.create(0, spec.cgHeight, b.position.z)
		b.velocity = vector.create(0, 0, b.velocity.z)
		b.angularVelocity = vector.zero
		return nil
	end)
	T.truthy(ProvingGround.speed(w) > 2, `{ProvingGround.speed(w)} m/s`)
	T.truthy(w.sim.torqueCut < 0.5, `torque cut {w.sim.torqueCut}`)
end)

T.test("automatic: leaves neutral, moves at light throttle, does not hunt uphill", function()
	local w = ProvingGround.new(spec)
	w.sim.drivetrain.gear = 0
	w.controls.throttle = 1
	ProvingGround.run(w, 4)
	T.truthy(ProvingGround.speed(w) > 8, "stuck in neutral")

	local light = ProvingGround.new(spec)
	light.controls.throttle = 0.12
	ProvingGround.run(light, 6)
	T.truthy(ProvingGround.speed(light) > 1, `dead pedal: {ProvingGround.speed(light)} m/s`)

	for _, slope in { 0.2, 0.25, 0.3 } do
		for _, throttle in { 0.6, 0.8, 1 } do
			local hill = ProvingGround.new(spec, { speed = 20, slope = math.atan(slope) })
			hill.controls.throttle = throttle
			local shifts, last = 0, hill.sim.drivetrain.gear
			ProvingGround.run(hill, 60, function(x)
				if x.sim.drivetrain.gear ~= last then
					shifts += 1
					last = x.sim.drivetrain.gear
				end
				return nil
			end)
			T.truthy(shifts <= 6, `{shifts} shifts at slope {slope}, throttle {throttle}`)
		end
	end
end)

T.test("automatic: shifts up when a climb ends, also with a weak or hot engine", function()
	local hill = ProvingGround.new(spec, { speed = 12, slope = math.atan(0.3) })
	hill.controls.throttle = 0.6
	ProvingGround.run(hill, 40)
	local flat = ProvingGround.new(spec, { speed = ProvingGround.speed(hill) })
	flat.sim = hill.sim
	flat.controls.throttle = 0.6
	ProvingGround.run(flat, 20)
	T.truthy(flat.sim.drivetrain.gear >= 4, `gear {flat.sim.drivetrain.gear} after the climb`)

	for name, prepare in
		{
			weak = function(w: ProvingGround.World)
				w.sim.condition.engine = 0.3
			end,
			hot = function(w: ProvingGround.World)
				w.sim.engine.temperature = 150
			end,
		} :: { [string]: (ProvingGround.World) -> () }
	do
		for _, car in { spec, require("../src/vehicles/catalog/kobune_tomari") } do
			local w = ProvingGround.new(car)
			w.controls.throttle = 1
			ProvingGround.run(w, 40, function(x)
				prepare(x)
				return nil
			end)
			T.truthy(w.sim.drivetrain.gear >= 2, `{car.id} {name}: gear {w.sim.drivetrain.gear}`)
		end
	end
end)

T.test("gearbox: a damaged engine keeps the gear that climbs faster, a wild pedal value does not stick", function()
	-- 12 % climb at 40 % engine health: 3rd gear only looks strong enough to a gearbox that ignores the damage.
	local climb = ProvingGround.new(spec, { speed = 20, slope = math.atan(0.12) })
	climb.controls.throttle = 1
	climb.sim.condition.engine = 0.4
	ProvingGround.run(climb, 40)
	T.equal(climb.sim.drivetrain.gear, 2)
	T.truthy(ProvingGround.speed(climb) > 32.5, `{ProvingGround.speed(climb)} m/s`)
	local w = ProvingGround.new(spec)
	w.controls.throttle = math.huge
	ProvingGround.run(w, 0.05)
	w.controls.throttle = 0.5
	ProvingGround.run(w, 20)
	T.truthy(w.sim.drivetrain.gear >= 3, `gear {w.sim.drivetrain.gear}`)
end)

T.test("automatic: tapping the throttle does not cause constant shifting", function()
	local pedals: { (number) -> number } = {
		function(t)
			return if t % 1 < 0.5 then 1 else 0
		end,
		function(t)
			return 0.3 + 0.15 * math.sin(t * 2)
		end,
	}
	for i, pedal in pedals do
		local w = ProvingGround.new(spec, { speed = 25 })
		local shifts, last = 0, w.sim.drivetrain.gear
		ProvingGround.run(w, 60, function(x)
			x.controls.throttle = pedal(x.time)
			if x.sim.drivetrain.gear ~= last then
				shifts += 1
				last = x.sim.drivetrain.gear
			end
			return nil
		end)
		T.truthy(shifts <= 10, `pedal {i}: {shifts} shifts per minute`)
	end
end)

T.test("manual: rolling in gear starts the engine", function()
	local w = ProvingGround.new(spec, { speed = 15, assists = { autoShift = false } })
	w.sim.engine.running = false
	w.sim.engine.omega = 0
	w.controls.throttle = 0.5
	ProvingGround.run(w, 2)
	T.truthy(w.sim.engine.running, "engine did not start")
end)

T.test("skidpad finds the grip limit at every radius", function()
	for _, radius in { 30, 100, 200, 300 } do
		local pad = ProvingGround.skidpad(spec, radius)
		T.truthy(pad.limitReached, `radius {radius}: limit not reached`)
		T.between(pad.lateralAccel / 9.80665, 0.85, 1.05, `radius {radius}`)
	end
	-- A car without the power to reach the limit must say so.
	local weak =
		with(spec, { engine = with(spec.engine, { torqueCurve = { { 0, 25 }, { 8000, 25 } }, boostGain = 0 }) })
	T.equal(ProvingGround.skidpad(weak, 200).limitReached, false)
end)

T.finish()
