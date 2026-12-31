--!strict
--[[
	The building kit: contemporary regional Japanese town buildings from a few boxes, wedges and cylinders each.

	`design` draws the visible properties of a building from its plot (pure data, cheap to compare and to reject),
	`emit` turns plot and design into parts. Every building has a trade or purpose, an entrance that looks at its street
	and a back door. All shapes and names are our own. Sign texts are localisation keys, see docs/world-design/buildings.md.
]]
local Kit = require("./Kit")
local PhysicsTypes = require("../../physics/Types")
local Plots = require("./Plots")
local Primitives = require("../Primitives")
local Rng = require("../../core/Rng")

type Kit = Kit.Kit
type Plot = Plots.Plot

local Buildings = {}

export type Design = {
	use: Plots.Use,
	purpose: string, -- what happens in the building
	sign: string?, -- localisation key
	storeys: number,
	wall: string,
	roof: string,
	form: string, -- "gable", "gable_front", "shed", "flat", "board"
	front: string, -- ground floor
	upper: string, -- windows above
	accent: string, -- colour of awning and sign
	extra: string, -- what else stands in front
	mirror: number, -- -1 or 1
	facade: string, -- all of the above except accent and sides in one key
}
export type Result = {
	entrance: vector, -- on the ground in front of the door
	doors: number, -- entrances that look at the street
	width: number, -- of the main body
	height: number, -- of the main body above the floor
	mouth: boolean, -- cars drive in across the front line
	yard: ((x: number, z: number) -> number)?, -- height of the forecourt above the floor
}

local M = Kit.MODULE
local H = Kit.STOREY
local H0 = Kit.SHOP_STOREY
local FOOTING = 0.7 -- m below the lowest ground of the plot
local KERB = 0.17 -- m, height of a sidewalk at its outer edge above the pavement

-- Trades of the shops. Glass or shutter, and the colour that suits them.
Buildings.TRADES = {
	"bakery",
	"rice",
	"barber",
	"tofu",
	"noodles",
	"coffee",
	"books",
	"hardware",
	"bicycles",
	"liquor",
	"clinic",
	"pharmacy",
	"laundry",
	"flowers",
	"greengrocer",
	"electrics",
	"watches",
	"tea",
	"sweets",
	"stationery",
	"diner",
	"tailor",
}
Buildings.HOUSES = { "apartment_a", "apartment_b", "apartment_c", "apartment_d", "apartment_e", "apartment_f" }
Buildings.GARAGES = { "bodywork", "tyres", "engine", "electric_repair", "inspection" }

local LIVING_WALLS = {
	"wall_cream",
	"wall_white",
	"wall_grey",
	"wall_sand",
	"wall_salmon",
	"wall_sage",
	"wall_blue",
	"wall_tile_brown",
	"wall_tile_ochre",
	"wall_charcoal",
	"wall_wood",
	"wall_wood_dark",
}
local SHEDS = { "wall_metal_green", "wall_metal_blue", "wall_metal_ivory", "wall_metal_rust", "wall_grey" }
local TILES = { "roof_tile_grey", "roof_tile_blue", "roof_tile_brown" }
local SHEETS = { "roof_sheet_red", "roof_sheet_green", "roof_sheet_grey" }
local ACCENTS = { "red", "green", "blue", "ochre", "brown", "black" }
local CLOTH = {
	red = "cloth_red",
	green = "cloth_green",
	blue = "cloth_blue",
	ochre = "cloth_ochre",
	brown = "cloth_striped",
	black = "cloth_striped",
} :: { [string]: string }

local function grid(value: number): number
	return math.floor(value / M) * M
end

function Buildings.design(plot: Plot, rng: Rng.Rng): Design
	local use = plot.use
	local d: Design = {
		use = use,
		purpose = use,
		sign = nil,
		storeys = 1,
		wall = rng:pick(LIVING_WALLS),
		roof = "roof_deck",
		form = "flat",
		front = "plain",
		upper = "none",
		accent = rng:pick(ACCENTS),
		extra = "none",
		mirror = if rng:next() < 0.5 then -1 else 1,
		facade = "",
	}
	if use == "shop" then
		local trade = rng:pick(Buildings.TRADES)
		d.purpose, d.sign = trade, `sign.shop.{trade}`
		d.storeys = if rng:next() < (if plot.zone == "centre" then 0.42 else 0.12) then 3 else 2
		d.form = if d.storeys == 3
			then rng:pick({ "flat", "flat", "shed" })
			else rng:pick({ "flat", "board", "gable", "gable_front", "shed" })
		d.front = rng:weighted({ "glass", "shutter", "half", "lattice" }, { 42, 24, 20, 14 })
		d.upper = rng:pick({ "pair", "band", "balcony", "offset", "triple" })
		d.extra = rng:pick({ "awning", "awning", "canopy", "none" })
	elseif use == "house" then
		d.purpose = "home"
		d.storeys = if rng:next() < (if plot.zone == "rural" then 0.45 else 0.16) then 1 else 2
		d.form = rng:weighted({ "gable", "gable_front", "shed", "flat" }, { 48, 26, 16, 10 })
		d.front = rng:pick({ "sliding", "window", "lattice" })
		d.upper = if d.storeys == 1 then "none" else rng:pick({ "pair", "balcony", "offset", "band" })
		d.extra = rng:pick({ "block_wall", "hedge", "carport", "carport", "block_wall" })
	elseif use == "apartment" then
		d.purpose = "flats"
		d.sign = `sign.{rng:pick(Buildings.HOUSES)}`
		d.storeys = if rng:next() < 0.45 then 3 else 2
		d.form = if d.storeys == 3 then "flat" else rng:pick({ "gable", "flat", "shed" })
		d.front = rng:pick({ "door_green", "door_blue", "door_brown", "door_grey" })
		d.upper = rng:pick({ "bars", "panel" })
	elseif use == "workshop" then
		local trade = rng:pick(Buildings.GARAGES)
		d.purpose, d.sign = trade, `sign.garage.{trade}`
		d.wall = rng:pick(SHEDS)
		d.form = rng:pick({ "gable_front", "shed", "flat", "gable" })
		d.front = rng:pick({ "open_left", "open_both", "open_none" })
		d.extra = rng:pick({ "tyres", "lift", "tyres" })
	elseif use == "warehouse" then
		d.purpose, d.sign =
			"storage", rng:pick({ "sign.warehouse.north", "sign.warehouse.river", "sign.warehouse.market" })
		d.wall = rng:pick(SHEDS)
		d.form = rng:pick({ "gable_front", "gable", "shed" })
		d.front = rng:pick({ "two_doors", "three_doors" })
		d.extra = rng:pick({ "canopy", "band" })
	elseif use == "store" then
		d.purpose, d.sign = "convenience", "sign.store.name"
		d.wall = "wall_white"
		d.front = "glass"
		d.accent = "green"
	elseif use == "parking" then
		d.purpose, d.sign = "parking", "sign.parking"
	elseif use == "station" then
		d.purpose, d.sign = "station", "sign.station"
		d.wall, d.roof, d.form, d.accent = "wall_cream", "roof_sheet_green", "gable_front", "blue"
	elseif use == "shrine" then
		d.purpose = "shrine"
		d.wall, d.roof, d.form = "wall_wood_dark", "roof_sheet_green", "gable"
	end
	if d.form == "gable" or d.form == "gable_front" then
		if use == "workshop" or use == "warehouse" then
			d.roof = rng:pick(SHEETS)
		elseif use ~= "station" and use ~= "shrine" then
			d.roof = if rng:next() < 0.8 then rng:pick(TILES) else rng:pick(SHEETS)
		end
	elseif d.form == "shed" or d.form == "board" then
		d.roof = rng:pick(SHEETS)
	end
	d.facade = table.concat({ use, tostring(d.storeys), d.wall, d.roof, d.form, d.front, d.upper, d.extra }, " ")
	return d
