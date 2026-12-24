--!strict
--!native
--[[
	Clutch, gearbox and differentials coupled to the four wheels.

	All friction couplings (clutch, LSD, centre lock, brakes) are solved as "torque that would
	lock the two sides within this substep, clamped to the friction capacity". That handles
	stick and slip with one expression, cannot overshoot and is stable at any substep length.
]]
local Engine = require("./Engine")
local Mathx = require("./Mathx")
local Types = require("./Types")
local Units = require("../shared/Units")

type VehicleSpec = Types.VehicleSpec

local Drivetrain = {}

export type State = {
	gear: number, -- -1 R, 0 N, 1..n
	targetGear: number,
	shiftTimer: number, -- s remaining, 0 = engaged
	cooldown: number,
	engagement: number, -- 0..1 clutch torque capacity fraction
	weights: { number }, -- torque split per wheel, sums to 1
	inertia: { number },
	clutchSlip: number, -- rad/s
	clutchHeat: number, -- W, for wear models
	overRev: number, -- rad/s above limiter (money shifts)
}

function Drivetrain.newState(spec: VehicleSpec): State
	local layout = spec.drivetrain.layout
	local front = if layout == "fwd" then 1 elseif layout == "rwd" then 0 else spec.drivetrain.frontTorqueShare
	return {
		gear = 1,
		targetGear = 1,
		shiftTimer = 0,
		cooldown = 0,
		engagement = 0,
		weights = { front / 2, front / 2, (1 - front) / 2, (1 - front) / 2 },
		inertia = { spec.wheelInertiaFront, spec.wheelInertiaFront, spec.wheelInertiaRear, spec.wheelInertiaRear },
		clutchSlip = 0,
		clutchHeat = 0,
		overRev = 0,
	}
end

function Drivetrain.totalRatio(spec: VehicleSpec, gear: number): number
	local g = spec.gearbox
	if gear == 0 then
		return 0
	elseif gear < 0 then
		return -g.reverseRatio * g.finalDrive
	end
	return g.ratios[gear] * g.finalDrive
end

local function beginShift(spec: VehicleSpec, state: State, gear: number, gearboxHealth: number)
	state.targetGear = gear
	-- Worn synchronisers shift up to 2.5x slower.
	state.shiftTimer = spec.gearbox.shiftTime * (1 + 1.5 * (1 - gearboxHealth))
	state.cooldown = state.shiftTimer + 0.35
end

-- Gear selection and clutch actuator. Once per body step.
function Drivetrain.updateControl(
	spec: VehicleSpec,
	state: State,
	engineRpm: number,
	controls: Types.Controls,
	assists: Types.AssistSettings,
	condition: Types.Condition,
	speed: number, -- signed forward speed
	wheelRadius: number,
	inputRpm: number, -- gearbox input shaft, |rpm|
	engineTorque: number, -- full-load torque available right now, N*m
	grounded: boolean,
	dt: number
)
	local box = spec.gearbox
	local top = #box.ratios
	local auto = assists.autoShift
	state.cooldown = math.max(0, state.cooldown - dt)

	local function rpmAt(gear: number, v: number): number
		return math.abs(v / wheelRadius * Drivetrain.totalRatio(spec, gear)) * Units.RPM_PER_RADS
	end

	if state.shiftTimer > 0 then
		state.shiftTimer = math.max(0, state.shiftTimer - dt)
		if state.shiftTimer <= box.shiftTime * 0.5 then
			state.gear = state.targetGear
		end
	elseif controls.reverseRequested and state.gear ~= -1 then
		if speed < 1 then
			beginShift(spec, state, -1, condition.gearbox)
		end
	elseif state.gear == -1 then
		if (auto and not controls.reverseRequested or controls.shiftUp) and speed > -1 then
			beginShift(spec, state, 1, condition.gearbox)
		end
	elseif auto then
		if state.cooldown <= 0 and grounded and state.gear >= 1 then
			local load = controls.throttle
			local idle = spec.engine.idleRpm
			local up = idle * 2.2 + (box.upshiftRpm - idle * 2.2) * load
			local down = idle * 1.5 + (box.downshiftRpm - idle * 1.5) * load
			-- Speed at which `gear` drops to gear - 1, kept clear of the upshift point of gear - 1.
			local function downPoint(gear: number): number
				return math.min(down, up * box.ratios[gear] / box.ratios[gear - 1] * 0.88)
			end
			-- Road speed must justify the next gear, otherwise wheelspin makes the box hunt.
			if state.gear < top and inputRpm > up and rpmAt(state.gear + 1, speed) > downPoint(state.gear + 1) then
				beginShift(spec, state, state.gear + 1, condition.gearbox)
			elseif state.gear > 1 and rpmAt(state.gear, speed) < downPoint(state.gear) then
				beginShift(spec, state, state.gear - 1, condition.gearbox)
			end
		end
	else
		if controls.shiftUp and state.gear < top then
			beginShift(spec, state, state.gear + 1, condition.gearbox)
		elseif controls.shiftDown and state.gear > 0 then
			local target = state.gear - 1
			-- Only a true manual lets the driver over-rev the engine.
			if box.kind == "manual" or target == 0 or rpmAt(target, speed) < spec.engine.limiterRpm then
				beginShift(spec, state, target, condition.gearbox)
			end
		end
	end

	local target: number
	if state.shiftTimer > 0 then
		target = if box.kind == "dct" then 0.35 else 0
	else
		local idle = spec.engine.idleRpm
		if auto or box.kind ~= "manual" then
			-- Launch: more throttle lets the engine rev higher before the clutch carries it.
			local biteRpm = idle + (0.15 + 0.4 * controls.throttle) * (spec.engine.redlineRpm - idle)
			local launch = Mathx.smoothstep(idle * 1.05, biteRpm, engineRpm)
			target = math.max(launch, Mathx.smoothstep(idle * 1.05, idle * 1.6, inputRpm))
			-- While it slips, transmit only a little more than the engine makes. Closing it hard
			-- would dump the flywheel energy into the tires (and override traction control).
			if math.abs(state.clutchSlip) > 8 then
				local margin = if state.gear <= 1 then 1.15 else 1.7
				target = math.min(target, margin * math.max(engineTorque, 30) / box.clutchCapacity)
			end
			if controls.throttle < 0.02 and inputRpm < idle * 1.1 then
				target = 0
			end
		else
			target = 1 - controls.clutch
		end
	end
	-- Actuator speed: opening is quick, closing takes ~80 ms.
	local rate = if target < state.engagement then 40 else 12
	state.engagement = Mathx.approach(state.engagement, target, rate * dt)
