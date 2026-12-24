--!strict
--[[
	Applies an analysed impact to a DamageState. Deterministic: same state + same impact = same
	result. Monotone: no field ever gets better through an impact.

	1. Crush spreads from the contact into the zones (distance falloff x direction sensitivity).
	2. Crush of a zone beyond the clearance in front of a component damages that component, which
	   yields the protection order bumper -> radiator -> turbo -> engine -> gearbox.
	3. Wheels are hit by what actually penetrates to them.
]]
local DamageTypes = require("./Types")
local ImpactAnalysis = require("./ImpactAnalysis")
local Mathx = require("../physics/Mathx")
local Profile = require("./Profile")
local Settings = require("./Settings")

type DamageState = DamageTypes.DamageState
type Analysis = ImpactAnalysis.Analysis

local DamageModel = {}

local Z, P, C = DamageTypes.Zone, DamageTypes.Part, DamageTypes.Component
local SPREAD = 0.35 -- m, distance at which neighbouring zones receive 37 %
local WHEEL_SPREAD = 0.2 -- m
local TIRE_COMPLIANCE = 0.02 -- m the sidewall swallows without harm

type ZoneRule = {
	sensitivity: { number }, -- to a push on each face (DamageTypes.FACES)
	cap: number, -- m
	skin: boolean, -- outer panel instead of structure
}

local function rule(sensitivity: { number }, cap: number, skin: boolean): ZoneRule
	return { sensitivity = sensitivity, cap = cap, skin = skin }
end

local ZONE_RULES: { ZoneRule } = {}
--                                 front rear  left  right top   bottom
ZONE_RULES[Z.frontLeft] = rule({ 1.00, 0.00, 0.50, 0.00, 0.20, 0.20 }, 1.10, false)
ZONE_RULES[Z.frontCenter] = rule({ 1.00, 0.00, 0.00, 0.00, 0.20, 0.20 }, 1.10, false)
ZONE_RULES[Z.frontRight] = rule({ 1.00, 0.00, 0.00, 0.50, 0.20, 0.20 }, 1.10, false)
ZONE_RULES[Z.rearLeft] = rule({ 0.00, 1.00, 0.50, 0.00, 0.20, 0.20 }, 1.00, false)
ZONE_RULES[Z.rearCenter] = rule({ 0.00, 1.00, 0.00, 0.00, 0.20, 0.20 }, 1.00, false)
ZONE_RULES[Z.rearRight] = rule({ 0.00, 1.00, 0.00, 0.50, 0.20, 0.20 }, 1.00, false)
ZONE_RULES[Z.sideLeft] = rule({ 0.00, 0.00, 1.00, 0.00, 0.10, 0.20 }, 0.55, false)
ZONE_RULES[Z.sideRight] = rule({ 0.00, 0.00, 0.00, 1.00, 0.10, 0.20 }, 0.55, false)
ZONE_RULES[Z.roof] = rule({ 0.00, 0.00, 0.10, 0.10, 1.00, 0.00 }, 0.40, true)
ZONE_RULES[Z.hood] = rule({ 0.45, 0.00, 0.10, 0.10, 1.00, 0.00 }, 0.50, true)
ZONE_RULES[Z.trunk] = rule({ 0.00, 0.45, 0.10, 0.10, 1.00, 0.00 }, 0.50, true)
ZONE_RULES[Z.doorLeft] = rule({ 0.00, 0.00, 1.00, 0.00, 0.10, 0.00 }, 0.50, true)
ZONE_RULES[Z.doorRight] = rule({ 0.00, 0.00, 0.00, 1.00, 0.10, 0.00 }, 0.50, true)
ZONE_RULES[Z.fenderFrontLeft] = rule({ 0.40, 0.00, 1.00, 0.00, 0.20, 0.00 }, 0.50, true)
ZONE_RULES[Z.fenderFrontRight] = rule({ 0.40, 0.00, 0.00, 1.00, 0.20, 0.00 }, 0.50, true)
ZONE_RULES[Z.fenderRearLeft] = rule({ 0.00, 0.40, 1.00, 0.00, 0.20, 0.00 }, 0.50, true)
ZONE_RULES[Z.fenderRearRight] = rule({ 0.00, 0.40, 0.00, 1.00, 0.20, 0.00 }, 0.50, true)
ZONE_RULES[Z.bumperFront] = rule({ 1.00, 0.00, 0.35, 0.35, 0.00, 0.30 }, 0.60, true)
ZONE_RULES[Z.bumperRear] = rule({ 0.00, 1.00, 0.35, 0.35, 0.00, 0.30 }, 0.60, true)
ZONE_RULES[Z.underbody] = rule({ 0.00, 0.00, 0.00, 0.00, 0.00, 1.00 }, 0.20, false)