end

local function wallSign(part: Primitives.Primitive)
	-- The back is inside the wall. Not a field of Primitive yet; the world builder may skip that letter face.
	part.oneSided = true
end

-- Panel on the facade plane z, standing out by `out`.
local function panel(
	k: Kit,
	name: string,
	x: number,
	y: number,
	z: number,
	w: number,
	h: number,
	out: number,
	text: string?
)
	local part = Kit.box(k, name, x, y, z - out, w, h, out + 0.02, "prop", text)
	if text then
		wallSign(part)
	end
end

-- Frame with one or two sliding panes; the frame shows between them.
local function window(k: Kit, frame: string, glass: string, x: number, y: number, z: number, w: number, h: number)
	panel(k, frame, x, y, z, w, h, 0.05)
	if w > 2.3 then
		local pane = (w - 0.24) / 2
		panel(k, glass, x - pane / 2 - 0.04, y + 0.08, z, pane, h - 0.16, 0.08)
		panel(k, glass, x + pane / 2 + 0.04, y + 0.08, z, pane, h - 0.16, 0.08)
	else
		panel(k, glass, x, y + 0.08, z, w - 0.16, h - 0.16, 0.08)
	end
end

local function pickGlass(rng: Rng.Rng): string
	local r = rng:next()
	return if r < 0.24 then "glass_warm" elseif r < 0.5 then "glass_curtain" else "glass_dark"
end

--[[
	Forecourts are solid terraces level with the street: they start at the outer edge of the sidewalk (or at the pavement
	where there is only a verge), follow the road sideways and stay above the terrain everywhere. So a car drives in
	without a step, and nothing of the ground shows through. Their sides reach into the terrain.
]]
export type Deck = {
	x: number, -- m, middle along the front
	from: number, -- z of the front edge
	to: number,
	width: number,
	y: number, -- absolute height at (x, from)
	along: number, -- gradient along the front
	inward: number, -- gradient into the plot
	thickness: number,
}
Buildings.STEEPEST = 0.06 -- gradient of a forecourt into the plot

local SURFACES: { [string]: PhysicsTypes.SurfaceId } =
	{ paving = "asphalt", paving_stone = "concrete", paving_gravel = "gravel" }

local function newDeck(plot: Plot, height: Plots.Height, x: number, width: number, to: number): Deck
	local from = if plot.sidewalk then plot.walk - plot.toPavement else 0.03 - plot.toPavement
	local along = (plot.edges[2] - plot.edges[1]) / plot.width
	local lift = if plot.sidewalk then KERB else -0.012
	-- Streets are curved lengthwise: halve the error between corners and middle
	local y = (plot.edges[1] + plot.edges[2]) / 4 + plot.street / 2 + along * x + lift
	local back = -plot.facing
	local needed, deepest = -0.01, math.huge -- a little fall to the back if nothing speaks against it
	local rows, columns = math.ceil(to - from), math.ceil(width)
	local grounds = {}
	for i = 0, rows do
		for j = 0, columns do
			local z, dx = (to - from) * i / rows, width * (j / columns - 0.5)
			local p = plot.front + plot.right * (x + dx) + back * (from + z)
			local rest = height(p.x, p.z) - y - along * dx
			table.insert(grounds, { z, rest })
			if z > 2 then
				needed = math.max(needed, (rest + 0.04) / z)
			end
		end
	end
	local inward = math.min(needed, Buildings.STEEPEST)
	for _, g in grounds do
		deepest = math.min(deepest, g[2] - inward * g[1])
	end
	return {
		x = x,
		from = from,
		to = to,
		width = width,
		y = y,
		along = along,
		inward = inward,
		thickness = math.max(0.35 - deepest, 0.4),
	}
end

local function deckY(deck: Deck, x: number, z: number): number
	return deck.y + deck.along * (x - deck.x) + deck.inward * (z - deck.from)
end

-- Highest point of the deck along the front of a building
local function deckFloor(deck: Deck, z: number): number
	return math.max(deckY(deck, deck.x - deck.width / 2, z), deckY(deck, deck.x + deck.width / 2, z))
end

-- Slab in the plane of the deck, its top `lift` above it; z = middle.
local function onDeck(
	k: Kit,
	deck: Deck,
	name: string,
	x: number,
	z: number,
	w: number,
	d: number,
	lift: number,
	thickness: number,
	group: Primitives.Group
): Primitives.Primitive
	local top = Kit.point(k, x, 0, z)
	local normal = vector.normalize(vector.create(0, 1, 0) - k.right * deck.along - k.back * deck.inward)
	local part = Primitives.slab(
		group,
		name,
		vector.create(top.x, deckY(deck, x, z) + lift, top.z),
		w,
		thickness,
		d,
		-k.back,
		normal
	)
	table.insert(k.out, part)
	return part
end

local function lay(k: Kit, deck: Deck, name: string)
	local middle = (deck.from + deck.to) / 2
	local part = onDeck(k, deck, name, deck.x, middle, deck.width, deck.to - deck.from, 0, deck.thickness, "surface")
	part.surface = SURFACES[name]
end

-- Height of the terrain in the frame of the building
local function groundY(k: Kit, height: Plots.Height, x: number, z: number): number
	local p = Kit.point(k, x, 0, z)
	return height(p.x, p.z) - k.origin.y
end

-- One window on each side wall that a driver can see past a gap.
local function sideWindows(k: Kit, plot: Plot, z: number, w: number, depth: number, storeys: number, first: number)
	for i, side in { -1, 1 } do
		if plot.open[i] then
			Kit.box(
				k,
				if (plot.index + i) % 3 == 0 then "glass_warm" else "glass_dark",
				side * (w / 2 + 0.02),
				if storeys == 1 then 1 else first + H * (storeys - 2) + 1,
				z + depth * (if plot.index % 2 == 0 then 0.24 else 0.5),
				0.08,
				1.05,
				1.5
			)
		end
	end
end

