--!strict
--!native
--[[
	How fast a car can follow a line. A point mass with the grip, braking and acceleration of the car, as in
	tools/world/race_times.luau, extended by gradient, crossfall, crests and the friction circle.
]]
local Drivetrain = require("../../physics/Drivetrain")
local Engine = require("../../physics/Engine")
local PhysicsTypes = require("../../physics/Types")
local RacingLine = require("./RacingLine")
local Surfaces = require("../../physics/Surfaces")
local Tire = require("../../physics/Tire")
local Units = require("../../shared/Units")

export type Figures = {
	grip: number, -- m/s2 sideways on a level road
	brake: number, -- m/s2, mean of a full stop
	top: number, -- m/s
	accel: { number }, -- full throttle on a level road at 0, 1, 2 ... m/s
	understeer: number, -- rad more steering per m/s2 sideways
}
-- What Performance.measure prints, see src/vehicles/PerformanceData.luau
export type Measured =
	{ lateralG: number, tireGrip: number?, braking100: number, topSpeed: number, understeer: number? }

local Pace = {}

local G = Units.GRAVITY
local DRIVE_SHARE = 0.85 -- of the tire friction of the driven axle, reached by a start with traction control
local ROLLING = 0.012
local WET_RESERVE = 0.08 -- share of the grip kept back on a soaked road: cold tires
local FLOATING = 0.88 -- share of the grip at a crawl
local WET_DARING = 0.8 -- nobody plans with more of the grip in the wet
local AIR = 1.204 -- kg/m3

--[[
	Figures of a car from its data sheet: grip and braking measured by the simulation, acceleration from engine, gears
	and drag. Costs microseconds, so it also works for tuned cars whose figures the server already knows.
]]
function Pace.figures(spec: PhysicsTypes.VehicleSpec, measured: Measured): Figures
	local layout = spec.drivetrain.layout
	local radius = if layout == "fwd" then spec.frontTire.radius else spec.rearTire.radius
	local mu = if layout == "fwd" then spec.frontTire.peakMuLong else spec.rearTire.peakMuLong
	local toFront = spec.cgHeight / spec.wheelbase
	local share = if layout == "awd" then 1 elseif layout == "fwd" then spec.frontWeight else 1 - spec.frontWeight
	-- a = mu g (share +- a h / L / g), solved for a
	local shift = if layout == "awd" then 0 elseif layout == "fwd" then toFront else -toFront
	local traction = DRIVE_SHARE * mu * G * share / (1 + DRIVE_SHARE * mu * shift)
	local accel: { number } = {}
	for v = 0, math.ceil(measured.topSpeed) + 1 do
		local best = 0
		for gear = 1, #spec.gearbox.ratios do
			local ratio = Drivetrain.totalRatio(spec, gear)
			local rpm = math.max(v / radius * ratio * Units.RPM_PER_RADS, spec.engine.idleRpm)
			if v == 0 or gear == 1 then
				rpm = math.max(rpm, spec.engine.idleRpm + 0.4 * (spec.engine.redlineRpm - spec.engine.idleRpm))
			end
			if rpm < spec.engine.limiterRpm then
				local boost = 0
				if spec.engine.maxBoost > 0 then
					boost = spec.engine.maxBoost * math.clamp(rpm / spec.engine.boostFullRpm, 0, 1)
				end
				local force = Engine.fullLoadTorque(spec.engine, rpm, boost) * ratio * spec.gearbox.efficiency / radius
				best = math.max(best, force / spec.mass)
			end
		end
		local drag = 0.5 * AIR * spec.aero.dragArea * v * v / spec.mass + ROLLING * G
		accel[v + 1] = math.max(math.min(best, traction) - drag, 0)
	end
	return {
		grip = math.max(measured.lateralG, measured.tireGrip or 0) * G,
		brake = (100 / 3.6) ^ 2 / (2 * measured.braking100),
		top = measured.topSpeed,
		accel = accel,
		understeer = math.rad(measured.understeer or 0.8) / G,
	}
end

--[[
	Share of the dry grip left on a wet road at 0, 1, 2 ... m/s, of the axle that loses more. Asks the tire model of the
	simulation, so it cannot drift away from what the car does. The cooling by the water is not in it, WET_RESERVE is.
]]
function Pace.wet(spec: PhysicsTypes.VehicleSpec, depth: number, top: number): { number }?
	if not (depth > 0) then
		return nil
	end
	local function share(tire: PhysicsTypes.TireSpec, v: number): number
		local state = Tire.newState(tire.optimalTemperature)
		local function grip(water: number): number
			return Tire.gripFactor(tire, state, Surfaces.asphalt, tire.nominalLoad, 1, water, v)
		end
		return grip(depth) / grip(0)
	end
	local reserve = 1 - WET_RESERVE * math.min(depth / 0.5, 1)
	local out: { number } = {}
	for v = 0, math.ceil(top) + 1 do
		out[v + 1] = reserve * math.min(share(spec.frontTire, v), share(spec.rearTire, v))
	end
	return out
