--!strict
--!native
--[[
	Combined-slip tire with transient (relaxation length) carcass deflection.

	Slip definition: s = Vslip / Vref, Vref = max(|V|, |omega*R|). This is the brush-model
	slip bounded to [-1, 1], it has the correct limits for free rolling, a locked wheel, a
	burnout and pure side-sliding, and never divides by a vanishing longitudinal speed.
	The slip state obeys L*ds/dt = Vslip - Vref*s, integrated implicitly, so at standstill the
	contact patch turns into a spring and a parked car holds on a slope without creep.

	Force shape: Magic Formula with E = 0, normalised so that f(1) = 1. C follows from the
	requested slide/peak ratio and B from the peak condition - no free fudge factors.
]]
local Mathx = require("./Mathx")
local Types = require("./Types")

type TireSpec = Types.TireSpec
type Surface = Types.Surface

local Tire = {}

export type State = {
	slipLong: number,
	slipLat: number,
	surfaceTemperature: number,
	coreTemperature: number,
	wear: number, -- 0 new .. 1 worn out
}

export type Result = {
	forceLong: number,
	forceLat: number,
	slidePower: number,
	saturation: number, -- combined slip normalised to the peak (1 = at the limit)
}

local HALF_PI = math.pi / 2
local LOW_SPEED = 3 -- m/s, carcass damping fades out above this reference speed
local DAMPING_LEAD = 0.03 -- s, phase lead that damps the standstill spring

function Tire.newState(ambient: number): State
	return { slipLong = 0, slipLat = 0, surfaceTemperature = ambient, coreTemperature = ambient, wear = 0 }
end

-- Normalised force curve. rho >= 0, f(0) = 0, f(1) = 1, f(inf) -> slideRatio.
function Tire.curve(rho: number, slideRatio: number): number
	local c = 2 - math.asin(math.clamp(slideRatio, 0.05, 0.999)) / HALF_PI
	local b = math.tan(HALF_PI / c)
	return math.sin(c * math.atan(b * rho))
end

-- Everything except slip that scales friction: load, temperature, wear, pressure, water.
function Tire.gripFactor(
	spec: TireSpec,
	state: State,
	surface: Surface,
	load: number,
	inflation: number,
	waterDepth: number,
	speed: number
): number
	local loadFactor = math.clamp(1 - spec.loadSensitivity * (load / spec.nominalLoad - 1), 0.5, 1.25)

	-- Gaussian: -5 % at one window width, floor keeps cold tires drivable.
	local dT = (0.7 * state.surfaceTemperature + 0.3 * state.coreTemperature - spec.optimalTemperature)
		/ spec.temperatureWindow
	local tempFactor = 0.72 + 0.28 * math.exp(-0.2 * dT * dT)

	local wearFactor = 1 - 0.12 * state.wear - 0.25 * Mathx.smoothstep(0.85, 1, state.wear)
	local pressureFactor = 1 - 0.5 * (1 - math.clamp(inflation, 0, 1)) ^ 1.5

	local wet = math.clamp(waterDepth / 0.5, 0, 1) * surface.wetness
	local tread = spec.treadDepth * (1 - 0.8 * state.wear)
	local wetFactor = 1 - wet * (1 - spec.wetGrip) * (1 + 0.35 * state.wear)
	-- Hydroplaning onset: ~22 m/s for a square-root pressure law (NASA rule of thumb
	-- V[kt] = 9*sqrt(p[psi])) is shifted by how much water the tread can evacuate.
	if waterDepth > 0.5 and surface.wetness > 0 then
		local pressurePsi = spec.optimalPressure * math.max(inflation, 0.1) * 14.504
		local onset = 9 * 0.5144 * math.sqrt(pressurePsi) * (0.75 + 0.5 * tread / (tread + waterDepth))
		local floating = Mathx.smoothstep(onset * 0.85, onset * 1.35, speed) * math.clamp((waterDepth - 0.5) / 2, 0, 1)
		wetFactor *= 1 - 0.85 * floating * surface.wetness
	end

	return surface.grip * loadFactor * tempFactor * wearFactor * pressureFactor * math.max(wetFactor, 0.05)
end