function DamageModel.zoneCap(zone: number): number
	return ZONE_RULES[zone].cap
end

--[[
	Loss of something mounted behind a zone: nothing up to `clearance` metres of crush, `loss` at
	`destroyed` metres. `share` scales the crush that arrives there.
]]
type Exposure = { zone: number, share: number, clearance: number, destroyed: number, loss: number }

local function exposed(zone: number, clearance: number, destroyed: number, loss: number?, share: number?): Exposure
	return { zone = zone, clearance = clearance, destroyed = destroyed, loss = loss or 1, share = share or 1 }
end

-- Left, centre, right crush of one end of the car; the centre line carries fully, corners partly.
local function across(face: "front" | "rear", clearance: number, destroyed: number, loss: number?): { Exposure }
	return {
		exposed(Z[face .. "Center"], clearance, destroyed, loss),
		exposed(Z[face .. "Left"], clearance, destroyed, loss, 0.6),
		exposed(Z[face .. "Right"], clearance, destroyed, loss, 0.6),
	}
end

local function join(...: { Exposure }): { Exposure }
	local result: { Exposure } = {}
	for _, list in { ... } do
		for _, item in list do
			table.insert(result, item)
		end
	end
	return result
end

local COMMON: { [number]: { Exposure } } = {
	[C.radiator] = across("front", 0.10, 0.40),
	[C.steering] = {
		exposed(Z.frontLeft, 0.18, 0.60, 0.6),
		exposed(Z.frontRight, 0.18, 0.60, 0.6),
		exposed(Z.fenderFrontLeft, 0.14, 0.40, 0.5),
		exposed(Z.fenderFrontRight, 0.14, 0.40, 0.5),
	},
	[C.electronics] = join(across("front", 0.35, 0.90, 0.7), {
		exposed(Z.sideLeft, 0.20, 0.55, 0.4),
		exposed(Z.sideRight, 0.20, 0.55, 0.4),
		exposed(Z.roof, 0.10, 0.40, 0.4),
	}),
}

local function powertrain(bay: Profile.EngineBay): { [number]: { Exposure } }
	local face: "front" | "rear" = if bay == "front" then "front" else "rear"
	local extra = if bay == "mid" then 0.2 else 0 -- further from the skin
	return {
		[C.engine] = join(across(face, 0.32 + extra, 0.90 + extra), { exposed(Z.underbody, 0.06, 0.20, 0.5) }),
		[C.turbo] = across(face, 0.22 + extra, 0.60 + extra),
		[C.gearbox] = join(across(face, 0.55 + extra, 1.10 + extra), { exposed(Z.underbody, 0.07, 0.20, 0.7) }),
		[C.clutch] = across(face, 0.60 + extra, 1.10 + extra, 0.7),
	}
end
local POWERTRAIN: { [string]: { [number]: { Exposure } } } = {
	front = powertrain("front"),
	mid = powertrain("mid"),
	rear = powertrain("rear"),
}

