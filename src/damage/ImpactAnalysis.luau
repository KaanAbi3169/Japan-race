--!strict
--[[
	Turns a contact into energy and crush depth.

	  effective mass   1/m' = 1/m + (r x n) . I^-1 (r x n) + 1/m_other
	  absorbed energy  E = 1/2 m' v_n^2 (1 - e(v_n)^2)
	  crush            1/2 (m w) (b0 + b1 C)^2 = E_car   (CRASH3: impact speed is linear in crush)

	`w` is the loaded share of the face width, so a pole intrudes deeper than a wall.
	m_other is the effective mass of the other body at the contact, see contactMass.
]]
local DamageTypes = require("./Types")
local Mathx = require("../physics/Mathx")
local Profile = require("./Profile")
local Units = require("../shared/Units")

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
local MIN_OTHER_MASS = 1e-3 -- kg, lighter "objects" are bad data
-- Climbing a kerb, a wheel can pass on at most this multiple of its static load (the simulation's own
-- suspension limit) over the height of the step.
local KERB_LOAD = 12
local MIN_KERB, MAX_KERB = 0.05, 0.2 -- m

export type Analysis = {
	position: vector, -- clamped onto the body
	normal: vector,
	faces: { number }, -- unit-normal components towards each face, squares add up to 1
	closingSpeed: number, -- m/s along the normal
	tangentialSpeed: number,
	effectiveMass: number, -- kg
	restitution: number,
	impulse: number, -- N*s along the normal
	deltaV: number, -- m/s of this car's centre of mass, not limited for kerbs
	totalEnergy: number, -- J absorbed by both sides
	energy: number, -- J absorbed by this car
	scrapeEnergy: number, -- J friction work
	width: number, -- m of loaded width
	patch: vector, -- share of `width` along each axis: a line across the face, or a square when flat
	crush: number, -- m, structure
	skin: number, -- m, outer panels
	bodyShare: number,
	kerb: boolean,
}

-- ~0.4 when parking, ~0.05 in a crash.
function ImpactAnalysis.restitution(speed: number): number
	return 0.05 + 0.4 * math.exp(-speed / 4)
end

--[[
	Effective mass of a free body at a contact, 1 / (1/m + (r x n) . I^-1 (r x n)): what belongs into
	Impact.otherMass. `position` (relative to the centre of mass) and `normal` (either sign) are in
	the frame of THAT body, `inertia` holds its principal moments. Without inertia the body counts as
	a point mass, which overestimates off-centre hits.
]]
function ImpactAnalysis.contactMass(mass: number, inertia: vector?, position: vector, normal: vector): number
	if mass == math.huge or not inertia then
		return mass
	end
	local arm = vector.cross(position, vector.normalize(normal))
	return 1 / (1 / mass + arm.x * arm.x / inertia.x + arm.y * arm.y / inertia.y + arm.z * arm.z / inertia.z)
end

-- Reduced mass of this car and the other body along `direction` (unit vector).
function ImpactAnalysis.effectiveMass(
	profile: Profile.Profile,
	position: vector,
	direction: vector,
	otherMass: number
): number
	local own = ImpactAnalysis.contactMass(profile.mass, profile.inertia, position, direction)
	return 1 / (1 / own + 1 / otherMass) -- 1/math.huge = 0
end

--[[
	Most energy a contact can dissipate: 1/2 v . K^-1 v, reached when it stops the relative motion of
	the contact point completely. K q is the velocity change caused by an impulse q.
]]
function ImpactAnalysis.maximumDissipation(
	profile: Profile.Profile,
	position: vector,
	velocity: vector,
	otherMass: number
): number
	local i, mobility = profile.inertia, 1 / profile.mass + 1 / otherMass
	local function column(q: vector): vector
		local w = vector.cross(position, q)
		return q * mobility + vector.cross(vector.create(w.x / i.x, w.y / i.y, w.z / i.z), position)
	end
	local a = column(vector.create(1, 0, 0))
	local b = column(vector.create(0, 1, 0))
	local c = column(vector.create(0, 0, 1))
	-- Cramer's rule; K is symmetric positive definite
	local bc = vector.cross(b, c)
	local impulse = vector.create(
		vector.dot(velocity, bc),
		vector.dot(velocity, vector.cross(c, a)),
		vector.dot(velocity, vector.cross(a, b))
	) / vector.dot(a, bc)
	return 0.5 * vector.dot(impulse, velocity)
end

