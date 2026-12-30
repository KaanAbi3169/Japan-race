--!strict
--[[
	What grows in the first district and how it looks: late spring, the last cherries bloom, the paddies are planted.
	One byte of a plant decides turn, size and tint, so a plant is six numbers and looks the same on every device.
]]
local Shapes = require("./Shapes")

export type Stage = "forest" | "lone" | "ground" -- how far it is seen, see View
export type Trunk = { foot: vector, tip: vector, width: number }
export type Species = {
	mesh: string,
	other: string?, -- second mesh, half of the plants
	stage: Stage,
	tints: { { number } }, -- rgb 0..255
	size: { number }, -- smallest and largest scale
	radius: number, -- m at scale 1, everything that sticks out
	height: number,
	clear: number, -- m, lowest leaves
	trunks: { Trunk }, -- solid
	otherTrunks: { Trunk }?, -- of the second mesh, as many as `trunks`
	bark: string?, -- style of the trunks
	fixed: boolean?, -- the byte is the direction, nothing else
}

local function trunk(height: number, width: number): { Trunk }
	return { { foot = vector.create(0, -1, 0), tip = vector.create(0, height, 0), width = width } }
end

local function culms(list: { Shapes.Culm }): { Trunk }
	local result: { Trunk } = {}
	for i, culm in list do
		local way = culm.tip - culm.foot
		result[i] = { foot = culm.foot - way * 0.06, tip = culm.foot + way * 0.7, width = 0.13 }
	end
	return result
end

local Species = {}

-- The order is the number in the data of the plants.
Species.NAMES = {
	"cedar",
	"young_cedar",
	"broad",
	"garden_tree",
	"pine",
	"cherry",
	"wild_cherry",
	"bamboo",
	"shrub",
	"azalea",
	"hedge",
	"grass",
	"susuki",
	"reed",
	"sasa",
	"rice",
	"beds",
}

local FRESH = { { 104, 130, 58 }, { 84, 116, 54 }, { 122, 142, 72 }, { 70, 102, 50 } }
local DARK = { { 58, 86, 54 }, { 66, 94, 56 }, { 52, 78, 54 }, { 74, 100, 60 } }