local GLASS: { { Exposure } } = {
	{ exposed(Z.roof, 0.03, 0.15), exposed(Z.hood, 0.22, 0.45) },
	{ exposed(Z.roof, 0.05, 0.20), exposed(Z.trunk, 0.10, 0.30) },
	{ exposed(Z.doorLeft, 0.08, 0.25), exposed(Z.roof, 0.06, 0.25) },
	{ exposed(Z.doorRight, 0.08, 0.25), exposed(Z.roof, 0.06, 0.25) },
}
local LIGHTS: { { Exposure } } = {
	{ exposed(Z.frontLeft, 0.03, 0.12), exposed(Z.fenderFrontLeft, 0.08, 0.20) },
	{ exposed(Z.frontRight, 0.03, 0.12), exposed(Z.fenderFrontRight, 0.08, 0.20) },
	{ exposed(Z.rearLeft, 0.03, 0.12), exposed(Z.fenderRearLeft, 0.10, 0.25) },
	{ exposed(Z.rearRight, 0.03, 0.12), exposed(Z.fenderRearRight, 0.10, 0.25) },
}
local MIRRORS: { { Exposure } } = {
	{ exposed(Z.doorLeft, 0.03, 0.12) },
	{ exposed(Z.doorRight, 0.03, 0.12) },
}
local PARTS: { { Exposure } } = {}
PARTS[P.bumperFront] = { exposed(Z.bumperFront, 0.10, 0.42) }
PARTS[P.bumperRear] = { exposed(Z.bumperRear, 0.10, 0.42) }
PARTS[P.hood] = { exposed(Z.hood, 0.10, 0.42) }
PARTS[P.trunk] = { exposed(Z.trunk, 0.10, 0.42) }
PARTS[P.doorLeft] = { exposed(Z.doorLeft, 0.15, 0.48) }
PARTS[P.doorRight] = { exposed(Z.doorRight, 0.15, 0.48) }
PARTS[P.fenderFrontLeft] = { exposed(Z.fenderFrontLeft, 0.12, 0.45) }
PARTS[P.fenderFrontRight] = { exposed(Z.fenderFrontRight, 0.12, 0.45) }
PARTS[P.rearWing] = { exposed(Z.trunk, 0.06, 0.30), exposed(Z.roof, 0.15, 0.40, 0.6) }

local FRAME: { Exposure } = {
	exposed(Z.frontLeft, 0.20, 1.00),
	exposed(Z.frontCenter, 0.20, 1.00),
	exposed(Z.frontRight, 0.20, 1.00),
	exposed(Z.rearLeft, 0.20, 0.95),
	exposed(Z.rearCenter, 0.20, 0.95),
	exposed(Z.rearRight, 0.20, 0.95),
	exposed(Z.sideLeft, 0.12, 0.55),
	exposed(Z.sideRight, 0.12, 0.55),
	exposed(Z.roof, 0.08, 0.40, 0.8),
	exposed(Z.underbody, 0.10, 0.20, 0.4),
}

local function loss(list: { Exposure }, crush: { number }): number
	local worst = 0
	for _, e in list do
		worst = math.max(worst, e.loss * Mathx.smoothstep(e.clearance, e.destroyed, e.share * crush[e.zone]))
	end
	return worst
end

local function boxDistance(delta: vector, half: vector): number
	local x = math.max(0, math.abs(delta.x) - half.x)
	local y = math.max(0, math.abs(delta.y) - half.y)
	local z = math.max(0, math.abs(delta.z) - half.z)
	return math.sqrt(x * x + y * y + z * z)
end

-- Volume swept by the contact: the loaded width, moving `depth` into the car.
local function sweep(a: Analysis, depth: number): (vector, vector)
	local center = a.position + a.normal * (depth / 2)
	local half = a.patch * (a.width / 2) + vector.abs(a.normal) * (depth / 2)
	return center, half
end

local function sensitivity(zone: number, faces: { number }): number
	local sum = 0
	for face, component in faces do
		sum += ZONE_RULES[zone].sensitivity[face] * component
	end
	return math.min(sum, 1)