function ImpactAnalysis.isValid(impact: Impact): boolean
	return Mathx.finiteVector(impact.position)
		and Mathx.finiteVector(impact.normal)
		and Mathx.finiteVector(impact.relativeVelocity)
		and vector.magnitude(impact.normal) > 1e-3
		-- vector is single precision: components may be finite while the length overflows
		and Mathx.finite(vector.magnitude(impact.normal))
		and Mathx.finite(vector.magnitude(impact.relativeVelocity))
		and impact.otherMass >= MIN_OTHER_MASS -- also rejects NaN
		and Mathx.finite(impact.time)
end

--[[
	Loaded width (m) and its share of the face that carries the load. Front/rear and side values
	are blended by heading, and both fade into a square patch as the normal becomes vertical, so a
	slightly tilted car never switches between two cases.
]]
local function contactWidth(
	profile: Profile.Profile,
	position: vector,
	normal: vector,
	flatness: number,
	given: number?,
	material: MaterialProperties
): (number, number)
	local function along(half: number, offset: number, reference: number): (number, number)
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
	local acrossWidth, acrossRatio = along(profile.halfWidth, position.x, 2 * profile.halfWidth)
	local sideWidth, sideRatio = along(profile.halfLength, position.z - profile.centerZ, SIDE_REFERENCE_WIDTH)
	local horizontal = normal.x * normal.x + normal.z * normal.z
	local side = if horizontal > 0 then normal.x * normal.x / horizontal * (1 - flatness) else 0
	return acrossWidth + (sideWidth - acrossWidth) * side, acrossRatio + (sideRatio - acrossRatio) * side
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
	local frictionLoad = impulse
	local limit = math.huge
	if impact.otherMaterial == "kerb" then
		-- The car rolls over a kerb instead of stopping at it.
		local step = math.clamp(position.y - profile.groundY, MIN_KERB, MAX_KERB)
		limit = KERB_LOAD * profile.mass / 4 * Units.GRAVITY * step
		total = math.min(total, limit)
	end
	local counted = impact.countedSpeed
	if counted and counted > 0 then
		-- Continued contact: only what goes beyond the energy that was already applied.
		counted = math.min(counted, closing)
		local e = math.min(ImpactAnalysis.restitution(counted) * material.restitution, 0.8)
		total = math.max(0, total - math.min(limit, 0.5 * effective * counted * counted * (1 - e * e)))
		impulse = math.max(0, impulse - effective * (1 + e) * counted)
		frictionLoad = effective * math.clamp(impact.pressSpeed or 0, 0, closing)
	end

	-- Coulomb friction during the same impulse, limited to stopping the slide.
	local scrape = 0
	local measured = impact.scrapeEnergy
	if measured and measured >= 0 and Mathx.finite(measured) then
		scrape = math.min(measured, 1e6)
	elseif slidingSpeed > 0.1 then
		local tangentialMass = ImpactAnalysis.effectiveMass(profile, position, sliding / slidingSpeed, impact.otherMass)
		local capped = math.min(slidingSpeed, MAX_SPEED)
		local frictionImpulse = math.min(material.friction * frictionLoad, tangentialMass * capped)
		scrape = frictionImpulse * (capped - 0.5 * frictionImpulse / tangentialMass)
		-- Normal and tangential motion are coupled through rotation: together they cannot dissipate
		-- more than the contact has to give. The full normal energy (e = 0) is reserved, which keeps
		-- the remainder monotone in speed.
		local bounded = sliding / slidingSpeed * capped - normal * closing
		local available = ImpactAnalysis.maximumDissipation(profile, position, bounded, impact.otherMass)
		scrape = math.clamp(scrape, 0, math.max(0, available - 0.5 * effective * closing * closing))
	end

	local faces = {
		math.max(normal.z, 0),
		math.max(-normal.z, 0),
		math.max(normal.x, 0),
		math.max(-normal.x, 0),
		math.max(-normal.y, 0),
		math.max(normal.y, 0),
	}
	-- 1 = lying flat on roof or floor (within ~9 deg), 0 = tilted 30 deg or more
	local horizontal = math.sqrt(normal.x * normal.x + normal.z * normal.z)
	local flatness = 1 - Mathx.smoothstep(0.15, 0.5, horizontal)
	local width, ratio = contactWidth(profile, position, normal, flatness, impact.width, material)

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
	tangent = if horizontal > 1e-3 then vector.normalize(tangent) else vector.create(1, 0, 0)
	local patch = vector.abs(tangent) * (1 - flatness) + vector.create(1, 0, 1) * flatness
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
		patch = patch,
		crush = crush,
		skin = skin,
		bodyShare = material.bodyShare,
		kerb = impact.otherMaterial == "kerb",
	}