local function roofOn(k: Kit, d: Design, y: number, z: number, w: number, depth: number, rich: boolean, spare: number)
	local middle = z + depth / 2
	-- `spare`: free width beside the building; eaves must not reach into the neighbour.
	local over = math.clamp(spare - 0.02, 0.06, 0.4)
	if d.form == "gable" then
		Kit.gable(k, d.wall, d.roof, 0, y, middle, w, depth, depth / 2 * 0.45, 0.45, over, false, not rich)
	elseif d.form == "gable_front" then
		Kit.gable(k, d.wall, d.roof, 0, y, middle, w, depth, w / 2 * 0.45, over, 0.4, true, not rich)
	elseif d.form == "shed" then
		local rise = depth * 0.16
		-- high side at the street
		Kit.wedge(k, d.wall, 0, y, middle, w, rise, depth, 0, 1)
		Kit.slope(
			k,
			d.roof,
			0,
			y + rise + 0.4 * 0.16 - 0.01,
			z - 0.4,
			0,
			1,
			depth + 0.8,
			(depth + 0.8) * 0.16,
			w + 2 * over,
			0.16
		)
	else
		Kit.box(k, "roof_deck", 0, y, z - 0.08, w + 0.16, 0.28, depth + 0.16)
		if d.form == "board" then
			-- False front, higher than the roof behind it
			Kit.box(k, d.wall, 0, y + 0.28, z - 0.06, w + 0.1, 1.15, 0.22)
			Kit.box(k, d.roof, 0, y + 1.4, z - 0.12, w + 0.24, 0.12, 0.36)
		elseif rich then
			Kit.box(k, "fitting", d.mirror * w * 0.2, y + 0.28, middle + 0.6, 2.2, 1.9, 2)
		end
	end
end

local function body(k: Kit, wall: string, foot: number, x: number, z: number, w: number, h: number, d: number)
	Kit.box(k, wall, x, foot, z, w, h - foot, d, "barrier")
end

-- Width and middle of the balcony on a facade of width w
local function balconyOf(d: Design, w: number): (number, number)
	local width = math.min(w - 0.5, 4 * M + 1.2)
	return width, d.mirror * (w - width) / 2 * 0.8
end

local function upperFloor(k: Kit, d: Design, rng: Rng.Rng, y: number, z: number, w: number, top: boolean)
	local frame = if d.wall == "wall_charcoal"
			or d.wall == "wall_wood_dark"
			or d.wall == "wall_tile_brown"
		then "frame_bronze"
		else "frame_white"
	local kind = d.upper
	if kind == "balcony" and w >= 5 then
		local bw, x = balconyOf(d, w)
		window(k, frame, pickGlass(rng), x, y + 0.08, z, math.min(bw - 0.7, 2.7), 2.02)
		Kit.box(k, "balcony", x, y - 0.12, z - 0.95, bw, 0.16, 0.95)
		Kit.box(k, if d.mirror > 0 then "balcony" else "rail_bar", x, y + 0.04, z - 0.95, bw, 0.98, 0.07)
		if top then
			Kit.box(k, "fitting", x - d.mirror * (bw / 2 - 0.5), y + 0.04, z - 0.45, 0.8, 0.62, 0.32) -- outdoor unit
		end
	elseif kind == "band" then
		window(k, frame, pickGlass(rng), 0, y + 0.85, z, math.max(w - 1.5, 2.4), 1.35)
	elseif kind == "triple" then
		local wide = math.min(w * 0.2, 1.3)
		for i = -1, 1 do
			panel(k, pickGlass(rng), i * w * 0.29, y + 0.75, z, wide, 1.4, 0.05)
		end
		panel(k, frame, 0, y + 0.65, z, w * 0.58 + wide + 0.2, 0.1, 0.12)
	elseif kind == "offset" then
		window(k, frame, pickGlass(rng), d.mirror * w * 0.2, y + 0.75, z, 2.2, 1.4)
		window(k, frame, pickGlass(rng), -d.mirror * w * 0.31, y + 1.1, z, 0.75, 0.95)
	else
		for _, sign in { -1, 1 } do
			window(k, frame, pickGlass(rng), sign * w * 0.25, y + 0.85, z, math.min(w * 0.3, 1.75), 1.3)
		end
	end
end

--[[
	From the facade to the edge of the pavement. Beside a sidewalk a level strip up to the front line is enough; where
	the road has only a verge, a ramp covers the ditch, otherwise nobody could walk to the door.
]]
local function threshold(k: Kit, plot: Plot, foot: number, x: number, w: number, z: number)
	local street = plot.street - k.origin.y
	if plot.sidewalk or plot.toPavement > 4 then
		Kit.box(k, "step", x, foot, 0.02, w - 0.04, -foot - 0.02, z + 0.02)
		return
	end
	local run = z + plot.toPavement - 0.1
	Kit.slope(k, "step", x, -0.62, z + 0.02, 0, -1, run, math.max(-street, 0) - 0.02, w, 0.6)
end

local function shop(k: Kit, plot: Plot, d: Design, rng: Rng.Rng, foot: number): Result
	local w = math.max(grid(plot.width - 0.35), 6 * M)
	local setback = rng:pick({ 0.35, 0.5, 0.7, 1.1 })
	local depth = math.min(grid(rng:range(9.5, 13)), plot.depth - setback - 1.2)
	local top = H0 + H * (d.storeys - 1)
	local m, z = d.mirror, setback
	body(k, d.wall, foot, 0, z, w, top, depth)
	threshold(k, plot, foot, 0, w, z)

	-- Own door for the flat above, next to the shop
	local side = m * (w / 2 - 0.75)
	panel(k, rng:pick({ "door_brown", "door_grey", "door_green" }), side, 0, z, 0.88, 2.1, 0.06)
	local open = w - 1.7
	local x = -m * (w / 2 - 0.2 - open / 2)
	local entrance = x
	local shutter = rng:pick({ "shutter_grey", "shutter_blue", "shutter_green", "shutter_cream" })
	panel(k, "frame_bronze", x, 0, z, open, 2.42, 0.05)
	if d.front == "glass" then
		panel(k, "glass_shop", x, 0.32, z, open - 0.16, 1.98, 0.08)
		panel(k, "frame_bronze", x + open * 0.18, 0, z, 0.1, 2.42, 0.12)
		panel(k, "frame_bronze", x - open * 0.18, 0, z, 0.1, 2.42, 0.12)
	elseif d.front == "half" then
		local half = open / 2
		panel(k, shutter, x - m * half / 2, 0.02, z, half - 0.1, 2.32, 0.09)
		panel(k, "glass_shop", x + m * half / 2, 0.06, z, half - 0.16, 2.26, 0.08)
		panel(k, "frame_bronze", x + m * half * 0.75, 0, z, 0.08, 2.42, 0.12)
		entrance = x + m * half / 2
	elseif d.front == "lattice" then
		panel(k, "glass_warm", x, 0.08, z, open - 0.16, 2.24, 0.07)
		for i = 0, 2 do
			panel(k, "lattice", x + (i - 1) * open * 0.33, 0, z, open * 0.12, 2.36, 0.12)
		end
		panel(k, CLOTH[d.accent], x + open * 0.165, 1.62, z, open * 0.24, 0.72, 0.18) -- shop curtain above the door
		entrance = x + open * 0.165
	else
		panel(k, shutter, x, 0.02, z, open - 0.1, 2.32, 0.09)
		entrance = side -- closed: only the flat is open
	end
	if d.extra == "awning" and d.front ~= "lattice" then
		Kit.slope(k, CLOTH[d.accent], x, 2.72, z, 0, -1, 0.95, 0.36, open, 0.06)
	elseif d.extra == "canopy" or d.front == "lattice" then
		Kit.slope(k, "roof_sheet_grey", 0, 2.66, z, 0, -1, 0.8, 0.22, w, 0.1)
	end
	local signWidth = if d.extra == "none" then open else math.min(open, 4.4)
	if d.upper == "balcony" then
		-- A balcony would hide the board above the shop window; it hangs on the balustrade then.
		local bw, bx = balconyOf(d, w)
		panel(k, `sign_{d.accent}`, bx, H0 + 0.42, z - 0.95, math.min(bw - 0.3, 4.4), 0.6, 0.06, d.sign)
	else
		panel(k, `sign_{d.accent}`, x, 2.84, z, signWidth, 0.56, 0.12, d.sign)
	end

	for storey = 2, d.storeys do
		upperFloor(k, d, rng, H0 + H * (storey - 2) + 0.12, z, w, storey == d.storeys)
	end
	if plot.zone == "centre" then
		Kit.flag(k, `sign_{d.accent}`, -m * (w / 2 - 0.12), H0 + 0.35, z, 0.9, 0.9, d.sign :: string)
	end
	roofOn(k, d, top, z, w, depth, true, (plot.width - w) / 2)
	sideWindows(k, plot, z, w, depth, d.storeys, H0)
	panel(k, "door_grey", m * w * 0.2, 0, z + depth + 0.04, 0.85, 2, 0.04) -- back door
	return {
		entrance = Kit.point(k, entrance, 0, z - 0.4),
		doors = if d.front == "shutter" then 1 else 2,
		width = w,
		height = top,
		mouth = false,
	}
