--!strict
--[[
	What civilian vehicles look like: a few boxes and cylinders per kind (pure, metres), turned into parts by
	roblox/TrafficBody. Generic body types drawn for this game, after no particular model.

	Frame: origin on the road midway between the axles, x right, y up, z back. Cylinders lie along x.
	The first piece is always the body: the only one that collides, exactly as large as VehicleKinds says. On box-shaped
	vehicles it doubles as the glass, wrapped by a painted lower half and a roof.
]]
local VehicleKinds = require("./VehicleKinds")

export type Role =
	"body" -- collides
	| "paint" -- colour of the vehicle
	| "glass"
	| "dark" -- plastic, frame
	| "cargo"
	| "tire"
	| "axle" -- turns with the wheels: the rims
	| "front" -- lamps
	| "rear"
	| "left" -- indicators, each reaching from bow to stern
	| "right"
	| "sign"
	| "band" -- livery along the doors
	| "beacon_left" -- lamps on the roof
	| "beacon_right"
export type Piece = {
	name: string,
	role: Role,
	cylinder: boolean,
	center: vector,
	size: vector,
	hidden: boolean, -- the body where it is not glass
}

local VehicleShapes = {}

VehicleShapes.MAX_PIECES = 17 -- 14 without the livery of the police

-- hull: height of the painted lower half; cabin: from, to (m from the bow) and glass top of a separate cabin
type Plan = {
	tire: number, -- m, radius
	hull: number,
	roof: number, -- m, thickness
	cabin: { from: number, to: number }?,
	cab: { length: number, floor: number, cargo: number }?, -- lorry: cab, height of the load bed, height of the box
	sign: boolean?,
	stripe: boolean?,
	police: boolean?,
	lamp: number, -- m, height of the front lamps
}
local PLANS: { [string]: Plan } = {
	kei_car = { tire = 0.27, hull = 0.98, roof = 0.1, lamp = 0.68, stripe = true },
	sedan = { tire = 0.32, hull = 0.88, roof = 0.07, lamp = 0.64, cabin = { from = 1.35, to = 3.95 } },
	van = { tire = 0.31, hull = 1.08, roof = 0.14, lamp = 0.72, stripe = true },
	light_truck = {
		tire = 0.32,
		hull = 0.75,
		roof = 0.09,
		lamp = 0.62,
		cab = { length = 1.5, floor = 0.72, cargo = 1.3 },
	},
	bus = { tire = 0.4, hull = 1.25, roof = 0.22, lamp = 0.7, stripe = true },
	police_car = {
		tire = 0.32,
		hull = 0.88,
		roof = 0.07,
		lamp = 0.64,
		cabin = { from = 1.35, to = 3.95 },
		police = true,
	},
	taxi = { tire = 0.3, hull = 0.98, roof = 0.09, lamp = 0.7, sign = true },
}

