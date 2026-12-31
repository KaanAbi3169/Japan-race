--!strict
--[[
	Closed-form engineering figures of a VehicleSpec and the plausibility rules built on them.
	These are design checks (hand-calculation level); driving results always come from simulation.
]]
local Mathx = require("../physics/Mathx")
local Types = require("../physics/Types")
local Units = require("../shared/Units")
local Vehicle = require("../physics/Vehicle")

type VehicleSpec = Types.VehicleSpec

export type AxleFigures = {
	cornerMass: number, -- kg
	rideFrequency: number, -- Hz
	dampingRatio: number, -- mean of bump and rebound, fraction of critical
	staticCompression: number, -- m
	bumpTravel: number, -- m left before the bump stop
	rollStiffness: number, -- N*m/rad
	loadUse: number, -- static wheel load / rated tire load
	brakeUse: number, -- full-pedal brake torque / torque the tire can carry in a limit stop
}

export type Figures = {
	front: AxleFigures,
	rear: AxleFigures,
	peakTorque: number, -- N*m at the crank, full boost
	peakTorqueRpm: number,
	peakPower: number, -- W
	peakPowerRpm: number,
	powerToWeight: number, -- W/kg
	yawIndex: number, -- Izz / (m*a*b), about 1 for a front-engine car
	rollGradient: number, -- rad per g
	rollStiffnessShare: number, -- front share 0..1
	gearSpeeds: { number }, -- m/s at the redline in every gear
	rolloverMargin: number, -- cornering in g that lifts the inner wheels / grip of cold-to-warm tires on dry asphalt
	coolingMargin: number, -- heat rejected / produced at full power, 100 km/h, power-reduction limit
	clutchMargin: number, -- clutch capacity / peak torque
}

export type Finding = { code: string, message: string }
export type Findings = { errors: { Finding }, warnings: { Finding } }

local SpecAnalysis = {}

function SpecAnalysis.torqueAt(engine: Types.EngineSpec, rpm: number): number
	local boost = 0
	if engine.aspiration == "turbo" then
		boost = engine.maxBoost * Mathx.smoothstep(engine.boostThresholdRpm * 0.6, engine.boostFullRpm, rpm)
	elseif engine.aspiration == "supercharged" then
		boost = engine.maxBoost * math.clamp(rpm / engine.boostFullRpm, 0, 1)
	end
	return Mathx.lookup(engine.torqueCurve, rpm) * (1 + engine.boostGain * boost)
end

local function axle(spec: VehicleSpec, front: boolean, decel: number): AxleFigures
	local s = if front then spec.frontSuspension else spec.rearSuspension
	local tire = if front then spec.frontTire else spec.rearTire
	local track = if front then spec.trackFront else spec.trackRear
	local share = if front then spec.frontWeight else 1 - spec.frontWeight
	local mass = spec.mass * share / 2
	local static = mass * Units.GRAVITY / s.springRate
	local transfer = decel * spec.cgHeight / spec.wheelbase
	local load = spec.mass * Units.GRAVITY / 2 * math.max(share + (if front then transfer else -transfer), 0.02)
	local mu = tire.peakMuLong * (1 - tire.loadSensitivity * (load / tire.nominalLoad - 1))
	local torque = if front then spec.brakes.maxTorqueFront else spec.brakes.maxTorqueRear
	return {
		cornerMass = mass,
		rideFrequency = math.sqrt(s.springRate / mass) / (2 * math.pi),
		dampingRatio = (s.dampingBump + s.dampingRebound) / 2 / (2 * math.sqrt(s.springRate * mass)),
		staticCompression = static,
		bumpTravel = s.travel - s.bumpStopLength - static,
		rollStiffness = track * track * (s.springRate / 2 + s.antiRollRate),
		loadUse = mass * Units.GRAVITY / tire.nominalLoad,
		brakeUse = torque / (mu * load * tire.radius),
	}
end

function SpecAnalysis.figures(spec: VehicleSpec): Figures
	local engine = spec.engine
	local torque, torqueRpm, power, powerRpm = 0, 0, 0, 0
	for rpm = math.ceil(engine.idleRpm / 25) * 25, engine.redlineRpm, 25 do
		local t = SpecAnalysis.torqueAt(engine, rpm)
		local p = t * rpm * Units.RADS_PER_RPM
		if t > torque then
			torque, torqueRpm = t, rpm
		end
		if p > power then
			power, powerRpm = p, rpm
		end
	end
	-- Friction-limited deceleration in g: load-weighted mean of both axles, 0.92 for cold tires.
	local decel = 0.92
		* (spec.frontTire.peakMuLong * spec.frontWeight + spec.rearTire.peakMuLong * (1 - spec.frontWeight))
	local front, rear = axle(spec, true, decel), axle(spec, false, decel)
	local driven = if spec.drivetrain.layout == "fwd" then spec.frontTire.radius else spec.rearTire.radius
	local speeds: { number } = {}
	for i, ratio in spec.gearbox.ratios do
		speeds[i] = engine.redlineRpm * Units.RADS_PER_RPM / (ratio * spec.gearbox.finalDrive) * driven
	end
	local grip = spec.frontTire.peakMuLat * spec.frontWeight + spec.rearTire.peakMuLat * (1 - spec.frontWeight)
	local a, b = spec.wheelbase * (1 - spec.frontWeight), spec.wheelbase * spec.frontWeight
	local rollAxis = spec.frontSuspension.rollCenterHeight * spec.frontWeight
		+ spec.rearSuspension.rollCenterHeight * (1 - spec.frontWeight)
	local rollStiffness = front.rollStiffness + rear.rollStiffness
	-- Same heat split as Engine.updateThermal.
	local omega = powerRpm * Units.RADS_PER_RPM
	local rubbing = (engine.frictionTorque + engine.frictionPerRads * omega) * omega
	local heat = if engine.aspiration == "electric" then 0.08 * power else 0.85 * power + 0.5 * rubbing
	return {
		front = front,
		rear = rear,
		peakTorque = torque,
		peakTorqueRpm = torqueRpm,
		peakPower = power,
		peakPowerRpm = powerRpm,
		powerToWeight = power / spec.mass,
		yawIndex = spec.inertia.y / (spec.mass * a * b),
		rollGradient = spec.mass * Units.GRAVITY * (spec.cgHeight - rollAxis) / rollStiffness,
		rollStiffnessShare = front.rollStiffness / rollStiffness,
		gearSpeeds = speeds,
		rolloverMargin = (spec.trackFront + spec.trackRear) / (4 * spec.cgHeight) / grip,
		coolingMargin = engine.coolingCapacity * (engine.overheatTemperature - 20) / heat,
		clutchMargin = spec.gearbox.clutchCapacity / torque,
	}
