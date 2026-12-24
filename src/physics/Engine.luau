--!strict
--!native
--[[
	Mean-value combustion engine: full-load curve, throttle lag, friction/pumping losses,
	idle governor, limiter with hysteresis, boost state, coolant temperature and fuel use.
	The crank speed itself is integrated by the drivetrain, which knows the clutch load.
]]
local Mathx = require("./Mathx")
local Types = require("./Types")
local Units = require("../shared/Units")

type EngineSpec = Types.EngineSpec

local Engine = {}

export type State = {
	omega: number, -- rad/s
	throttle: number, -- plenum-filtered
	boost: number, -- bar gauge
	limiter: boolean,
	temperature: number, -- degC coolant
	torque: number, -- last net crank torque, N*m
	running: boolean,
}

function Engine.newState(spec: EngineSpec, temperature: number): State
	return {
		omega = spec.idleRpm * Units.RADS_PER_RPM,
		throttle = 0,
		boost = 0,
		limiter = false,
		temperature = temperature,
		torque = 0,
		running = true,
	}
end

function Engine.overheatFactor(spec: EngineSpec, temperature: number): number
	return 1 - 0.6 * Mathx.smoothstep(spec.overheatTemperature, spec.overheatTemperature + 25, temperature)
end

-- Slow states: throttle plenum, boost. Called once per body step.
function Engine.updateIntake(spec: EngineSpec, state: State, pedal: number, turboHealth: number, dt: number)
	state.throttle = Mathx.damp(state.throttle, pedal, spec.throttleResponse, dt)
	if spec.aspiration == "turbo" then
		local rpm = state.omega * Units.RPM_PER_RADS
		local flow = Mathx.smoothstep(spec.boostThresholdRpm * 0.6, spec.boostFullRpm, rpm)
		local target = spec.maxBoost * flow * state.throttle * turboHealth
		-- Exhaust energy accelerates the shaft; lift-off dumps through the blow-off valve.
		local rate = if target > state.boost then spec.spoolRate * (0.15 + 0.85 * flow) else 8
		state.boost = Mathx.damp(state.boost, target, rate, dt)
	elseif spec.aspiration == "supercharged" then
		local rpm = state.omega * Units.RPM_PER_RADS
		local target = spec.maxBoost * math.clamp(rpm / spec.boostFullRpm, 0, 1) * state.throttle * turboHealth
		state.boost = Mathx.damp(state.boost, target, 25, dt)
	end
end

-- Full-load crank torque at a given speed and boost, before damage and temperature.
function Engine.fullLoadTorque(spec: EngineSpec, rpm: number, boost: number): number
	return Mathx.lookup(spec.torqueCurve, rpm) * (1 + spec.boostGain * boost)
end

-- Net crank torque for the current state. torqueCut 0..1 comes from TC / gear shifts.
function Engine.torque(spec: EngineSpec, state: State, health: number, torqueCut: number): number
	local rpm = state.omega * Units.RPM_PER_RADS
	local electric = spec.aspiration == "electric"

	if state.limiter then
		if rpm < spec.limiterRpm - 150 then
			state.limiter = false
		end
	elseif rpm > spec.limiterRpm then
		state.limiter = true
	end

	local friction = spec.frictionTorque + spec.frictionPerRads * math.max(state.omega, 0)
	if not state.running then
		return if state.omega > 1 then -friction else 0
	end

	-- Full-load curve is NET, so friction only bites as the throttle closes.
	local full = Engine.fullLoadTorque(spec, rpm, state.boost)
		* math.max(health, 0)
		* Engine.overheatFactor(spec, state.temperature)
	local throttle = state.throttle
	if not electric then
		-- Drive-by-wire: the first pedal travel already covers friction, so there is no dead
		-- zone. From 5 % on the crank delivers pedal * full load.
		local balance = friction / math.max(full + friction, 1) * Mathx.smoothstep(0, 0.05, throttle)
		throttle = balance + (1 - balance) * throttle
		-- Governor: only ever adds air, fades out just above idle.
		local idleError = (spec.idleRpm - rpm) / spec.idleRpm
		throttle = math.max(throttle, math.clamp(0.12 + idleError * 3, 0, 0.7))
	end

	local combustion = if state.limiter then 0 else throttle * (1 - torqueCut)
	return full * combustion - friction * (1 - combustion)
end

-- Returns fuel mass burned (kg). Heat split: ~1 kW coolant per kW of shaft power.
function Engine.updateThermal(
	spec: EngineSpec,
	state: State,
	speed: number,
	airTemperature: number,
	radiatorHealth: number,
	dt: number
): number
	local shaftPower = math.max(0, state.torque * state.omega)
	local rubbing = (spec.frictionTorque + spec.frictionPerRads * state.omega) * state.omega
	-- Throttling and wall losses make light load inefficient; injection stops on the overrun.
	local overrun = state.throttle < 0.02 and state.omega * Units.RPM_PER_RADS > spec.idleRpm * 1.5
	local partLoad = if overrun then 0 else 1 - state.throttle
	local heat = if spec.aspiration == "electric"
		then 0.08 * shaftPower
		else 0.85 * shaftPower + (0.5 + partLoad) * rubbing
	-- Thermostat opens 80-92 degC; the fan guarantees flow at standstill.
	local open = 0.02 + 0.98 * Mathx.smoothstep(80, 92, state.temperature)
	local flow = 0.35 + 0.65 * math.min(math.sqrt(math.max(speed, 0) / 27.8), 1.3)
	local rejected = spec.coolingCapacity * open * flow * radiatorHealth * (state.temperature - airTemperature)
	state.temperature = math.clamp(state.temperature + (heat - rejected) * dt / spec.thermalMass, -40, 220)

	if not state.running or overrun or spec.aspiration == "electric" then
		return 0
	end
	-- Friction power approximates the idle / part-load penalty on specific consumption.
	return spec.bsfc * (shaftPower + (0.6 + 0.9 * partLoad) * rubbing) / 3.6e6 * dt / 1000
end

return table.freeze(Engine)