end

local function house(k: Kit, plot: Plot, d: Design, rng: Rng.Rng, foot: number, height: Plots.Height): Result
	local carport = d.extra == "carport" and plot.width > 11.5
	local free = plot.width - 1.3 - (if carport then 3 else 0)
	local w = grid(math.clamp(rng:range(0.85, 1) * free, 7 * M, 11 * M))
	local setback = rng:range(1.7, 2.9) + (if plot.zone == "rural" then 1.5 else 0)
	local depth = grid(math.min(rng:range(6.6, 8.3), plot.depth - setback - 1.4))
	local top = 2.75 * d.storeys + 0.2
	local m, z = d.mirror, setback
	-- The house keeps to one side, the car or the garden has the other.
	local shift = -m * (plot.width - w - 1.2) / 2 * (if carport then 1 else 0.6)
	local main: Kit = { out = k.out, origin = Kit.point(k, shift, 0, 0), right = k.right, back = k.back }
	body(main, d.wall, foot, 0, z, w, top, depth)

	local frame = if string.find(d.wall, "wood") or d.wall == "wall_charcoal" then "frame_bronze" else "frame_white"
	local door = m * (w / 2 - 1.2)
	panel(
		main,
		if d.front == "lattice" then "lattice" else "door_brown",
		door,
		0,
		z,
		if d.front == "lattice" then 1.7 else 1,
		2.1,
		0.07
	)
	local wide = math.min(w - 3.4, if d.front == "window" then 1.8 else 3.4)
	local opening = -m * (w / 2 - 0.6 - wide / 2)
	if d.front == "window" then
		window(main, frame, pickGlass(rng), opening, 0.85, z, wide, 1.25)
	else
		window(main, frame, pickGlass(rng), opening, 0.12, z, wide, 1.95)
	end
	if d.form == "gable" or d.form == "gable_front" then
		if d.storeys == 2 then
			-- Lower roof between the storeys
			Kit.slope(main, d.roof, 0, 2.86, z, 0, -1, 1, 0.38, w + 0.3, 0.14)
		end
	else
		Kit.box(main, "roof_sheet_grey", door, 2.32, z - 0.95, 2.1, 0.12, 0.97)
	end
	if d.storeys == 2 then
		upperFloor(main, d, rng, 2.95, z, w, false)
	end
	roofOn(main, d, top, z, w, depth, false, 0.6)
	sideWindows(main, plot, z, w, depth, d.storeys, 2.95)
	if d.extra ~= "carport" then
		local ux = opening + m * (wide / 2 + 0.55)
		Kit.box(main, "fitting", ux, groundY(main, height, ux, z - 0.27) - 0.04, z - 0.42, 0.78, 0.72, 0.3) -- outdoor unit
	end
	panel(main, "door_grey", -m * w * 0.25, 0, z + depth + 0.04, 0.85, 2, 0.04)

	-- Path from the gate to the door
	threshold(main, plot, foot, door, 1.3, z)
	local gate = shift + door
	local edge = plot.width / 2 - 0.12
	local fence = if d.extra == "hedge" then "hedge" else "block_wall"
	local closed = -m * edge
	local from = gate - m * 0.85
	Kit.box(
		k,
		fence,
		(closed + from) / 2,
		foot,
		0.1,
		math.abs(closed - from),
		(if fence == "hedge" then 1.25 else 1.15) - foot,
		if fence == "hedge" then 0.55 else 0.15
	)
	if fence == "block_wall" then
		Kit.box(
			k,
			"wall_collider",
			(closed + from) / 2,
			foot,
			0.1,
			math.abs(closed - from),
			1.15 - foot,
			1.2,
			"barrier"
		)
	end
	if carport then
		local x = m * (plot.width / 2 - 1.75)
		local deck = newDeck(plot, height, x, 2.9, 6.1)
		lay(k, deck, "paving_stone")
		local y = deckY(deck, x, 3) - k.origin.y
		Kit.box(k, "roof_sheet_grey", x, y + 2.25, 0.6, 2.7, 0.1, 5)
		for _, pz in { 1.2, 5 } do
			Kit.box(k, "steel", x + m * 1.25, y - 0.3, pz, 0.1, 2.56, 0.1)
		end
	end
	return {
		entrance = Kit.point(main, door, 0, z - 0.4),
		doors = 1,
		width = w,
		height = top,
		mouth = carport,
	}
end

local LANE, LANDING, RUN, TREADS = 1.15, 1, 4.1, 7 -- m, outside stairs

