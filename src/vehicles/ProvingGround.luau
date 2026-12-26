--!strict
--!native
--[[
	Virtual proving ground: runs the real vehicle simulation on an analytic plane.
	Used by the automated tests, the calibration benchmark and the in-game dyno/configurator
	("simulated" values). Results are produced by simulation - never by formula - and must be
	labelled `source = "simulated"`; live runs in the game world are `source = "measured"`.
]]
local Mathx = require("../physics/Mathx")
local Types = require("../physics/Types")
local Vehicle = require("../physics/Vehicle")

local ProvingGround = {}

export type World = {
	sim: Vehicle.Sim,
	body: Types.BodyState,
	controls: Types.Controls,
	env: Types.Environment,
	query: Types.GroundQuery,
	dt: number,
	time: number,
	onStep: (() -> ())?,
}

export type Options = {
	dt: number?,
	surface: Types.SurfaceId?,
	waterDepth: number?,
	slope: number?, -- rad, positive = uphill along the starting direction
	speed: number?,
	assists: { [string]: any }?,
	query: Types.GroundQuery?,
	env: Types.Environment?,
	onStep: (() -> ())?, -- called after every step; may yield, to spread a long run over many frames
}

-- Plane through the origin; heading of the car is -Z.
function ProvingGround.plane(slope: number, surface: Types.SurfaceId): Types.GroundQuery
	local normal = vector.create(0, math.cos(slope), math.sin(slope))
	return function(origin: vector, direction: vector, maxDistance: number): Types.GroundHit?
		local denominator = vector.dot(direction, normal)
		if denominator >= -1e-6 then
			return nil
		end
		local distance = -vector.dot(origin, normal) / denominator
		if distance < 0 or distance > maxDistance then
			return nil
		end
		return { distance = distance, normal = normal, surface = surface, velocity = vector.zero }
	end
end

function ProvingGround.new(spec: Types.VehicleSpec, options: Options?): World
	local o: Options = options or {}
	local slope = o.slope or 0
	local env = o.env or Vehicle.defaultEnvironment()
	env.waterDepth = o.waterDepth or env.waterDepth
	local sim = Vehicle.new(spec, env)
	if o.assists then
		for key, value in o.assists do
			(sim.assists :: any)[key] = value
		end
	end
	local c, s = math.cos(slope), math.sin(slope)
	local up = vector.create(0, c, s)
	local back = vector.create(0, -s, c)
	local speed = o.speed or 0
	local body: Types.BodyState = {
		position = up * spec.cgHeight,
		right = vector.create(1, 0, 0),
		up = up,
		back = back,
		velocity = -back * speed,
		angularVelocity = vector.zero,
	}
	if speed > 0 then
		Vehicle.setRollingSpeed(sim, speed)
	end
	return {
		sim = sim,
		body = body,
		controls = Vehicle.neutralControls(),
		env = env,
		query = o.query or ProvingGround.plane(slope, o.surface or "asphalt"),
		dt = o.dt or 1 / 60,
		time = 0,
		onStep = o.onStep,
	}
end

-- One host frame. Mirrors Roblox: constant wrench, engine integrates at 240 Hz.
function ProvingGround.step(world: World)
	local body, spec = world.body, world.sim.spec
	local force, torque = Vehicle.step(world.sim, body, world.controls, world.query, world.env, world.dt)
	local substeps = math.max(1, math.ceil(world.dt * 240 - 1e-6))
	local h = world.dt / substeps
	for _ = 1, substeps do
		body.velocity += (force / spec.mass - vector.create(0, world.env.gravity, 0)) * h
		local right, up, back = body.right, body.up, body.back
		local spin = Mathx.integrateSpin(body.angularVelocity, torque, spec.inertia, right, up, back, h)
		body.angularVelocity = spin
		body.position += body.velocity * h
		body.right, body.up, body.back = Mathx.integrateBasis(right, up, spin, h)
	end
	world.controls.shiftUp = false
	world.controls.shiftDown = false
	world.time += world.dt
	if world.onStep then
		world.onStep()
	end
end

