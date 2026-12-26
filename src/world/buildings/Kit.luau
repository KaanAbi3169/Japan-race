--!strict
--[[
	Places parts of one building in its own frame and names the styles of the kit.

	Local frame: origin in the middle of the front line at floor level, x along `right` of the plot, y up, z from the
	street into the plot. `box(kit, style, x, y, z, w, h, d)`: x is the centre, y the underside, z the side facing the
	street. Building grid: half a ken (0.91 m), the module of Japanese timber houses, doors and mats.
]]
local Primitives = require("../Primitives")

local Kit = {}

export type Kit = {
	out: { Primitives.Primitive },
	origin: vector,
	right: vector,
	back: vector,
}
export type Style = {
	color: { number }, -- r, g, b from 0 to 255
	material: string, -- name in Enum.Material
	damage: string?, -- "wall", "pole", "guardrail" or "ground"; nil: nothing a car can hit
	transparency: number?,
	reflectance: number?,
}

Kit.MODULE = 0.91 -- m
Kit.STOREY = 2.8
Kit.SHOP_STOREY = 3.2

local Y = vector.create(0, 1, 0)

local function style(r: number, g: number, b: number, material: string, damage: string?, transparency: number?): Style
	return { color = { r, g, b }, material = material, damage = damage, transparency = transparency }
end

