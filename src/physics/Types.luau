--!strict
--[[
	Shared physics contracts. SI units everywhere (m, kg, s, N, N*m, rad, degC).

	Frame convention (identical to Roblox and right-handed):
	  +X = right, +Y = up, -Z = forward.
	Scalars named "long"/"x-slip" are positive forward; "lat" positive right.

	Wheel order: 1 = front left, 2 = front right, 3 = rear left, 4 = rear right.
	Vectors use the Luau `vector` primitive, which IS Vector3 inside Roblox and a
	plain 3-float value elsewhere, so this package has no engine dependency.
]]

export type SurfaceId = "asphalt" | "concrete" | "gravel" | "grass" | "snow" | "ice"

export type Surface = {
	grip: number, -- multiplier on tire friction
	rollingResistance: number, -- multiplier on tire rolling resistance
	peakSlipScale: number, -- loose surfaces peak at larger slip
	slideRatio: number?, -- overrides compound slide/peak ratio
	wetness: number, -- 0..1, how strongly standing water affects this surface
}

export type BodyState = {
	position: vector, -- world position of the centre of mass
	right: vector, -- orthonormal world basis
	up: vector,
	back: vector, -- = -forward
	velocity: vector,
	angularVelocity: vector, -- world, rad/s
}

-- Returns nil when nothing was hit. `distance` is measured from origin along direction.
export type GroundHit = {
	distance: number,
	normal: vector,
	surface: SurfaceId,
	-- Velocity of the ground at the contact (moving platforms); zero vector if static.
	velocity: vector,
}
export type GroundQuery = (origin: vector, direction: vector, maxDistance: number) -> GroundHit?

export type Environment = {
	gravity: number, -- m/s^2, positive
	airDensity: number, -- kg/m^3
	airTemperature: number, -- degC
	trackTemperature: number, -- degC
	waterDepth: number, -- mm of standing water
	wind: vector, -- world m/s
}

export type Controls = {
	throttle: number, -- 0..1
	brake: number, -- 0..1
	steer: number, -- -1 (left) .. 1 (right)
	handbrake: number, -- 0..1
	clutch: number, -- 0..1 pedal, 1 = fully disengaged (manual gearbox only)
	-- Edge-triggered requests; the simulation consumes and clears nothing, callers must reset.
	shiftUp: boolean,
	shiftDown: boolean,
	reverseRequested: boolean, -- automatic gearboxes: driver wants R
}

export type AssistSettings = {
	abs: number, -- 0 = off, 1 = full
	tractionControl: number,
	stabilityControl: number,
	launchControl: boolean,
	autoShift: boolean,
	steerSpeedReduction: number, -- 0..1
}

export type TireSpec = {
	compound: string,
	radius: number,
	width: number,
	peakMuLong: number,
	peakMuLat: number,
	nominalLoad: number, -- N, load at which peakMu is quoted
	loadSensitivity: number, -- relative mu loss per +100 % nominal load
	peakSlipLong: number, -- slip ratio at peak force
	peakSlipLat: number, -- |sin(slip angle)| at peak force
	slideRatio: number, -- sliding / peak friction
	relaxationLong: number, -- m
	relaxationLat: number, -- m
	rollingResistance: number,
	optimalTemperature: number, -- degC
	temperatureWindow: number, -- degC, half width at ~5 % grip loss
	wearRate: number, -- wear per MJ of sliding energy
	wetGrip: number, -- grip multiplier on a damp surface
	treadDepth: number, -- mm when new
	optimalPressure: number, -- bar
	camberThrust: number, -- lateral slip-equivalent per rad of camber
}

export type SuspensionAxleSpec = {
	springRate: number, -- N/m at the wheel
	freeLength: number, -- m, hardpoint -> wheel centre at full droop
	travel: number, -- m, total travel from full droop to metal
	bumpStopLength: number, -- m, last part of travel with progressive stop
	bumpStopRate: number, -- N/m added at the stop
	dampingBump: number, -- N*s/m
	dampingRebound: number, -- N*s/m
	antiRollRate: number, -- N/m of left/right compression difference
	rollCenterHeight: number, -- m above ground
	camber: number, -- rad, negative = top leans inwards
	camberGain: number, -- rad per m of compression
	toe: number, -- rad per wheel, positive = toe-in
}

export type EngineSpec = {
	name: string,
	aspiration: "na" | "turbo" | "supercharged" | "electric",
	displacement: number?, -- litres, combustion engines only
	torqueCurve: { { number } }, -- { {rpm, N*m}, ... } full load WITHOUT boost, ascending rpm
	idleRpm: number,
	redlineRpm: number,
	limiterRpm: number,
	inertia: number, -- kg*m^2 including flywheel
	frictionTorque: number, -- N*m at 0 rpm
	frictionPerRads: number, -- N*m per rad/s
	throttleResponse: number, -- 1/s
	maxBoost: number, -- bar gauge
	boostGain: number, -- relative torque gain per bar
	boostThresholdRpm: number,
	boostFullRpm: number,
	spoolRate: number, -- 1/s at full flow
	bsfc: number, -- g/kWh at best point
	coolingCapacity: number, -- W per K at 100 km/h
	thermalMass: number, -- J/K
	overheatTemperature: number, -- degC where power reduction begins
}

