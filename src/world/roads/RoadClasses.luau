--!strict
--[[
	Road classes (cross section, speeds) and the design rules every alignment is checked against.

	Rules: Japanese Road Structure Ordinance (Cabinet Order 320 of 1970, e-Gov law 345CO0000000320), read on the
	official site: articles 15 (radius), 16 (superelevation), 18 (transition), 20 (gradient), 22 (vertical curves),
	24 (cross slope), 12 (clearance 4.5 m). A rule row belongs to a design speed. Everything marked "judgement" is ours.
]]
local PhysicsTypes = require("../../physics/Types")

export type ClassId = "bypass" | "arterial" | "main" | "street" | "alley" | "pass" | "old_lane"

export type RoadClass = {
	id: ClassId,
	forward: number, -- lanes along +s
	backward: number, -- lanes along -s; 0 = one-way
	laneWidth: number, -- m
	median: number, -- m, painted strip between the directions
	shoulder: number, -- m, paved, each side
	sidewalk: number, -- m, raised strip the builder may place outside the kerb, each side
	limit: number, -- km/h, sign-posted
	design: number, -- km/h
	minDesign: number, -- km/h, lowest design speed a single curve may have
	maxGrade: number, -- article 20, value for difficult terrain
	maxBank: number, -- tan; 0 = keep the crown in curves (town streets, article 16)
	corner: number, -- m, kerb radius at junctions (judgement)
	widen: boolean, -- extra width on the inside of tight curves
	surface: PhysicsTypes.SurfaceId,
	style: string, -- material hint for the builder, WorldBuilder style names
}

export type Rule = {
	speed: number, -- km/h
	radius: number, -- m, exceptional minimum where the article gives one
	transition: number, -- m
	crest: number, -- m, radius of convex vertical curves
	sag: number,
	verticalLength: number, -- m
}

local RoadClasses = {}

RoadClasses.CROWN = 0.02 -- cross slope of a straight road (article 24: 1.5 to 2 %)
RoadClasses.CROWN_ROUNDING = 1 -- m each side of the centre line, so the normal has no ridge (judgement)
RoadClasses.CLEARANCE = 4.5 -- m, free height above a carriageway
RoadClasses.DECK = 1.2 -- m, bridge deck below the surface (judgement)
RoadClasses.RAIL_CLEARANCE = 5.5 -- m, free height above rail level with overhead line (judgement)

RoadClasses.RULES = {
	{ speed = 20, radius = 15, transition = 20, crest = 100, sag = 100, verticalLength = 20 },
	{ speed = 30, radius = 30, transition = 25, crest = 250, sag = 250, verticalLength = 25 },
	{ speed = 40, radius = 50, transition = 35, crest = 450, sag = 450, verticalLength = 35 },
	{ speed = 50, radius = 80, transition = 40, crest = 800, sag = 700, verticalLength = 40 },
	{ speed = 60, radius = 120, transition = 50, crest = 1400, sag = 1000, verticalLength = 50 },
} :: { Rule }

RoadClasses.CLASSES = {
	bypass = {
		id = "bypass",
		forward = 2,
		backward = 2,
		laneWidth = 3.25,
		median = 1,
		shoulder = 0.75,
		sidewalk = 3,
		limit = 60,
		design = 60,
		minDesign = 60,
		maxGrade = 0.07,
		maxBank = 0.06,
		corner = 10,
		widen = false,
		surface = "asphalt",
		style = "asphalt_new",
	},
	arterial = {
		id = "arterial",
		forward = 1,
		backward = 1,
		laneWidth = 3,
		median = 0,
		shoulder = 0.75,
		sidewalk = 0,
		limit = 50,
		design = 50,
		minDesign = 50,
		maxGrade = 0.08,
		maxBank = 0.06,
		corner = 8,
		widen = false,
		surface = "asphalt",
		style = "asphalt",
	},
	main = {
		id = "main",
		forward = 1,
		backward = 1,
		laneWidth = 3,
		median = 0,
		shoulder = 0.5,
		sidewalk = 2.5,
		limit = 40,
		design = 40,
		minDesign = 30,
		maxGrade = 0.09,
		maxBank = 0,
		corner = 8,
		widen = false,
		surface = "asphalt",
		style = "asphalt",
	},
	street = {
		id = "street",
		forward = 1,
		backward = 1,
		laneWidth = 2.75,
		median = 0,
		shoulder = 0.25,
		sidewalk = 0,
		limit = 30,
		design = 30,
		minDesign = 20,
		maxGrade = 0.1,
		maxBank = 0,
		corner = 4,
		widen = false,
		surface = "asphalt",
		style = "asphalt_worn",
	},
	alley = {
		id = "alley",
		forward = 1,
		backward = 0,
		laneWidth = 3,
		median = 0,
		shoulder = 0.5,
		sidewalk = 0,
		limit = 30,
		design = 20,
		minDesign = 20,
		maxGrade = 0.11,
		maxBank = 0,
		corner = 4,
		widen = false,
		surface = "asphalt",
		style = "asphalt_worn",
	},
	pass = {
		id = "pass",
		forward = 1,
		backward = 1,
		laneWidth = 3,
		median = 0,
		shoulder = 0.5,
		sidewalk = 0,
		limit = 40,
		design = 40,
		minDesign = 20,
		maxGrade = 0.1,
		maxBank = 0.08,
		corner = 8,
		widen = true,
		surface = "asphalt",
		style = "asphalt",
	},
	old_lane = {
		id = "old_lane",
		forward = 1,
		backward = 1,
		laneWidth = 2.75,
		median = 0,
		shoulder = 0.25,
		sidewalk = 0,
		limit = 30,
		design = 20,
		minDesign = 20,
		maxGrade = 0.12,
		maxBank = 0.04,
		corner = 6,
		widen = true,
		surface = "concrete",
		style = "concrete",
	},
} :: { [ClassId]: RoadClass }

-- Carriageway from the centre line to the kerb, without curve widening.
function RoadClasses.halfWidth(class: RoadClass): number
	if class.backward == 0 then
		return class.forward * class.laneWidth / 2 + class.shoulder
	end
	return class.median / 2 + math.max(class.forward, class.backward) * class.laneWidth + class.shoulder
end

function RoadClasses.rule(speed: number): Rule
	for _, rule in RoadClasses.RULES do
		if rule.speed == speed then
			return rule
		end
	end
	error(`no design rule for {speed} km/h`)
end

-- The fastest rule a curve of this radius satisfies, within the range of the class.
function RoadClasses.curveRule(class: RoadClass, radius: number): Rule
	local best = RoadClasses.rule(class.minDesign)
	for _, rule in RoadClasses.RULES do
		if rule.speed <= class.design and rule.speed >= class.minDesign and radius >= rule.radius then
			best = rule
		end
	end
	return best
end

-- Superelevation (tan) and widening of the inside (m) for a curve; judgement within the limits of article 16.
function RoadClasses.curveShape(class: RoadClass, radius: number): (number, number)
	local bank = 0
	if class.maxBank > 0 then
		local v = RoadClasses.curveRule(class, radius).speed / 3.6
		bank = math.clamp(0.5 * v * v / (9.81 * radius), RoadClasses.CROWN, class.maxBank)
	end
	return bank, if class.widen and radius < 60 then math.min(30 / radius, 1.5) else 0
end

return table.freeze(RoadClasses)