end

--[[
	Contact merging. A physics engine reports one crash as many contacts over several frames.
	All contacts with the same object (or, without ids, with a similar normal) within WINDOW of
	the first one become ONE impact: highest closing speed, speed-weighted position and normal.
	The window starts at the first contact and is never extended, so a long slide along a wall is
	released piece by piece. A contact that carries on with the same id into the next window only
	delivers what exceeds the closing speed at the end of the previous one (`countedSpeed`).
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
	scrape: number?, -- J, nil while nothing was measured
	counted: number?, -- m/s
	slowest: number, -- m/s
}
-- Last contact per object id.
type Track = { time: number, speed: number }
export type Merger = { groups: { Group }, tracks: { [number]: Track } }

function ImpactAnalysis.newMerger(): Merger
	return { groups = {}, tracks = {} }
end

local function closingSpeed(impact: Impact): number
	return math.max(0, -vector.dot(impact.relativeVelocity, vector.normalize(impact.normal)))
end

-- A NaN id would not be usable as a key.
local function identity(impact: Impact): number?
	local id = impact.otherId
	return if id == id then id else nil
end

local function forget(merger: Merger, now: number)
	for id, track in merger.tracks do
		if math.abs(now - track.time) > ImpactAnalysis.WINDOW then
			merger.tracks[id] = nil
		end
	end
end

-- Returns false when the contact was rejected: invalid, or weaker than all MAX_GROUPS open ones.
function ImpactAnalysis.add(merger: Merger, impact: Impact): boolean
	if not ImpactAnalysis.isValid(impact) then
		return false
	end
	local normal = vector.normalize(impact.normal)
	local speed = closingSpeed(impact)
	local weight = speed + 0.01
	local width = impact.width or 0
	local scrape = impact.scrapeEnergy
	if not Mathx.finite(width) then
		width = 0
	end
	if scrape and not (scrape >= 0 and Mathx.finite(scrape)) then
		scrape = nil
	end
	local id = identity(impact)
	local track = if id then merger.tracks[id] else nil
	if track and math.abs(impact.time - track.time) > ImpactAnalysis.WINDOW then
		track = nil
	end
	local counted = if track then track.speed else nil
	local function remember()
		if id then
			-- Several contact points of one step: the fastest describes the object.
			local same = track and track.time == impact.time
			merger.tracks[id] =
				{ time = impact.time, speed = if same and track then math.max(track.speed, speed) else speed }
		end
	end
	for _, group in merger.groups do
		local other = group.strongest
		local otherId = identity(other)
		local related = if id and otherId
			then id == otherId
			else vector.dot(normal, vector.normalize(other.normal)) > 0.7
		if related and math.abs(impact.time - group.start) <= ImpactAnalysis.WINDOW then
			group.weight += weight
			group.position += impact.position * weight
			group.normal += normal * weight
			group.low = vector.min(group.low, impact.position)
			group.high = vector.max(group.high, impact.position)
			group.width = math.max(group.width, width)
			if scrape then
				group.scrape = (group.scrape or 0) + scrape
			end
			group.slowest = math.min(group.slowest, speed)
			if speed > group.speed then
				group.speed = speed
				group.strongest = impact
			end
			remember()
			return true
		end
	end
	if #merger.groups >= MAX_GROUPS then
		local weakest = 1
		for index, group in merger.groups do
			if group.speed < merger.groups[weakest].speed then
				weakest = index
			end
		end
		if speed <= merger.groups[weakest].speed then
			return false
		end
		local dropped = identity(merger.groups[weakest].strongest)
		if dropped and dropped ~= id then
			merger.tracks[dropped] = nil
		end
		table.remove(merger.groups, weakest)
	end
	remember()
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
		counted = counted,
		slowest = speed,
	})
	return true
end

-- Removes and returns every collision whose window has closed at time `now`.
function ImpactAnalysis.flush(merger: Merger, now: number): { Impact }
	local ready: { Impact } = {}
	forget(merger, now)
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
				countedSpeed = group.counted,
				pressSpeed = if group.counted then group.slowest else nil,
			})
		end
	end
	return ready
end

return table.freeze(ImpactAnalysis)
