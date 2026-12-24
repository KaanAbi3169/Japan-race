--!strict
--[[
	Damage contracts. SI units, body frame: +X right, +Y up, -Z forward, origin = centre of mass.
	A DamageState holds numbers only, so it can be stored, copied and replicated without conversion.
]]
export type Material = "wall" | "guardrail" | "tirewall" | "pole" | "tree" | "vehicle" | "kerb" | "ground" | "prop"

export type Impact = {
	position: vector, -- contact point on the car
	normal: vector, -- points INTO the car
	-- Velocity of the car's contact point relative to the other object, taken BEFORE the engine
	-- resolved the collision. Its component across the normal is the tangential (scraping) speed.
	relativeVelocity: vector,
	-- kg, math.huge = static. EFFECTIVE mass of the other body at this contact, not its weight: a
	-- body hit off-centre yields by rotating. Compute it with ImpactAnalysis.contactMass; only then do
	-- both cars of a collision see the same impulse and is energy conserved.
	otherMass: number,
	otherMaterial: Material,
	time: number, -- s, any monotonic clock
	otherId: number?, -- identifies the other object; contacts with the same id belong together
	width: number?, -- m, contact width across the face if known
	scrapeEnergy: number?, -- J of friction work measured by the host; replaces the estimate
	-- Set by the merger when the contact continues from an earlier impact. The energy of
	-- `countedSpeed` (m/s along the normal) was already applied; `pressSpeed` is the lowest closing
	-- speed since then, i.e. what keeps pressing the car against the object while it slides.
	countedSpeed: number?,
	pressSpeed: number?,
}

export type Dent = {
	x: number,
	y: number,
	z: number,
	dx: number, -- unit push direction (into the car)
	dy: number,
	dz: number,
	depth: number, -- m
	radius: number, -- m
}

export type WheelDamage = {
	toe: number, -- rad, + steers right
	camber: number, -- rad, negative = top leans inwards
	brake: number, -- health 0..1
	damper: number, -- health 0..1
	inflation: number, -- 1 = nominal, 0 = flat
	leak: number, -- fraction of nominal pressure lost per second
	attached: number, -- 1 or 0
}

export type DamageState = {
	version: number,
	zones: { number }, -- permanent crush in m, indexed by Types.ZONES
	glass: { number }, -- 0 intact .. 1 shattered, Types.GLASS
	lights: { number }, -- 0 intact .. 1 broken, Types.LIGHTS
	mirrors: { number }, -- left, right; 0 intact .. 1 gone
	parts: { number }, -- looseness, >= 0.5 hanging, 1 detached, Types.PARTS
	scratches: { number }, -- 0..1 per face, Types.FACES
	health: { number }, -- 1 perfect .. 0 dead, Types.COMPONENTS
	wheels: { WheelDamage },
	coolant: number, -- 0..1 fill level
	frame: number, -- 0 straight .. 1 written off, repairable
	frameHistory: number, -- 0..1 lifetime frame damage, never reduced by repairs
	dents: { Dent }, -- most significant ones only
}

local Types = {}

Types.VERSION = 1
Types.MAX_DENTS = 12

Types.ZONES = {
	"frontLeft",
	"frontCenter",
	"frontRight",
	"rearLeft",
	"rearCenter",
	"rearRight",
	"sideLeft",
	"sideRight",
	"roof",
	"hood",
	"trunk",
	"doorLeft",
	"doorRight",
	"fenderFrontLeft",
	"fenderFrontRight",
	"fenderRearLeft",
	"fenderRearRight",
	"bumperFront",
	"bumperRear",
	"underbody",
}
Types.GLASS = { "windshield", "rearWindow", "sideLeft", "sideRight" }
Types.LIGHTS = { "frontLeft", "frontRight", "rearLeft", "rearRight" }
Types.MIRRORS = { "left", "right" }
Types.PARTS = {
	"bumperFront",
	"bumperRear",
	"hood",
	"trunk",
	"doorLeft",
	"doorRight",
	"fenderFrontLeft",
	"fenderFrontRight",
	"rearWing",
}
Types.FACES = { "front", "rear", "left", "right", "top", "bottom" }
Types.COMPONENTS = { "engine", "turbo", "radiator", "gearbox", "clutch", "steering", "electronics" }

local function indexOf(names: { string }): { [string]: number }
	local result: { [string]: number } = {}
	for i, name in names do
		result[name] = i
	end
	return table.freeze(result)
end

Types.Zone = indexOf(Types.ZONES)
Types.Glass = indexOf(Types.GLASS)
Types.Light = indexOf(Types.LIGHTS)
Types.Part = indexOf(Types.PARTS)
Types.Component = indexOf(Types.COMPONENTS)

-- Physical upper bounds; also the ranges of the codec.
Types.MAX_CRUSH = 1.2 -- m
Types.MAX_TOE = 0.14 -- rad (8 deg)
Types.MAX_CAMBER = 0.2 -- rad (11.5 deg)
Types.MAX_LEAK = 1 -- 1/s
Types.MAX_DENT_RADIUS = 1.2 -- m
Types.DENT_POSITION_UNIT = 0.01 -- m
Types.DENT_LENGTH_UNIT = 0.005 -- m, depth and radius
Types.DENT_POSITION_LIMIT = 20 -- m

return table.freeze(Types)
