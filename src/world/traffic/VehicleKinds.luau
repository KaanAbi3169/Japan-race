--!strict
--[[
	Civilian vehicles: data only. Fictional body types, no brands, no copied designs.
	The order of KINDS and COLOURS is part of the wire format (TrafficCodec): append, never reorder.
	Speeds and accelerations are judgement for calm everyday driving, not measurements of real cars.
]]
local RoadClasses = require("../roads/RoadClasses")

export type Kind = {
	id: string,
	length: number, -- m
	width: number,
	height: number,
	wheelbase: number,
	clearance: number, -- m below the body
	mass: number, -- kg, matters only once physics takes over
	accel: number, -- m/s2, comfortable maximum
	comfort: number, -- m/s2, deceleration the driver plans with
	brake: number, -- m/s2, physical limit; never exceeded, not even in an emergency
	corner: number, -- share of the reference speed in curves
	share: number, -- relative frequency
	colours: { number }, -- indices into COLOURS
	narrow: boolean, -- may use streets, alleys, the pass and the old lane
}

local VehicleKinds = {}

VehicleKinds.COLOURS = table.freeze({
	table.freeze({ id = "white", rgb = 0xE9EAE6 }),
	table.freeze({ id = "silver", rgb = 0xA9AEB2 }),
	table.freeze({ id = "black", rgb = 0x1D1F22 }),
	table.freeze({ id = "navy", rgb = 0x27364F }),
	table.freeze({ id = "cream", rgb = 0xD9CDB0 }),
	table.freeze({ id = "mint", rgb = 0x9CBFAE }),
	table.freeze({ id = "wine", rgb = 0x6A2430 }),
	table.freeze({ id = "amber", rgb = 0xD08A2A }),
})

local KINDS: { Kind } = {
	{
		id = "kei_car",
		length = 3.4,
		width = 1.48,
		height = 1.7,
		wheelbase = 2.45,
		clearance = 0.17,
		mass = 900,
		accel = 1.4,
		comfort = 1.8,
		brake = 7.5,
		corner = 1,
		share = 34,
		colours = { 1, 2, 5, 6, 7 },
		narrow = true,
	},
	{
		id = "sedan",
		length = 4.6,
		width = 1.75,
		height = 1.45,
		wheelbase = 2.7,
		clearance = 0.16,
		mass = 1400,
		accel = 1.7,
		comfort = 1.8,
		brake = 8,
		corner = 1.05,
		share = 24,
		colours = { 1, 2, 3, 4, 7 },
		narrow = true,
	},
	{
		id = "van",
		length = 4.7,
		width = 1.7,
		height = 1.95,
		wheelbase = 2.65,
		clearance = 0.19,
		mass = 1550,
		accel = 1.4,
		comfort = 1.7,
		brake = 7,
		corner = 0.95,
		share = 16,
		colours = { 1, 2, 3 },
		narrow = true,
	},
	{
		id = "light_truck",
		length = 4.7,
		width = 1.7,
		height = 2.1,
		wheelbase = 2.5,
		clearance = 0.22,
		mass = 1900,
		accel = 1.1,
		comfort = 1.6,
		brake = 6.5,
		corner = 0.85,
		share = 12,
		colours = { 1, 4 },
		narrow = true,
	},
	{
		id = "bus", -- short local bus: the kerb radii of the town (8 m) do not admit a long one
		length = 7,
		width = 2.1,
		height = 2.9,
		wheelbase = 3.9,
		clearance = 0.28,
		mass = 5200,
		accel = 0.9,
		comfort = 1.4,
		brake = 6,
		corner = 0.75,
		share = 5,
		colours = { 5, 6 },
		narrow = false,
	},
	{
		id = "taxi",
		length = 4.4,
		width = 1.7,
		height = 1.75,
		wheelbase = 2.7,
		clearance = 0.17,
		mass = 1450,
		accel = 1.8,
		comfort = 2,
		brake = 8,
		corner = 1.05,
		share = 9,
		colours = { 8, 3 },
		narrow = true,
	},
	{
		id = "police_car", -- never part of the traffic (share 0); server/PoliceHost puts it on the road
		length = 4.6,
		width = 1.75,
		height = 1.45,
		wheelbase = 2.7,
		clearance = 0.16,
		mass = 1550,
		accel = 4.2,
		comfort = 5,
		brake = 7,
		corner = 1.6,
		share = 0,
		colours = { 1 },
		narrow = true,
	},
}
VehicleKinds.POLICE = #KINDS
for _, kind in KINDS do
	table.freeze(kind.colours)
	table.freeze(kind)
end
VehicleKinds.KINDS = table.freeze(KINDS)

-- How often a road is chosen and how densely it is populated (relative, per metre of lane).
VehicleKinds.DENSITY = table.freeze({
	bypass = 3,
	arterial = 2.2,
	main = 2,
	street = 0.6,
	pass = 0.4,
	alley = 0.15,
	old_lane = 0.1,
}) :: { [RoadClasses.ClassId]: number }

local WIDE: { [RoadClasses.ClassId]: boolean } = { bypass = true, arterial = true, main = true }

function VehicleKinds.fits(kind: Kind, class: RoadClasses.ClassId): boolean
	return kind.narrow or WIDE[class] == true
end

return table.freeze(VehicleKinds)
