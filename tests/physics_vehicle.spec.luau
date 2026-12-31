--!strict
local T = require("./support/T")
local ProvingGround = require("../src/vehicles/ProvingGround")
local Vehicle = require("../src/physics/Vehicle")
local spec = require("../src/vehicles/catalog/tsurugane_yoiyami_rs")

local G = 9.80665

local function loads(w: ProvingGround.World): { number }
	local out = {}
	for i, wheel in w.sim.telemetry.wheels do
		out[i] = wheel.load
	end
	return out
end

T.test("rest: wheel loads match the static weight distribution and the car does not move", function()
	local w = ProvingGround.new(spec)
	ProvingGround.run(w, 3)
	local l = loads(w)
	T.near(l[1] + l[2] + l[3] + l[4], spec.mass * G, 5)
	T.near((l[1] + l[2]) / (spec.mass * G), spec.frontWeight, 0.002)
	T.near(l[1], l[2], 1)
	T.near(w.body.position.y, spec.cgHeight, 0.002)
	T.truthy(vector.magnitude(w.body.velocity) < 0.01, "creep")
end)

T.test("parked on a 20 % slope with the handbrake: holds", function()
	local w = ProvingGround.new(spec, { slope = math.atan(0.2), assists = { autoShift = false } })
	w.sim.drivetrain.gear = 0
	w.controls.handbrake = 1
	ProvingGround.run(w, 1)
	local start = w.body.position
	ProvingGround.run(w, 10)
	T.truthy(vector.magnitude(w.body.position - start) < 0.02, "slid while parked")
end)

T.test("neutral on a slope: rolls down with a = g sin(a) minus rolling resistance", function()
	local slope = math.atan(0.1)
	local w = ProvingGround.new(spec, { slope = slope, assists = { autoShift = false } })
	w.sim.drivetrain.gear = 0
	ProvingGround.run(w, 1)
	local v0 = ProvingGround.speed(w)
	ProvingGround.run(w, 2)
	local a = (ProvingGround.speed(w) - v0) / 2
	-- rotating wheels add J/R^2 to the translating mass
	local rotating = 2 * (spec.wheelInertiaFront + spec.wheelInertiaRear) / spec.frontTire.radius ^ 2
	local expected = -(G * math.sin(slope) - spec.frontTire.rollingResistance * G * math.cos(slope))
		* spec.mass
		/ (spec.mass + rotating)
	T.near(a, expected, 0.03)
end)

T.test("load transfer in braking: dN = m*a*h/L", function()
	local w = ProvingGround.new(spec, { speed = 30 })
	w.controls.brake = 0.35
	ProvingGround.run(w, 1.2)
	local sum, front, samples = 0, 0, 0
	ProvingGround.run(w, 0.5, function(x)
		local l = loads(x)
		sum += -x.sim.telemetry.accelLong
		front += l[1] + l[2]
		samples += 1
		return nil
	end)
	local decel, frontLoad = sum / samples, front / samples
	T.truthy(decel > 3, `braking too weak: {decel}`)
	local expected = spec.mass * G * spec.frontWeight + spec.mass * decel * spec.cgHeight / spec.wheelbase
	-- drag acts at the CG, lift is small; pitch lowers the CG by a few mm
	T.near(frontLoad / expected, 1, 0.02)
end)

T.test("steady cornering: total lateral load transfer = m*a*h/track", function()
	local w = ProvingGround.new(spec, { speed = 20 })
	w.controls.steer = 0.2
	ProvingGround.run(w, 3, function(x)
		x.controls.throttle = math.clamp((20 - ProvingGround.speed(x)) * 0.5 + 0.15, 0, 1)
		return nil
	end)
	local l = loads(w)
	local lat = w.sim.telemetry.accelLat
	T.truthy(lat > 2, `not cornering right: {lat}`)
	local transfer = (l[1] + l[3]) - (l[2] + l[4])
	local track = (spec.trackFront + spec.trackRear) / 2
	T.near(transfer / (2 * spec.mass * lat * spec.cgHeight / track), 1, 0.06)
	T.truthy(w.sim.telemetry.yawRate < 0, "right turn is negative yaw")
	T.truthy(w.body.position.x > 1, "moved right")
end)