Species.KINDS = {
	cedar = {
		mesh = "cedar",
		other = "cedar_b",
		stage = "forest",
		tints = DARK,
		size = { 0.82, 1.18 },
		radius = 2.4,
		height = 17.4,
		clear = 4.6,
		trunks = trunk(8.5, 0.4),
		bark = "bark_cedar",
	},
	young_cedar = {
		mesh = "cedar",
		other = "cedar_b",
		stage = "forest",
		tints = { { 78, 108, 58 }, { 86, 114, 62 } },
		size = { 0.2, 0.42 },
		radius = 2.4,
		height = 17.4,
		clear = 4.6,
		trunks = trunk(8.5, 0.4),
		bark = "bark_cedar",
	},
	broad = {
		mesh = "broad",
		stage = "forest",
		tints = FRESH,
		size = { 0.8, 1.22 },
		radius = 4.4,
		height = 10.8,
		clear = 3.3,
		trunks = trunk(6, 0.4),
		bark = "bark",
	},
	garden_tree = {
		mesh = "broad",
		stage = "lone",
		tints = {
			{ 92, 118, 58 },
			{ 74, 102, 54 },
			{ 100, 124, 66 },
			{ 84, 108, 50 },
			{ 80, 104, 62 },
			{ 120, 66, 50 },
		},
		size = { 0.36, 0.56 },
		radius = 4.4,
		height = 10.8,
		clear = 3.3,
		trunks = trunk(6, 0.4),
		bark = "bark_lone",
	},
	pine = {
		mesh = "pine",
		stage = "forest",
		tints = { { 74, 100, 56 }, { 66, 94, 58 }, { 84, 108, 58 } },
		size = { 0.78, 1.15 },
		radius = 3.8,
		height = 10.7,
		clear = 5.4,
		trunks = trunk(9.4, 0.36),
		bark = "bark_pine",
	},
	cherry = {
		mesh = "cherry",
		stage = "lone",
		tints = { { 238, 190, 202 }, { 232, 176, 192 }, { 243, 204, 212 } },
		size = { 0.85, 1.12 },
		radius = 4.3,
		height = 7,
		clear = 3,
		trunks = trunk(5, 0.42),
		bark = "bark_lone",
	},
	wild_cherry = {
		mesh = "broad",
		stage = "forest",
		tints = { { 224, 186, 186 }, { 214, 178, 170 } },
		size = { 0.7, 0.95 },
		radius = 4.4,
		height = 10.8,
		clear = 3.3,
		trunks = trunk(6, 0.4),
		bark = "bark",
	},
	bamboo = {
		mesh = "bamboo",
		other = "bamboo_b",
		stage = "forest",
		tints = { { 138, 158, 80 }, { 122, 146, 70 }, { 152, 166, 92 } },
		size = { 0.85, 1.15 },
		radius = 3.5,
		height = 10.8,
		clear = 3.1,
		trunks = culms(Shapes.CULMS),
		otherTrunks = culms(Shapes.OTHER_CULMS),
		bark = "bamboo_culm",
	},
	shrub = {
		mesh = "shrub",
		stage = "ground",
		tints = { { 70, 98, 52 }, { 84, 110, 58 }, { 58, 86, 50 } },
		size = { 0.8, 1.6 },
		radius = 0.75,
		height = 1,
		clear = 0,
		trunks = {},
	},
	azalea = {
		mesh = "shrub",
		stage = "ground",
		tints = { { 206, 70, 118 }, { 224, 110, 146 }, { 236, 200, 210 } },
		size = { 0.8, 1.35 },
		radius = 0.75,
		height = 1,
		clear = 0,
		trunks = {},
	},
	hedge = {
		mesh = "hedge",
		stage = "ground",
		tints = { { 62, 88, 52 }, { 66, 92, 52 } },
		size = { 1, 1 },
		radius = 1.1,
		height = 1.3,
		clear = 0,
		trunks = {},
		fixed = true,
	},
	grass = {
		mesh = "grass",
		stage = "ground",
		tints = { { 104, 124, 60 }, { 92, 114, 54 }, { 124, 134, 74 } },
		size = { 0.8, 1.2 },
		radius = 1.5,
		height = 0.46,
		clear = 0,
		trunks = {},
	},
	susuki = {
		mesh = "reed",
		stage = "ground",
		tints = { { 140, 148, 84 }, { 164, 156, 104 } },
		size = { 0.45, 0.7 },
		radius = 1.6,
		height = 2.2,
		clear = 0,
		trunks = {},
	},
	reed = {
		mesh = "reed",
		stage = "ground",
		tints = { { 132, 146, 78 }, { 152, 154, 92 }, { 112, 134, 68 } },
		size = { 0.8, 1.2 },
		radius = 1.6,
		height = 2.2,
		clear = 0,
		trunks = {},
	},
	sasa = {
		mesh = "sasa",
		stage = "ground",
		tints = { { 86, 112, 56 }, { 74, 100, 50 }, { 102, 122, 66 } },
		size = { 0.8, 1.4 },
		radius = 1.45,
		height = 0.85,
		clear = 0,
		trunks = {},
	},
	rice = {
		mesh = "rice",
		stage = "ground",
		tints = { { 118, 160, 66 }, { 110, 152, 62 } },
		size = { 1, 1 },
		radius = 6.7,
		height = 0.35,
		clear = 0,
		trunks = {},
		fixed = true,
	},
	beds = {
		mesh = "beds",
		stage = "ground",
		tints = { { 82, 118, 56 }, { 104, 132, 66 }, { 66, 104, 62 } },
		size = { 1, 1 },
		radius = 4.3,
		height = 0.5,
		clear = 0,
		trunks = {},
		fixed = true,
	},
} :: { [string]: Species }

Species.NUMBER = {} :: { [string]: number }
for i, name in Species.NAMES do
	Species.NUMBER[name] = i
end

-- Styles of the parts among the plants, as in the other packages
Species.STYLES = {
	bark = { color = { 92, 78, 64 }, material = "Wood", damage = "tree" },
	-- Of single trees, which are seen farther than the forest: the device tells them apart by the name.
	bark_lone = { color = { 92, 78, 64 }, material = "Wood", damage = "tree" },
	bark_cedar = { color = { 104, 74, 56 }, material = "Wood", damage = "tree" },
	bark_pine = { color = { 134, 86, 60 }, material = "Wood", damage = "tree" },
	bamboo_culm = { color = { 142, 158, 88 }, material = "SmoothPlastic", damage = "tree" },
	paddy_water = { color = { 92, 112, 98 }, material = "SmoothPlastic", reflectance = 0.25 },
	field_bank = { color = { 104, 118, 62 }, material = "Grass" },
} :: {
	[string]: { color: { number }, material: string, damage: string?, reflectance: number?, transparency: number? },
}

-- Does this plant have the second mesh and its trunks?
function Species.isOther(species: Species, byte: number): boolean
	return species.other ~= nil and byte // 64 % 2 == 1
end

function Species.meshOf(species: Species, byte: number): string
	return if Species.isOther(species, byte) then species.other :: string else species.mesh
end

-- Scale, turn around y (rad) and tint of a plant
function Species.look(species: Species, byte: number, x: number, z: number): (number, number, { number })
	local tints = species.tints
	if species.fixed then
		return 1, byte * 2 * math.pi / 256, tints[(x // 24 + z // 24) % #tints + 1]
	end
	local size = species.size
	return size[1] + (size[2] - size[1]) * (byte % 16) / 15, byte * 2.39996, tints[(byte // 16) % #tints + 1]
end

return table.freeze(Species)