local function build(kind: VehicleKinds.Kind, plan: Plan): { Piece }
	local pieces: { Piece } = {}
	local half, width = kind.length / 2, kind.width
	local function add(name: string, role: Role, y0: number, y1: number, z0: number, z1: number, w: number, x: number?)
		table.insert(pieces, {
			name = name,
			role = role,
			cylinder = false,
			center = vector.create(x or 0, (y0 + y1) / 2, (z0 + z1) / 2),
			size = vector.create(w, y1 - y0, z1 - z0),
			hidden = false,
		})
	end
	local skin = 0.012 -- m, painted panels stand proud of the glass by this much
	add("Body", "body", kind.clearance, kind.height, -half, half, width)
	local cabin, cab = plan.cabin, plan.cab
	if cab then
		pieces[1].hidden = true
		-- Cab with a band of glass, load box behind it
		add("Cab", "paint", kind.clearance, 1.85, -half, -half + cab.length, width)
		add("Glass", "glass", 1.05, 1.6, -half - skin, -half + cab.length * 0.72, width + 2 * skin)
		add("Cargo", "cargo", cab.floor, kind.height, -half + cab.length + 0.08, half, width)
	elseif cabin then
		pieces[1].hidden = true
		add("Hull", "paint", kind.clearance, plan.hull, -half, half, width)
		add("Glass", "glass", plan.hull, kind.height - plan.roof, -half + cabin.from, -half + cabin.to, width * 0.86)
		add(
			"Roof",
			"paint",
			kind.height - plan.roof,
			kind.height,
			-half + cabin.from + 0.45,
			-half + cabin.to - 0.3,
			width * 0.84
		)
	else
		add("Hull", "paint", kind.clearance - skin, plan.hull, -half - skin, half + skin, width + 2 * skin)
		add("Roof", "paint", kind.height - plan.roof, kind.height + skin, -half + 0.12, half + skin, width + 2 * skin)
	end
	if plan.stripe then
		add("Bumper", "dark", kind.clearance, kind.clearance + 0.2, -half - 0.03, half + 0.03, width * 0.9)
	end
	if plan.sign then
		add("Sign", "sign", kind.height + skin, kind.height + 0.16, -0.75, -0.6, 0.55)
	end

	if plan.police then
		add("Band", "band", 0.5, 0.74, -half + 1.2, half - 1.2, width + 2 * skin)
		add("BeaconLeft", "beacon_left", kind.height, kind.height + 0.1, -0.2, 0, 0.55, -0.3)
		add("BeaconRight", "beacon_right", kind.height, kind.height + 0.1, -0.2, 0, 0.55, 0.3)
	end

	local tireWidth = if kind.length > 6 then 0.24 else 0.18
	for _, axle in { -1, 1 } do
		local z = axle * kind.wheelbase / 2
		for _, side in { -1, 1 } do
			table.insert(pieces, {
				name = "Tire",
				role = "tire" :: Role,
				cylinder = true,
				center = vector.create(side * (width / 2 + 0.02 - tireWidth / 2), plan.tire, z),
				size = vector.create(tireWidth, 2 * plan.tire, 2 * plan.tire),
				hidden = false,
			})
		end
		-- A square bar through both wheels; its ends are the rims and make the turning visible
		local rim = plan.tire * 0.95
		add("Axle", "axle", plan.tire - rim / 2, plan.tire + rim / 2, z - rim / 2, z + rim / 2, width + 0.06)
	end

	local out = half + skin + 0.012
	add("Front", "front", plan.lamp, plan.lamp + 0.1, -out, -half + 0.1, width * 0.82)
	local rear = if cab then 0.5 else plan.lamp + 0.08
	add("Rear", "rear", rear, rear + 0.09, half - 0.1, out, width * 0.82)
	-- Outside of the lamps, seen from the front and from behind
	for _, side in { -1, 1 } do
		local name: string, role: Role = if side < 0 then "Left" else "Right", if side < 0 then "left" else "right"
		local y = if cab then 0.5 else plan.lamp + 0.01
		add(name, role, y, y + 0.09, -out - 0.006, out + 0.006, width * 0.07, side * width * 0.455)
	end
	return pieces
end

local SHAPES: { { Piece } } = {}
for i, kind in VehicleKinds.KINDS do
	SHAPES[i] = table.freeze(build(kind, PLANS[kind.id]))
end
VehicleShapes.SHAPES = table.freeze(SHAPES)

-- Axes of a vehicle: right, up, back. Pitch + = nose up, roll + = right side up.
function VehicleShapes.basis(heading: number, pitch: number, roll: number): (vector, vector, vector)
	local flat = math.cos(pitch)
	local forward = vector.create(-math.sin(heading) * flat, math.sin(pitch), -math.cos(heading) * flat)
	local level = vector.create(math.cos(heading), 0, -math.sin(heading))
	local up = vector.cross(level, forward)
	local c, s = math.cos(roll), math.sin(roll)
	return level * c + up * s, up * c - level * s, -forward
end

return table.freeze(VehicleShapes)