function ProvingGround.run(world: World, seconds: number, each: ((World) -> boolean?)?)
	local steps = math.floor(seconds / world.dt + 0.5)
	for _ = 1, steps do
		ProvingGround.step(world)
		if each and each(world) then
			return
		end
	end
end

function ProvingGround.speed(world: World): number
	return vector.dot(world.body.velocity, -world.body.back)
end

export type AccelerationResult = {
	source: "simulated",
	to100: number?, -- s
	to200: number?,
	from100to200: number?,
	quarterMile: number?, -- s
	quarterMileSpeed: number?, -- m/s
	topSpeed: number, -- m/s, highest speed seen
}

-- Keeps the car straight like a driver would (heading + lateral offset correction).
local function holdLane(world: World)
	local body = world.body
	local heading = math.atan2(-body.back.x, body.back.z)
	local speed = math.max(ProvingGround.speed(world), 1)
	local offset = body.position.x
	world.controls.steer = math.clamp(-(heading * 2 + offset * 0.4 / speed ^ 0.5 + body.velocity.x * 0.1), -1, 1)
end

function ProvingGround.acceleration(spec: Types.VehicleSpec, options: Options?, maxTime: number?): AccelerationResult
	local world = ProvingGround.new(spec, options)
	ProvingGround.run(world, 1)
	local start, origin = world.time, world.body.position
	local result: AccelerationResult = { source = "simulated", topSpeed = 0 }
	world.controls.throttle = 1
	local previousSpeed, previousDistance = 0, 0
	local lastGain = 0
	ProvingGround.run(world, maxTime or 60, function(w)
		holdLane(w)
		local v = ProvingGround.speed(w)
		local t = w.time - start
		local distance = vector.magnitude(w.body.position - origin)
		local function crossed(target: number): number?
			if previousSpeed < target and v >= target then
				return t - w.dt * (v - target) / (v - previousSpeed)
			end
			return nil
		end
		result.to100 = result.to100 or crossed(100 / 3.6)
		result.to200 = result.to200 or crossed(200 / 3.6)
		if not result.quarterMile and distance >= 402.336 then
			local f = (distance - 402.336) / math.max(distance - previousDistance, 1e-9)
			result.quarterMile = t - w.dt * f
			result.quarterMileSpeed = v
		end
		if v > result.topSpeed + 0.002 then
			result.topSpeed = v
			lastGain = t
		end
		previousSpeed, previousDistance = v, distance
		return t - lastGain > 6 and result.quarterMile ~= nil
	end)
	if result.to100 and result.to200 then
		result.from100to200 = (result.to200 :: number) - (result.to100 :: number)
	end
	return result
end

export type BrakingResult = { source: "simulated", distance: number, time: number, peakDecel: number, maxYaw: number }

function ProvingGround.braking(spec: Types.VehicleSpec, fromSpeed: number, options: Options?): BrakingResult
	local o: Options = table.clone(options or {} :: Options)
	o.speed = fromSpeed
	local world = ProvingGround.new(spec, o)
	ProvingGround.run(world, 0.3)
	local v0 = ProvingGround.speed(world)
	local origin, start = world.body.position, world.time
	local peak, maxYaw = 0, 0
	world.controls.brake = 1
	ProvingGround.run(world, 40, function(w)
		holdLane(w)
		peak = math.max(peak, -w.sim.telemetry.accelLong)
		maxYaw = math.max(maxYaw, math.abs(math.atan2(-w.body.back.x, w.body.back.z)))
		return ProvingGround.speed(w) < 0.05
	end)
	-- Normalise the coast-down before the brakes were applied (d ~ v^2).
	local scale = (fromSpeed / v0) ^ 2
	return {
		source = "simulated",
		distance = vector.magnitude(world.body.position - origin) * scale,
		time = world.time - start,
		peakDecel = peak,
		maxYaw = maxYaw,
	}
end

export type SkidpadResult = {
	source: "simulated",
	lateralAccel: number,
	understeer: number,
	rollAngle: number,
	speed: number,
	-- false: engine power or time ran out first. True means that this controller reached the limit of an axle;
	-- above 100 m radius a weak car can still corner harder in a short sweep.
	limitReached: boolean,
}

