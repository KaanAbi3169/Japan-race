--!strict
--!native
--[[
	Complete vehicle simulation: 4 raycast wheels, suspension, tires, drivetrain, brakes, aero
	and driver assists acting on one rigid body.

	The host engine only offers one force per script step (60 Hz in Roblox), far too coarse for
	tire dynamics. `Vehicle.step` therefore integrates a private copy of the rigid body at
	>= 240 Hz (tires and drivetrain at 4x that) against the contact planes found by the
	raycasts, and returns the MEAN wrench. Applying that wrench over the step moves the real
	body to (almost exactly) the predicted state, which makes handling frame-rate independent.
]]
local Aero = require("./Aero")
local Drivetrain = require("./Drivetrain")
local Engine = require("./Engine")
local Mathx = require("./Mathx")
local Surfaces = require("./Surfaces")
local Tire = require("./Tire")
local Types = require("./Types")
local Units = require("../shared/Units")

type VehicleSpec = Types.VehicleSpec

local Vehicle = {}

local BODY_STEP = 1 / 240
local TIRE_SUBSTEPS = 4
local MAX_STEP = 1 / 15 -- longer host hitches are simulated as this
local YAW_RESPONSE = 8 -- 1/s
local DISC_HEAT_CAPACITY = 460 -- J/(kg K), cast iron

type WheelState = {
	mount: vector, -- body frame hardpoint relative to the centre of mass
	front: boolean,
	side: number, -- -1 left, +1 right
	staticCompression: number,
	freeLength: number, -- spring free length after preload, m
	tire: Tire.State,
	result: Tire.Result,
	brakeTemperature: number,
	absPressure: number,
	-- contact cache for the current host step
	grounded: boolean,
	point: vector,
	normal: vector,
	groundVelocity: vector,
	surface: Types.SurfaceId,
	-- per body step scratch
	compression: number,
	load: number,
	heading: vector,
	lateral: vector,
	arm: vector,
	vLong: number,
	vLat: number,
	lean: number,
	grip: number,
	sumLong: number,
	sumLat: number,
}

export type Sim = {
	spec: VehicleSpec,
	condition: Types.Condition,
	assists: Types.AssistSettings,
	engine: Engine.State,
	drivetrain: Drivetrain.State,
	omega: { number },
	wheels: { WheelState },
	steer: number, -- filtered -1..1
	fuel: number,
	torqueCut: number,
	yawReference: number, -- rad/s, lagged driver intent for stability control
	escBrake: { number },
	telemetry: Types.Telemetry,
	faults: number, -- number of rejected non-finite steps
	roadTorque: { number },
	brakeTorque: { number },
}

function Vehicle.newCondition(): Types.Condition
	local wheels = {}
	for i = 1, 4 do
		wheels[i] = { inflation = 1, brake = 1, damper = 1, toeOffset = 0, camberOffset = 0, attached = true }
	end
	return {
		engine = 1,
		turbo = 1,
		radiator = 1,
		gearbox = 1,
		clutch = 1,
		steering = 1,
		electronics = 1,
		aero = 1,
		wheels = wheels,
	}
end

function Vehicle.defaultAssists(): Types.AssistSettings
	return {
		abs = 1,
		tractionControl = 1,
		stabilityControl = 1,
		launchControl = false,
		autoShift = true,
		steerSpeedReduction = 1,
	}
end

function Vehicle.defaultEnvironment(): Types.Environment
	return {
		gravity = Units.GRAVITY,
		airDensity = 1.204,
		airTemperature = 20,
		trackTemperature = 26,
		waterDepth = 0,
		wind = vector.zero,
	}
end

function Vehicle.neutralControls(): Types.Controls
	return {
		throttle = 0,
		brake = 0,
		steer = 0,
		handbrake = 0,
		clutch = 0,
		shiftUp = false,
		shiftDown = false,
		reverseRequested = false,
	}
end

