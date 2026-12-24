--!strict
--[[
	Turns a contact into energy and crush depth.

	  effective mass   1/m' = 1/m + (r x n) . I^-1 (r x n) + 1/m_other
	  absorbed energy  E = 1/2 m' v_n^2 (1 - e(v_n)^2)
	  crush            1/2 (m w) (b0 + b1 C)^2 = E_car   (CRASH3: impact speed is linear in crush)

	`w` is the loaded share of the face width, so a pole intrudes deeper than a wall.
	The rotational inertia of the other object is unknown and ignored.
]]
local DamageTypes = require("./Types")
local Mathx = require("../physics/Mathx")
local Profile = require("./Profile")

type Impact = DamageTypes.Impact

local ImpactAnalysis = {}

export type MaterialProperties = {
	share: number, -- part of the absorbed energy that ends up in THIS car
	restitution: number, -- multiplier on the car-to-rigid restitution
	friction: number,
	width: number, -- m, default contact width; math.huge = flat face
	minSpeed: number, -- m/s closing speed below which nothing deforms
	bodyShare: number, -- crush that reaches the body; a kerb is met by the wheels
}

ImpactAnalysis.MATERIALS = {
	wall = { share = 1, restitution = 1, friction = 0.45, width = math.huge, minSpeed = 0.9, bodyShare = 1 },
	guardrail = { share = 0.7, restitution = 1, friction = 0.35, width = math.huge, minSpeed = 0.9, bodyShare = 1 },
	tirewall = { share = 0.35, restitution = 1.6, friction = 0.6, width = math.huge, minSpeed = 1.5, bodyShare = 1 },
	pole = { share = 0.9, restitution = 0.5, friction = 0.4, width = 0.3, minSpeed = 0.9, bodyShare = 1 },
	tree = { share = 0.95, restitution = 0.5, friction = 0.5, width = 0.45, minSpeed = 0.9, bodyShare = 1 },
	vehicle = { share = 0.5, restitution = 1, friction = 0.4, width = 1.3, minSpeed = 0.9, bodyShare = 1 },
	kerb = { share = 1, restitution = 1, friction = 0, width = 0.3, minSpeed = 2.5, bodyShare = 0.1 }, -- the wheel rolls, it does not scrape
	ground = { share = 0.8, restitution = 1, friction = 0.6, width = 1.2, minSpeed = 2, bodyShare = 1 },
	prop = { share = 0.3, restitution = 0.5, friction = 0.3, width = 0.4, minSpeed = 1.5, bodyShare = 1 },
} :: { [string]: MaterialProperties }

export type Stiffness = {
	b0: number, -- m/s, highest impact speed without permanent structural crush
	b1: number, -- (m/s) per m of crush
	cap: number, -- m
}

-- Order: DamageTypes.FACES. See DAMAGE_SPECIFICATION.md for the rationale.
ImpactAnalysis.STIFFNESS = {
	{ b0 = 2.2, b1 = 26, cap = 1.1 }, -- front
	{ b0 = 2.0, b1 = 24, cap = 1.0 }, -- rear
	{ b0 = 1.0, b1 = 21, cap = 0.55 }, -- left
	{ b0 = 1.0, b1 = 21, cap = 0.55 }, -- right
	{ b0 = 1.0, b1 = 24, cap = 0.4 }, -- top
	{ b0 = 1.5, b1 = 35, cap = 0.2 }, -- bottom
} :: { Stiffness }

local SKIN_B0 = 0.6 -- m/s, sheet metal and covers yield long before the structure
local SKIN_SHARE = 0.6
local MIN_ENERGY = 150 -- J
local MIN_SCRAPE = 200 -- J
local MAX_SPEED = 150 -- m/s, anything above is a glitch and treated as this
local SIDE_REFERENCE_WIDTH = 2.2 -- m of sill/pillar structure that makes a full-width side hit
local MIN_WIDTH_RATIO = 0.25

export type Analysis = {
	position: vector, -- clamped onto the body
	normal: vector,
	faces: { number }, -- unit-normal components towards each face, squares add up to 1
	closingSpeed: number, -- m/s along the normal
	tangentialSpeed: number,
	effectiveMass: number, -- kg
	restitution: number,
	impulse: number, -- N*s along the normal
	deltaV: number, -- m/s of this car's centre of mass
	totalEnergy: number, -- J absorbed by both sides
	energy: number, -- J absorbed by this car
	scrapeEnergy: number, -- J friction work
	width: number, -- m of loaded width
	tangent: vector, -- horizontal direction of the width
	crush: number, -- m, structure
	skin: number, -- m, outer panels
	bodyShare: number,
}

-- ~0.4 when parking, ~0.05 in a crash.
function ImpactAnalysis.restitution(speed: number): number
	return 0.05 + 0.4 * math.exp(-speed / 4)
end

