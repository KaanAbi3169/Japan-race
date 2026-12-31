--!strict
--[[
	Plan of the first district: a small town between a river and a mountain. x = east, z = south, metres.

	River plain (south, about 6 m) - town grid around the station (about 10 m) - foothill road (about 14 m) -
	pass (crest about 240 m) - back down to the bypass. Roads carry functional ids; place names are not decided.
	Heights, radii and layout are original; the rules they follow are in RoadClasses.
]]
local RoadTypes = require("./RoadTypes")

type Point = { x: number, z: number }
type Line = { Point }

local function p(x: number, z: number): Point
	return { x = x, z = z }
end

-- Crossing of two straight lines: streets are drawn as lines, junctions follow from them.
local function meet(a: Line, b: Line): Point
	local ax, az = a[2].x - a[1].x, a[2].z - a[1].z
	local bx, bz = b[2].x - b[1].x, b[2].z - b[1].z
	local t = ((b[1].x - a[1].x) * bz - (b[1].z - a[1].z) * bx) / (ax * bz - az * bx)
	return p(a[1].x + ax * t, a[1].z + az * t)
end

local function along(a: Point, b: Point, share: number): Point
	return p(a.x + (b.x - a.x) * share, a.z + (b.z - a.z) * share)
end

local RAIL_Y = 10.5

-- Corners that several definitions share
local NORTHWEST, WEST_BEND, SOUTHWEST = p(-800, -300), p(-822, -150), p(-780, 360)
local SOUTH, SOUTHEAST = p(-130, 372), p(705, 312)
local EAST_BEND, NORTHEAST = p(735, 0), p(690, -290)
local FOOT_WEST, FOOT_MIDDLE, FOOT_EAST = p(-560, -335), p(0, -295), p(540, -335)
local UPPER_BEND = p(0, -156)
local FIRST_CORNER = p(-92, -440)
local HAIRPIN_1, BEND_1 = p(-560, -520), p(-330, -620)
local RIVERSIDE_BEND, RIVERSIDE_BRIDGE = p(-430, 522), p(150, 455)
local RIVERSIDE_SOUTH, RIVERSIDE_EAST = p(890, 220), p(940, -175)
local SUMMIT_IN, SUMMIT_OUT = p(-425, -1190), p(-392, -1420)

-- Street lines
local WEST: Line = { p(-322, 366), p(-296, -316) }
local CENTRE: Line = { p(-2, 40), p(12, 480) }
local EAST: Line = { p(318, 340), p(296, -310) }
local ALLEY_WEST: Line = { p(-216, 40), p(-206, 240) }
local STREET_WEST: Line = { p(-114, 40), p(-102, 240) }
local STREET_EAST: Line = { p(106, 40), p(114, 240) }
local ALLEY_EAST: Line = { p(206, 30), p(216, 140) }
local SHRINE: Line = { p(-108, -150), FIRST_CORNER }
local NORTH_STREET: Line = { p(98, -150), p(88, -300) }
local STATION: Line = { p(-310, 50), p(310, 36) }
local MIDDLE: Line = { p(-315, 128), p(315, 136) }
local SOUTH_STREET: Line = { p(-530, 244), p(114, 222) }
local UPPER_WEST: Line = { p(-310, -138), UPPER_BEND }
local UPPER_EAST: Line = { UPPER_BEND, p(310, -122) }
local FOOT_1: Line = { FOOT_WEST, FOOT_MIDDLE }
local FOOT_2: Line = { FOOT_MIDDLE, FOOT_EAST }
local BYPASS_1: Line = { SOUTHWEST, SOUTH }
local BYPASS_2: Line = { SOUTH, SOUTHEAST }
local RAIL: Line = { p(-560, -44), p(620, -40) }
local RAIL_EAST: Line = { p(620, -40), p(1250, 40) }