-- Reasons a spec cannot be simulated; empty list = valid.
function Vehicle.validate(spec: VehicleSpec): { string }
	local errors = {}
	local function positive(name: string, value: number)
		if not Mathx.finite(value) or value <= 0 then
			table.insert(errors, `{name} must be a positive finite number, got {value}`)
		end
	end
	positive("mass", spec.mass)
	positive("wheelbase", spec.wheelbase)
	positive("trackFront", spec.trackFront)
	positive("trackRear", spec.trackRear)
	positive("cgHeight", spec.cgHeight)
	positive("inertia.x", spec.inertia.x)
	positive("inertia.y", spec.inertia.y)
	positive("inertia.z", spec.inertia.z)
	positive("wheelInertiaFront", spec.wheelInertiaFront)
	positive("wheelInertiaRear", spec.wheelInertiaRear)
	positive("engine.inertia", spec.engine.inertia)
	positive("engine.thermalMass", spec.engine.thermalMass)
	positive("gearbox.finalDrive", spec.gearbox.finalDrive)
	positive("gearbox.reverseRatio", spec.gearbox.reverseRatio)
	if not (spec.frontWeight > 0.2 and spec.frontWeight < 0.8) then
		table.insert(errors, "frontWeight must be within 0.2..0.8")
	end
	if #spec.engine.torqueCurve < 2 then
		table.insert(errors, "engine.torqueCurve needs at least two points")
	end
	for i = 2, #spec.engine.torqueCurve do
		if spec.engine.torqueCurve[i][1] <= spec.engine.torqueCurve[i - 1][1] then
			table.insert(errors, "engine.torqueCurve rpm must be strictly ascending")
			break
		end
	end
	if #spec.gearbox.ratios < 1 then
		table.insert(errors, "gearbox.ratios is empty")
	end
	for i = 2, #spec.gearbox.ratios do
		if spec.gearbox.ratios[i] >= spec.gearbox.ratios[i - 1] then
			table.insert(errors, "gearbox.ratios must descend")
			break
		end
	end
	for name, tire in { front = spec.frontTire, rear = spec.rearTire } :: { [string]: Types.TireSpec } do
		positive(`{name}Tire.radius`, tire.radius)
		positive(`{name}Tire.nominalLoad`, tire.nominalLoad)
		positive(`{name}Tire.relaxationLong`, tire.relaxationLong)
		positive(`{name}Tire.relaxationLat`, tire.relaxationLat)
		positive(`{name}Tire.peakSlipLong`, tire.peakSlipLong)
		positive(`{name}Tire.peakSlipLat`, tire.peakSlipLat)
	end
	for name, s in
		{ front = spec.frontSuspension, rear = spec.rearSuspension } :: { [string]: Types.SuspensionAxleSpec }
	do
		positive(`{name}Suspension.springRate`, s.springRate)
		positive(`{name}Suspension.travel`, s.travel)
		local share = if name == "front" then spec.frontWeight else 1 - spec.frontWeight
		local static = spec.mass * Units.GRAVITY * share / 2 / s.springRate
		if static > s.travel - s.bumpStopLength then
			table.insert(errors, `{name}Suspension: static compression {static} m sits on the bump stop`)
		end
	end
	return errors
end

function Vehicle.new(spec: VehicleSpec, environment: Types.Environment?): Sim
	local errors = Vehicle.validate(spec)
	if #errors > 0 then
		error(`invalid vehicle spec "{spec.id}": ` .. table.concat(errors, "; "), 2)
	end
	local env = environment or Vehicle.defaultEnvironment()
	local toFront = spec.wheelbase * (1 - spec.frontWeight)
	local toRear = spec.wheelbase * spec.frontWeight

	local wheels: { WheelState } = {}
	local wheelTelemetry: { Types.WheelTelemetry } = {}
	for i = 1, 4 do
		local front = i <= 2
		local side = if i % 2 == 1 then -1 else 1
		local s = if front then spec.frontSuspension else spec.rearSuspension
		local tire = if front then spec.frontTire else spec.rearTire
		local share = if front then spec.frontWeight else 1 - spec.frontWeight
		local static = spec.mass * Units.GRAVITY * share / 2 / s.springRate
		local track = if front then spec.trackFront else spec.trackRear
		-- Hardpoint height follows from: at rest the car sits exactly at cgHeight.
		local mountHeight = tire.radius + s.freeLength - static
		wheels[i] = {
			mount = vector.create(side * track / 2, mountHeight - spec.cgHeight, if front then -toFront else toRear),
			front = front,
			side = side,
			staticCompression = static,
			freeLength = s.freeLength,
			tire = Tire.newState(env.airTemperature),
			result = { forceLong = 0, forceLat = 0, slidePower = 0, saturation = 0 },
			brakeTemperature = env.airTemperature,
			absPressure = 1,
			grounded = false,
			point = vector.zero,
			normal = vector.create(0, 1, 0),
			groundVelocity = vector.zero,
			surface = "asphalt" :: Types.SurfaceId,
			compression = 0,
			load = 0,
			heading = vector.zero,
			lateral = vector.zero,
			arm = vector.zero,
			vLong = 0,
			vLat = 0,
			lean = 0,
			grip = 0,
			sumLong = 0,
			sumLat = 0,
		}
		wheelTelemetry[i] = {
			grounded = false,
			surface = "asphalt" :: Types.SurfaceId,
			compression = 0,
			load = 0,
			angularVelocity = 0,
			steerAngle = 0,
			slipLong = 0,
			slipLat = 0,
			forceLong = 0,
			forceLat = 0,
			slidePower = 0,
			temperature = env.airTemperature,
			wear = 0,
			brakeTemperature = env.airTemperature,
			absActive = false,
		}
	end

	return {
		spec = spec,
		condition = Vehicle.newCondition(),
		assists = Vehicle.defaultAssists(),
		engine = Engine.newState(spec.engine, math.max(env.airTemperature, 80)),
		drivetrain = Drivetrain.newState(spec),
		omega = { 0, 0, 0, 0 },
		wheels = wheels,
		steer = 0,
		fuel = spec.fuelCapacity,
		torqueCut = 0,
		yawReference = 0,
		escBrake = { 0, 0, 0, 0 },
		faults = 0,
		roadTorque = { 0, 0, 0, 0 },
		brakeTorque = { 0, 0, 0, 0 },
		telemetry = {
			speed = 0,
			rpm = 0,
			gear = 1,
			shifting = false,
			throttle = 0,
			brake = 0,
			steerAngle = 0,
			boost = 0,
			engineTorque = 0,
			enginePower = 0,
			wheelPower = 0,
			engineTemperature = 0,
			limiter = false,
			fuel = spec.fuelCapacity,
			accelLong = 0,
			accelLat = 0,
			yawRate = 0,
			tractionControlActive = false,
			stabilityControlActive = false,
			wheels = wheelTelemetry,
		},
	}