Kit.STYLES = {
	-- Walls: mortar, siding, tile, sheet metal, stained wood. All solid.
	wall_cream = style(214, 202, 176, "Plaster", "wall"),
	wall_white = style(222, 221, 214, "Plaster", "wall"),
	wall_grey = style(156, 156, 152, "Concrete", "wall"),
	wall_sand = style(190, 168, 134, "Plaster", "wall"),
	wall_salmon = style(196, 154, 134, "Plaster", "wall"),
	wall_sage = style(150, 162, 142, "Plaster", "wall"),
	wall_blue = style(134, 152, 168, "Plaster", "wall"),
	wall_tile_brown = style(134, 92, 70, "CeramicTiles", "wall"),
	wall_tile_ochre = style(176, 140, 92, "CeramicTiles", "wall"),
	wall_charcoal = style(74, 76, 80, "Concrete", "wall"),
	wall_wood = style(92, 68, 50, "WoodPlanks", "wall"),
	wall_wood_dark = style(58, 46, 38, "WoodPlanks", "wall"),
	wall_metal_green = style(96, 120, 108, "Metal", "wall"),
	wall_metal_blue = style(88, 112, 136, "Metal", "wall"),
	wall_metal_ivory = style(198, 194, 178, "Metal", "wall"),
	wall_metal_rust = style(138, 104, 84, "CorrodedMetal", "wall"),
	block_wall = style(150, 148, 140, "Concrete", "wall"),
	-- Behind thin garden walls: thick enough that no car passes through between two frames
	wall_collider = style(150, 148, 140, "SmoothPlastic", "wall", 1),
	-- Roofs
	roof_tile_grey = style(84, 90, 98, "ClayRoofTiles"),
	roof_tile_blue = style(58, 76, 98, "ClayRoofTiles"),
	roof_tile_brown = style(104, 72, 58, "ClayRoofTiles"),
	roof_sheet_red = style(134, 66, 54, "Metal"),
	roof_sheet_green = style(74, 100, 86, "Metal"),
	roof_sheet_grey = style(120, 124, 126, "Metal"),
	roof_deck = style(142, 142, 138, "Concrete"),
	-- Openings
	frame_white = style(206, 208, 208, "SmoothPlastic", "wall"),
	frame_bronze = style(70, 60, 52, "SmoothPlastic"),
	glass_dark = style(46, 58, 70, "SmoothPlastic"),
	glass_curtain = style(168, 170, 160, "SmoothPlastic"),
	glass_warm = style(255, 206, 134, "Neon"),
	glass_shop = style(255, 238, 204, "Neon"),
	interior = style(36, 34, 34, "SmoothPlastic"),
	shutter_grey = style(168, 172, 172, "Metal"),
	shutter_blue = style(104, 130, 152, "Metal"),
	shutter_green = style(116, 142, 124, "Metal"),
	shutter_cream = style(204, 194, 166, "Metal"),
	door_brown = style(98, 66, 46, "Wood"),
	door_grey = style(116, 122, 128, "Metal"),
	door_green = style(66, 96, 82, "Metal"),
	door_blue = style(68, 92, 122, "Metal"),
	lattice = style(110, 78, 54, "WoodPlanks"),
	-- Cloth and signs; dark enough for white letters
	cloth_red = style(156, 52, 44, "Fabric"),
	cloth_green = style(54, 98, 74, "Fabric"),
	cloth_blue = style(46, 74, 116, "Fabric"),
	cloth_ochre = style(196, 148, 66, "Fabric"),
	cloth_striped = style(206, 196, 178, "Fabric"),
	sign_red = style(150, 38, 34, "SmoothPlastic"),
	sign_green = style(28, 88, 62, "SmoothPlastic"),
	sign_blue = style(28, 62, 116, "SmoothPlastic"),
	sign_brown = style(84, 56, 38, "SmoothPlastic"),
	sign_black = style(34, 34, 38, "SmoothPlastic"),
	sign_ochre = style(150, 98, 24, "SmoothPlastic"),
	-- Fittings
	balcony = style(196, 194, 186, "SmoothPlastic"),
	rail_bar = style(142, 146, 148, "Metal"),
	steel = style(108, 112, 116, "Metal", "pole"),
	steel_red = style(132, 64, 50, "Metal"),
	fitting = style(212, 212, 206, "SmoothPlastic", "wall"),
	step = style(160, 156, 148, "Concrete", "wall"),
	timber = style(120, 88, 62, "Wood", "pole"),
	rubber = style(34, 34, 36, "Rubber"),
	hedge = style(62, 88, 52, "LeafyGrass"),
	-- Ground and street
	paving = style(92, 92, 92, "Asphalt", "ground"),
	paving_stone = style(150, 146, 138, "Pavement", "ground"),
	paving_gravel = style(158, 152, 140, "Pebble", "ground"),
	bay_line = style(226, 224, 216, "SmoothPlastic"),
	platform = style(160, 158, 150, "Concrete", "wall"),
	utility_pole = style(138, 136, 130, "Concrete", "pole"),
	lamp_post = style(112, 118, 120, "Metal", "pole"),
	wire = style(30, 32, 36, "SmoothPlastic"),
	torii = style(178, 62, 40, "Wood", "pole"),
	torii_beam = style(178, 62, 40, "Wood"),
	torii_cap = style(48, 44, 44, "Wood"),
	stone = style(146, 144, 136, "Granite", "wall"),
	vending_red = style(168, 44, 38, "SmoothPlastic", "wall"),
	vending_white = style(218, 220, 220, "SmoothPlastic", "wall"),
	vending_blue = style(40, 84, 148, "SmoothPlastic", "wall"),
	light_panel = style(232, 240, 246, "Neon"),
	-- Exists in WorldBuilder too: a lamp that really lights the road (one SpotLight each)
	lamp = style(255, 238, 206, "Neon"),
} :: { [string]: Style }

function Kit.new(out: { Primitives.Primitive }, origin: vector, facing: vector): Kit
	return { out = out, origin = origin, right = vector.cross(facing, Y), back = -facing }
end

function Kit.point(k: Kit, x: number, y: number, z: number): vector
	return k.origin + k.right * x + Y * y + k.back * z
end

function Kit.box(
	k: Kit,
	name: string,
	x: number,
	y: number,
	z: number,
	w: number,
	h: number,
	d: number,
	group: Primitives.Group?,
	text: string?
): Primitives.Primitive
	local part =
		Primitives.newBox(group or "prop", name, Kit.point(k, x, y + h / 2, z + d / 2), vector.create(w, h, d), -k.back)
	part.text = text
	table.insert(k.out, part)
	return part
end