-- These junctions are too close for a vertical curve in between: both lie on one straight grade.
local AVENUE_END = meet(BYPASS_2, CENTRE)
local LANDING = meet(CENTRE, { RIVERSIDE_BEND, RIVERSIDE_BRIDGE })
local LANDING_FALL = 0.004

local function node(at: Point, control: RoadTypes.Control, options: { [string]: any }?): RoadTypes.PlanNode
	local result: any = options or {}
	result.x, result.z, result.control = at.x, at.z, control
	return result
end

local function corner(at: Point, radius: number, y: number?, grade: number?): RoadTypes.PlanCorner
	return { x = at.x, z = at.z, radius = radius, y = y, grade = grade }
end

-- Corner of an old narrow street: short transitions, as article 18 allows in towns.
local function bend(x: number, z: number): RoadTypes.PlanCorner
	return { x = x, z = z, radius = 25, transition = 8 }
end

local WALK = { crosswalk = true }
local function walk(): { [string]: any }
	return table.clone(WALK)
end

local plan: RoadTypes.Plan = {
	id = "first_district",
	ground = { y = 10, slopeX = 0, slopeZ = -0.012 },
	nodes = {
		-- Bypass
		bypass_north_west = node(NORTHWEST, "signal", { y = 19 }),
		river_west = node(along(WEST_BEND, SOUTHWEST, 0.5), "priority", { y = 12.4, slopeZ = -0.035 }),
		yard_gate = node(meet(BYPASS_1, { p(-530, 244), p(-528, 380) }), "priority", { y = 7 }),
		bypass_west = node(meet(BYPASS_1, WEST), "signal", { y = 6.8, crosswalk = true }),
		bypass_centre = node(AVENUE_END, "signal", { y = 6.8, slopeZ = -LANDING_FALL, crosswalk = true }),
		bypass_east = node(meet(BYPASS_2, EAST), "signal", { y = 7, crosswalk = true }),
		river_east = node(along(EAST_BEND, NORTHEAST, 0.55), "priority", { y = 19.6, slopeZ = -0.02 }),
		bypass_north_east = node(NORTHEAST, "signal", { y = 22.21, slopeZ = -0.02 }),
		-- Garage yard
		yard = node(p(-530, 244), "turnaround", { y = 7.4 }),
		-- South of the station
		west_station = node(meet(WEST, STATION), "signal", walk()),
		west_middle = node(meet(WEST, MIDDLE), "priority"),
		west_south = node(meet(WEST, SOUTH_STREET), "priority"),
		alley_station = node(meet(ALLEY_WEST, STATION), "priority"),
		alley_middle = node(meet(ALLEY_WEST, MIDDLE), "equal"),
		alley_south = node(meet(ALLEY_WEST, SOUTH_STREET), "equal"),
		street_station = node(meet(STREET_WEST, STATION), "priority"),
		street_middle = node(meet(STREET_WEST, MIDDLE), "equal"),
		street_south = node(meet(STREET_WEST, SOUTH_STREET), "equal"),
		station = node(meet(CENTRE, STATION), "signal", walk()),
		centre_middle = node(meet(CENTRE, MIDDLE), "priority"),
		centre_south = node(meet(CENTRE, SOUTH_STREET), "priority"),
		market_station = node(meet(STREET_EAST, STATION), "priority"),
		market_middle = node(meet(STREET_EAST, MIDDLE), "equal"),
		market_south = node(meet(STREET_EAST, SOUTH_STREET), "equal"),
		lane_station = node(meet(ALLEY_EAST, STATION), "priority"),
		lane_middle = node(meet(ALLEY_EAST, MIDDLE), "equal"),
		east_station = node(meet(EAST, STATION), "signal", walk()),
		east_middle = node(meet(EAST, MIDDLE), "priority"),
		-- Railway
		west_crossing = node(meet(WEST, RAIL), "level_crossing"),
		east_crossing = node(meet(EAST, RAIL), "level_crossing"),
		river_crossing = node(meet({ RIVERSIDE_SOUTH, RIVERSIDE_EAST }, RAIL_EAST), "level_crossing", { y = RAIL_Y }),
		-- North of the station
		west_upper = node(meet(WEST, UPPER_WEST), "priority"),
		shrine_upper = node(meet(SHRINE, UPPER_WEST), "priority", walk()),
		north_upper = node(meet(NORTH_STREET, UPPER_EAST), "priority"),
		east_upper = node(meet(EAST, UPPER_EAST), "priority"),
		west_temple = node(meet(WEST, { p(-300, -222), p(0, -222) }), "equal"),
		shrine_temple = node(meet(SHRINE, { p(-155, -226), p(-40, -222) }), "equal"),
		north_temple = node(meet(NORTH_STREET, { p(55, -228), p(160, -238) }), "equal"),
		east_temple = node(meet(EAST, { p(300, -212), p(0, -212) }), "equal"),
		west_foothill = node(meet(WEST, FOOT_1), "priority"),
		shrine = node(meet(SHRINE, FOOT_1), "signal", { main = "foothill" }),
		north_foothill = node(meet(NORTH_STREET, FOOT_2), "priority"),
		east_foothill = node(meet(EAST, FOOT_2), "priority"),
		-- River
		river_landing = node(LANDING, "priority", {
			y = 6.8 - LANDING_FALL * (LANDING.z - AVENUE_END.z),
			slopeZ = -LANDING_FALL,
		}),
		-- Pass
		old_lane_top = node(along(HAIRPIN_1, BEND_1, 0.5), "priority", { y = 55, slopeX = 0.0587, slopeZ = -0.0255 }),
		summit = node(along(SUMMIT_IN, SUMMIT_OUT, 0.5), "priority", { y = 237.5 }),
		lookout = node(p(-486, -1294), "turnaround", { y = 237.5 }),
	},
	roads = {
		{
			id = "bypass",
			class = "bypass",
			points = {
				"bypass_north_west",
				corner(WEST_BEND, 600, 20),
				"river_west",
				corner(SOUTHWEST, 200),
				"yard_gate",
				"bypass_west",
				corner(SOUTH, 700),
				"bypass_centre",
				"bypass_east",
				corner(SOUTHEAST, 190),
				corner(EAST_BEND, 400, 18.4),
				"river_east",
				"bypass_north_east",
			},
			structures = {
				{ kind = "bridge", x = -815, z = -76, length = 60 },
				{ kind = "bridge", x = 728, z = -26, length = 60 },
			},
		},
		{
			id = "foothill",
			class = "arterial",
			points = {
				"bypass_north_west",
				corner(FOOT_WEST, 250),
				"west_foothill",
				"shrine",
				corner(FOOT_MIDDLE, 300),
				"north_foothill",
				"east_foothill",
				corner(FOOT_EAST, 180),
				"bypass_north_east",
			},
		},
		{
			id = "riverside",
			class = "arterial",
			points = {
				"river_west",
				corner(p(-905, 118), 95),
				corner(p(-975, 250), 150),
				corner(p(-940, 420), 150, 7),
				corner(p(-860, 545), 120),
				corner(p(-650, 590), 250, 6.6),
				corner(RIVERSIDE_BEND, 250),
				"river_landing",
				corner(RIVERSIDE_BRIDGE, 110),
				corner(p(330, 640), 130, 8),
				corner(p(560, 700), 220),
				corner(p(800, 690), 150, 7),
				corner(p(935, 590), 120, 8.5),
				corner(RIVERSIDE_SOUTH, 200),
				"river_crossing",
				corner(RIVERSIDE_EAST, 95, 13.5),
				"river_east",
			},
			structures = {
				{ kind = "bridge", x = 236, z = 545, length = 130 },
				{ kind = "bridge", x = 912, z = 408, length = 100 },
			},
		},
		{
			id = "pass",
			class = "pass",
			points = {
				"shrine",
				corner(FIRST_CORNER, 45),
				corner(p(-200, -425), 45),
				corner(p(-290, -492), 45),
				corner(p(-400, -480), 100),
				corner(HAIRPIN_1, 16),
				"old_lane_top",
				corner(BEND_1, 45),
				corner(p(-240, -600), 45),
				corner(p(-150, -655), 100),
				corner(p(70, -690), 16, 93.5, 0.05),
				corner(p(-90, -745), 45),
				corner(p(-185, -722), 45),
				corner(p(-270, -790), 40),
				corner(p(-380, -785), 150),
				corner(p(-530, -815), 17, 137, 0.05),
				corner(p(-370, -890), 45),
				corner(p(-280, -870), 45),
				corner(p(-200, -945), 40),
				corner(p(-90, -930), 75),
				corner(p(130, -1010), 18, 188.5, 0.05),
				corner(p(-50, -1085), 45),
				corner(p(-140, -1065), 45),
				corner(p(-225, -1135), 40),
				corner(p(-330, -1130), 45),
				corner(SUMMIT_IN, 40),
				"summit",
				corner(SUMMIT_OUT, 45),
				corner(p(-250, -1455), 110),
				corner(p(-100, -1440), 45),
				corner(p(-10, -1370), 45),
				corner(p(90, -1385), 40),
				corner(p(170, -1310), 45),
				corner(p(290, -1320), 45),
				corner(p(380, -1270), 45),
				corner(p(480, -1290), 80),
				corner(p(700, -1230), 18, 153.5, -0.05),
				corner(p(540, -1140), 45),
				corner(p(430, -1150), 45),
				corner(p(320, -1080), 17, 127.6, -0.05),
				corner(p(480, -1006), 49),
				corner(p(580, -1020), 45),
				corner(p(740, -940), 18, 99, -0.05),
				corner(p(590, -865), 45),
				corner(p(490, -880), 45),
				corner(p(360, -800), 17, 72.6, -0.05),
				corner(p(520, -720), 45),
				corner(p(620, -735), 45),
				corner(p(710, -640), 45),
				corner(p(685, -520), 70),
				corner(p(720, -410), 65),
				"bypass_north_east",
			},
			structures = { { kind = "tunnel", x = -175, z = -1447, length = 70 } },
		},
		{
			id = "old_lane",
			class = "old_lane",
			points = {
				"bypass_north_west",
				corner(p(-803, -430), 40),
				corner(p(-690, -520), 40),
				corner(p(-660, -650), 30),
				corner(p(-484, -660), 30),
				"old_lane_top",
			},
		},
		{ id = "lookout_drive", class = "street", points = { "summit", "lookout" } },
		{
			id = "west_street",
			class = "main",
			points = {
				"bypass_west",
				"west_south",
				"west_middle",
				"west_station",
				"west_crossing",
				"west_upper",
				"west_temple",
				"west_foothill",
			},
		},
		{
			id = "east_street",
			class = "main",
			points = {
				"bypass_east",
				"east_middle",
				"east_station",
				"east_crossing",
				"east_upper",
				"east_temple",
				"east_foothill",
			},
		},
		{
			id = "station_avenue",
			class = "main",
			points = { "station", "centre_middle", "centre_south", "bypass_centre", "river_landing" },
		},
		{
			id = "station_street",
			class = "main",
			points = {
				"west_station",
				"alley_station",
				"street_station",
				"station",
				"market_station",
				"lane_station",
				"east_station",
			},
		},
		{
			id = "upper_street",
			class = "main",
			points = { "west_upper", "shrine_upper", corner(UPPER_BEND, 250), "north_upper", "east_upper" },
		},
		{ id = "shrine_approach", class = "main", points = { "shrine_upper", "shrine_temple", "shrine" } },
		{
			id = "middle_street",
			class = "street",
			points = {
				"west_middle",
				"alley_middle",
				"street_middle",
				"centre_middle",
				"market_middle",
				"lane_middle",
				"east_middle",
			},
		},
		{
			id = "south_street",
			class = "street",
			points = { "yard", "west_south", "alley_south", "street_south", "centre_south", "market_south" },
		},
		{ id = "street_west", class = "street", points = { "street_station", "street_middle", "street_south" } },
		{ id = "market_street", class = "street", points = { "market_station", "market_middle", "market_south" } },
		{ id = "north_street", class = "street", points = { "north_upper", "north_temple", "north_foothill" } },
		{
			id = "temple_lane",
			class = "street",
			points = {
				"west_temple",
				bend(-245, -213),
				bend(-190, -245),
				bend(-155, -226),
				"shrine_temple",
				bend(-40, -222),
				bend(10, -250),
				bend(55, -228),
				"north_temple",
				bend(160, -238),
				bend(215, -205),
				"east_temple",
			},
		},
		{ id = "alley_west", class = "alley", points = { "alley_station", "alley_middle", "alley_south" } },
		{ id = "alley_east", class = "alley", points = { "lane_middle", "lane_station" } },
		{ id = "yard_drive", class = "street", points = { "yard", "yard_gate" } },
	},
	lots = {
		{
			id = "garage_yard",
			node = "yard",
			x = -550,
			z = 225,
			width = 70,
			depth = 60,
			heading = 0,
			surface = "concrete",
		},
		{
			id = "lookout_parking",
			node = "lookout",
			x = -500,
			z = -1294,
			width = 40,
			depth = 34,
			heading = 0,
			surface = "asphalt",
		},
	},
	corridors = {
		{
			id = "railway",
			kind = "rail",
			halfWidth = 4,
			points = {
				p(-1250, -130) :: any,
				{ x = -560, z = -44, radius = 600, transition = 40 },
				{ x = 620, z = -40, radius = 600, transition = 40 },
				p(1250, 40) :: any,
			},
			y0 = RAIL_Y,
			y1 = RAIL_Y,
		},
		{
			id = "river",
			kind = "river",
			halfWidth = 22,
			points = {
				p(1350, 330) :: any,
				{ x = 900, z = 410, radius = 300, transition = 40 },
				{ x = 560, z = 580, radius = 250, transition = 40 },
				{ x = 200, z = 522, radius = 300, transition = 40 },
				{ x = -160, z = 565, radius = 700, transition = 40 },
				{ x = -560, z = 650, radius = 400, transition = 20 },
				p(-1350, 650) :: any,
			},
			y0 = 3,
			y1 = 0.5,
		},
	},
	spawn = { x = -556, z = 226, heading = math.rad(-125), lot = "garage_yard" },
	routes = {
		{
			id = "town_circuit",
			circuit = true,
			nodes = {
				"bypass_west",
				"bypass_centre",
				"bypass_east",
				"east_middle",
				"east_station",
				"east_crossing",
				"east_upper",
				"north_upper",
				"shrine_upper",
				"west_upper",
				"west_crossing",
				"west_station",
				"west_middle",
				"west_south",
				"bypass_west",
			},
			startOffset = 100,
			spacing = 90,
		},
		{
			id = "pass_run",
			circuit = false,
			nodes = { "shrine", "old_lane_top", "summit", "bypass_north_east" },
			startOffset = 55,
			finishOffset = 40,
			spacing = 120,
		},
		{
			id = "ring_circuit",
			circuit = true,
			nodes = {
				"bypass_centre",
				"bypass_east",
				"river_east",
				"bypass_north_east",
				"east_foothill",
				"north_foothill",
				"shrine",
				"west_foothill",
				"bypass_north_west",
				"river_west",
				"yard_gate",
				"bypass_west",
				"bypass_centre",
			},
			startOffset = 100,
			spacing = 140,
		},
		{
			id = "river_sprint",
			circuit = false,
			nodes = { "river_west", "river_landing", "river_crossing", "river_east" },
			startOffset = 60,
			finishOffset = 30,
			spacing = 140,
		},
	},
}

return plan