end

local function lockPair(
	omega: { number },
	inertia: { number },
	a: number,
	b: number,
	diff: Types.DifferentialSpec,
	inputTorque: number,
	dt: number
)
	local fraction = if inputTorque >= 0 then diff.powerLock else diff.coastLock
	local capacity = diff.preload + fraction * math.abs(inputTorque)
	local needed = (omega[a] - omega[b]) / (dt * (1 / inertia[a] + 1 / inertia[b]))
	local t = math.clamp(needed, -capacity, capacity)
	omega[a] -= t * dt / inertia[a]
	omega[b] += t * dt / inertia[b]
end

--[[
	One drivetrain substep. `omega` (wheel speeds) is updated in place.
	roadTorque: reaction of the tire on the wheel (-Fx*R). brakeTorque: friction capacity.
]]
function Drivetrain.substep(
	spec: VehicleSpec,
	state: State,
	engine: Engine.State,
	engineTorque: number,
	clutchHealth: number,
	omega: { number },
	roadTorque: { number },
	brakeTorque: { number },
	dt: number
)
	local ratio = Drivetrain.totalRatio(spec, state.gear)
	local w, inertia = state.weights, state.inertia
	local engineInertia = spec.engine.inertia

	local clutch = 0
	if ratio ~= 0 and state.engagement > 0 then
		local shaft, shaftAccel, inverse = 0, 0, 0
		for i = 1, 4 do
			shaft += w[i] * omega[i]
			shaftAccel += w[i] * roadTorque[i] / inertia[i]
			inverse += w[i] * w[i] / inertia[i]
		end
		shaft *= ratio
		shaftAccel *= ratio
		inverse *= ratio * ratio
		local slip = engine.omega - shaft
		local lockTorque = (slip / dt + engineTorque / engineInertia - shaftAccel) / (1 / engineInertia + inverse)
		local capacity = spec.gearbox.clutchCapacity * state.engagement * math.max(clutchHealth, 0.05)
		clutch = math.clamp(lockTorque, -capacity, capacity)
		state.clutchSlip = slip
		state.clutchHeat = math.abs(clutch * slip)
	else
		state.clutchSlip = 0
		state.clutchHeat = 0
	end

	engine.omega = math.max(0, engine.omega + (engineTorque - clutch) / engineInertia * dt)
	state.overRev = math.max(0, engine.omega - spec.engine.limiterRpm * Units.RADS_PER_RPM)

	-- Losses always reduce the magnitude of transmitted power.
	local efficiency = spec.gearbox.efficiency
	local driving = clutch * ratio * (w[1] * omega[1] + w[2] * omega[2] + w[3] * omega[3] + w[4] * omega[4]) >= 0
	local shaftTorque = clutch * ratio * (if driving then efficiency else 2 - efficiency)
	for i = 1, 4 do
		omega[i] += (w[i] * shaftTorque + roadTorque[i]) / inertia[i] * dt
	end

	local dl = spec.drivetrain
	-- "input torque" sign: positive = engine drives the car in the selected direction.
	local sign = if ratio < 0 then -1 else 1
	local front, rear = (w[1] + w[2]) * shaftTorque * sign, (w[3] + w[4]) * shaftTorque * sign
	if w[1] > 0 then
		lockPair(omega, inertia, 1, 2, dl.front, front, dt)
	end
	if w[3] > 0 then
		lockPair(omega, inertia, 3, 4, dl.rear, rear, dt)
	end
	if dl.layout == "awd" then
		local total = shaftTorque * sign
		local fraction = if total >= 0 then dl.center.powerLock else dl.center.coastLock
		local capacity = dl.center.preload + fraction * math.abs(total)
		local delta = 0.5 * (omega[1] + omega[2]) - 0.5 * (omega[3] + omega[4])
		local needed = delta / (dt * (0.5 / inertia[1] + 0.5 / inertia[3]))
		local t = math.clamp(needed, -capacity, capacity) * 0.5
		omega[1] -= t * dt / inertia[1]
		omega[2] -= t * dt / inertia[2]
		omega[3] += t * dt / inertia[3]
		omega[4] += t * dt / inertia[4]
	end

	for i = 1, 4 do
		omega[i] = Mathx.approach(omega[i], 0, brakeTorque[i] * dt / inertia[i])
	end
end

return table.freeze(Drivetrain)