-- Board at a right angle to the facade, readable along the street; `reach` is its length towards the street.
function Kit.flag(k: Kit, name: string, x: number, y: number, z: number, h: number, reach: number, text: string)
	local part = Primitives.newBox(
		"prop",
		name,
		Kit.point(k, x, y + h / 2, z - reach / 2),
		vector.create(reach, h, 0.14),
		k.right
	)
	part.text = text
	table.insert(k.out, part)
end

function Kit.post(
	k: Kit,
	name: string,
	x: number,
	y: number,
	z: number,
	h: number,
	diameter: number,
	group: Primitives.Group?
)
	table.insert(
		k.out,
		{
			shape = "cylinder",
			group = group or "prop",
			style = name,
			position = Kit.point(k, x, y + h / 2, z),
			right = Y,
			up = k.right,
			back = vector.cross(Y, k.right),
			size = vector.create(h, diameter, diameter),
		} :: Primitives.Primitive
	)
end

-- Horizontal direction in the local frame: (0, -1) = towards the street.
local function direction(k: Kit, x: number, z: number): vector
	return k.right * x + k.back * z
end

-- Triangular prism, `low` = direction in which it falls to zero height; `w` across that direction, `run` along it.
function Kit.wedge(
	k: Kit,
	name: string,
	x: number,
	y: number,
	z: number, -- centre, unlike `box`
	w: number,
	h: number,
	run: number,
	lowX: number,
	lowZ: number
)
	local back = -direction(k, lowX, lowZ)
	table.insert(
		k.out,
		{
			shape = "wedge",
			group = "prop",
			style = name,
			position = Kit.point(k, x, y + h / 2, z),
			right = vector.cross(Y, back),
			up = Y,
			back = back,
			size = vector.create(w, h, run),
		} :: Primitives.Primitive
	)
end

--[[
	Sloping slab from its high edge (x, y, z = middle of the underside of that edge) down along (lowX, lowZ):
	`run` horizontally, `rise` vertically, `w` across.
]]
function Kit.slope(
	k: Kit,
	name: string,
	x: number,
	y: number,
	z: number,
	lowX: number,
	lowZ: number,
	run: number,
	rise: number,
	w: number,
	thickness: number
)
	local down = direction(k, lowX, lowZ)
	local length = math.sqrt(run * run + rise * rise)
	local normal = (Y * run + down * rise) / length
	table.insert(
		k.out,
		Primitives.newBox(
			"prop",
			name,
			Kit.point(k, x, y, z) + down * (run / 2) - Y * (rise / 2) + normal * (thickness / 2),
			vector.create(w, thickness, length),
			down,
			normal
		)
	)
end

--[[
	Pitched roof on a box: wall-coloured gables, two tiled slopes, a ridge. (x, z) is the centre of the box, y its top.
	`frontal`: the gable looks at the street, otherwise the eaves do.
]]
function Kit.gable(
	k: Kit,
	wall: string,
	roof: string,
	x: number,
	y: number,
	z: number,
	w: number,
	d: number,
	rise: number,
	eaves: number, -- m over the walls below the slopes
	verge: number, -- m over the gables
	frontal: boolean,
	ridged: boolean
)
	local run = (if frontal then w else d) / 2
	local breadth = if frontal then d else w
	local dx, dz = if frontal then 1 else 0, if frontal then 0 else 1
	local pitch = rise / run
	for _, sign in { -1, 1 } do
		local lx, lz = dx * sign, dz * sign
		Kit.wedge(k, wall, x + lx * run / 2, y, z + lz * run / 2, breadth, rise, run, lx, lz)
		Kit.slope(k, roof, x, y + rise, z, lx, lz, run + eaves, (run + eaves) * pitch, breadth + 2 * verge, 0.16)
	end
	if not ridged then
		return
	end
	local ridge = breadth + 2 * verge + 0.06
	Kit.box(
		k,
		roof,
		x,
		y + rise + 0.08,
		z - (if frontal then ridge / 2 else 0.17),
		if frontal then 0.34 else ridge,
		0.26,
		if frontal then ridge else 0.34
	)
end

return table.freeze(Kit)