function ImpactAnalysis.effectiveMass(
	profile: Profile.Profile,
	position: vector,
	direction: vector,
	otherMass: number
): number
	local arm = vector.cross(position, direction)
	local i = profile.inertia
	return 1
		/ (
			1 / profile.mass
			+ arm.x * arm.x / i.x
			+ arm.y * arm.y / i.y
			+ arm.z * arm.z / i.z
			+ 1 / otherMass -- 0 for math.huge
		)
end

function ImpactAnalysis.isValid(impact: Impact): boolean
	return Mathx.finiteVector(impact.position)
		and Mathx.finiteVector(impact.normal)
		and Mathx.finiteVector(impact.relativeVelocity)
		and vector.magnitude(impact.normal) > 1e-3
		and impact.otherMass > 0 -- also rejects NaN
		and Mathx.finite(impact.time)
end

-- Loaded width (m) and its share of the face that carries the load.
local function contactWidth(
	profile: Profile.Profile,
	position: vector,
	normal: vector,
	given: number?,
	material: MaterialProperties
): (number, number)
	local lengthwise = math.abs(normal.z) >= math.abs(normal.x)
	local half = if lengthwise then profile.halfWidth else profile.halfLength
	local offset = if lengthwise then position.x else position.z - profile.centerZ
	local reference = if lengthwise then 2 * profile.halfWidth else SIDE_REFERENCE_WIDTH
	local width = material.width
	if given and given > 0 then
		width = given
	elseif width == math.huge then
		-- A flat wall only meets the whole face when square to it, otherwise just a corner.
		local alignment = math.max(math.abs(normal.x), math.abs(normal.y), math.abs(normal.z))
		width = math.max(0.3, 2 * half * Mathx.smoothstep(0.9, 1, alignment))
	end
	width = math.min(width, 2 * half)
	local overlap = math.min(offset + width / 2, half) - math.max(offset - width / 2, -half)
	return width, math.clamp(overlap / reference, MIN_WIDTH_RATIO, 1)
end

-- nil = invalid or too weak to leave a mark.
function ImpactAnalysis.analyze(profile: Profile.Profile, impact: Impact): Analysis?
	if not ImpactAnalysis.isValid(impact) then
		return nil
	end
	local material = ImpactAnalysis.MATERIALS[impact.otherMaterial] or ImpactAnalysis.MATERIALS.wall
	local normal = vector.normalize(impact.normal)
	local p = impact.position
	local position = vector.create(
		math.clamp(p.x, -profile.halfWidth, profile.halfWidth),
		math.clamp(p.y, profile.groundY, profile.groundY + profile.height),
		math.clamp(p.z, profile.centerZ - profile.halfLength, profile.centerZ + profile.halfLength)
	)
	local velocity = impact.relativeVelocity
	local along = vector.dot(velocity, normal)
	local closing = math.clamp(-along, 0, MAX_SPEED)
	local sliding = velocity - normal * along
	local slidingSpeed = vector.magnitude(sliding)

	local effective = ImpactAnalysis.effectiveMass(profile, position, normal, impact.otherMass)
	local restitution = math.min(ImpactAnalysis.restitution(closing) * material.restitution, 0.8)
	local impulse = effective * (1 + restitution) * closing
	local total = 0.5 * effective * closing * closing * (1 - restitution * restitution)

	-- Coulomb friction during the same impulse, limited to stopping the slide.
	local scrape = 0
	if slidingSpeed > 0.1 then
		local tangentialMass = ImpactAnalysis.effectiveMass(profile, position, sliding / slidingSpeed, impact.otherMass)
		local capped = math.min(slidingSpeed, MAX_SPEED)
		local frictionImpulse = math.min(material.friction * impulse, tangentialMass * capped)
		scrape = frictionImpulse * (capped - 0.5 * frictionImpulse / tangentialMass)
	end
	local measured = impact.scrapeEnergy
	if measured and measured > 0 and Mathx.finite(measured) then
		scrape = math.max(scrape, math.min(measured, 1e6)) -- the measurement includes the impulse
	end

	local faces = {
		math.max(normal.z, 0),
		math.max(-normal.z, 0),
		math.max(normal.x, 0),
		math.max(-normal.x, 0),
		math.max(-normal.y, 0),
		math.max(normal.y, 0),
	}
	local width, ratio = contactWidth(profile, position, normal, impact.width, material)

	local energy, crush, skin = total * material.share, 0, 0
	-- Scraping the floor over crests is normal driving, whatever the material is called.
	local minSpeed = if normal.y > 0.7 then math.max(material.minSpeed, 2) else material.minSpeed
	if closing >= minSpeed and energy >= MIN_ENERGY then
		local b0, b1, cap = 0, 0, 0
		for i, component in faces do
			local s, weight = ImpactAnalysis.STIFFNESS[i], component * component
			b0 += weight * s.b0
			b1 += weight * s.b1
			cap += weight * s.cap
		end
		local barrierSpeed = math.sqrt(2 * energy / (profile.mass * ratio))
		crush = math.clamp((barrierSpeed - b0) / b1, 0, cap)
		skin = math.max(crush, math.clamp(SKIN_SHARE * (barrierSpeed - SKIN_B0) / b1, 0, cap))
	elseif scrape < MIN_SCRAPE then
		return nil
	end

	local tangent = vector.create(normal.z, 0, -normal.x)
	tangent = if vector.magnitude(tangent) > 1e-3 then vector.normalize(tangent) else vector.create(1, 0, 0)
	return {
		position = position,
		normal = normal,
		faces = faces,
		closingSpeed = closing,
		tangentialSpeed = slidingSpeed,
		effectiveMass = effective,
		restitution = restitution,
		impulse = impulse,
		deltaV = impulse / profile.mass,
		totalEnergy = total,
		energy = energy,
		scrapeEnergy = scrape,
		width = width,
		tangent = tangent,
		crush = crush,
		skin = skin,
		bodyShare = material.bodyShare,
	}