end

-- Crush each zone would take from this impact on an undamaged car, m.
local function zoneCrush(profile: Profile.Profile, a: Analysis): { number }
	local result = table.create(#DamageTypes.ZONES, 0)
	for zone, zoneBox in profile.zones do
		local zoneRule = ZONE_RULES[zone]
		local depth = (if zoneRule.skin then a.skin else a.crush) * sensitivity(zone, a.faces)
		if depth > 0 then
			local center, half = sweep(a, depth)
			local distance = boxDistance(center - zoneBox.center, half + zoneBox.half)
			local falloff = math.exp(-(distance / SPREAD) ^ 2)
			if falloff > 0.02 then
				result[zone] = math.min(depth * falloff * a.bodyShare, zoneRule.cap)
			end
		end
	end
	return result
end

-- Zone a dent belongs to: decides which body repair removes it.
function DamageModel.dentZone(profile: Profile.Profile, dent: DamageTypes.Dent): number
	local faces = {
		math.max(dent.dz, 0),
		math.max(-dent.dz, 0),
		math.max(dent.dx, 0),
		math.max(-dent.dx, 0),
		math.max(-dent.dy, 0),
		math.max(dent.dy, 0),
	}
	local best, bestScore = 1, -1
	local position = vector.create(dent.x, dent.y, dent.z)
	for zone, zoneBox in profile.zones do
		local distance = boxDistance(position - zoneBox.center, zoneBox.half)
		local score = sensitivity(zone, faces) * math.exp(-(distance / SPREAD) ^ 2)
		if score > bestScore then
			best, bestScore = zone, score
		end
	end
	return best
end

local function quantise(value: number, unit: number, limit: number): number
	return math.clamp(math.round(value / unit), -limit / unit, limit / unit) * unit
end

local function significance(dent: DamageTypes.Dent): number
	return dent.depth * dent.radius * dent.radius
end

-- Dents live on the codec's grid from birth, so every client deforms exactly the same mesh.
local function addDent(state: DamageState, a: Analysis)
	local unit = DamageTypes.DENT_LENGTH_UNIT
	local pushed = a.skin * a.bodyShare
	local depth = math.ceil(pushed / unit) * unit
	if pushed < unit then
		return
	end
	local position, normal = a.position, a.normal
	local radius = 0.25 + 0.35 * a.width + 0.5 * depth
	local mergeIndex: number? = nil
	for i, dent in state.dents do
		local gap = vector.magnitude(position - vector.create(dent.x, dent.y, dent.z))
		local facing = normal.x * dent.dx + normal.y * dent.dy + normal.z * dent.dz
		if gap < 0.35 * dent.radius and facing > 0.8 then
			mergeIndex = i
			break
		end
	end
	if mergeIndex then
		local old = table.remove(state.dents, mergeIndex) :: DamageTypes.Dent
		if old.depth > depth then
			position = vector.create(old.x, old.y, old.z)
			normal = vector.normalize(vector.create(old.dx, old.dy, old.dz))
		end
		depth = math.sqrt(old.depth * old.depth + depth * depth)
		radius = math.max(radius, old.radius)
	end
	local grid, limit = DamageTypes.DENT_POSITION_UNIT, DamageTypes.DENT_POSITION_LIMIT
	table.insert(state.dents, {
		x = quantise(position.x, grid, limit),
		y = quantise(position.y, grid, limit),
		z = quantise(position.z, grid, limit),
		dx = math.round(normal.x * 127) / 127,
		dy = math.round(normal.y * 127) / 127,
		dz = math.round(normal.z * 127) / 127,
		depth = math.min(math.ceil(depth / unit - 1e-6) * unit, DamageTypes.MAX_CRUSH),
		radius = quantise(radius, unit, DamageTypes.MAX_DENT_RADIUS),
	})
	if #state.dents > DamageTypes.MAX_DENTS then
		local weakest = 1
		for i, dent in state.dents do
			if significance(dent) < significance(state.dents[weakest]) then
				weakest = i
			end
		end
		table.remove(state.dents, weakest)
	end
end

-- Bent geometry is never bent straight by the next crash: the larger deviation wins.
local function worsen(current: number, delta: number, limit: number): number
	if current * delta >= 0 then
		return math.clamp(current + delta, -limit, limit)
	elseif math.abs(delta) > math.abs(current) then
		return math.clamp(delta, -limit, limit)
	end
	return current
end

-- Crush that reaches each wheel, m.
local function wheelHits(profile: Profile.Profile, a: Analysis): { number }
	local n, depth = a.normal, a.crush
	local center, half = sweep(a, depth)
	local hits, gaps = { 0, 0, 0, 0 }, { 0, 0, 0, 0 }
	local nearest = math.huge
	for i, wheelBox in profile.wheels do
		local support = vector.dot(wheelBox.half, vector.abs(n))
		local gap = vector.dot(wheelBox.center - a.position, n) - support
		gaps[i] = gap
		-- A kerb passes under the body and meets the first wheel in its way, wherever on the outline
		-- the contact was reported.
		local shift = if a.kerb then n * math.max(gap, 0) else vector.zero
		local standoff = if a.kerb then 0 else math.max(gap, 0)
		local distance = boxDistance(center + shift - wheelBox.center, half + wheelBox.half)
		local falloff = math.exp(-(distance / WHEEL_SPREAD) ^ 2)
		if not a.kerb or gap > -2 * support then
			hits[i] = math.max(0, depth - standoff) * falloff
			-- In line with the contact? Must not depend on the depth, or a faster hit could pick
			-- another wheel.
			local offset = a.position + shift - wheelBox.center
			if a.kerb and boxDistance(offset, a.patch * (a.width / 2) + wheelBox.half) < WHEEL_SPREAD then
				nearest = math.min(nearest, gap)
			end
		end
	end
	if a.kerb then
		for i, gap in gaps do
			if gap > nearest + 0.5 then
				hits[i] = 0
			end
		end
	end
	return hits
end

local function damageWheels(state: DamageState, profile: Profile.Profile, a: Analysis, settings: Settings.Settings)
	local n, hits = a.normal, wheelHits(profile, a)
	for i, wheelBox in profile.wheels do
		local offset = wheelBox.center - a.position
		local hit = hits[i]
		hit = (hit - TIRE_COMPLIANCE) * settings.mechanical
		if hit > 0 then
			local wheel = state.wheels[i]
			local side = if i % 2 == 1 then -1 else 1
			local radius = wheelBox.half.y
			-- A push ahead of the hub turns the wheel with the push, behind it against. Even a
			-- centred one bends the track rod (0.3). End-on hits tear at the outer edge: toe-out at
			-- the front, toe-in at the rear.
			local ahead = math.clamp(offset.z / radius, -1, 1)
			local toe = 0.5 * hit * (n.x * (0.3 + 0.7 * ahead) + 0.8 * side * n.z)
			wheel.toe = worsen(wheel.toe, toe, DamageTypes.MAX_TOE)
			-- Inward push below the hub tips the top out, above it tips the top in.
			local below = math.clamp(offset.y / radius + 0.3, -1, 1)
			local camber = 0.6 * hit * (-side * n.x * below - 0.4 * math.max(n.y, 0))
			wheel.camber = worsen(wheel.camber, camber, DamageTypes.MAX_CAMBER)

			local floor = settings.healthFloor
			local function reduce(health: number, amount: number): number
				return math.min(health, math.max(floor, health - amount))
			end
			wheel.brake = reduce(wheel.brake, Mathx.smoothstep(0.08, 0.35, hit))
			wheel.damper = reduce(wheel.damper, Mathx.smoothstep(0.03, 0.25, hit))
			if hit > 0.04 then
				local leak = 0.01 + 0.8 * Mathx.smoothstep(0.04, 0.22, hit)
				wheel.leak = math.min(math.max(wheel.leak, leak), DamageTypes.MAX_LEAK)
			end
			if settings.wheelDetachment and hit > 0.4 then
				wheel.attached = 0
			end
		end
	end
end

export type Report = {
	analysis: Analysis,
	detached: { string }, -- parts that came off in this impact (names from Types.PARTS)
	wheelsLost: { number },
}

--[[
	Applies one (merged) impact in place. Returns nil when it left no mark: damage off, invalid
	input, or below the thresholds.
]]
function DamageModel.apply(
	state: DamageState,
	profile: Profile.Profile,
	impact: DamageTypes.Impact,
	settings: Settings.Settings?
): Report?
	local mode = settings or Settings.DEFAULT
	if not mode.visual then
		return nil
	end
	local a = ImpactAnalysis.analyze(profile, impact)
	if not a then
		return nil
	end

	for face, component in a.faces do
		-- 20 kJ of friction work strips the clear coat of about two thirds of one side.
		local work = a.scrapeEnergy * component * component / 20000
		state.scratches[face] = math.min(1, 1 - (1 - state.scratches[face]) * math.exp(-work))
	end
	local report: Report = { analysis = a, detached = {}, wheelsLost = {} }
	if a.skin <= 0 then
		return report
	end

	local hit = zoneCrush(profile, a)
	local before = table.clone(state.zones)
	for zone, depth in hit do
		-- Crush energy grows with depth squared, so repeated hits add as squares.
		local old = before[zone]
		if depth > 0 then
			state.zones[zone] = math.max(old, math.min(math.sqrt(old * old + depth * depth), ZONE_RULES[zone].cap))
		end
	end
	local after = state.zones
	addDent(state, a)

	-- Additional loss; the hit alone also counts so a new part behind old crush is not immune.
	local function added(list: { Exposure }): number
		return math.max(loss(list, after) - loss(list, before), loss(list, hit))
	end
	local function raise(target: { number }, rules: { { Exposure } })
		for i, list in rules do
			target[i] = math.min(1, target[i] + added(list))
		end
	end
	raise(state.glass, GLASS)
	local shock = a.deltaV * a.bodyShare
	local windshield = DamageTypes.Glass.windshield
	state.glass[windshield] = math.min(1, state.glass[windshield] + 0.6 * Mathx.smoothstep(12, 25, shock))
	raise(state.lights, LIGHTS)
	raise(state.mirrors, MIRRORS)
	for i, list in PARTS do
		local old = state.parts[i]
		-- On the 1/255 grid of the codec so "detached" is unambiguous everywhere.
		state.parts[i] = math.max(old, math.ceil(math.min(1, old + added(list)) * 255 - 1e-6) / 255)
		if old < 1 and state.parts[i] >= 1 then
			table.insert(report.detached, DamageTypes.PARTS[i])
		end
	end

	if mode.mechanical > 0 then
		local function harm(component: number, amount: number)
			if component == C.turbo and not profile.forcedInduction then
				return
			end
			local health = state.health[component]
			state.health[component] = math.min(health, math.max(mode.healthFloor, health - amount * mode.mechanical))
		end
		for component, list in COMMON do
			harm(component, added(list))
		end
		for component, list in POWERTRAIN[profile.engineBay] do
			harm(component, added(list))
		end
		harm(C.electronics, 0.3 * Mathx.smoothstep(12, 30, shock))

		local bent = added(FRAME) * mode.mechanical
		state.frame = math.min(1, state.frame + bent)
		state.frameHistory = math.min(1, state.frameHistory + bent)

		local attached = {}
		for i, wheel in state.wheels do
			attached[i] = wheel.attached
		end
		damageWheels(state, profile, a, mode)
		for i, wheel in state.wheels do
			if wheel.attached < attached[i] then
				table.insert(report.wheelsLost, i)
			end
		end
	end
	return report
end

return table.freeze(DamageModel)