--[[
	Advances the slip state and returns the contact force.
	vLong / vLat: contact point velocity over ground in the wheel heading frame.
	Preallocated `out` keeps the 16-per-frame inner loop allocation free.
]]
function Tire.step(
	spec: TireSpec,
	state: State,
	surface: Surface,
	grip: number,
	load: number,
	vLong: number,
	vLat: number,
	omega: number,
	camber: number, -- signed so that positive pushes the car to the right
	dt: number,
	out: Result
)
	local rolling = omega * spec.radius
	local slipVelLong = rolling - vLong
	local slipVelLat = -vLat
	local ref = math.max(math.sqrt(vLong * vLong + vLat * vLat), math.abs(rolling))

	local kLong = dt / spec.relaxationLong
	local kLat = dt / spec.relaxationLat
	local sx = (state.slipLong + slipVelLong * kLong) / (1 + ref * kLong)
	local sy = (state.slipLat + slipVelLat * kLat) / (1 + ref * kLat)

	if load <= 0 then
		-- Airborne: the carcass relaxes, nothing is transmitted.
		local decay = math.exp(-20 * dt)
		state.slipLong *= decay
		state.slipLat *= decay
		out.forceLong, out.forceLat, out.slidePower, out.saturation = 0, 0, 0, 0
		return
	end

	local lead = DAMPING_LEAD * math.max(0, 1 - ref / LOW_SPEED)
	local ex = sx + lead * slipVelLong / spec.relaxationLong
	local ey = sy + lead * slipVelLat / spec.relaxationLat
	-- Camber thrust only exists while rolling.
	ey += spec.camberThrust * camber * math.min(1, ref / LOW_SPEED)

	local peakLong = spec.peakSlipLong * surface.peakSlipScale
	local peakLat = spec.peakSlipLat * surface.peakSlipScale
	local nx, ny = ex / peakLong, ey / peakLat
	local rho = math.sqrt(nx * nx + ny * ny)

	local fx, fy = 0, 0
	if rho > 1e-9 then
		local shape = Tire.curve(rho, surface.slideRatio or spec.slideRatio)
		-- Below the peak the force follows normalised slip (friction ellipse); in full slide
		-- it must oppose the true sliding velocity.
		local dx, dy = nx / rho, ny / rho
		if rho > 1 then
			local mag = math.sqrt(ex * ex + ey * ey)
			local blend = math.min((rho - 1) / 4, 1)
			dx += (ex / mag - dx) * blend
			dy += (ey / mag - dy) * blend
			local inv = 1 / math.sqrt(dx * dx + dy * dy)
			dx *= inv
			dy *= inv
		end
		local f = shape * grip * load
		fx = dx * f * spec.peakMuLong
		fy = dy * f * spec.peakMuLat
	end

	-- A saturated carcass cannot wind up further than sliding friction holds it.
	if rho > 1 and ref < LOW_SPEED then
		local limit = 1.5 * math.max(peakLong, peakLat)
		local mag = math.sqrt(sx * sx + sy * sy)
		if mag > math.max(limit, 1) then
			local s = math.max(limit, 1) / mag
			sx *= s
			sy *= s
		end
	end
	state.slipLong, state.slipLat = sx, sy

	out.forceLong = fx
	out.forceLat = fy
	out.slidePower = math.max(0, fx * slipVelLong + fy * slipVelLat)
	out.saturation = rho
end

--[[
	Thermal + wear update (called once per body step). Two-node lumped model: the tread
	surface takes half of the sliding heat, exchanges with road/air and the carcass core.
]]
function Tire.updateThermal(
	spec: TireSpec,
	state: State,
	slidePower: number,
	load: number,
	speed: number,
	env: Types.Environment,
	dt: number
)
	local width = spec.width / 0.225
	local surfaceCapacity = 2600 * width -- J/K, ~1.4 kg of tread rubber at 1900 J/(kg K)
	local coreCapacity = 14000 * width
	local rollingHeat = spec.rollingResistance * load * speed
	local wetCooling = math.clamp(env.waterDepth, 0, 1) * 60
	local toAir = (12 + 2.2 * speed + wetCooling) * width
	local toTrack = (if load > 0 then 14 else 0) * width
	local toCore = 40 * width

	local ts, tc = state.surfaceTemperature, state.coreTemperature
	local flux = 0.5 * slidePower
		- toAir * (ts - env.airTemperature)
		- toTrack * (ts - env.trackTemperature)
		- toCore * (ts - tc)
	state.surfaceTemperature = math.clamp(ts + flux * dt / surfaceCapacity, -40, 400)
	state.coreTemperature = math.clamp(
		tc + (toCore * (ts - tc) + rollingHeat - 5 * (tc - env.airTemperature)) * dt / coreCapacity,
		-40,
		300
	)

	local overheat = math.max(0, (ts - spec.optimalTemperature) / spec.temperatureWindow - 1)
	state.wear = math.min(1, state.wear + spec.wearRate * slidePower * dt * 1e-6 * (1 + overheat))
end

return table.freeze(Tire)