T.test("steering is mirror symmetric", function()
	local function run(steer: number): vector
		local w = ProvingGround.new(spec, { speed = 25 })
		w.controls.steer = steer
		w.controls.throttle = 0.3
		ProvingGround.run(w, 3)
		return w.body.position
	end
	local r, l = run(0.4), run(-0.4)
	T.near(r.x, -l.x, 0.05)
	T.near(r.z, l.z, 0.05)
end)

T.test("frame-rate independence between 30, 60 and 240 Hz", function()
	local function maneuver(dt: number): ProvingGround.World
		local w = ProvingGround.new(spec, { speed = 22, dt = dt })
		ProvingGround.run(w, 4, function(x)
			x.controls.throttle = if x.time < 2 then 0.8 else 0
			x.controls.steer = if x.time < 1 then 0 elseif x.time < 2.5 then 0.25 else -0.25
			x.controls.brake = if x.time > 3.2 then 0.5 else 0
			return nil
		end)
		return w
	end
	local reference = maneuver(1 / 240)
	for dt, tolerance in { [1 / 60] = 0.6, [1 / 30] = 1.5 } :: { [number]: number } do
		local w = maneuver(dt)
		local d = vector.magnitude(w.body.position - reference.body.position)
		T.truthy(d < tolerance, `{math.round(1 / dt)} Hz ends {d} m away after ~85 m`)
	end
end)

T.test("energy: coasting never gains speed, 40 s, with steering", function()
	local w = ProvingGround.new(spec, { speed = 30, assists = { stabilityControl = 0 } })
	w.sim.assists.autoShift = false
	w.sim.drivetrain.gear = 0
	local last = 30
	ProvingGround.run(w, 40, function(x)
		x.controls.steer = math.sin(x.time * 1.5) * 0.2
		local v = vector.magnitude(x.body.velocity)
		T.truthy(v <= last + 0.02, `speed rose from {last} to {v}`)
		last = v
		return nil
	end)
end)

T.test("performance window of a ~280 PS, 1.3 t turbo coupe", function()
	local a = ProvingGround.acceleration(spec)
	T.between(a.to100 or 99, 4.8, 6.9, "0-100 km/h")
	T.between(a.quarterMile or 99, 13, 15, "quarter mile")
	T.between(a.topSpeed * 3.6, 240, 285, "top speed")
	-- Independent energy bound: kinetic energy at 100 km/h needs at least E/P seconds.
	T.truthy((a.to100 or 0) > 0.5 * spec.mass * (100 / 3.6) ^ 2 / 206000)
end)

T.test("braking distance near v^2/(2 mu g), stable, ABS beats locked wheels", function()
	local b = ProvingGround.braking(spec, 100 / 3.6)
	T.between(b.distance, 35, 42)
	T.truthy(b.maxYaw < 0.03, "pulls sideways")
	local locked = ProvingGround.braking(spec, 100 / 3.6, { assists = { abs = 0 } })
	T.truthy(locked.distance > b.distance * 1.05, `{locked.distance} vs {b.distance}`)
end)

T.test("wet, snow and ice lengthen braking in the right order", function()
	local v = 60 / 3.6
	local dry = ProvingGround.braking(spec, v).distance
	local wet = ProvingGround.braking(spec, v, { waterDepth = 1 }).distance
	local snow = ProvingGround.braking(spec, v, { surface = "snow" }).distance
	local ice = ProvingGround.braking(spec, v, { surface = "ice" }).distance
	T.truthy(dry * 1.15 < wet and wet * 1.5 < snow and snow * 1.5 < ice, `{dry} {wet} {snow} {ice}`)
end)

T.test("skidpad: 0.85-1.02 g, mild understeer, sane roll", function()
	local s = ProvingGround.skidpad(spec, 50)
	T.between(s.lateralAccel / G, 0.85, 1.02)
	T.between(s.understeer, 0, 5, "understeer gradient deg/g")
	T.between(math.deg(s.rollAngle), 1, 5)
end)