end

--[[
	`tuned` relaxes the production-car limits (race cars are stiffer) and turns weak clutch,
	cooling and brakes into warnings: they are legal, and the simulation makes the player feel them.
]]
function SpecAnalysis.check(spec: VehicleSpec, tuned: boolean?): Findings
	local errors: { Finding }, warnings: { Finding } = {}, {}
	local soft = if tuned then warnings else errors
	local function report(list: { Finding }, code: string, message: string)
		table.insert(list, { code = code, message = message })
	end
	for _, message in Vehicle.validate(spec) do
		report(errors, "invalid_spec", message)
	end
	if #errors > 0 then
		return { errors = errors, warnings = warnings }
	end
	local f = SpecAnalysis.figures(spec)
	local maxFrequency, maxDamping = if tuned then 4 else 2.2, if tuned then 1.1 else 0.7
	for name, figures in { front = f.front, rear = f.rear } :: { [string]: AxleFigures } do
		local hz, zeta = figures.rideFrequency, figures.dampingRatio
		if not (hz >= 1.0 and hz <= maxFrequency) then
			report(errors, "ride_frequency", string.format("%s ride frequency %.2f Hz", name, hz))
		end
		if not (zeta >= (if tuned then 0.15 else 0.25) and zeta <= maxDamping) then
			report(errors, "damping_ratio", string.format("%s damping ratio %.2f", name, zeta))
		end
		if figures.bumpTravel < 0.02 then
			local list = if figures.bumpTravel < 0.005 then errors else warnings
			report(list, "bump_travel", string.format("%s has %.0f mm bump travel", name, figures.bumpTravel * 1000))
		end
		if figures.loadUse > 1.5 then
			report(errors, "tire_load", string.format("%s tires at %.0f %% of rated load", name, figures.loadUse * 100))
		end
	end
	if f.front.brakeUse < 1 then
		local percent = f.front.brakeUse * 100
		report(soft, "brakes_weak", string.format("front brakes reach only %.0f %% of tire grip", percent))
	end
	local balance = f.front.brakeUse / f.rear.brakeUse
	if balance < 1 then
		report(
			if balance < 0.85 then soft else warnings,
			"brakes_rear_first",
			string.format("rear wheels lock before the front ones (margin %.2f)", balance)
		)
	end
	if f.clutchMargin < 1.05 then
		local capacity = spec.gearbox.clutchCapacity
		report(soft, "clutch_overload", string.format("%.0f N*m on a %.0f N*m clutch", f.peakTorque, capacity))
	end
	if f.rolloverMargin < 0.87 then
		local percent = f.rolloverMargin * 100
		report(warnings, "rollover_risk", string.format("rolls over at %.0f %% of the tire grip", percent))
	end
	if f.coolingMargin < 1 then
		local percent = f.coolingMargin * 100
		report(soft, "cooling_deficit", string.format("cooling covers %.0f %% of full-power heat at 100 km/h", percent))
	end
	local x, y, z = spec.inertia.x, spec.inertia.y, spec.inertia.z
	if x + y <= z or y + z <= x or z + x <= y then
		report(errors, "inertia", "principal inertias violate the triangle inequality of a rigid body")
	end
	if not (f.yawIndex >= 0.7 and f.yawIndex <= 1.15) then
		report(errors, "inertia", string.format("yaw index %.2f outside 0.70..1.15", f.yawIndex))
	end
	local position = spec.enginePosition or "front"
	if not table.find({ "front", "mid", "rear" }, position) or (position ~= "front") ~= (spec.frontWeight < 0.5) then
		report(errors, "engine_position", `{position} engine with {math.round(spec.frontWeight * 100)} % front weight`)
	end
	if spec.gearbox.upshiftRpm >= spec.engine.limiterRpm then
		report(errors, "shift_point", "automatic upshift lies above the rev limiter")
	end
	local curve = spec.engine.torqueCurve
	if curve[#curve][1] < spec.engine.limiterRpm then
		report(errors, "torque_curve", "torque curve ends below the rev limiter")
	end
	return { errors = errors, warnings = warnings }
end

return table.freeze(SpecAnalysis)