end

-- Sets wheel and engine speeds consistent with a rolling start (tests, respawn, handover).
function Vehicle.setRollingSpeed(sim: Sim, speed: number)
	local spec = sim.spec
	for i = 1, 4 do
		sim.omega[i] = speed / (if i <= 2 then spec.frontTire.radius else spec.rearTire.radius)
		sim.wheels[i].tire.slipLong = 0
		sim.wheels[i].tire.slipLat = 0
	end
	local drivenRadius = if spec.drivetrain.layout == "fwd" then spec.frontTire.radius else spec.rearTire.radius
	local gear = 1
	for g = 1, #spec.gearbox.ratios do
		gear = g
		local rpm = speed / drivenRadius * Drivetrain.totalRatio(spec, g) * Units.RPM_PER_RADS
		if rpm < spec.engine.redlineRpm * 0.8 then
			break
		end
	end
	sim.drivetrain.gear = gear
	sim.drivetrain.targetGear = gear
	sim.drivetrain.shiftTimer = 0
	sim.engine.omega =
		math.max(spec.engine.idleRpm * Units.RADS_PER_RPM, speed / drivenRadius * Drivetrain.totalRatio(spec, gear))
end

local function brakeFriction(spec: Types.BrakeSpec, temperature: number): number
	-- Cold pads bite slightly less, overheated ones fade to 35 %.
	return (0.9 + 0.1 * Mathx.smoothstep(20, 120, temperature))
		* (1 - 0.65 * Mathx.smoothstep(spec.fadeStart, spec.fadeEnd, temperature))
end

local function steerLimit(sim: Sim, speed: number, bodySlip: number): number
	local spec = sim.spec
	local full = spec.maxSteerAngle
	local reduction = sim.assists.steerSpeedReduction
	if reduction <= 0 or speed < 5 then
		return full
	end
	-- Kinematic angle at the grip limit + peak slip + room to counter-steer a slide.
	local grip = spec.frontTire.peakMuLat * Units.GRAVITY
	local useful = math.atan(spec.wheelbase * grip / (speed * speed))
		+ 1.4 * math.asin(math.min(spec.frontTire.peakSlipLat, 0.9))
		+ math.abs(bodySlip)
	return full + (math.min(full, useful) - full) * reduction * Mathx.smoothstep(5, 12, speed)
end