local function apartment(k: Kit, plot: Plot, d: Design, rng: Rng.Rng, foot: number): Result
	local units = math.min(math.floor((plot.width - 1.2) / (4 * M)), if d.storeys == 3 then 3 else 4)
	local w = units * 4 * M
	local depth = 8 * M
	local gallery = 1.25
	local z = 2.6 + gallery -- stairs, gallery, wall
	local top = H * d.storeys
	local m = d.mirror
	local g = z - gallery -- outer edge of the galleries
	body(k, d.wall, foot, 0, z, w, top, depth)
	-- One plinth carries ground floor and stairs.
	local base = Kit.box(k, "step", 0, foot, g - LANE - 0.15, w - 0.04, -foot - 0.02, gallery + LANE + 0.17, "surface")
	base.surface = "concrete"
	threshold(k, plot, foot, -m * (w / 2 - 1.2), 1.8, g - LANE - 0.15)

	--[[
		Outside stairs in front of the galleries, all flights above each other: each climbs towards the end of the house,
		ends on a landing beside the gallery, and the next one starts from a landing at its lower end.
		Positions `v` count towards that end; walls and railings are open where a landing meets the gallery.
	]]
	local finish = w / 2
	local arrival = finish - LANDING -- a flight ends here
	local departure = arrival - RUN -- and starts here
	local function balustrade(from: number, to: number, y: number, at: number)
		local x, length = m * (from + to) / 2, to - from
		if d.upper == "panel" then
			Kit.box(k, "balcony", x, y, at, length, 1.05, 0.07)
		else
			Kit.box(k, "rail_bar", x, y + 0.98, at, length, 0.09, 0.07)
			Kit.box(k, "rail_bar", x, y + 0.42, at, length, 0.12, 0.05)
		end
	end
	local function side(v: number, y: number, at: number, length: number)
		local name = if d.upper == "panel" then "balcony" else "rail_bar"
		local x = m * (v - (if v > 0 then 0.035 else -0.035))
		if d.upper == "panel" then
			Kit.box(k, name, x, y, at, 0.07, 1.05, length)
		else
			Kit.box(k, name, x, y + 0.5, at, 0.07, 0.57, length)
		end
	end
	local function landing(from: number, y: number)
		Kit.box(k, "roof_deck", m * (from + LANDING / 2), y - 0.2, g - LANE, LANDING, 0.2, LANE)
		balustrade(from, from + LANDING, y, g - LANE)
	end
	for storey = 1, d.storeys do
		local y = H * (storey - 1)
		for i = 1, units do
			local x = (i - 0.5) * 4 * M - w / 2
			panel(k, d.front, x - m * 0.9, y + 0.02, z, 0.9, 2.05, 0.06)
			if storey == 1 or (i + storey) % 2 == 0 then
				panel(k, pickGlass(rng), x + m * 0.75, y + 1.05, z, 1.2, 0.95, 0.05)
			end
		end
		if storey > 1 then
			Kit.box(k, "roof_deck", 0, y - 0.2, g, w, 0.2, gallery)
			side(-finish, y, g + 0.07, gallery - 0.07)
			side(finish, y, g - LANE + 0.04, gallery + LANE - 0.04)
			landing(arrival, y)
			if storey < d.storeys then
				balustrade(-finish, departure - LANDING, y, g)
				balustrade(departure, arrival, y, g)
				landing(departure - LANDING, y)
				side(departure - LANDING, y, g - LANE + 0.04, LANE - 0.04)
			else
				balustrade(-finish, arrival, y, g)
			end
			-- Flight up to this storey
			local lane = g - LANE / 2 - 0.02
			local slant = math.sqrt(RUN * RUN + H * H) / RUN
			Kit.slope(k, "steel_red", m * arrival, y - 0.16 * slant, lane, -m, 0, RUN, H, LANE - 0.1, 0.16)
			for _, edge in { g - 0.03, g - LANE + 0.04 } do
				Kit.slope(k, "steel_red", m * arrival, y + 1, edge, -m, 0, RUN, H, 0.06, 0.09)
			end
			for i = 1, TREADS do
				local share = (i - 0.5) / TREADS
				Kit.box(
					k,
					"steel",
					m * (departure + RUN * share),
					y - H + H * share,
					lane - LANE / 2 + 0.12,
					0.3,
					0.05,
					LANE - 0.24
				)
			end
		end
	end
	for _, v in { -finish + 0.1, departure - LANDING - 0.08, finish - 0.1 } do
		Kit.box(k, "steel", m * v, foot, g - 0.1, 0.12, top - foot, 0.12)
	end
	Kit.box(k, "steel", m * (finish - 0.1), foot, g - LANE, 0.12, H * (d.storeys - 1) - foot, 0.12, "barrier")
	if d.storeys > 2 then
		Kit.box(k, "steel", m * (departure - LANDING + 0.08), foot, g - LANE, 0.12, H * (d.storeys - 2) - foot, 0.12)
	end
	local ly = H * d.storeys
	if d.form == "gable" then
		Kit.gable(k, d.wall, d.roof, 0, ly, z + (depth - gallery) / 2, w, depth + gallery, 1.5, 0.35, 0.28, false, true)
	elseif d.form == "shed" then
		local pitch = 0.1
		Kit.slope(
			k,
			d.roof,
			0,
			ly + (depth + gallery + 0.35) * pitch - 0.01,
			g - 0.35,
			0,
			1,
			depth + gallery + 0.7,
			(depth + gallery + 0.7) * pitch,
			w + 0.5,
			0.18
		)
		Kit.wedge(k, d.wall, 0, ly, g + (depth + gallery) / 2, w, (depth + gallery) * pitch, depth + gallery, 0, 1)
	else
		Kit.box(k, "roof_deck", 0, ly, z - gallery - 0.1, w + 0.2, 0.32, depth + gallery + 0.2)
		Kit.box(k, "fitting", -m * w * 0.25, ly + 0.32, z + 3, 1.8, 1.6, 1.8)
	end
	panel(k, `sign_{d.accent}`, -m * (w / 2 - 1.2), top - 0.5 - H * (d.storeys - 1), z - gallery, 2, 0.42, 0.08, d.sign)
	Kit.box(k, "fitting", -m * (w / 2 - 2.6), 0.75, z - 0.24, 0.95, 0.75, 0.24) -- letter boxes
	panel(k, "door_grey", 0, 0, z + depth + 0.04, 0.85, 2, 0.04)
	return {
		entrance = Kit.point(k, -m * (w / 2 - 1.2), 0, 1.2),
		doors = units,
		width = w,
		height = top,
		mouth = false,
	}
end

-- How far the forecourt reaches into the plot, m; 0 or less: that much short of the back line
local FORECOURT: { [Plots.Use]: number } =
	{ workshop = 6.6, warehouse = 7.6, parking = -0.1, store = -0.15, station = -12.8, shrine = -0.2 }

-- Station building: distance of its front from the back line, depth, and where the door to the platform is
Buildings.STATION = { back = 13, depth = 11 * M, door = 5 }