--[[
	Constant-radius test (ISO 4138 style): speed rises slowly while a path controller holds
	the radius. Reports the best sustained lateral acceleration over 1 s and the understeer
	gradient (deg/g) between 0.2 g and 0.5 g. The result is what this controller can hold, a lower bound of the
	grip: above 100 m radius a weak car can reach more in a short steering sweep.
]]
function ProvingGround.skidpad(spec: Types.VehicleSpec, radius: number, options: Options?): SkidpadResult
	local o: Options = table.clone(options or {} :: Options)
	local startSpeed = math.sqrt(0.15 * 9.81 * radius)
	o.speed = startSpeed
	local world = ProvingGround.new(spec, o)
	world.body.angularVelocity = vector.create(0, -startSpeed / radius, 0) -- turning right
	local center = vector.create(radius, 0, 0)
	local target = startSpeed
	-- Every radius sweeps 0.15 g .. 1.3 g in the same time.
	local ramp = (math.sqrt(1.3 * 9.81 * radius) - startSpeed) / 75
	local limitReached = false
	local pedal = 0.12
	local best, bestRoll, bestSpeed, window = 0, 0, 0, 0
	local steerLow: number?, steerHigh: number?
	local integral = 0
	ProvingGround.run(world, 90, function(w)
		local body = w.body
		local v = ProvingGround.speed(w)
		-- The target never runs away from the car: a sudden full throttle would upset it.
		target = math.min(target + ramp * w.dt, v + 1.5)
		pedal = math.clamp(pedal + (target - v) * 0.15 * w.dt, 0, 1)
		w.controls.throttle = math.clamp((target - v) * 0.4 + pedal, 0, 1)
		local offset = body.position - center
		local distance = math.sqrt(offset.x * offset.x + offset.z * offset.z)
		local radialSpeed = (offset.x * body.velocity.x + offset.z * body.velocity.z) / distance
		local err = distance - radius
		-- The same steering angle turns with v^2, a constant gain would weave at high speed.
		local gain = math.min(1, (25 / v) ^ 2)
		integral = math.clamp(integral + err * w.dt * 0.04 * gain, -1, 1)
		local kinematic = spec.wheelbase / radius / spec.maxSteerAngle
		w.controls.steer = math.clamp(kinematic + gain * (err * 0.06 + radialSpeed * 0.12) + integral, -1, 1)
		local lateral = math.min(w.sim.telemetry.accelLat, v * v / distance) -- they differ in a slide
		if math.abs(err) < 1.5 then
			window = Mathx.damp(window, lateral, 1, w.dt)
			if window > best then
				best = window
				bestSpeed = v
				bestRoll = math.asin(math.clamp(body.right.y, -1, 1))
			end
			local angle = w.sim.telemetry.steerAngle
			if not steerLow and lateral > 0.2 * 9.81 then
				steerLow = angle
			elseif not steerHigh and lateral > 0.5 * 9.81 then
				steerHigh = angle
			end
		end
		-- Grip is used up when the car leaves the circle, full lock no longer holds it, or an axle slides past
		-- its peak. A mere loss of speed is no proof: the engine may simply be too weak.
		local function sliding(first: number, peak: number): boolean
			local a, b = w.sim.wheels[first], w.sim.wheels[first + 1]
			local loaded = if a.load > b.load then a else b
			return math.abs(loaded.tire.slipLat) > peak
		end
		limitReached = limitReached
			or math.abs(err) > 3
			or (
				lateral > 0.3 * 9.81
				and (
					w.controls.steer >= 0.98
					or sliding(1, spec.frontTire.peakSlipLat)
					or sliding(3, spec.rearTire.peakSlipLat)
				)
			)
		return math.abs(err) > 12
	end)
	return {
		source = "simulated",
		lateralAccel = best,
		understeer = if steerLow and steerHigh then math.deg(steerHigh - steerLow) / 0.3 else 0 / 0,
		rollAngle = bestRoll,
		speed = bestSpeed,
		limitReached = limitReached,
	}
end

return table.freeze(ProvingGround)