local function updateAssists(
	sim: Sim,
	pedalBrake: number,
	controls: Types.Controls,
	speed: number,
	lateralSpeed: number,
	yawRate: number,
	steerAngle: number,
	gravity: number,
	dt: number
)
	local spec, assists = sim.spec, sim.assists
	local powered = sim.condition.electronics > 0.3
	local abs = if powered then assists.abs else 0
	local tc = if powered then assists.tractionControl else 0
	local esc = if powered then assists.stabilityControl else 0

	for i = 1, 4 do
		local w = sim.wheels[i]
		local tireSpec = if w.front then spec.frontTire else spec.rearTire
		local peak = tireSpec.peakSlipLong * Surfaces[w.surface].peakSlipScale
		local braking = pedalBrake > 0 or sim.escBrake[i] > 0
		local target = 1
		if abs > 0 and braking and math.abs(speed) > 1.5 and w.load > 0 then
			-- Limit brake torque to what the contact patch can carry, trimmed by the slip error.
			-- Uses wheel speed, not the lagging carcass slip: feeding back the latter limit-cycles.
			local slip = math.abs(sim.omega[i] * tireSpec.radius - w.vLong) / math.max(math.abs(w.vLong), 1)
			local available = w.grip * w.load * tireSpec.peakMuLong * tireSpec.radius
			local limit = available * math.clamp(1 + 1.6 * (1 - slip / peak), 0.05, 2)
			local capacity = if w.front then spec.brakes.maxTorqueFront else spec.brakes.maxTorqueRear
			local demand = math.max(pedalBrake * capacity, sim.escBrake[i])
			target = 1 - abs * (1 - math.clamp(limit / math.max(demand, 1), 0.02, 1))
		end
		w.absPressure = Mathx.damp(w.absPressure, target, 90, dt)
	end

	local cut = 0
	local ratio = math.abs(Drivetrain.totalRatio(spec, sim.drivetrain.gear))
	if tc > 0 and controls.throttle > 0 and ratio > 0 then
		-- Same principle as ABS: cap engine torque at what the driven tires can transmit.
		-- When driving off, the slip counts as average by torque share: with full steering lock the light inner
		-- wheel always slips, and reacting to it alone would leave no drive. At speed the worst wheel counts.
		local average, worst, available = 0, 0, 0
		for i = 1, 4 do
			-- A lost wheel spins freely and must not strangle the engine for the others.
			if sim.drivetrain.weights[i] > 0 and sim.condition.wheels[i].attached then
				local w = sim.wheels[i]
				local tireSpec = if w.front then spec.frontTire else spec.rearTire
				local peak = tireSpec.peakSlipLong * Surfaces[w.surface].peakSlipScale
				local rolling = math.abs(sim.omega[i] * tireSpec.radius)
				local slip = (rolling - math.abs(w.vLong)) / math.max(rolling, 2)
				worst = math.max(worst, slip / peak)
				average += math.max(slip / peak, 0) * sim.drivetrain.weights[i]
				available += w.grip * w.load * tireSpec.peakMuLong * tireSpec.radius
			end
		end
		local engineTorque = Engine.fullLoadTorque(spec.engine, sim.engine.omega * Units.RPM_PER_RADS, sim.engine.boost)
		local demand = engineTorque * sim.engine.throttle * ratio * spec.gearbox.efficiency
		local slipping = math.lerp(average, worst, Mathx.smoothstep(4, 10, math.abs(speed)))
		local limit = available * math.clamp(1 + 1.6 * (1 - slipping), 0.05, 2)
		cut = tc * (1 - math.clamp(limit / math.max(demand, 1), 0.03, 1))
	end
	sim.telemetry.tractionControlActive = cut > 0.02

	for i = 1, 4 do
		sim.escBrake[i] = 0
	end
	local escActive = false
	if esc > 0 and speed > 6 and controls.handbrake < 0.1 then
		local characteristic = 0.0025 * speed * speed
		local desired = -speed * steerAngle / (spec.wheelbase + characteristic)
		local limit = 0.95 * spec.frontTire.peakMuLat * Surfaces[sim.wheels[1].surface].grip * gravity / speed
		-- The body needs time to follow the wheel; an unlagged target would fight every slalom.
		sim.yawReference = Mathx.damp(sim.yawReference, math.clamp(desired, -limit, limit), YAW_RESPONSE, dt)
		desired = sim.yawReference
		local err = yawRate - desired -- + = rotating too much to the left
		local slipAngle = math.atan2(lateralSpeed, speed)
		local over = math.abs(yawRate) > math.abs(desired) or yawRate * desired < 0
		local threshold = 0.10
		if over and (math.abs(err) > threshold or math.abs(slipAngle) > 0.12) then
			local strength = math.clamp(
				(math.abs(err) - threshold) * 2.5 + math.max(0, math.abs(slipAngle) - 0.12) * 4,
				0,
				1
			) * esc
			-- Turning too far left -> brake the outer (right) front wheel.
			local index = if err > 0 then 2 else 1
			sim.escBrake[index] = strength * spec.brakes.maxTorqueFront * 0.8
			cut = math.max(cut, strength)
			escActive = strength > 0.02
		elseif not over and math.abs(err) > threshold * 1.5 and speed > 10 then
			local strength = math.clamp((math.abs(err) - threshold * 1.5) * 1.5, 0, 0.6) * esc
			local index = if desired > 0 then 3 else 4
			sim.escBrake[index] = strength * spec.brakes.maxTorqueRear * 0.5
			cut = math.max(cut, strength * 0.7)
			escActive = strength > 0.02
		end
	else
		sim.yawReference = yawRate
	end
	sim.telemetry.stabilityControlActive = escActive

	-- Launch control: hold a fixed rpm while the car is still held on the brake.
	if
		powered
		and assists.launchControl
		and math.abs(speed) < 1
		and controls.brake > 0.1
		and controls.throttle > 0.5
	then
		local rpm = sim.engine.omega * Units.RPM_PER_RADS
		local target = spec.engine.idleRpm + 0.45 * (spec.engine.redlineRpm - spec.engine.idleRpm)
		cut = math.max(cut, math.clamp((rpm - target) / 300, 0, 1))
	end

	local rate = if cut > sim.torqueCut then 40 else 15
	sim.torqueCut = Mathx.damp(sim.torqueCut, cut, rate, dt)