local function workshop(k: Kit, plot: Plot, d: Design, rng: Rng.Rng, foot: number, deck: Deck): Result
	local w = grid(plot.width - 1.6)
	local z = FORECOURT.workshop
	local depth = grid(math.min(plot.depth - z - 1.2, 15))
	local top = rng:pick({ 4.6, 5, 5.4 })
	local m = d.mirror
	lay(k, deck, "paving")
	body(k, d.wall, foot, 0, z, w, top, depth)
	local office = m * (w / 2 - 1.9)
	panel(k, "frame_white", office, 0, z, 3, 2.4, 0.05)
	panel(k, "glass_shop", office - m * 0.55, 0.75, z, 1.6, 1.5, 0.08)
	panel(k, "door_blue", office + m * 0.9, 0.02, z, 0.9, 2.15, 0.09)
	local bays = if w > 15 then 3 else 2
	local pitch = (w - 4) / bays
	local bay = math.min(pitch - 0.6, 3.9)
	for i = 1, bays do
		local x = -m * (w / 2 - 0.3 - pitch * (i - 0.5))
		local open = d.front == "open_both" or (d.front == "open_left" and i == 1)
		panel(k, "steel", x, foot + 0.05, z, bay + 0.3, 3.5 - foot, 0.05)
		if open then
			panel(k, "interior", x, foot + 0.05, z, bay, 3.3 - foot, 0.07)
			panel(k, "light_panel", x, 2.85, z, bay * 0.7, 0.12, 0.09)
			panel(k, "shutter_grey", x, 3, z, bay, 0.42, 0.13)
		else
			panel(
				k,
				rng:pick({ "shutter_grey", "shutter_blue", "shutter_cream" }),
				x,
				foot + 0.05,
				z,
				bay,
				3.3 - foot,
				0.09
			)
		end
	end
	panel(k, `sign_{d.accent}`, 0, 3.72, z, math.min(w - 1, 9), 0.8, 0.14, d.sign)
	roofOn(k, d, top, z, w, depth, true, (plot.width - w) / 2)
	local corner = -m * (plot.width / 2 - 1)
	local y = deckY(deck, corner, 5.5) - k.origin.y - 0.02
	if d.extra == "tyres" then
		for i = 0, 1 do
			Kit.post(k, "rubber", corner + m * i * 0.75, y - 0.03, 5.6 - i * 0.2, 1.1 - i * 0.3, 0.68)
		end
		Kit.post(k, "cloth_blue", corner + m * 1.6, y - 0.05, 5.9, 0.9, 0.58)
	else
		-- Two-level parking lift, as on narrow plots all over the country
		local x = corner + m * 0.7
		for _, side in { -1, 1 } do
			Kit.box(k, "steel", x + side * 1.35, y - 0.2, 3.2, 0.2, 3, 0.2)
		end
		Kit.box(k, "steel", x, y + 1.95, 1.1, 2.5, 0.14, 4.6)
	end
	panel(k, "door_grey", 0, 0, z + depth + 0.04, 0.85, 2, 0.04)
	return {
		entrance = Kit.point(k, office + m * 0.9, 0, z - 0.4),
		doors = 1,
		width = w,
		height = top,
		mouth = true,
	}
end

local function warehouse(k: Kit, plot: Plot, d: Design, rng: Rng.Rng, foot: number, deck: Deck): Result
	local w = grid(plot.width - 2.4)
	local z = FORECOURT.warehouse
	local depth = grid(plot.depth - z - 1.4)
	local top = rng:pick({ 6.2, 6.8, 7.4 })
	local m = d.mirror
	lay(k, deck, "paving")
	body(k, d.wall, foot, 0, z, w, top, depth)
	local doors = if d.front == "two_doors" then 2 else 3
	local pitch = (w - 2.6) / doors
	for i = 1, doors do
		local x = -m * (w / 2 - pitch * (i - 0.5))
		local wide = math.min(pitch - 1.2, 5)
		panel(k, "steel", x, foot + 0.05, z, wide + 0.4, 4.4 - foot, 0.05)
		panel(
			k,
			rng:pick({ "shutter_grey", "shutter_green", "shutter_cream" }),
			x,
			foot + 0.05,
			z,
			wide,
			4.2 - foot,
			0.09
		)
	end
	local door = m * (w / 2 - 1.2)
	panel(k, "door_grey", door, 0, z, 0.95, 2.1, 0.08)
	if d.extra == "canopy" then
		Kit.box(k, "roof_sheet_grey", -m * 1.3, 4.6, z - 2, w - 2.6, 0.18, 2.02)
	else
		panel(k, "glass_dark", 0, top - 0.95, z, w - 3, 0.6, 0.06)
	end
	panel(k, `sign_{d.accent}`, door - m * 0.6, 2.7, z, 2.2, 0.7, 0.1, d.sign)
	roofOn(k, d, top, z, w, depth, false, (plot.width - w) / 2)
	panel(k, "door_grey", 0, 0, z + depth + 0.04, 0.95, 2, 0.04)
	return { entrance = Kit.point(k, door, 0, z - 0.4), doors = 1, width = w, height = top, mouth = true }
end

-- Bays in one row at depth z0..z0 + 5, open towards the street; wheel stops at their far end.
local function bays(k: Kit, deck: Deck, x0: number, z0: number, count: number)
	for i = 0, count do
		local x = x0 + i * 2.5
		if i > 0 and i < count then
			onDeck(k, deck, "bay_line", x, z0 + 2.4, 0.1, 4.8, 0.012, 0.06, "marking")
		end
		if i < count then
			onDeck(k, deck, "step", x + 1.25, z0 + 4.27, 1.7, 0.14, 0.12, 0.16, "prop")
		end
	end
end

local function parking(k: Kit, plot: Plot, d: Design, _rng: Rng.Rng, _foot: number, deck: Deck): Result
	lay(k, deck, "paving")
	local count = math.min(math.floor((plot.width - 0.6) / 2.5), 6)
	bays(k, deck, -count * 1.25, plot.depth - 5.6, count)
	local m = d.mirror
	local function floor(x: number, z: number): number
		return deckY(deck, x, z) - k.origin.y
	end
	local x = m * (plot.width / 2 - 0.7)
	local y = floor(x, 0.8)
	Kit.box(k, "steel", x, y - 0.3, 0.7, 0.14, 3.6, 0.14)
	Kit.box(k, "sign_blue", x - m * 0.2, y + 2.7, 0.6, 1.1, 1.1, 0.12, "prop", d.sign)
	-- Pay machine: the "entrance" of a car park. The post of the sign stands against it and needs no collider.
	local pay = x - m * 0.44
	local py = floor(pay, 0.7)
	Kit.box(k, "fitting", pay, py - deck.thickness, 0.75, 0.75, 1.55 + deck.thickness, 0.5, "barrier")
	Kit.box(k, "light_panel", pay, py + 0.95, 0.7, 0.5, 0.35, 0.1)
	onDeck(k, deck, "block_wall", 0, plot.depth - 0.35, plot.width - 0.24, 0.3, 0.75, 0.75 + deck.thickness, "barrier")
	return {
		entrance = Kit.point(k, pay, 0, 0.25),
		doors = 1,
		width = plot.width,
		height = 0,
		mouth = true,
		yard = floor,
	}
end