export type GearboxSpec = {
	kind: "manual" | "automatic" | "dct",
	ratios: { number }, -- forward gears
	reverseRatio: number, -- positive
	finalDrive: number,
	shiftTime: number, -- s
	efficiency: number,
	clutchCapacity: number, -- N*m
	upshiftRpm: number,
	downshiftRpm: number,
}

export type DifferentialSpec = {
	preload: number, -- N*m
	powerLock: number, -- 0..1 fraction of input torque available as locking torque
	coastLock: number,
}

export type DrivetrainSpec = {
	layout: "fwd" | "rwd" | "awd",
	frontTorqueShare: number, -- used by awd only
	front: DifferentialSpec,
	rear: DifferentialSpec,
	center: DifferentialSpec,
}

export type BrakeSpec = {
	maxTorqueFront: number, -- N*m per wheel
	maxTorqueRear: number,
	handbrakeTorque: number, -- N*m per rear wheel
	discMassFront: number, -- kg per disc
	discMassRear: number,
	coolingRate: number, -- 1/s at 30 m/s
	fadeStart: number, -- degC
	fadeEnd: number, -- degC, where only minimum friction remains
}

export type AeroSpec = {
	dragArea: number, -- Cd*A, m^2
	liftAreaFront: number, -- Cl*A, positive = downforce
	liftAreaRear: number,
	sideArea: number, -- lateral drag area
	referenceHeight: number, -- m ride height at which values are quoted
	groundEffect: number, -- relative downforce gain at zero ride height
}

export type VehicleSpec = {
	id: string,
	enginePosition: ("front" | "mid" | "rear")?, -- nil = front; used by damage and visuals
	mass: number, -- kg incl. driver
	wheelbase: number,
	trackFront: number,
	trackRear: number,
	cgHeight: number, -- above ground in the rest pose
	frontWeight: number, -- 0..1 static front share
	inertia: vector, -- principal, body axes: x pitch, y yaw, z roll
	length: number,
	width: number,
	height: number,
	wheelInertiaFront: number,
	wheelInertiaRear: number,
	maxSteerAngle: number, -- rad, mean of both front wheels at full lock
	steerRate: number, -- 1/s, full input per second
	ackermann: number, -- 0 = parallel, 1 = full Ackermann
	frontTire: TireSpec,
	rearTire: TireSpec,
	frontSuspension: SuspensionAxleSpec,
	rearSuspension: SuspensionAxleSpec,
	engine: EngineSpec,
	gearbox: GearboxSpec,
	drivetrain: DrivetrainSpec,
	brakes: BrakeSpec,
	aero: AeroSpec,
	fuelCapacity: number, -- kg
}

--[[
	Condition: everything that damage and wear feed INTO the simulation.
	1 = perfect. Written by the damage/repair packages, read by physics.
]]
export type WheelCondition = {
	inflation: number, -- 1 = nominal, 0 = flat
	brake: number,
	damper: number,
	toeOffset: number, -- rad, + steers the wheel to the right
	camberOffset: number, -- rad
	attached: boolean,
}

export type Condition = {
	engine: number,
	turbo: number,
	radiator: number,
	gearbox: number,
	clutch: number,
	steering: number, -- 0 = no steering authority left
	electronics: number, -- below 0.3 assists fail
	aero: number,
	wheels: { WheelCondition },
}

export type WheelTelemetry = {
	grounded: boolean,
	surface: SurfaceId,
	compression: number,
	load: number,
	angularVelocity: number,
	steerAngle: number,
	slipLong: number,
	slipLat: number,
	forceLong: number,
	forceLat: number,
	slidePower: number, -- W dissipated by sliding; drives smoke + skid audio
	temperature: number,
	wear: number,
	brakeTemperature: number,
	absActive: boolean,
}

export type Telemetry = {
	speed: number, -- m/s, signed forward
	rpm: number,
	gear: number, -- -1, 0, 1..n
	shifting: boolean,
	throttle: number, -- after assists
	brake: number,
	steerAngle: number,
	boost: number,
	engineTorque: number,
	enginePower: number, -- W at the crank
	wheelPower: number, -- W delivered to the contact patches
	engineTemperature: number,
	limiter: boolean,
	fuel: number, -- kg
	accelLong: number, -- m/s^2 body frame
	accelLat: number,
	yawRate: number, -- rad/s, + = turning left (right-handed about +Y)
	tractionControlActive: boolean,
	stabilityControlActive: boolean,
	wheels: { WheelTelemetry },
}

-- Mean wrench over the step, world space, about the centre of mass. Gravity NOT included.
export type Wrench = {
	force: vector,
	torque: vector,
}

return {}