end

--[[
	Contact merging. A physics engine reports one crash as many contacts over several frames.
	All contacts with the same object (or, without ids, with a similar normal) within WINDOW of
	the first one become ONE impact: highest closing speed, speed-weighted position and normal.
	The window starts at the first contact and is never extended, so a long slide along a wall is
	released piece by piece.
]]
ImpactAnalysis.WINDOW = 0.1 -- s, about the length of a crash pulse
local MAX_GROUPS = 16

type Group = {
	start: number,
	strongest: Impact,
	speed: number,
	weight: number,
	position: vector,
	normal: vector,
	low: vector,
	high: vector,
	width: number,
	scrape: number,
}
export type Merger = { groups: { Group } }

function ImpactAnalysis.newMerger(): Merger
	return { groups = {} }
end

local function closingSpeed(impact: Impact): number
	return math.max(0, -vector.dot(impact.relativeVelocity, vector.normalize(impact.normal)))
end

-- Returns false when the contact was rejected (invalid, or too many simultaneous collisions).
function ImpactAnalysis.add(merger: Merger, impact: Impact): boolean
	if not ImpactAnalysis.isValid(impact) then
		return false
	end
	local normal = vector.normalize(impact.normal)
	local speed = closingSpeed(impact)
	local weight = speed + 0.01
	local width = impact.width or 0
	local scrape = impact.scrapeEnergy or 0
	if not Mathx.finite(width) then
		width = 0
	end
	if not Mathx.finite(scrape) or scrape < 0 then
		scrape = 0
	end
	for _, group in merger.groups do
		local other = group.strongest
		local related = if impact.otherId and other.otherId
			then impact.otherId == other.otherId
			else vector.dot(normal, vector.normalize(other.normal)) > 0.7
		if related and math.abs(impact.time - group.start) <= ImpactAnalysis.WINDOW then
			group.weight += weight
			group.position += impact.position * weight
			group.normal += normal * weight
			group.low = vector.min(group.low, impact.position)
			group.high = vector.max(group.high, impact.position)
			group.width = math.max(group.width, width)
			group.scrape += scrape
			if speed > group.speed then
				group.speed = speed
				group.strongest = impact
			end
			return true
		end
	end
	if #merger.groups >= MAX_GROUPS then
		return false
	end
	table.insert(merger.groups, {
		start = impact.time,
		strongest = impact,
		speed = speed,
		weight = weight,
		position = impact.position * weight,
		normal = normal * weight,
		low = impact.position,
		high = impact.position,
		width = width,
		scrape = scrape,
	})
	return true
end

-- Removes and returns every collision whose window has closed at time `now`.
function ImpactAnalysis.flush(merger: Merger, now: number): { Impact }
	local ready: { Impact } = {}
	for index = #merger.groups, 1, -1 do
		local group = merger.groups[index]
		-- A clock that jumped backwards must not keep a group forever.
		if math.abs(now - group.start) > ImpactAnalysis.WINDOW then
			table.remove(merger.groups, index)
			local strongest = group.strongest
			local normal = group.normal / group.weight
			if vector.magnitude(normal) < 0.5 then
				normal = strongest.normal -- contacts on opposite faces cancel out
			end
			normal = vector.normalize(normal)
			-- Keep the measured closing speed even though the averaged normal differs a little.
			local velocity = strongest.relativeVelocity
			velocity -= normal * (vector.dot(velocity, normal) + group.speed)

			local material = ImpactAnalysis.MATERIALS[strongest.otherMaterial] or ImpactAnalysis.MATERIALS.wall
			local spread = group.high - group.low
			local tangent = vector.create(math.abs(normal.z), 0, math.abs(normal.x))
			local measured = math.max(group.width, vector.dot(spread, tangent))
			local width: number? = nil
			if group.width > 0 or (material.width ~= math.huge and measured > material.width) then
				width = measured
			end
			table.insert(ready, 1, {
				position = group.position / group.weight,
				normal = normal,
				relativeVelocity = velocity,
				otherMass = strongest.otherMass,
				otherMaterial = strongest.otherMaterial,
				time = group.start,
				otherId = strongest.otherId,
				width = width,
				scrapeEnergy = group.scrape,
			})
		end
	end
	return ready
end

return table.freeze(ImpactAnalysis)