local function store(k: Kit, plot: Plot, d: Design, _rng: Rng.Rng, foot: number, deck: Deck): Result
	local w = grid(plot.width - 6.5)
	local depth = 11 * M
	local z = plot.depth - depth - 1.6
	local top = 3.9
	local m = d.mirror
	local shift = -m * (plot.width - w) / 2 * 0.7
	lay(k, deck, "paving")
	local main: Kit = { out = k.out, origin = Kit.point(k, shift, 0, 0), right = k.right, back = k.back }
	body(main, d.wall, foot, 0, z, w, top, depth)
	Kit.box(main, "step", 0, foot, z - 1.4, w - 0.04, -foot - 0.02, 1.42, "surface").surface = "concrete"
	-- Glass front with the automatic door
	panel(main, "frame_white", 0, 0, z, w - 0.8, 2.75, 0.06)
	panel(main, "glass_shop", 0, 0.35, z, w - 1.1, 2.2, 0.09)
	for i = -2, 2 do
		panel(main, "frame_white", i * w * 0.19 + w * 0.095, 0, z, 0.1, 2.75, 0.13)
	end
	panel(main, "glass_curtain", 0, 0.02, z, 1.9, 2.25, 0.12)
	-- Fascia in the colours of the chain: green, white, ochre
	wallSign(Kit.box(main, "sign_green", 0, 2.85, z - 0.45, w + 0.3, 0.72, 0.5, "prop", d.sign))
	Kit.box(main, "cloth_ochre", 0, 3.57, z - 0.45, w + 0.3, 0.16, 0.5)
	Kit.box(main, "frame_white", 0, 3.73, z - 0.45, w + 0.3, 0.5, 0.5)
	Kit.box(main, "roof_deck", 0, top, z + 0.05, w, 0.2, depth)
	Kit.box(main, "fitting", -w * 0.2, top + 0.2, z + 4, 2.6, 1.1, 1.4)
	Kit.box(main, "fitting", w * 0.15, top + 0.2, z + 5, 1.6, 0.9, 1.2)
	Kit.box(main, "door_grey", m * (w / 2 - 1.2), -0.03, z - 0.75, 1.9, 1.1, 0.6) -- bins
	panel(main, "door_grey", 0, 0, z + depth + 0.04, 0.95, 2, 0.04)
	local count = math.floor((w - 2.5) / 2.5)
	bays(k, deck, shift - count * 1.25, z - 7, count)
	-- Sign on a pole at the road
	local x = m * (plot.width / 2 - 1.2)
	local y = deckY(deck, x, 1.4) - k.origin.y
	Kit.post(k, "lamp_post", x, y - 0.4, 1.4, 6.2, 0.26, "barrier")
	Kit.box(k, "sign_green", x, y + 4.4, 1.25, 2, 1.5, 0.3, "prop", d.sign)
	Kit.box(k, "cloth_ochre", x, y + 5.9, 1.25, 2, 0.2, 0.3)
	return { entrance = Kit.point(main, 0, 0, z - 0.6), doors = 1, width = w, height = top, mouth = true }
end

local function station(k: Kit, plot: Plot, d: Design, _rng: Rng.Rng, foot: number, deck: Deck): Result
	local z = plot.depth - Buildings.STATION.back
	local depth = Buildings.STATION.depth
	local w = 33 * M
	local wing, hall = 3.7, 6
	lay(k, deck, "paving_stone")
	body(k, d.wall, foot, 0, z, w, wing, depth)
	-- Higher ticket hall in the middle with its gable to the square
	local hw = 13 * M
	body(k, "wall_white", foot, 0, z - 1.2, hw, hall, depth + 1.8)
	Kit.gable(
		k,
		"wall_white",
		d.roof,
		0,
		hall,
		z - 1.2 + (depth + 1.8) / 2,
		hw,
		depth + 1.8,
		2.7,
		0.56,
		0.56,
		true,
		true
	)
	for _, side in { -1, 1 } do
		local x = side * (hw / 2 + (w - hw) / 4)
		local pitch = 0.1
		Kit.slope(
			k,
			d.roof,
			x,
			wing + (depth + 0.7) * pitch - 0.01,
			z - 0.7,
			0,
			1,
			depth + 1.4,
			(depth + 1.4) * pitch,
			(w - hw) / 2 + 0.6,
			0.18
		)
		Kit.wedge(k, d.wall, x, wing, z + depth / 2, (w - hw) / 2, depth * pitch, depth, 0, 1)
		window(k, "frame_bronze", "glass_warm", x, 0.95, z, 6, 1.5)
		Kit.box(k, "timber", x, foot, z - 0.06, (w - hw) / 2 - 0.04, 0.8 - foot, 0.08)
	end
	local face = z - 1.2
	panel(k, "frame_bronze", 0, 0, face, 8.4, 2.9, 0.06)
	panel(k, "glass_shop", 0, 0.1, face, 8, 2.6, 0.1)
	for i = -1, 1 do
		panel(k, "frame_bronze", i * 2, 0, face, 0.14, 2.9, 0.15)
	end
	Kit.box(k, "step", 0, foot, face - 4, 14, -foot - 0.02, 4.02, "surface").surface = "concrete"
	Kit.box(k, "roof_sheet_grey", 0, 3.2, face - 3.6, 14, 0.24, 3.62) -- canopy
	for _, x in { -6.6, -2.4, 2.4, 6.6 } do
		Kit.box(k, "timber", x, foot, face - 3.4, 0.26, 3.2 - foot, 0.26, "barrier")
	end
	wallSign(Kit.box(k, "sign_blue", 0, 3.6, face - 0.22, 7.4, 0.95, 0.24, "prop", d.sign))
	-- Clock in the gable
	for i, r in { 0.75, 0.62 } do
		table.insert(
			k.out,
			{
				shape = "cylinder",
				group = "prop",
				style = if i == 1 then "frame_bronze" else "light_panel",
				position = Kit.point(k, 0, 6.5, face - 0.02 - i * 0.04),
				right = -k.back,
				up = vector.create(0, 1, 0),
				back = vector.cross(-k.back, vector.create(0, 1, 0)),
				size = vector.create(0.14, r * 2, r * 2),
			} :: Primitives.Primitive
		)
	end
	for i, hand in { { 0.07, 0.5 }, { 0.4, 0.07 } } do
		Kit.box(k, "sign_black", if i == 1 then 0 else 0.17, 6.47, face - 0.2, hand[1], hand[2], 0.05)
	end
	panel(k, "door_grey", Buildings.STATION.door, 0, z + depth + 0.64, 1.6, 2.1, 0.04) -- way to the platform
	-- Square: bus shelter, bench, taxi stand
	local bx = -19
	local by = deckY(deck, bx, 7) - k.origin.y
	Kit.box(k, "roof_sheet_grey", bx, by + 2.45, 5.6, 7, 0.14, 2)
	Kit.box(k, "frame_white", bx, by - deck.thickness, 7.3, 6.6, 2.45 + deck.thickness, 0.1, "barrier")
	Kit.box(k, "timber", bx, by - 0.1, 6.75, 5, 0.55, 0.42)
	Kit.box(k, "steel", bx + 3.2, by - 0.2, 5.8, 0.12, 2.65, 0.12)
	Kit.box(k, "steel", bx - 3.2, by - 0.2, 5.8, 0.12, 2.65, 0.12)
	bays(k, deck, 9, 12, 6)
	local ty = deckY(deck, 8, 12) - k.origin.y
	Kit.box(k, "sign_blue", 8, ty + 2, 12, 1.8, 0.7, 0.1, "prop", "sign.taxi")
	Kit.box(k, "steel", 8, ty - deck.thickness, 12.1, 0.12, 2.1 + deck.thickness, 0.12, "barrier")
	return { entrance = Kit.point(k, 1, 0, face - 0.4), doors = 1, width = w, height = wing, mouth = true }
