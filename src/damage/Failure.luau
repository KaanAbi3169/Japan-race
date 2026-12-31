--!strict
--[[
	Progressive failure while driving. Reads physics telemetry, wears the DamageState, and
	reports effect levels. All rates are per second, so results do not depend on the frame rate.
]]
local DamageTypes = require("./Types")
local Mathx = require("../physics/Mathx")
local PhysicsTypes = require("../physics/Types")
local Profile = require("./Profile")
local Settings = require("./Settings")

local Failure = {}

local C = DamageTypes.Component

local LEAK_RATE = 0.025 -- 1/s with a destroyed radiator and a hot system: empty in 40 s
local BOIL_RATE = 0.006 -- 1/s when boiling
local OVERHEAT_WEAR = 0.012 -- 1/s of engine health 25 K above the limit
local OVERREV_WEAR = 0.08 -- 1/s of engine health 10 % above the limiter
local WORN_THROUGH_LEAK = 0.05 -- 1/s

-- 0..1 levels for presentation. `fire` is an effect level only and causes no further damage.
export type Effects = {
	steam: number, -- white, coolant
	smoke: number, -- dark, engine
	fire: number,
}

local function finite(x: number, default: number): number
	return if Mathx.finite(x) then x else default
end

function Failure.effects(
	state: DamageTypes.DamageState,
	engineTemperature: number,
	profile: Profile.Profile,
	settings: Settings.Settings?
): Effects
	if (settings or Settings.DEFAULT).mechanical <= 0 or profile.electric then
		return { steam = 0, smoke = 0, fire = 0 }
	end
	local limit = profile.overheatTemperature
	local temperature = finite(engineTemperature, 20)
	local radiator, engine = state.health[C.radiator], state.health[C.engine]
	local leaking = (1 - radiator) * math.min(state.coolant * 4, 1) * Mathx.smoothstep(60, 95, temperature)
	local boiling = Mathx.smoothstep(limit, limit + 20, temperature) * math.min(state.coolant * 4, 1)
	return {
		steam = math.max(leaking, boiling),
		smoke = math.max(
			Mathx.smoothstep(0.35, 1, 1 - engine),
			0.6 * Mathx.smoothstep(limit + 10, limit + 40, temperature)
		),
		fire = Mathx.smoothstep(0.7, 0.95, 1 - engine) * Mathx.smoothstep(limit, limit + 25, temperature),
	}
end

function Failure.tick(
	state: DamageTypes.DamageState,
	telemetry: PhysicsTypes.Telemetry,
	dt: number,
	profile: Profile.Profile,
	settings: Settings.Settings?
): Effects
	local mode = settings or Settings.DEFAULT
	local temperature = finite(telemetry.engineTemperature, 20)
	if mode.progressive and dt > 0 and Mathx.finite(dt) then
		dt = math.min(dt, 1)
		local rate = mode.mechanical
		local health = state.health
		local limit = profile.overheatTemperature

		if not profile.electric then
			-- Coolant is lost under pressure, i.e. mostly when hot.
			local pressure = 0.2 + 0.8 * Mathx.smoothstep(60, 105, temperature)
			local lost = LEAK_RATE * (1 - health[C.radiator]) ^ 1.5 * pressure
				+ BOIL_RATE * Mathx.smoothstep(limit + 5, limit + 25, temperature)
			state.coolant = math.max(0, state.coolant - lost * rate * dt)

			local wear = OVERHEAT_WEAR * math.clamp((temperature - limit) / 25, 0, 2.5) ^ 2
			local over = finite(telemetry.rpm, 0) / profile.limiterRpm - 1.02
			wear += OVERREV_WEAR * math.clamp(over / 0.1, 0, 4)
			local engine = health[C.engine]
			health[C.engine] = math.min(engine, math.max(mode.healthFloor, engine - wear * rate * dt))
		end

		for i, wheel in state.wheels do
			local tire = telemetry.wheels[i]
			if tire and tire.wear >= 1 then
				wheel.leak = math.max(wheel.leak, WORN_THROUGH_LEAK)
			end
			wheel.inflation = math.max(0, wheel.inflation - wheel.leak * dt)
		end
	end
	return Failure.effects(state, temperature, profile, mode)
end

return table.freeze(Failure)
