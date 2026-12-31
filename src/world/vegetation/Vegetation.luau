--!strict
--!native
--[[
	Plants the first district: forest and plantations, bamboo, cherries, gardens, paddies and vegetable fields, reeds and
	verges (pure, metres, deterministic). See docs/world-design/vegetation.md.

	  local planting = Vegetation.generate(net, ground, primitives, plots)
	  planting.primitives   what stands in the way of cars near roads (trunks), water and banks of the paddies
	  planting.cover        kind of ground for the terrain
	  planting.cells        everything else, square by square: `decode` gives the plants of a square

	Plants are far too many for parts of the server. It sends the squares as one text of about half a megabyte; every
	device builds the squares around its camera from its own meshes (src/roblox/VegetationView).
]]
local Ground = require("../ground/Ground")
local Land = require("./Land")
local Plots = require("../buildings/Plots")
local Primitives = require("../Primitives")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")
local Shapes = require("./Shapes")
local Species = require("./Species")

export type Plant = {
	species: string,
	position: vector,
	byte: number,
	served: boolean, -- the server has built its trunks
	edge: boolean, -- stands at the edge of the forest: its trunk is seen as far as its crown
}
-- A piece of forest as seen from far away: box around the crowns on the slope `up`
export type Mass = { mesh: string, position: vector, up: vector, size: vector, tint: { number } }
export type Cell = { forest: { Plant }, lone: { Plant }, ground: { Plant }, masses: { Mass } }
export type Planting = {
	x0: number,
	z0: number,
	columns: number,
	rows: number,
	cells: { [number]: buffer }, -- by row * columns + column, missing where nothing grows
}
export type Result = {
	planting: Planting,
	primitives: { Primitives.Primitive },
	cover: Ground.Cover,
	land: Land.Land,
}

local Vegetation = {}

Vegetation.CELL = 16 * Land.STEP -- m
Vegetation.SINK = 0.25 -- m a foot stands below the computed ground; voxels follow it only roughly
-- Trunks up to here from the pavement belong to the server: it judges crashes. The others are built by each device.
Vegetation.SERVER_TRUNKS = 14
Vegetation.TRUNK_GAP = 3 -- m from the pavement to any trunk
Vegetation.CROWN_GAP = 0.4 -- m from the pavement to any leaf of a tree
Vegetation.LOW = 0.6 -- m, plants that hide nothing

export type Tier = "high" | "low"
-- m from the camera to a square: trees; single trees; undergrowth and trunks inside of the forest; pieces of forest;
-- small pieces of forest. thin: of the undergrowth only every n-th plant.
export type Ranges = { forest: number, lone: number, ground: number, masses: number, bits: number, thin: number }
Vegetation.TIERS = {
	high = { forest = 125, lone = 280, ground = 62, masses = 1500, bits = 380, thin = 1 },
	low = { forest = 70, lone = 290, ground = 36, masses = 650, bits = 230, thin = 2 },
} :: { [Tier]: Ranges }

local CELL = Vegetation.CELL
local COVER = Land.COVER
local CEDAR_PITCH, MIXED_PITCH = 6.1, 7.7 -- m between trees
local NEEDLES = 16 -- m from the next road; brown ground below cedars ends here, or the mountain has brown stripes
local CANOPY = 40 -- m from the next road; behind that the ground of a forest has the colour of its crowns
local REACHED = 135 -- m from the next road; behind that the forest is thinner, nobody comes close
local FIELD = { x = 58, z = 19, gap = 1 } -- m
local FIELD_PARTS = 3 -- a field that does not fit is cut to thirds
local BANK = 0.5
local PADDY_FALL = 0.5 -- m from the upper to the lower bank
local HEADER = 16
local PLANT_BYTES, MASS_BYTES = 5, 12
-- Added to the number of the species
local SERVED, EDGE = 128, 64
local MASSES = { "far_broad", "far_cedar", "far_clump", "far_spires" }
local SMALL = 20 -- m, smaller masses are round
local OVERLAP = 2.6 -- m
local WATER = 1 -- m, no piece of forest closer to the river
local SUNK = 0.3 -- of its height a piece may be sunk, otherwise smaller ones follow the ground
local ROUNDED = 0.5 -- m, the same for each corner of its mesh
local BURIED = 0.45 -- m its lower edge is at least below the ground; the data round height and slope
-- Lower edges of these meshes
local RIMS: { [string]: { vector } } = {}
for _, name in MASSES do
	RIMS[name] = Shapes.rim(name)
end
local FOREST = { [COVER.mixed] = true, [COVER.cedar] = true, [COVER.bamboo] = true }
local chance = Land.chance

type Draft = { [string]: { number } } -- stage -> number, x, y, z, byte ...
type Garden = {
	net: RoadTypes.Network,
	ground: Ground.Ground,
	land: Land.Land,
	drafts: { [number]: Draft },
	primitives: { Primitives.Primitive },
	columns: number,
	rows: number,
}

-- Directions of a piece of forest on the slope `up`: right, back
function Vegetation.axes(up: vector): (vector, vector)
	local right = vector.normalize(vector.create(1, 0, 0) - up * up.x)
	return right, vector.cross(right, up)
end