end

-- Speed at which the tires begin to float; faster nobody drives of his own will.
local function wetTop(wet: { number }, top: number): number
	for v, share in wet do
		if share < FLOATING * wet[1] then
			return math.min(top, v - 1)
		end
	end
	return top
end

-- Highest speed on a curvature; crossfall helps if the outside is high, a crest takes load off the wheels.
local function cornerSpeed(k: number, grip: number, bank: number, crest: number, top: number): number
	local turn = math.abs(k)
	if turn < 1e-5 then
		return top
	end
	local mu = grip / G
	-- Left turn (k > 0): the right side is the outside
	local tan = if k > 0 then bank else -bank
	local need = turn * (1 - mu * tan) - (mu + tan) * crest
	if need <= 1e-6 then
		return top
	end
	return math.min(top, math.sqrt(math.max(G * (mu + tan), 1) / need))
end

--[[
	Highest speed at every station from which all later corners can still be taken. grip and brake: the shares of the
	figures the driver uses; wet: from Pace.wet. Accelerating out of corners is limited by the friction circle alone; the engine does the
	rest in the simulation itself.
]]
function Pace.profile(
	line: RacingLine.Line,
	figures: Figures,
	closed: boolean,
	grip: number,
	brake: number,
	out: { number }?,
	wet: { number }?
): { number }
	local n = #line.offset
	if wet then
		grip = math.min(grip, WET_DARING)
		brake = math.min(brake, WET_DARING)
	end
	local side, stop = figures.grip * grip, figures.brake * brake
	local top = if wet then wetTop(wet, figures.top) else figures.top
	local function share(speed: number): number
		return if wet then wet[math.min(speed // 1 + 1, #wet)] else 1
	end
	local limit = table.create(n, 0)
	local v: { number } = out or table.create(n, 0)
	for i = 1, n do
		local corner = cornerSpeed(line.curvature[i], side * share(0), line.bank[i], line.crest[i], top)
		if wet then
			-- Faster means less grip: close in on the speed that fits its own grip
			for _ = 1, 6 do
				local fitting = cornerSpeed(line.curvature[i], side * share(corner), line.bank[i], line.crest[i], top)
				corner = math.min(corner, (corner + fitting) / 2)
			end
		end
		limit[i] = corner
		v[i] = limit[i]
	end
	local function left(i: number): number -- share of the friction circle free for pedals
		local used = math.min((v[i] / limit[i]) ^ 2, 1)
		if limit[i] >= top then
			used = math.min(v[i] * v[i] * math.abs(line.curvature[i]) / (side * share(v[i])), 1)
		end
		return math.sqrt(1 - used * used)
	end
	local rounds = if closed then 2 else 1
	for _ = 1, rounds do
		for i = if closed then n else n - 1, 1, -1 do
			local j = i % n + 1
			if v[i] > v[j] then
				local a = stop * share(v[i]) * math.max(left(j), 0.15) + G * line.grade[i]
				v[i] = math.min(v[i], math.sqrt(v[j] * v[j] + 2 * math.max(a, 0.5) * line.length[i]))
			end
		end
	end
	for _ = 1, rounds do
		for i = if closed then 1 else 2, n do
			local j = (i - 2) % n + 1
			if v[i] > v[j] then
				local a = stop * share(v[j]) * math.max(left(j), 0.25)
				v[i] = math.min(v[i], math.sqrt(v[j] * v[j] + 2 * a * line.length[j]))
			end
		end
	end
	return v
end

-- Time of the point mass from standstill at station `from` over `stations` stations: an estimate, not a result.
function Pace.time(line: RacingLine.Line, figures: Figures, profile: { number }, from: number, stations: number): number
	local n = #line.offset
	local v, t = 0, 0
	for k = 0, stations - 1 do
		local i = (from + k - 1) % n + 1
		local j = i % n + 1
		local a = (figures.accel[v // 1 + 1] or 0) - G * line.grade[i]
		local after = math.min(profile[j], math.sqrt(math.max(v * v + 2 * a * line.length[i], 1)))
		t += line.length[i] / math.max((v + after) / 2, 0.5)
		v = after
	end
	return t
end

return table.freeze(Pace)