T.test("steering step at 120 km/h: stable with ESC, bounded slip angle", function()
	local w = ProvingGround.new(spec, { speed = 120 / 3.6 })
	w.controls.steer = 1
	local worst = 0
	ProvingGround.run(w, 3, function(x)
		local right, forward = vector.dot(x.body.velocity, x.body.right), ProvingGround.speed(x)
		if vector.magnitude(x.body.velocity) > 3 then
			worst = math.max(worst, math.abs(math.atan2(right, forward)))
		end
		return nil
	end)
	T.truthy(math.deg(worst) < 25, `body slip {math.deg(worst)} deg`)
	T.truthy(w.body.up.y > 0.95, "must not roll over on flat asphalt")
end)

T.test("handbrake turn: rear steps out without assists", function()
	local w = ProvingGround.new(spec, { speed = 16, assists = { stabilityControl = 0, tractionControl = 0 } })
	w.controls.steer = 0.7
	ProvingGround.run(w, 0.4)
	w.controls.handbrake = 1
	ProvingGround.run(w, 1.2)
	local heading = math.atan2(-w.body.back.x, w.body.back.z)
	local course = math.atan2(w.body.velocity.x, -w.body.velocity.z)
	T.truthy(math.abs(math.deg(heading - course)) > 20, `drift angle {math.deg(heading - course)}`)
end)

T.test("reverse gear drives backwards and first gear returns", function()
	local w = ProvingGround.new(spec)
	w.controls.reverseRequested = true
	w.controls.throttle = 0.4
	ProvingGround.run(w, 3)
	T.truthy(ProvingGround.speed(w) < -2, `reverse speed {ProvingGround.speed(w)}`)
	w.controls.reverseRequested = false
	w.controls.throttle = 0
	w.controls.brake = 1
	ProvingGround.run(w, 3)
	w.controls.brake = 0
	w.controls.throttle = 0.5
	ProvingGround.run(w, 3)
	T.truthy(ProvingGround.speed(w) > 2)
end)

T.test("drop from 1 m: lands, settles, never explodes or tunnels", function()
	local w = ProvingGround.new(spec)
	w.body.position += vector.create(0, 1, 0)
	local lowest = math.huge
	ProvingGround.run(w, 6, function(x)
		lowest = math.min(lowest, x.body.position.y)
		return nil
	end)
	T.truthy(lowest > spec.cgHeight - spec.frontSuspension.travel, `bottomed to {lowest}`)
	T.near(w.body.position.y, spec.cgHeight, 0.01)
	T.equal(w.sim.faults, 0)
end)

T.test("traction control: never slower, clear gain on ice, dead without electronics", function()
	local function launch(surface: string, tc: number, electronics: number): number
		local w = ProvingGround.new(spec, {
			surface = surface :: any,
			assists = { tractionControl = tc, stabilityControl = 0 },
		})
		w.sim.condition.electronics = electronics
		w.controls.throttle = 1
		ProvingGround.run(w, 5)
		return ProvingGround.speed(w)
	end
	for _, surface in { "asphalt", "gravel", "snow", "ice" } do
		local on, off = launch(surface, 1, 1), launch(surface, 0, 1)
		T.truthy(on >= off * 0.995, `{surface}: {on} vs {off}`)
		if surface == "ice" then
			T.truthy(on > off * 1.08, `ice: {on} vs {off}`)
		end
	end
	T.near(launch("asphalt", 1, 0.1), launch("asphalt", 0, 1), 0.01, "failed electronics must equal TC off")
end)

T.test("traction control: full throttle in a corner keeps the rear in line", function()
	local function slide(tc: number): number
		local w = ProvingGround.new(spec, { speed = 14, assists = { tractionControl = tc, stabilityControl = 0 } })
		w.controls.steer = 0.35
		ProvingGround.run(w, 1)
		w.controls.throttle = 1
		ProvingGround.run(w, 2)
		local right = vector.dot(w.body.velocity, w.body.right)
		return math.abs(math.deg(math.atan2(right, ProvingGround.speed(w))))
	end
	local on, off = slide(1), slide(0)
	T.truthy(on < 12, `with TC: {on} deg`)
	T.truthy(off > 20, `power oversteer must be possible without TC: {off} deg`)
end)