-- The trunks of a plant as solid parts
function Vegetation.trunks(plant: Plant): { Primitives.Primitive }
	local species, foot = Species.KINDS[plant.species], plant.position
	local result: { Primitives.Primitive } = {}
	if #species.trunks == 0 then
		return result
	end
	local scale, turn = Species.look(species, plant.byte, foot.x, foot.z)
	local c, s = math.cos(turn), math.sin(turn)
	local list = if Species.isOther(species, plant.byte) then species.otherTrunks or species.trunks else species.trunks
	for i, trunk in list do
		local function place(p: vector): vector
			return foot + vector.create(p.x * c + p.z * s, p.y, p.z * c - p.x * s) * scale
		end
		local a, b = place(trunk.foot), place(trunk.tip)
		local up = vector.normalize(b - a)
		local side = vector.normalize(vector.cross(up, vector.create(0, 0, 1)))
		result[i] = {
			shape = "cylinder",
			group = "barrier",
			style = species.bark or "bark",
			position = (a + b) / 2,
			right = up,
			up = side,
			back = vector.cross(up, side),
			size = vector.create(vector.magnitude(b - a), trunk.width * scale, trunk.width * scale),
			streams = true,
		}
	end
	return result
end

-- The data keep 256 places per square and direction; the trunk has to stand where the crown will be.
local function snap(origin: number, value: number): number
	local grain = CELL / 256
	return origin + ((value - origin) // grain + 0.5) * grain
end

local function put(g: Garden, name: string, position: vector, byte: number)
	local species = Species.KINDS[name]
	local land = g.land
	local column, row = (position.x - land.x0) // CELL, (position.z - land.z0) // CELL
	if column < 0 or row < 0 or column >= g.columns or row >= g.rows then
		return
	end
	local index = row * g.columns + column
	local draft = g.drafts[index]
	if not draft then
		draft = { forest = {}, lone = {}, ground = {} }
		g.drafts[index] = draft
	end
	position = vector.create(snap(land.x0, position.x), position.y, snap(land.z0, position.z))
	local served = #species.trunks > 0
		and (species.stage == "lone" or Land.roadDistance(land, position.x, position.z) <= Vegetation.SERVER_TRUNKS)
	if served then
		for _, trunk in
			Vegetation.trunks({ species = name, position = position, byte = byte, served = true, edge = false })
		do
			table.insert(g.primitives, trunk)
		end
	end
	local edge = species.stage == "forest" and Land.roadDistance(land, position.x, position.z) < 100
	if edge then
		local closed = true
		for k = 1, 6 do
			local x, z = position.x + 11 * math.cos(k * math.pi / 3), position.z + 11 * math.sin(k * math.pi / 3)
			closed = closed and FOREST[Land.coverAt(land, x, z)] == true
		end
		edge = not closed
	end
	local list = draft[species.stage]
	table.insert(list, Species.NUMBER[name] + (if served then SERVED else 0) + (if edge then EDGE else 0))
	table.insert(list, position.x)
	table.insert(list, position.y)
	table.insert(list, position.z)
	table.insert(list, byte)
end

local function height(g: Garden, x: number, z: number): number
	return Ground.height(g.ground, x, z) - Vegetation.SINK
end

local function waterAt(g: Garden, x: number, z: number): number?
	local ground = g.ground
	local i = math.clamp(math.round((x - ground.x0) / ground.step), 0, ground.nx - 1)
	local j = math.clamp(math.round((z - ground.z0) / ground.step), 0, ground.nz - 1)
	return ground.water[j * ground.nx + i + 1] or nil
end

-- May this plant stand here? Leaves count, not only the foot.
local function fits(g: Garden, species: Species.Species, x: number, z: number, y: number, scale: number): boolean
	local land = g.land
	local radius, top = species.radius * scale, species.height * scale
	local solid = #species.trunks > 0
	local road = Land.roadDistance(land, x, z)
	local forbidden = Land.TAKEN + Land.PLANTED
	if solid then
		forbidden += Land.RUNOUT + Land.PLOT
		if road < math.max(Vegetation.TRUNK_GAP, radius + Vegetation.CROWN_GAP) then
			return false
		end
	elseif road < 5 and Land.roadExact(land, x, z) < radius + 0.1 then
		return false
	end
	local level = waterAt(g, x, z)
	if level and level > Ground.height(g.ground, x, z) - 0.15 and species ~= Species.KINDS.reed then
		return false
	end
	if solid then
		local steep = if #species.trunks > 1 then 0.45 else 1
		for k = 1, 4 do
			local dx, dz = math.cos(k * math.pi / 2), math.sin(k * math.pi / 2)
			-- A whole trunk, not only its middle; not on the edge of a wall
			if
				Land.has(land, x + dx, z + dz, Land.RUNOUT)
				or math.abs(Ground.height(g.ground, x + dx * 0.9, z + dz * 0.9) - y - Vegetation.SINK) > steep
			then
				return false
			end
		end
	end
	if
		Land.has(land, x, z, forbidden)
		or buffer.readf32(land.river, Land.index(land, x, z) * 4) < (if solid then 5 else -1.5)
		or y + top > Land.ceiling(land, x, z)
	then
		return false
	end
	if top > Vegetation.LOW then
		if Land.has(land, x, z, Land.SIGHT) then
			return false
		end
		local around = if solid then Land.SIGHT + Land.TAKEN + Land.WIRE else Land.SIGHT
		for ring = 1, if radius > 2.5 then 2 else 1 do
			for k = 1, 8 do
				local a = k * math.pi / 4
				local r = radius * (if ring == 1 then 1 else 0.5)
				if Land.has(land, x + math.cos(a) * r, z + math.sin(a) * r, around) then
					return false
				end
			end
		end
	end
	return true
end

local function byteAt(x: number, z: number, salt: number): number
	return chance(x * 8 // 1, z * 8 // 1, salt) * 256 // 1
end

-- Plants it if it fits.
local function try(g: Garden, name: string, x: number, z: number, byte: number?): boolean
	local species = Species.KINDS[name]
	x, z = snap(g.land.x0, x), snap(g.land.z0, z)
	local value = byte or byteAt(x, z, 21)
	local scale = Species.look(species, value, x, z)
	local y = height(g, x, z)
	if not fits(g, species, x, z, y, scale) then
		return false
	end
	put(g, name, vector.create(x, y, z), value)
	return true
end

local function tryLone(g: Garden, name: string, x: number, z: number, byte: number?): boolean
	local planted = try(g, name, x, z, byte)
	if planted then
		local r = math.min(Species.KINDS[name].radius, 2.2)
		Land.mark(g.land, Land.PLANTED, x, z, 1, 0, r, r)
	end
	return planted
end

local function forest(g: Garden)
	local land, ground = g.land, g.ground
	local function lattice(pitch: number, wanted: { [number]: boolean }, jitter: number)
		local sizeX, sizeZ = land.nx * Land.STEP, land.nz * Land.STEP
		for j = 0, sizeZ // pitch do
			for i = 0, sizeX // pitch do
				local x = land.x0 + (i + 0.5 + jitter * (chance(i, j, 5) - 0.5) + (j % 2) / 2) * pitch
				local z = land.z0 + (j + 0.5 + jitter * (chance(i, j, 6) - 0.5)) * pitch
				local index = Land.index(land, x, z)
				local cover = buffer.readu8(land.cover, index)
				if not wanted[cover] then
					continue
				end
				local road = buffer.readf32(land.road, index * 4)
				local draw = chance(i, j, 7)
				if road > REACHED and draw < 0.45 then
					continue
				end
				draw = chance(i, j, 8)
				if cover == COVER.cedar then
					try(g, "cedar", x, z)
				elseif cover == COVER.bamboo then
					try(g, "bamboo", x, z)
				elseif cover == COVER.clearing then
					if draw < 0.4 then
						try(g, "young_cedar", x, z)
					end
				else
					local high = Ground.height(ground, x, z) > 150
					local name = if draw < 0.05
						then "wild_cherry"
						elseif draw < (if high then 0.4 else 0.14) then "pine"
						elseif draw < 0.5 and draw > 0.44 then "cedar"
						else "broad"
					-- A smaller neighbour where the big crown does not fit
					if not try(g, name, x, z) and road < 20 then
						try(g, "young_cedar", x, z)
					end
				end
			end
		end
	end
	lattice(CEDAR_PITCH, { [COVER.cedar] = true, [COVER.clearing] = true }, 0.35)
	lattice(MIXED_PITCH, { [COVER.mixed] = true }, 0.8)
	lattice(4.3, { [COVER.bamboo] = true }, 0.7)
end

-- Places around a rectangle, `out` m beyond its sides; the front stays open.
local function around(rect: Plots.Rect, out: number, step: number, visit: (x: number, z: number) -> ())
	local w, d = rect.halfWidth + out, rect.halfDepth + out
	local function at(a: number, b: number)
		visit(rect.x + rect.rx * a - rect.rz * b, rect.z + rect.rz * a + rect.rx * b)
	end
	for a = -w, w, step do
		at(a, d)
	end
	for b = d - step, -d * 0.6, -step do
		at(-w, b)
		at(w, b)
	end
end

local function spots(
	g: Garden,
	name: string,
	x: number,
	z: number,
	reach: number,
	wanted: number,
	gap: number,
	near: number -- m, at most from the pavement
): number
	local found: { vector } = {}
	for k = 1, 700 do
		if #found >= wanted then
			break
		end
		local r = reach * math.sqrt(k / 700)
		local px, pz = x + math.cos(k * 2.39996) * r, z + math.sin(k * 2.39996) * r
		local free = Land.roadDistance(g.land, px, pz) <= near
		for _, p in found do
			free = free and vector.magnitude(p - vector.create(px, 0, pz)) > gap
		end
		if free and tryLone(g, name, px, pz) then
			table.insert(found, vector.create(px, 0, pz))
		end
	end
	return #found
end

local function gardens(g: Garden, plots: { Plots.Plot })
	local land = g.land
	for _, plot in plots do
		local rect = plot.rect
		-- The back edge of plots runs away from the street: +halfDepth in the frame of `around` has to be the rear.
		local rear: Plots.Rect = {
			x = rect.x,
			z = rect.z,
			rx = plot.right.x,
			rz = plot.right.z,
			halfWidth = rect.halfWidth,
			halfDepth = rect.halfDepth,
		}
		local n = plot.index
		if plot.use == "shrine" then
			spots(g, "cherry", plot.front.x, plot.front.z, 34, 4, 8, 40)
			for ring, out in { 3.5, 8.5, 13.5 } do
				around(rear, out, 4.6, function(x, z)
					try(g, "cedar", x + ring % 2, z, 128 + byteAt(x, z, 4) // 2)
				end)
			end
			around(rear, -1.2, 2, function(x, z)
				tryLone(g, "azalea", x, z)
			end)
		elseif plot.use == "station" then
			spots(g, "cherry", plot.front.x, plot.front.z, 110, 6, 9, 20)
		elseif plot.use == "house" or plot.use == "apartment" then
			local hedged = chance(n, 1, 31) < 0.5
			-- Direction of the hedges: along the back or along the sides
			local back = math.atan2(-rect.rz, rect.rx) % math.pi
			around(rear, -0.9, 2.02, function(x, z)
				local a = (x - rect.x) * rect.rx + (z - rect.z) * rect.rz
				local side = math.abs(a) > rect.halfWidth - 1.2
				if hedged then
					local turn = (back + (if side then math.pi / 2 else 0)) % (2 * math.pi)
					try(g, "hedge", x, z, math.round(turn * 128 / math.pi) % 256)
				elseif chance(x // 1, z // 1, 32) < 0.5 then
					tryLone(g, if chance(x // 1, z // 1, 33) < 0.25 then "azalea" else "shrub", x, z)
				end
			end)
			if chance(n, 2, 31) < 0.75 then
				spots(
					g,
					"garden_tree",
					rect.x - plot.facing.x * (rect.halfDepth + 3),
					rect.z - plot.facing.z * (rect.halfDepth + 3),
					9,
					1 + n % 2,
					5,
					60
				)
			end
			if plot.zone == "rural" then
				-- Farmhouses hide from the wind behind a few tall trees.
				local count = 0
				around(rear, 5, 5.2, function(x, z)
					if count < 7 and chance(x // 1, z // 1, 34) < 0.7 and try(g, "cedar", x, z) then
						count += 1
					end
				end)
			end
		end
	end
	-- Cherries on the bank of the river, along the road
	local road = g.net.roadById.riverside
	local row = 0
	if road then
		for s = 20, road.surface.length, 9.5 do
			for _, side in { -1, 1 } do
				local left, right = RoadSurface.widths(road.surface, s)
				local p = RoadSurface.at(road.surface, s, side * ((if side < 0 then left else right) + 5.6))
				local river = buffer.readf32(land.river, Land.index(land, p.x, p.z) * 4)
				if river > 6 and river < 52 and row < 22 and tryLone(g, "cherry", p.x, p.z) then
					row += 1
				end
			end
		end
	end
end

local function fields(g: Garden)
	local land = g.land
	local part = FIELD.x / FIELD_PARTS
	local function free(x0: number, z0: number, x1: number, z1: number): boolean
		for x = x0 - 0.8, x1 + 0.8 + Land.STEP, Land.STEP do
			for z = z0 - 0.8, z1 + 0.8 + Land.STEP, Land.STEP do
				local index = Land.index(land, math.min(x, x1 + 0.8), math.min(z, z1 + 0.8))
				if
					buffer.readu8(land.cover, index) ~= COVER.meadow
					or buffer.readf32(land.road, index * 4) < 3.8
					or buffer.readf32(land.river, index * 4) < 9
					or bit32.btest(buffer.readu8(land.flags, index), Land.TAKEN + Land.PLOT + Land.PLANTED)
				then
					return false
				end
			end
		end
		return true
	end
	local function box(style: string, x: number, top: number, z: number, sx: number, sy: number, sz: number)
		table.insert(
			g.primitives,
			Primitives.newBox("prop", style, vector.create(x, top - sy / 2, z), vector.create(sx, sy, sz))
		)
	end
	local function lay(x0: number, z0: number, x1: number, z1: number, paddy: boolean)
		local low: number, high: number = math.huge, -math.huge
		for i = 0, 12 do
			for j = 0, 6 do
				local y = Ground.height(g.ground, x0 + (x1 - x0) * i / 12, z0 + (z1 - z0) * j / 6)
				low = math.min(low, y)
				high = math.max(high, y)
			end
		end
		if high - low > (if paddy then PADDY_FALL else 1.6) then
			if x1 - x0 > 1.5 * part then -- shorter ones on falling ground
				lay(x0, z0, x0 + part - FIELD.gap, z1, paddy)
				lay(x0 + part, z0, x1, z1, paddy)
			end
			return
		end
		local mx, mz = (x0 + x1) / 2, (z0 + z1) / 2
		for x = x0 + 1, x1 - 1, Land.STEP / 2 do
			for z = z0 + 1, z1 - 1, Land.STEP / 2 do
				buffer.writeu8(land.cover, Land.index(land, x, z), if paddy then COVER.paddy else COVER.field)
			end
		end
		if not paddy then
			local nx, nz = (x1 - x0) // 6.2, (z1 - z0) // 6.2
			for i = 0, nx - 1 do
				for j = 0, nz - 1 do
					local x, z = mx + (i - (nx - 1) / 2) * 6.2, mz + (j - (nz - 1) / 2) * 6.2
					put(g, "beds", vector.create(x, Ground.height(g.ground, x, z), z), 0)
				end
			end
			return
		end
		local level = high + 0.05
		local bottom = low - 0.35
		box("paddy_water", mx, level, mz, x1 - x0 - BANK, 0.2, z1 - z0 - BANK)
		local top = level + 0.16
		for _, side in { -1, 1 } do
			box("field_bank", mx, top, mz + side * (z1 - z0) / 2, x1 - x0 + BANK, top - bottom, BANK)
			box("field_bank", mx + side * (x1 - x0) / 2, top, mz, BANK, top - bottom, z1 - z0 - BANK)
		end
		local nx, nz = (x1 - x0) // 9.5, (z1 - z0) // 9.3
		for i = 0, nx - 1 do
			for j = 0, nz - 1 do
				put(
					g,
					"rice",
					vector.create(mx + (i - (nx - 1) / 2) * (x1 - x0) / nx, level, mz + (j - (nz - 1) / 2) * 9.35),
					0
				)
			end
		end
	end
	local pitchX, pitchZ = FIELD.x + FIELD.gap, 2 * FIELD.z + 2 * FIELD.gap + 3 -- two fields, then a farm track
	for j = 0, land.nz * Land.STEP // pitchZ do
		for i = 0, land.nx * Land.STEP // pitchX do
			-- Neighbouring blocks grow the same thing
			local draw = chance(i // 2, j // 2, 41)
			if draw > 0.86 then
				continue
			end
			local paddy = draw < 0.64
			for half = 0, 1 do
				local x0 = land.x0 + i * pitchX
				local z0 = land.z0 + j * pitchZ + half * (FIELD.z + FIELD.gap)
				local from: number? = nil
				for k = 0, FIELD_PARTS do
					local ok = k < FIELD_PARTS and free(x0 + k * part, z0, x0 + (k + 1) * part, z0 + FIELD.z)
					if ok and not from then
						from = k
					elseif not ok and from then
						lay(x0 + from * part, z0, x0 + k * part, z0 + FIELD.z, paddy)
						from = nil
					end
				end
			end
		end
	end
	-- Kitchen gardens in the gaps between the houses
	for j = 0, land.nz * Land.STEP // 17 do
		for i = 0, land.nx * Land.STEP // 23 do
			local x0, z0 = land.x0 + i * 23 + 6 * chance(i, j, 42), land.z0 + j * 17 + 4 * chance(i, j, 43)
			local plot = Land.near(land, x0 + 6, z0 + 6, 26, Land.PLOT)
			if plot and chance(i, j, 44) < 0.6 and free(x0, z0, x0 + 12.4, z0 + 12.4) then
				lay(x0, z0, x0 + 12.4, z0 + 12.4, false)
			end
		end
	end
end

local function wayside(g: Garden)
	local land, ground = g.land, g.ground
	-- Tufts on the verges. The verge falls 0.4 m per metre until it meets the ground.
	for _, road in g.net.roads do
		local class = road.class
		local open = class.id ~= "main" and class.id ~= "street" and class.id ~= "alley"
		for s = 3, road.surface.length - 3, if open then 2.7 else 5.4 do
			for _, side in { -1, 1 } do
				local left, right = RoadSurface.widths(road.surface, s)
				local edge = if side < 0 then left else right
				local away = 1.9 + 0.9 * chance(s // 1, road.index, 51 + side)
				local p = RoadSurface.at(road.surface, s, side * (edge + away + class.sidewalk))
				p = vector.create(snap(land.x0, p.x), p.y, snap(land.z0, p.z))
				local species = Species.KINDS.grass
				local byte = byteAt(p.x, p.z, 52)
				local foot = height(g, p.x, p.z) + Vegetation.SINK
				if class.sidewalk == 0 and p.y - foot < 1.4 then
					foot = math.max(foot, p.y - 0.4 * away)
				end
				local scale = Species.look(species, byte, p.x, p.z)
				if fits(g, species, p.x, p.z, foot, scale) then
					put(g, "grass", vector.create(p.x, foot, p.z), byte)
				end
			end
		end
	end
	-- Undergrowth where the forest meets the road, tall grass on clearings and meadows, reeds at the water
	local pitch = 3
	for j = 0, land.nz * Land.STEP // pitch do
		for i = 0, land.nx * Land.STEP // pitch do
			local x = land.x0 + (i + chance(i, j, 53)) * pitch
			local z = land.z0 + (j + chance(i, j, 54)) * pitch
			local index = Land.index(land, x, z)
			local river = buffer.readf32(land.river, index * 4)
			local draw = chance(i, j, 55)
			if river < 6 then
				if river > -1.8 and math.noise(x / 28, 2.7, z / 28) > -0.18 and draw < 0.85 then
					try(g, "reed", x, z)
				end
				continue
			end
			local road = buffer.readf32(land.road, index * 4)
			local cover = buffer.readu8(land.cover, index)
			if road > 60 then
				continue
			end
			if cover == COVER.mixed or cover == COVER.cedar or cover == COVER.bamboo then
				if road < 15 and draw < 0.62 - road * 0.025 then
					if not try(g, if draw < 0.07 then "shrub" else "sasa", x, z) then
						try(g, "grass", x, z)
					end
				end
			elseif cover == COVER.clearing then
				if draw < 0.3 then
					try(g, "susuki", x, z)
				end
			elseif cover == COVER.lawn then
				if road < 12 and draw < 0.25 then
					try(g, "grass", x, z)
				end
			elseif cover == COVER.meadow and road < 45 and draw < 0.16 then
				if draw > 0.05 or not try(g, "susuki", x, z) then
					try(g, "grass", x, z)
				end
			end
		end
	end
	-- Single trees on open ground
	for j = 0, land.nz * Land.STEP // 21 do
		for i = 0, land.nx * Land.STEP // 21 do
			local x = land.x0 + (i + chance(i, j, 61)) * 21
			local z = land.z0 + (j + chance(i, j, 62)) * 21
			if
				Land.coverAt(land, x, z) == COVER.meadow
				and chance(i, j, 63) < (if Land.near(land, x, z, 30, Land.PLOT) then 0.85 else 0.3)
			then
				local river = buffer.readf32(land.river, Land.index(land, x, z) * 4)
				tryLone(g, if river < 60 and Ground.height(ground, x, z) < 12 then "broad" else "garden_tree", x, z)
			end
		end
	end
end

-- Forest seen from afar: one box where a whole square is forest, smaller ones along roads and edges.
local function massesOf(g: Garden, trees: { number }, x0: number, z0: number): { Mass }
	local land, ground = g.land, g.ground
	local result: { Mass } = {}
	local function cut(list: { number }, ax: number, az: number, size: number)
		local lowX: number, highX: number, lowZ: number, highZ: number = math.huge, -math.huge, math.huge, -math.huge
		local tops, cedars, count = 0, 0, #list
		if count == 0 then
			return
		end
		for _, at in list do
			local species = Species.KINDS[Species.NAMES[trees[at] % EDGE]]
			local x, z = trees[at + 1], trees[at + 3]
			local scale = Species.look(species, trees[at + 4], x, z)
			local r = species.radius * scale * 0.85
			lowX = math.min(lowX, x - r)
			highX = math.max(highX, x + r)
			lowZ = math.min(lowZ, z - r)
			highZ = math.max(highZ, z + r)
			tops += species.height * scale
			cedars += if species.mesh == "cedar" then 1 else 0
		end
		local function covers(margin: number): boolean -- something that has to stay visible?
			for x = lowX - margin, highX + margin, Land.STEP do
				for z = lowZ - margin, highZ + margin, Land.STEP do
					if
						Land.roadDistance(land, x, z) <= 0
						or Land.has(land, x, z, Land.TAKEN)
						or buffer.readf32(land.river, Land.index(land, x, z) * 4) < WATER
					then
						return true
					end
				end
			end
			return false
		end
		if math.min(highX - lowX, highZ - lowZ) >= SMALL and not covers(OVERLAP) then
			lowX -= OVERLAP
			highX += OVERLAP
			lowZ -= OVERLAP
			highZ += OVERLAP
		end
		local sx, sz = highX - lowX, highZ - lowZ
		local function split()
			local half = size / 2
			for _, quarter in { { ax, az }, { ax + half, az }, { ax, az + half }, { ax + half, az + half } } do
				local inner: { number } = {}
				for _, at in list do
					local x, z = trees[at + 1], trees[at + 3]
					if x >= quarter[1] and x < quarter[1] + half and z >= quarter[2] and z < quarter[2] + half then
						table.insert(inner, at)
					end
				end
				cut(inner, quarter[1], quarter[2], half)
			end
		end
		local blocked = covers(0)
		if size > 9 and (blocked or count * 30 < 0.22 * sx * sz) then
			split()
			return
		elseif blocked then
			return
		end
		local mx, mz = (lowX + highX) / 2, (lowZ + highZ) / 2
		local function h(x: number, z: number): number
			return Ground.height(ground, x, z)
		end
		local gx = (h(highX, mz) - h(lowX, mz)) / sx
		local gz = (h(mx, highZ) - h(mx, lowZ)) / sz
		local conifer = cedars * 2 > count
		local mesh = if math.min(sx, sz) < SMALL
			then (if conifer then "far_spires" else "far_clump")
			else (if conifer then "far_cedar" else "far_broad")
		local up = vector.normalize(vector.create(-gx, 1, -gz))
		local scale = vector.create(math.min(sx, 63), math.min(tops / count, 25), math.min(sz, 63))
		local foot = vector.create(mx, h(mx, mz), mz)
		-- Ground is not a plane: down until no part of the lower edge is in the air
		local right, back = Vegetation.axes(up)
		local gap = -math.huge
		for _, p in RIMS[mesh] do
			local q = foot + right * (p.x * scale.x) + up * (p.y * scale.y) + back * (p.z * scale.z)
			gap = math.max(gap, q.y - h(q.x, q.z))
		end
		local tints = Species.KINDS[if conifer then "cedar" else "broad"].tints
		if gap > SUNK * scale.y and size > 9 then
			split() -- the ground bends too much below it
			return
		end
		-- On a slope the tops lean out of the rectangle.
		for _, p in Shapes.MESHES[mesh].positions do
			local q = foot + right * (p.x * scale.x) + up * (p.y * scale.y) + back * (p.z * scale.z)
			if
				Land.roadDistance(land, q.x, q.z) < Land.STEP
				or buffer.readf32(land.river, Land.index(land, q.x, q.z) * 4) < ROUNDED
			then
				if size > 9 then
					split()
				end
				return
			end
		end
		table.insert(result, {
			mesh = mesh,
			position = foot - vector.create(0, math.max(gap + BURIED, 0), 0),
			up = up,
			size = scale,
			tint = tints[byteAt(mx, mz, 9) % #tints + 1],
		})
	end
	local all: { number } = {}
	for at = 1, #trees, 5 do
		-- Saplings do not make a forest.
		if trees[at] % EDGE ~= Species.NUMBER.young_cedar then
			table.insert(all, at)
		end
	end
	cut(all, x0, z0, CELL)
	return result
end

-- Only now: everything above asks what kind of forest it is in.
local function canopy(land: Land.Land)
	for index = 0, buffer.len(land.cover) - 1 do
		local road = buffer.readf32(land.road, index * 4)
		if road > NEEDLES and FOREST[buffer.readu8(land.cover, index)] then
			buffer.writeu8(land.cover, index, if road > CANOPY then COVER.canopy else COVER.mixed)
		end
	end
end

local STAGES = { "forest", "lone", "ground" }

local function pack(g: Garden, index: number, draft: Draft): buffer
	local land = g.land
	local x0 = land.x0 + (index % g.columns) * CELL
	local z0 = land.z0 + (index // g.columns) * CELL
	local masses = massesOf(g, draft.forest, x0, z0)
	local low: number, high: number, count = math.huge, -math.huge, 0
	for _, stage in STAGES do
		local list = draft[stage]
		count += #list // 5
		for at = 1, #list, 5 do
			low = math.min(low, list[at + 2])
			high = math.max(high, list[at + 2])
		end
	end
	for _, mass in masses do
		low = math.min(low, mass.position.y)
		high = math.max(high, mass.position.y)
	end
	local step = math.max(high - low, 0.01) / 255
	local data = buffer.create(HEADER + count * PLANT_BYTES + #masses * MASS_BYTES)
	buffer.writef32(data, 0, low)
	buffer.writef32(data, 4, step)
	local at = HEADER
	for i, stage in STAGES do
		local list = draft[stage]
		buffer.writeu16(data, 6 + 2 * i, #list // 5)
		for k = 1, #list, 5 do
			buffer.writeu8(data, at, list[k])
			buffer.writeu8(data, at + 1, math.clamp((list[k + 1] - x0) / CELL * 256 // 1, 0, 255))
			buffer.writeu8(data, at + 2, math.clamp((list[k + 3] - z0) / CELL * 256 // 1, 0, 255))
			buffer.writeu8(data, at + 3, math.round((list[k + 2] - low) / step))
			buffer.writeu8(data, at + 4, list[k + 4])
			at += PLANT_BYTES
		end
	end
	buffer.writeu16(data, 14, #masses)
	for _, mass in masses do
		-- A box may reach out of its square: 0.25 m from -14 m on
		buffer.writeu8(data, at, math.clamp(math.round((mass.position.x - x0 + 14) * 4), 0, 255))
		buffer.writeu8(data, at + 1, math.clamp(math.round((mass.position.z - z0 + 14) * 4), 0, 255))
		buffer.writeu8(data, at + 2, math.round((mass.position.y - low) / step))
		buffer.writeu8(data, at + 3, math.round(mass.size.x * 4))
		buffer.writeu8(data, at + 4, math.round(mass.size.y * 10))
		buffer.writeu8(data, at + 5, math.round(mass.size.z * 4))
		buffer.writei8(data, at + 6, math.round(mass.up.x * 127))
		buffer.writei8(data, at + 7, math.round(mass.up.z * 127))
		buffer.writeu8(data, at + 8, table.find(MASSES, mass.mesh) :: number)
		for c = 1, 3 do
			buffer.writeu8(data, at + 8 + c, mass.tint[c])
		end
		at += MASS_BYTES
	end
	return data
end

function Vegetation.decode(planting: Planting, index: number): Cell?
	local data = planting.cells[index]
	if not data then
		return nil
	end
	local x0 = planting.x0 + (index % planting.columns) * CELL
	local z0 = planting.z0 + (index // planting.columns) * CELL
	local low, step = buffer.readf32(data, 0), buffer.readf32(data, 4)
	local at = HEADER
	local function plants(count: number): { Plant }
		local list: { Plant } = table.create(count) :: any
		for i = 1, count do
			local kind = buffer.readu8(data, at)
			list[i] = {
				species = Species.NAMES[kind % EDGE],
				position = vector.create(
					x0 + (buffer.readu8(data, at + 1) + 0.5) * CELL / 256,
					low + buffer.readu8(data, at + 3) * step,
					z0 + (buffer.readu8(data, at + 2) + 0.5) * CELL / 256
				),
				byte = buffer.readu8(data, at + 4),
				served = kind >= SERVED,
				edge = bit32.btest(kind, EDGE),
			}
			at += PLANT_BYTES
		end
		return list
	end
	local cell: Cell = {
		forest = plants(buffer.readu16(data, 8)),
		lone = plants(buffer.readu16(data, 10)),
		ground = plants(buffer.readu16(data, 12)),
		masses = {},
	}
	for i = 1, buffer.readu16(data, 14) do
		local ux, uz = buffer.readi8(data, at + 6) / 127, buffer.readi8(data, at + 7) / 127
		cell.masses[i] = {
			mesh = MASSES[buffer.readu8(data, at + 8)],
			position = vector.create(
				x0 + buffer.readu8(data, at) / 4 - 14,
				low + buffer.readu8(data, at + 2) * step,
				z0 + buffer.readu8(data, at + 1) / 4 - 14
			),
			up = vector.create(ux, math.sqrt(math.max(1 - ux * ux - uz * uz, 0.01)), uz),
			size = vector.create(
				buffer.readu8(data, at + 3) / 4,
				buffer.readu8(data, at + 4) / 10,
				buffer.readu8(data, at + 5) / 4
			),
			tint = { buffer.readu8(data, at + 9), buffer.readu8(data, at + 10), buffer.readu8(data, at + 11) },
		}
		at += MASS_BYTES
	end
	return cell
end

-- Pieces of forest too small to matter from far away
function Vegetation.isBit(mass: Mass): boolean
	return math.min(mass.size.x, mass.size.z) < SMALL
end

local STREAMED = 287 -- m, StreamingTargetRadius in default.project.json

-- What a device shows around a camera, for the budget: parts and triangles (12 for a trunk)
function Vegetation.shown(planting: Planting, x: number, z: number, ranges: Ranges): (number, number)
	local parts, triangles = 0, 0
	local function add(mesh: string)
		parts += 1
		triangles += Shapes.triangles(mesh)
	end
	for index in planting.cells do
		local cx = planting.x0 + (index % planting.columns + 0.5) * CELL
		local cz = planting.z0 + (index // planting.columns + 0.5) * CELL
		local dx, dz = math.max(math.abs(cx - x) - CELL / 2, 0), math.max(math.abs(cz - z) - CELL / 2, 0)
		local distance = math.sqrt(dx * dx + dz * dz)
		local cell = if distance < ranges.masses then Vegetation.decode(planting, index) else nil
		if not cell then
			continue
		end
		local stages: { [string]: { Plant } } = { forest = cell.forest, lone = cell.lone, ground = cell.ground }
		for stage, list in stages do
			for i, plant in list do
				local species = Species.KINDS[plant.species]
				if distance < (ranges :: any)[stage] and (stage ~= "ground" or i % ranges.thin == 0) then
					add(Species.meshOf(species, plant.byte))
				end
				-- Trunks of the server are there up to the streaming radius, but hidden where the forest has no crowns.
				local solid = #species.trunks
				local seen = if stage == "lone"
					then ranges.lone
					elseif plant.served then ranges.forest + CELL
					elseif plant.edge then ranges.forest
					else ranges.ground
				if solid > 0 and distance < math.max(seen, if plant.served then STREAMED else 0) then
					parts += solid
					triangles += if distance < seen then 12 * solid else 0
				end
			end
		end
		if distance >= ranges.forest then
			for _, mass in cell.masses do
				if not Vegetation.isBit(mass) or distance < ranges.bits then
					add(mass.mesh)
				end
			end
		end
	end
	return parts, triangles
end

-- One block for the way to the devices, and back
function Vegetation.write(planting: Planting): buffer
	local count = planting.columns * planting.rows
	local size = 12 + count * 2
	for _, data in planting.cells do
		size += buffer.len(data)
	end
	local out = buffer.create(size)
	buffer.writef32(out, 0, planting.x0)
	buffer.writef32(out, 4, planting.z0)
	buffer.writeu16(out, 8, planting.columns)
	buffer.writeu16(out, 10, planting.rows)
	local at = 12 + count * 2
	for index = 0, count - 1 do
		local data = planting.cells[index]
		if data then
			buffer.writeu16(out, 12 + index * 2, buffer.len(data))
			buffer.copy(out, at, data)
			at += buffer.len(data)
		end
	end
	return out
end

-- Base64, because a StringValue holds text
function Vegetation.text(data: buffer): string
	local letters: { number } =
		{ string.byte("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", 1, 64) }
	local size = buffer.len(data)
	local out = buffer.create((size + 2) // 3 * 4)
	local at = 0
	for i = 0, size - 1, 3 do
		local b1 = buffer.readu8(data, i)
		local b2 = if i + 1 < size then buffer.readu8(data, i + 1) else 0
		local b3 = if i + 2 < size then buffer.readu8(data, i + 2) else 0
		local bits = b1 * 65536 + b2 * 256 + b3
		buffer.writeu8(out, at, letters[bits // 262144 + 1])
		buffer.writeu8(out, at + 1, letters[bits // 4096 % 64 + 1])
		buffer.writeu8(out, at + 2, if i + 1 < size then letters[bits // 64 % 64 + 1] else 61)
		buffer.writeu8(out, at + 3, if i + 2 < size then letters[bits % 64 + 1] else 61)
		at += 4
	end
	return buffer.tostring(out)
end

function Vegetation.read(data: buffer): Planting
	local columns, rows = buffer.readu16(data, 8), buffer.readu16(data, 10)
	local cells: { [number]: buffer } = {}
	local at = 12 + columns * rows * 2
	for index = 0, columns * rows - 1 do
		local size = buffer.readu16(data, 12 + index * 2)
		if size > 0 then
			local cell = buffer.create(size)
			buffer.copy(cell, 0, data, at, size)
			cells[index] = cell
			at += size
		end
	end
	return {
		x0 = buffer.readf32(data, 0),
		z0 = buffer.readf32(data, 4),
		columns = columns,
		rows = rows,
		cells = cells,
	}
end

function Vegetation.generate(
	net: RoadTypes.Network,
	ground: Ground.Ground,
	primitives: { Primitives.Primitive },
	plots: { Plots.Plot }
): Result
	local land = Land.build(net, ground, primitives, plots)
	local g: Garden = {
		net = net,
		ground = ground,
		land = land,
		drafts = {},
		primitives = {},
		columns = math.ceil(land.nx * Land.STEP / CELL),
		rows = math.ceil(land.nz * Land.STEP / CELL),
	}
	gardens(g, plots)
	fields(g)
	forest(g)
	wayside(g)
	canopy(land)
	local cells: { [number]: buffer } = {}
	for index, draft in g.drafts do
		cells[index] = pack(g, index, draft)
	end
	return {
		planting = { x0 = land.x0, z0 = land.z0, columns = g.columns, rows = g.rows, cells = cells },
		primitives = g.primitives,
		cover = { x0 = land.x0, z0 = land.z0, step = Land.STEP, nx = land.nx, kinds = land.cover },
		land = land,
	}
end

return table.freeze(Vegetation)