end

--[[
	Gate of two pillars, a tie beam and a double lintel. `span` between the pillar axes, `h` to the underside of the
	lintel. Stands at local (x, y, z) across the z axis.
]]
function Buildings.gate(k: Kit, x: number, y: number, z: number, span: number, h: number, thick: number)
	for _, side in { -1, 1 } do
		Kit.post(k, "torii", x + side * span / 2, y - 0.6, z, h + 0.6, thick, "barrier")
	end
	Kit.box(k, "torii_beam", x, y + h * 0.78, z - thick * 0.25, span + thick * 3, thick * 0.75, thick * 0.5)
	Kit.box(k, "torii_beam", x, y + h, z - thick * 0.42, span + thick * 4, thick * 0.7, thick * 0.84)
	Kit.box(k, "torii_cap", x, y + h + thick * 0.7, z - thick * 0.6, span + thick * 5, thick * 0.45, thick * 1.2)
	Kit.box(
		k,
		"torii_beam",
		x,
		y + h * 0.78 + thick * 0.75,
		z - thick * 0.2,
		thick * 0.6,
		h * 0.22 - thick * 0.75,
		thick * 0.4
	)
end

local function shrine(k: Kit, plot: Plot, d: Design, _rng: Rng.Rng, foot: number, deck: Deck): Result
	lay(k, deck, "paving_gravel")
	onDeck(k, deck, "paving_stone", 0, 9, 2.4, 18, 0.03, 0.2, "marking")
	Buildings.gate(k, 0, 0, 2.2, 4.4, 4, 0.42)
	for _, side in { -1, 1 } do
		-- Stone lanterns and the low wall along the street
		Kit.box(k, "stone", side * 2.6, foot, 7.7, 0.4, 1.3 - foot, 0.4, "barrier")
		Kit.box(k, "stone", side * 2.6, 1.3, 7.55, 0.7, 0.5, 0.7)
		Kit.box(k, "torii_cap", side * 2.6, 1.8, 7.4, 1, 0.22, 1)
		Kit.box(
			k,
			"block_wall",
			side * (plot.width / 4 + 1.6),
			foot,
			0.3,
			plot.width / 2 - 3.4,
			1 - foot,
			0.3,
			"barrier"
		)
	end
	local z = 20
	Kit.box(k, "stone", 0, foot, z - 1.6, 12, 0.7 - foot, 11, "barrier")
	Kit.box(k, "step", 0, foot, z - 2.6, 3.4, 0.36 - foot, 1.02)
	body(k, d.wall, foot, 0, z, 10 * M, 4, 8 * M)
	panel(k, "lattice", 0, 0.75, z, 3.6, 2.5, 0.06)
	panel(k, "glass_warm", 0, 1.05, z, 1.5, 2, 0.1)
	for _, side in { -1, 1 } do
		panel(k, "wall_white", side * 3.3, 1, z, 2, 2.2, 0.05)
		Kit.box(k, "torii_beam", side * 2.2, 0.7, z - 1.4, 0.26, 3.3, 0.26)
	end
	Kit.gable(k, d.wall, d.roof, 0, 4, z + 4 * M - 0.6, 10 * M, 8 * M + 1.6, 2.9, 1.3, 1.04, false, true)
	for _, side in { -1, 1 } do
		Kit.box(k, "timber", side * 4.6, 6.9, z + 4 * M - 0.7, 0.22, 1, 0.22)
	end
	Kit.box(k, "timber", 0, 0.7, z - 1.35, 1.4, 0.7, 0.6) -- offering box
	return { entrance = Kit.point(k, 0, 0, z - 3), doors = 1, width = 10 * M, height = 4, mouth = false }
end

-- Two-tone vending machine with a lit front.
function Buildings.vending(k: Kit, name: string, x: number, y: number, z: number)
	Kit.box(k, name, x, y, z, 1, 1.85, 0.72, "barrier")
	Kit.box(k, "light_panel", x, y + 0.85, z - 0.04, 0.84, 0.85, 0.06)
	Kit.box(k, "sign_black", x, y + 0.2, z - 0.03, 0.84, 0.24, 0.05)
end

-- Gravel lot without a building: somebody parks here sooner or later.
function Buildings.emptyLot(out: { Primitives.Primitive }, plot: Plot, height: Plots.Height)
	local k = Kit.new(out, plot.front, plot.facing)
	lay(k, newDeck(plot, height, 0, plot.width - 0.6, plot.depth - 0.3), "paving_gravel")
end

local FORECOURT_BUILDERS = {
	workshop = workshop,
	warehouse = warehouse,
	parking = parking,
	store = store,
	station = station,
	shrine = shrine,
}

--[[
	Floor level of a building: houses and shops stand level with the pavement in front of them, buildings behind a
	forecourt on their own ground. Feet reach below the lowest ground of the plot.
]]
function Buildings.emit(
	out: { Primitives.Primitive },
	plot: Plot,
	design: Design,
	rng: Rng.Rng,
	height: Plots.Height
): (Result, number)
	local low, high = Plots.fall(plot.rect, height)
	local use = plot.use
	local forecourt = FORECOURT[use]
	if forecourt then
		-- Large plots: forecourt first, the building stands on it.
		local to = if forecourt > 0 then forecourt + 0.1 else plot.depth + forecourt
		local deck = newDeck(plot, height, 0, plot.width - 0.3, to)
		local floor = math.max(deckFloor(deck, to), deckFloor(deck, deck.from), high) + 0.05
		local k = Kit.new(out, vector.create(plot.front.x, floor, plot.front.z), plot.facing)
		return (FORECOURT_BUILDERS[use] :: any)(k, plot, design, rng, low - floor - FOOTING, deck), floor
	end
	local floor = math.max(high + 0.12, plot.street + 0.16)
	local k = Kit.new(out, vector.create(plot.front.x, floor, plot.front.z), plot.facing)
	local foot = low - floor - FOOTING
	if use == "shop" then
		return shop(k, plot, design, rng, foot), floor
	elseif use == "house" then
		return house(k, plot, design, rng, foot, height), floor
	end
	return apartment(k, plot, design, rng, foot), floor
end

return table.freeze(Buildings)