end

local function resetTransients(sim: Sim)
	for i = 1, 4 do
		sim.omega[i] = 0
		sim.escBrake[i] = 0
		local w = sim.wheels[i]
		w.tire = Tire.newState(20)
		w.absPressure = 1
		w.brakeTemperature = 20
		w.result.forceLong, w.result.forceLat, w.result.slidePower, w.result.saturation = 0, 0, 0, 0
	end
	sim.engine = Engine.newState(sim.spec.engine, 80)
	sim.drivetrain = Drivetrain.newState(sim.spec)
	sim.steer = 0
	sim.torqueCut = 0
	sim.yawReference = 0
end
Vehicle.resetTransients = resetTransients

--[[
	Advances the simulation by dt and returns the mean force and torque (world, about the
	centre of mass, WITHOUT gravity) the host must apply during this step.
	`body` is read only.
]]
function Vehicle.step(
	sim: Sim,
	body: Types.BodyState,
	controls: Types.Controls,
	query: Types.GroundQuery,
	env: Types.Environment,
	hostDt: number
): (vector, vector)
	if
		not (hostDt > 0)
		or not Mathx.finite(hostDt)
		or not Mathx.finiteVector(body.position)
		or not Mathx.finiteVector(body.velocity)
		or not Mathx.finiteVector(body.angularVelocity)
	then
		sim.faults += 1
		return vector.zero, vector.zero
	end

	local spec, condition, engine, drivetrain = sim.spec, sim.condition, sim.engine, sim.drivetrain
	local telemetry = sim.telemetry
	local duration = math.min(hostDt, MAX_STEP)
	local steps = math.max(1, math.ceil(duration / BODY_STEP - 1e-6))
	local dt = duration / steps
	local tireDt = dt / TIRE_SUBSTEPS

	local function input(x: number, lo: number, hi: number): number
		return if x == x then math.clamp(x, lo, hi) else 0
	end
	local throttleIn = input(controls.throttle, 0, 1)
	local brakeIn = input(controls.brake, 0, 1)
	local steerIn = input(controls.steer, -1, 1)
	local handbrakeIn = input(controls.handbrake, 0, 1)

	local position = body.position
	local right, up, back = body.right, body.up, body.back
	local velocity, spin = body.velocity, body.angularVelocity

	-- Contact search, once per host step.
	for i = 1, 4 do
		local w = sim.wheels[i]
		local s = if w.front then spec.frontSuspension else spec.rearSuspension
		local radius = (if w.front then spec.frontTire else spec.rearTire).radius
		local origin = position + right * w.mount.x + up * w.mount.y + back * w.mount.z
		local reach = s.freeLength + radius
		-- Margin: the wheel may touch down within this step.
		local margin = 0.05 + math.max(0, -vector.dot(velocity, up)) * duration
		-- Start above the hardpoint so a bottomed-out wheel never starts below the road.
		local lift = 0.35
		local hit = if condition.wheels[i].attached then query(origin + up * lift, -up, reach + lift + margin) else nil
		if hit and vector.dot(hit.normal, up) > 0.25 then
			w.grounded = true
			w.point = origin + up * (lift - hit.distance)
			w.normal = hit.normal
			w.surface = hit.surface
			w.groundVelocity = hit.velocity
		else
			w.grounded = false
		end
	end

	local totalForce, totalTorque = vector.zero, vector.zero
	local wheelPowerSum, burned = 0, 0
	local torqueSum = 0
	local oneShot: Types.Controls = controls
	local frontRadius, rearRadius = spec.frontTire.radius, spec.rearTire.radius
	local drivenRadius = if spec.drivetrain.layout == "fwd" then frontRadius else rearRadius
	local steerAngle = 0

	for step = 1, steps do
		local forward = -back
		local speed = vector.dot(velocity, forward)
		local lateralSpeed = vector.dot(velocity, right)
		local yawRate = vector.dot(spin, up)

		-- Steering ---------------------------------------------------------------
		sim.steer = Mathx.approach(sim.steer, steerIn, spec.steerRate * dt)
		local bodySlip = if speed > 3 then math.atan2(lateralSpeed, speed) else 0
		steerAngle = sim.steer * steerLimit(sim, math.abs(speed), bodySlip) * condition.steering

		updateAssists(sim, brakeIn, controls, speed, lateralSpeed, yawRate, steerAngle, env.gravity, dt)

		-- Engine and gearbox control -----------------------------------------------
		local rpm = engine.omega * Units.RPM_PER_RADS
		local w4 = drivetrain.weights
		local shaft = 0
		for i = 1, 4 do
			shaft += w4[i] * sim.omega[i]
		end
		local inputRpm = math.abs(shaft * Drivetrain.totalRatio(spec, drivetrain.gear)) * Units.RPM_PER_RADS
		local drivenGrounded = (w4[1] > 0 and (sim.wheels[1].grounded or sim.wheels[2].grounded))
			or (w4[3] > 0 and (sim.wheels[3].grounded or sim.wheels[4].grounded))
		if step == 2 and (controls.shiftUp or controls.shiftDown) then
			-- Edge requests must act once per host step, not once per substep.
			oneShot = table.clone(controls)
			oneShot.shiftUp = false
			oneShot.shiftDown = false
		end
		Drivetrain.updateControl(
			spec,
			drivetrain,
			rpm,
			oneShot,
			sim.assists,
			condition,
			speed,
			drivenRadius,
			inputRpm,
			Engine.fullLoadTorque(spec.engine, rpm, engine.boost)
				* (1 - sim.torqueCut)
				* condition.engine
				* Engine.overheatFactor(spec.engine, engine.temperature),
			engine.torque,
			drivenGrounded,
			dt
		)
		local stalled = rpm < spec.engine.idleRpm * 0.35 and spec.engine.aspiration ~= "electric"
		if sim.fuel <= 0 or condition.engine <= 0 or (engine.running and stalled) then
			engine.running = false
		elseif not engine.running then
			-- Starter motor: automatic cars restart on throttle, manuals need the clutch.
			-- Rolling in gear drags the engine up to speed, which starts it as well.
			if sim.assists.autoShift or controls.clutch > 0.8 or rpm > spec.engine.idleRpm * 0.8 then
				engine.running = true
				engine.omega = math.max(engine.omega, spec.engine.idleRpm * Units.RADS_PER_RPM * 0.9)
			end
		end
		Engine.updateIntake(spec.engine, engine, throttleIn, condition.turbo, dt)
		local shiftCut = if drivetrain.shiftTimer > 0 then 1 else 0

		-- Suspension ---------------------------------------------------------------
		for i = 1, 4 do
			local w = sim.wheels[i]
			w.compression = 0
			w.load = 0
			w.sumLong = 0
			w.sumLat = 0
			if w.grounded then
				local radius = if w.front then frontRadius else rearRadius
				local mount = right * w.mount.x + up * w.mount.y + back * w.mount.z
				local cosine = math.max(vector.dot(up, w.normal), 0.2)
				local distance = vector.dot(position + mount - w.point, w.normal) / cosine
				w.compression = w.freeLength + radius - distance
				w.arm = mount - up * distance
			end
		end
		for i = 1, 4 do
			local w = sim.wheels[i]
			if w.compression > 0 then
				local s = if w.front then spec.frontSuspension else spec.rearSuspension
				local other = sim.wheels[if w.side < 0 then i + 1 else i - 1]
				local contactVelocity = velocity + vector.cross(spin, w.arm) - w.groundVelocity
				local rate = -vector.dot(contactVelocity, w.normal) -- + = compressing
				local x = w.compression
				local force = s.springRate * x
				local intoStop = x - (s.travel - s.bumpStopLength)
				if intoStop > 0 then
					local t = intoStop / s.bumpStopLength
					force += s.bumpStopRate * intoStop * math.min(t, 1) + 6 * s.bumpStopRate * math.max(0, x - s.travel)
				end
				local c = (if rate > 0 then s.dampingBump else s.dampingRebound) * condition.wheels[i].damper
				-- Digressive valve: 40 % slope above 0.3 m/s so kerbs don't launch the car.
				local knee = 0.3
				local magnitude = math.abs(rate)
				local effective = if magnitude > knee then knee + 0.4 * (magnitude - knee) else magnitude
				force += c * (if rate > 0 then effective else -effective)
				force += s.antiRollRate * (x - math.max(other.compression, 0))
				w.load = math.clamp(force, 0, 12 * spec.mass * Units.GRAVITY / 4)

				-- Wheel heading on the road plane
				local toe = -w.side * s.toe + condition.wheels[i].toeOffset
				local angle = toe
				if w.front and steerAngle ~= 0 then
					local delta = math.abs(steerAngle)
					local turn = if steerAngle > 0 then 1 else -1
					local turnRadius = spec.wheelbase / math.tan(math.max(delta, 1e-5))
					-- side*turn = +1: inner wheel
					local ideal =
						math.atan(spec.wheelbase / math.max(turnRadius - w.side * turn * spec.trackFront / 2, 0.1))
					angle += turn * (delta + (ideal - delta) * spec.ackermann)
				end
				telemetry.wheels[i].steerAngle = angle
				local direction = forward * math.cos(angle) + right * math.sin(angle)
				direction = vector.normalize(direction - w.normal * vector.dot(direction, w.normal))
				w.heading = direction
				w.lateral = vector.cross(direction, w.normal) -- points right
				w.vLong = vector.dot(contactVelocity, direction)
				w.vLat = vector.dot(contactVelocity, w.lateral)

				local camber = s.camber - s.camberGain * (x - w.staticCompression) + condition.wheels[i].camberOffset
				w.lean = w.side * camber + vector.dot(up, w.lateral)
			elseif w.front then
				telemetry.wheels[i].steerAngle = steerAngle
			end
		end

		-- Load transfer that goes through the links instead of the springs.
		for axle = 1, 3, 2 do
			local l, r = sim.wheels[axle], sim.wheels[axle + 1]
			if l.load > 0 and r.load > 0 then
				local s = if axle == 1 then spec.frontSuspension else spec.rearSuspension
				local track = if axle == 1 then spec.trackFront else spec.trackRear
				-- Force to the right loads the left wheel.
				local transfer = (l.result.forceLat + r.result.forceLat) * s.rollCenterHeight / track
				transfer = math.clamp(transfer, -r.load * 0.9, l.load * 0.9)
				if transfer > 0 then
					transfer = math.min(transfer, r.load * 0.9)
				else
					transfer = math.max(transfer, -l.load * 0.9)
				end
				l.load += transfer
				r.load -= transfer
			end
		end

		-- Brakes -------------------------------------------------------------------
		for i = 1, 4 do
			local w = sim.wheels[i]
			local tireSpec = if w.front then spec.frontTire else spec.rearTire
			local surface = Surfaces[w.surface]
			local wheelCondition = condition.wheels[i]
			local friction = brakeFriction(spec.brakes, w.brakeTemperature) * wheelCondition.brake
			local capacity = if w.front then spec.brakes.maxTorqueFront else spec.brakes.maxTorqueRear
			local torque = math.max(brakeIn * capacity, sim.escBrake[i]) * w.absPressure * friction
			if not w.front then
				torque += handbrakeIn * spec.brakes.handbrakeTorque * friction
			end
			local flat = 1 + 6 * (1 - wheelCondition.inflation)
			local rolling = tireSpec.rollingResistance * surface.rollingResistance * flat * w.load * tireSpec.radius
			sim.brakeTorque[i] = torque + rolling

			local discMass = if w.front then spec.brakes.discMassFront else spec.brakes.discMassRear
			local heat = torque * math.abs(sim.omega[i])
			local cooling = spec.brakes.coolingRate * (0.15 + 0.85 * math.min(math.abs(speed) / 30, 1.5))
			w.brakeTemperature = env.airTemperature
				+ (w.brakeTemperature - env.airTemperature) * math.exp(-cooling * dt)
				+ heat * dt / (discMass * DISC_HEAT_CAPACITY)

			w.grip = if w.load > 0
				then Tire.gripFactor(
					tireSpec,
					w.tire,
					surface,
					w.load,
					wheelCondition.inflation,
					env.waterDepth,
					math.abs(w.vLong)
				) * (1 - math.min(3 * w.lean * w.lean, 0.3))
				else 0
		end

		-- Tires + drivetrain at the fast rate -----------------------------------------
		local engineTorqueSum = 0
		for _ = 1, TIRE_SUBSTEPS do
			for i = 1, 4 do
				local w = sim.wheels[i]
				local tireSpec = if w.front then spec.frontTire else spec.rearTire
				Tire.step(
					tireSpec,
					w.tire,
					Surfaces[w.surface],
					w.grip,
					w.load,
					w.vLong,
					w.vLat,
					sim.omega[i],
					w.lean,
					tireDt,
					w.result
				)
				w.sumLong += w.result.forceLong
				w.sumLat += w.result.forceLat
				sim.roadTorque[i] = -w.result.forceLong * tireSpec.radius
			end
			local torque = Engine.torque(spec.engine, engine, condition.engine, math.max(sim.torqueCut, shiftCut))
			engine.torque = torque
			engineTorqueSum += torque
			Drivetrain.substep(
				spec,
				drivetrain,
				engine,
				torque,
				condition.clutch,
				sim.omega,
				sim.roadTorque,
				sim.brakeTorque,
				tireDt
			)
		end
		torqueSum += engineTorqueSum / TIRE_SUBSTEPS

		-- Assemble the wrench ------------------------------------------------------
		local force, torque = vector.zero, vector.zero
		for i = 1, 4 do
			local w = sim.wheels[i]
			if w.load > 0 then
				local tireSpec = if w.front then spec.frontTire else spec.rearTire
				local long, lat = w.sumLong / TIRE_SUBSTEPS, w.sumLat / TIRE_SUBSTEPS
				local planar = w.heading * long
				local side = w.lateral * lat
				-- w.load already contains the link-borne transfer; together with the side force
				-- at ground level this equals a side force acting at the roll centre height.
				local normalForce = w.normal * w.load
				force += planar + side + normalForce
				torque += vector.cross(w.arm, planar + side + normalForce)
				wheelPowerSum += long * w.vLong
				Tire.updateThermal(tireSpec, w.tire, w.result.slidePower, w.load, math.abs(w.vLong), env, dt)
			else
				Tire.updateThermal(
					if w.front then spec.frontTire else spec.rearTire,
					w.tire,
					0,
					0,
					math.abs(speed),
					env,
					dt
				)
			end
		end

		local heightFront = 0.5
			* (
				sim.wheels[1].staticCompression
				- sim.wheels[1].compression
				+ sim.wheels[2].staticCompression
				- sim.wheels[2].compression
			)
		local heightRear = 0.5
			* (
				sim.wheels[3].staticCompression
				- sim.wheels[3].compression
				+ sim.wheels[4].staticCompression
				- sim.wheels[4].compression
			)
		local reference = spec.aero.referenceHeight
		local drag, downFront, downRear = Aero.evaluate(
			spec.aero,
			condition.aero,
			env.airDensity,
			velocity - env.wind,
			right,
			forward,
			reference + heightFront,
			reference + heightRear
		)
		force += drag - up * (downFront + downRear)
		torque += vector.cross(back * sim.wheels[1].mount.z, -up * downFront)
		torque += vector.cross(back * sim.wheels[3].mount.z, -up * downRear)

		burned += Engine.updateThermal(spec.engine, engine, speed, env.airTemperature, condition.radiator, dt)

		totalForce += force
		totalTorque += torque

		-- Private rigid body (semi-implicit Euler, gyroscopic term in body axes)
		velocity += (force / spec.mass - vector.create(0, env.gravity, 0)) * dt
		spin = Mathx.integrateSpin(spin, torque, spec.inertia, right, up, back, dt)
		position += velocity * dt
		right, up, back = Mathx.integrateBasis(right, up, spin, dt)
	end

	local meanForce, meanTorque = totalForce / steps, totalTorque / steps
	if not Mathx.finiteVector(meanForce) or not Mathx.finiteVector(meanTorque) or not Mathx.finite(engine.omega) then
		sim.faults += 1
		resetTransients(sim)
		return vector.zero, vector.zero
	end

	sim.fuel = math.max(0, sim.fuel - burned)

	-- Telemetry ---------------------------------------------------------------------
	local forward = -body.back
	telemetry.speed = vector.dot(body.velocity, forward)
	telemetry.rpm = engine.omega * Units.RPM_PER_RADS
	telemetry.gear = drivetrain.gear
	telemetry.shifting = drivetrain.shiftTimer > 0
	telemetry.throttle = engine.throttle * (1 - sim.torqueCut)
	telemetry.brake = brakeIn
	telemetry.steerAngle = steerAngle
	telemetry.boost = engine.boost
	telemetry.engineTorque = torqueSum / steps
	telemetry.enginePower = telemetry.engineTorque * engine.omega
	telemetry.wheelPower = wheelPowerSum / steps
	telemetry.engineTemperature = engine.temperature
	telemetry.limiter = engine.limiter
	telemetry.fuel = sim.fuel
	telemetry.accelLong = vector.dot(meanForce, forward) / spec.mass
	telemetry.accelLat = vector.dot(meanForce, body.right) / spec.mass
	telemetry.yawRate = vector.dot(body.angularVelocity, body.up)
	for i = 1, 4 do
		local w, t = sim.wheels[i], telemetry.wheels[i]
		t.grounded = w.load > 0
		t.surface = w.surface
		t.compression = w.compression
		t.load = w.load
		t.angularVelocity = sim.omega[i]
		t.slipLong = w.tire.slipLong
		t.slipLat = w.tire.slipLat
		t.forceLong = w.sumLong / TIRE_SUBSTEPS
		t.forceLat = w.sumLat / TIRE_SUBSTEPS
		t.slidePower = w.result.slidePower
		t.temperature = w.tire.surfaceTemperature
		t.wear = w.tire.wear
		t.brakeTemperature = w.brakeTemperature
		t.absActive = w.absPressure < 0.98 and brakeIn > 0
	end
	return meanForce, meanTorque
end

return table.freeze(Vehicle)