T.test("launch: engine torque reaches the road without a clutch dump", function()
	local w = ProvingGround.new(spec)
	ProvingGround.run(w, 0.5)
	w.controls.throttle = 1
	ProvingGround.run(w, 0.5)
	ProvingGround.run(w, 2.5, function(x)
		-- Lock-up costs the flywheel share of torque (~25 %); a dumped clutch went to -5 m/s^2.
		T.truthy(x.sim.telemetry.accelLong > 2, `acceleration hole: {x.sim.telemetry.accelLong} at {x.time} s`)
		return nil
	end)
end)

T.test("soak: random inputs on mixed surfaces for 5 minutes stay finite and bounded", function()
	local seed = 12345
	local function rnd(): number
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed / 2147483648
	end
	local names = { "asphalt", "gravel", "snow", "ice", "grass" }
	local surface = "asphalt"
	local flat = ProvingGround.plane(0, "asphalt")
	local w = ProvingGround.new(spec, {
		query = function(o, d, m)
			local hit = flat(o, d, m)
			if hit then
				hit.surface = surface :: any
			end
			return hit
		end,
		assists = { stabilityControl = 0, tractionControl = 0, abs = 0 },
	})
	ProvingGround.run(w, 300, function(x)
		if math.floor(x.time * 60) % 30 == 0 then
			surface = names[1 + math.floor(rnd() * #names)]
			x.controls.throttle = rnd()
			x.controls.brake = if rnd() > 0.7 then rnd() else 0
			x.controls.steer = rnd() * 2 - 1
			x.controls.handbrake = if rnd() > 0.85 then 1 else 0
			x.controls.reverseRequested = rnd() > 0.9
		end
		T.truthy(vector.magnitude(x.body.velocity) < 90, "energy injected")
		T.truthy(x.body.position.y > 0 and x.body.position.y < 3, `height {x.body.position.y}`)
		return nil
	end)
	T.equal(w.sim.faults, 0)
end)

T.test("invalid inputs are rejected, state survives", function()
	local w = ProvingGround.new(spec)
	ProvingGround.run(w, 1)
	local nan = 0 / 0
	w.controls.steer, w.controls.throttle = nan, math.huge
	ProvingGround.run(w, 0.5)
	T.truthy(w.body.position.x == w.body.position.x)
	local bad = table.clone(w.body)
	bad.velocity = vector.create(nan, 0, 0)
	local f, t = Vehicle.step(w.sim, bad, Vehicle.neutralControls(), w.query, w.env, 1 / 60)
	T.equal(f, vector.zero)
	T.equal(t, vector.zero)
	T.equal(w.sim.faults, 1)
	T.throws(function()
		local broken = table.clone(spec)
		broken.mass = -1
		Vehicle.new(broken)
	end, "mass")
end)

T.test("driving off with half steering lock: traction control leaves enough drive", function()
	local w = ProvingGround.new(require("../src/vehicles/catalog/tsurugane_yoiyami_rs"))
	w.controls.throttle, w.controls.steer = 1, 0.5
	ProvingGround.run(w, 1.5)
	T.between(ProvingGround.speed(w), 3.8, 6)
end)

T.test("pulling away in a corner on snow does not spin a rear-driven car", function()
	for _, steer in { 0.1, 0.2, 0.5 } do
		local w = ProvingGround.new(require("../src/vehicles/catalog/kobune_hiyori_1600"), { surface = "snow" })
		w.controls.throttle, w.controls.steer = 0.4, steer
		local worst = 0
		ProvingGround.run(w, 12, function()
			local body = w.body
			local ahead, aside = -vector.dot(body.velocity, body.back), vector.dot(body.velocity, body.right)
			if vector.magnitude(body.velocity) > 2 then
				worst = math.max(worst, math.abs(math.deg(math.atan2(aside, ahead))))
			end
			return nil
		end)
		T.truthy(worst < 45, `steer {steer}: {worst} degrees of slip`)
	end
end)

T.finish()
