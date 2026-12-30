--!strict
--[[
	Meshes of the plants, computed (pure, metres). One mesh has one colour, so every plant of a kind shares its mesh and the
	engine can draw all of them at once. Origin: the foot of the plant on the ground, y up.
	Trunks are not part of the meshes: they are cylinders, because what looks solid has to be solid (Species.trunks).
]]
export type Shape = {
	positions: { vector }, -- three per triangle
	normals: { vector },
	low: vector,
	high: vector,
}
type Builder = { positions: { vector }, normals: { vector } }

local Shapes = {}

local Y = vector.create(0, 1, 0)

local function chance(i: number, salt: number): number
	return (math.sin(i * 12.9898 + salt * 78.233) * 43758.5453) % 1
end

-- `out`: the side that is seen. `soft` bends the normals away from there, which rounds the light on few faces.
local function triangle(b: Builder, p: vector, q: vector, r: vector, center: vector, soft: number)
	local normal = vector.normalize(vector.cross(q - p, r - p))
	if vector.dot(normal, (p + q + r) / 3 - center) < 0 then
		normal = -normal
		q, r = r, q
	end
	for _, point in { p, q, r } do
		local round = point - center
		table.insert(b.positions, point)
		local bent = normal * (1 - soft) + vector.normalize(round + Y * 1e-3) * soft
		table.insert(b.normals, vector.normalize(bent))
	end
end

-- Leaves of grass: one triangle per side, both lit from above
local function blade(b: Builder, p: vector, q: vector, tip: vector)
	local lean = vector.normalize(Y + (tip - (p + q) / 2) * 0.3)
	for _, point in { p, q, tip, q, p, tip } do
		table.insert(b.positions, point)
		table.insert(b.normals, lean)
	end
end

local function finish(b: Builder): Shape
	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, p in b.positions do
		low, high = vector.min(low, p), vector.max(high, p)
	end
	return { positions = b.positions, normals = b.normals, low = low, high = high }
end

local function new(): Builder
	return { positions = {}, normals = {} }
end

-- A crown around a stem: rings { height, radius } from below, closed at both ends, uneven like clumps of needles
local function spire(b: Builder, sides: number, rings: { { number } }, top: number, salt: number)
	local points: { { vector } } = {}
	for i, ring in rings do
		points[i] = {}
		for k = 1, sides do
			local a = (k + i / 2) * 2 * math.pi / sides
			local r = ring[2] * (0.74 + 0.52 * chance(k + i * 7, salt))
			points[i][k] =
				vector.create(math.cos(a) * r, ring[1] + 1.1 * (chance(k + i * 7, salt + 1) - 0.5), math.sin(a) * r)
		end
	end
	local function axis(y: number): vector
		return vector.create(0, y, 0)
	end
	for k = 1, sides do
		local n = k % sides + 1
		triangle(b, points[1][k], points[1][n], axis(rings[1][1] + 0.5), axis(top), 0)
		for i = 1, #rings - 1 do
			local lower, upper = points[i], points[i + 1]
			local center = axis((rings[i][1] + rings[i + 1][1]) / 2)
			triangle(b, lower[k], lower[n], upper[k], center, 0.4)
			triangle(b, lower[n], upper[n], upper[k], center, 0.4)
		end
		triangle(b, points[#rings][k], points[#rings][n], axis(top), axis(rings[#rings][1]), 0.4)
	end
end

local GOLDEN = (1 + math.sqrt(5)) / 2
local ICO: { vector } = {}
for _, a in { -1, 1 } do
	for _, c in { -GOLDEN, GOLDEN } do
		table.insert(ICO, vector.normalize(vector.create(0, a, c)))
		table.insert(ICO, vector.normalize(vector.create(a, c, 0)))
		table.insert(ICO, vector.normalize(vector.create(c, 0, a)))
	end
end
local ICO_FACES: { { number } } = {}
for i = 1, 12 do
	for j = i + 1, 12 do
		for k = j + 1, 12 do
			local edge = vector.magnitude(ICO[i] - ICO[j])
			if
				edge < 1.1
				and math.abs(vector.magnitude(ICO[j] - ICO[k]) - edge) < 1e-3
				and math.abs(vector.magnitude(ICO[i] - ICO[k]) - edge) < 1e-3
			then
				table.insert(ICO_FACES, { i, j, k })
			end
		end
	end
end

-- An uneven ball of leaves
local function lump(b: Builder, center: vector, half: vector, salt: number, soft: number?)
	local points: { vector } = {}
	for i, p in ICO do
		points[i] = center + p * half * (0.84 + 0.32 * chance(i, salt))
	end
	for _, face in ICO_FACES do
		triangle(b, points[face[1]], points[face[2]], points[face[3]], center, soft or 0.45)
	end
end

local function v(x: number, y: number, z: number): vector
	return vector.create(x, y, z)
end

-- Japanese cedar: a narrow dark spire on a long bare stem
local function cedar(): Shape
	local b = new()
	spire(b, 5, { { 5, 1.4 }, { 6.3, 2.35 }, { 9.1, 1.5 }, { 10, 2.05 }, { 12.8, 1.05 }, { 13.6, 1.5 } }, 17.4, 3)
	return finish(b)
end

-- An older one: crown begins higher, slimmer, gaps between the tiers, the top is blunt
local function cedarB(): Shape
	local b = new()
	spire(b, 5, { { 6.6, 1.2 }, { 7.6, 1.85 }, { 10.2, 0.95 }, { 11.3, 1.9 }, { 13.7, 0.9 }, { 14.7, 1.15 } }, 16.3, 31)
	return finish(b)
end

-- Oak, beech, maple: a wide crown of several lumps
local function broad(): Shape
	local b = new()
	lump(b, v(0.3, 7.6, 0.1), v(3.2, 2.9, 3.1), 1)
	lump(b, v(-1.8, 5.6, 1.1), v(2.4, 2, 2.3), 2)
	lump(b, v(1.7, 5.3, -1.2), v(2.5, 1.9, 2.4), 5)
	return finish(b)
end

-- Red pine: flat pads at different heights
local function pine(): Shape
	local b = new()
	lump(b, v(0.2, 9.6, 0), v(2, 0.95, 1.9), 3, 0.3)
	lump(b, v(-1.5, 7.7, 0.7), v(2, 0.8, 1.6), 4, 0.3)
	lump(b, v(1.5, 6.4, -0.6), v(2.1, 0.8, 1.7), 6, 0.3)
	return finish(b)
end

-- Cherry: low, wide, flat on top
local function cherry(): Shape
	local b = new()
	lump(b, v(0, 5.3, 0), v(2.7, 1.5, 2.6), 7)
	lump(b, v(-2.1, 4.4, 0.8), v(2, 1.2, 1.9), 8)
	lump(b, v(1.7, 4.3, 1.5), v(2.1, 1.2, 1.9), 9)
	lump(b, v(0.8, 4.5, -2), v(2.1, 1.2, 1.8), 11)
	return finish(b)
end

-- Where the culms of a clump stand and where they lean to
export type Culm = { foot: vector, tip: vector }
local CULMS: { Culm } = {
	{ foot = v(-0.9, 0, 0.1), tip = v(-1.9, 9.6, 0.2) },
	{ foot = v(0.8, 0, -0.7), tip = v(1.6, 10.8, -1.1) },
	{ foot = v(0.5, 0, 0.9), tip = v(0.7, 10, 1.7) },
}

-- The other clump: one tall culm that bends far over, two young ones
local OTHER_CULMS: { Culm } = {
	{ foot = v(0.2, 0, -0.3), tip = v(1.9, 9.9, 0.5) },
	{ foot = v(-0.8, 0, 0.6), tip = v(-1.7, 7.9, 1.3) },
	{ foot = v(-0.3, 0, -1), tip = v(-0.9, 8.7, -1.9) },
}

Shapes.CULMS = CULMS
Shapes.OTHER_CULMS = OTHER_CULMS

-- Bamboo: sprays that hang around thin culms, the top nods
local function bamboo(list: { Culm }, sprays: { { number } }, first: number): Shape
	local b = new()
	for i, culm in list do
		local way = culm.tip - culm.foot
		local out = vector.normalize(v(way.x, 0, way.z))
		-- { hangs down to, starts at, ends at (shares of the culm), radius }
		for level, spray in sprays do
			local salt = i * 3 + level + first
			local under, tip = culm.foot + way * spray[2], culm.foot + way * spray[3]
			if level == 2 then
				tip += out * 1.5 - Y * 0.2
			end
			local ring: { vector } = {}
			for k = 1, 6 do -- long sprays hang low, short ones between them
				local long = k % 2 == 0
				local angle = (k + salt * 0.37) * math.pi / 3
				local r = spray[4] * (if long then 0.95 else 0.4) * (0.8 + 0.4 * chance(k, salt))
				ring[k] = culm.foot
					+ way * (spray[1] + (if long then 0 else 0.1) + 0.06 * chance(k, salt + 9))
					+ out * (level * 0.35)
					+ v(math.cos(angle) * r, 0, math.sin(angle) * r)
			end
			for k, p in ring do
				local q = ring[k % 6 + 1]
				triangle(b, p, q, tip, under, 0.3)
				triangle(b, p, q, under, tip, 0)
			end
		end
	end
	return finish(b)
end

local function shrub(): Shape
	local b = new()
	lump(b, v(0, 0.42, 0), v(0.62, 0.52, 0.6), 12)
	return finish(b)
end

-- 2 m of clipped hedge along x
local function hedge(): Shape
	local b = new()
	local center = v(0, 0.6, 0)
	local function ring(x: number, salt: number): { vector }
		local d = 0.36 + 0.05 * chance(salt, 1)
		local h = 1.2 + 0.08 * chance(salt, 2)
		return { v(x, -0.3, -d), v(x, h * 0.92, -d), v(x, h, 0), v(x, h * 0.92, d), v(x, -0.3, d) }
	end
	local rings = { ring(-1.02, 1), ring(0, 2), ring(1.02, 3) }
	for i = 1, 2 do
		for k = 1, 4 do
			local p, q, r, s = rings[i][k], rings[i + 1][k], rings[i][k + 1], rings[i + 1][k + 1]
			triangle(b, p, q, r, center, 0.2)
			triangle(b, q, s, r, center, 0.2)
		end
	end
	for _, i in { 1, 3 } do
		for k = 1, 4 do
			triangle(b, rings[i][k], rings[i][k + 1], v(rings[i][1].x, 0.3, 0), center, 0)
		end
	end
	return finish(b)
end

local function blades(
	count: number,
	halfX: number,
	halfZ: number,
	low: number,
	high: number,
	wide: number,
	lean: number,
	salt: number
): Shape
	local b = new()
	for i = 1, count do
		local x = halfX * ((i - 0.5) / count * 2 - 1) + 0.25 * (chance(i, salt) - 0.5)
		local z = halfZ * (chance(i, salt + 1) * 2 - 1)
		local turn = chance(i, salt + 2) * math.pi
		local side = v(math.cos(turn), 0, math.sin(turn)) * (wide / 2)
		local h = low + (high - low) * chance(i, salt + 3)
		local tip = v(x + lean * (chance(i, salt + 4) - 0.5) * 2, h, z + lean * (chance(i, salt + 5) - 0.5) * 2)
		blade(b, v(x, -0.25, z) - side, v(x, -0.25, z) + side, tip)
	end
	return finish(b)
end

-- Broad leaves close to the ground: dwarf bamboo and ferns at the edge of a forest, stars that cover each other
local function sasa(): Shape
	local b = new()
	local hearts = { v(-0.45, 0.62, -0.25), v(0.5, 0.5, 0.05), v(-0.1, 0.42, 0.55) }
	for i, heart in hearts do
		local points: { vector } = {}
		for k = 1, 10 do
			local a = (k + i * 0.4) * math.pi / 5
			local long = k % 2 == 0
			local r = (if long then 0.88 else 0.42) * (0.85 + 0.3 * chance(k, i))
			points[k] = vector.create(
				heart.x + math.cos(a) * r,
				if long then 0.05 + 0.2 * chance(k, i + 4) else heart.y * 0.8,
				heart.z + math.sin(a) * r
			)
		end
		for k, p in points do
			triangle(b, p, points[k % 10 + 1], heart, heart - Y * 0.8, 0.4)
		end
	end
	return finish(b)
end

Shapes.PATCH = 9.4 -- m, square of rice seedlings
Shapes.BEDS = 6 -- m, square of vegetable beds

local function rice(): Shape
	local b = new()
	local rows, tufts = 9, 9
	for i = 1, rows do
		for k = 1, tufts do
			local n = i * 20 + k
			local x = Shapes.PATCH * ((k - 0.5) / tufts - 0.5) + 0.25 * (chance(n, 1) - 0.5)
			local z = Shapes.PATCH * ((i - 0.5) / rows - 0.5)
			local h = 0.24 + 0.1 * chance(n, 2)
			blade(b, v(x - 0.3, -0.02, z), v(x + 0.3, -0.02, z), v(x + 0.12 * (chance(n, 3) - 0.5), h, z + 0.05))
		end
	end
	return finish(b)
end

local function beds(): Shape
	local b = new()
	local rows, parts, half = 5, 4, Shapes.BEDS / 2
	for i = 1, rows do
		local z = Shapes.BEDS * ((i - 0.5) / rows - 0.5)
		local function ring(k: number): { vector }
			local x = Shapes.BEDS * k / parts - half
			local n = i * 9 + k
			local h, w = 0.3 + 0.2 * chance(n, 1), 0.34 + 0.12 * chance(n, 2)
			return { v(x, -0.15, z - w), v(x, h, z + 0.12 * (chance(n, 3) - 0.5)), v(x, -0.15, z + w) }
		end
		for k = 1, parts do
			local l, r = ring(k - 1), ring(k)
			local center = v((l[1].x + r[1].x) / 2, -0.4, z)
			for side = 1, 2 do
				triangle(b, l[side], r[side], l[side + 1], center, 0.3)
				triangle(b, r[side], r[side + 1], l[side + 1], center, 0.3)
			end
		end
	end
	return finish(b)
end

--[[
	A piece of forest from far away, scaled to its box: x and z from -0.5 to 0.5, the tops at 1. Whole squares overlap,
	so that their edges disappear below the neighbour.
]]
local function farBroad(): Shape
	local b = new()
	local n = 5
	local function at(i: number, j: number): vector
		local edge = i == 0 or j == 0 or i == n or j == n
		local h = if edge then 0.05 else 0.55 + 0.45 * chance(i * 7 + j, 3)
		local shift = if edge then 0 else 0.6 / n
		return v(
			i / n - 0.5 + shift * (chance(i * 9 + j, 5) - 0.5),
			h,
			j / n - 0.5 + shift * (chance(i * 9 + j, 6) - 0.5)
		)
	end
	local below = v(0, -1, 0)
	for i = 0, n - 1 do
		for j = 0, n - 1 do
			local p, q, r, s = at(i, j), at(i + 1, j), at(i, j + 1), at(i + 1, j + 1)
			if (i + j) % 2 == 0 then
				triangle(b, p, q, r, below, 0.15)
				triangle(b, q, s, r, below, 0.15)
			else
				triangle(b, p, q, s, below, 0.15)
				triangle(b, p, s, r, below, 0.15)
			end
		end
	end
	return finish(b)
end

local function farCedar(): Shape
	local b = new()
	for i = 0, 2 do
		for j = 0, 2 do
			local n = i * 3 + j
			local x = (i + 0.5) / 3 - 0.5 + 0.1 * (chance(n, 1) - 0.5)
			local z = (j + 0.5) / 3 - 0.5 + 0.1 * (chance(n, 2) - 0.5)
			local top = v(x, 0.8 + 0.2 * chance(n, 3), z)
			local r = 0.3
			for k = 0, 3 do
				local a, c = (k + 0.25) * math.pi / 2, (k + 1.25) * math.pi / 2
				triangle(
					b,
					v(x + math.cos(a) * r, -0.2, z + math.sin(a) * r),
					v(x + math.cos(c) * r, -0.2, z + math.sin(c) * r),
					top,
					v(x, -0.3, z),
					0.2
				)
			end
		end
	end
	return finish(b)
end

-- The same for a few trees at the edge of a forest or beside a road: round, not a box
local function farClump(): Shape
	local b = new()
	lump(b, v(-0.12, 0.42, -0.1), v(0.4, 0.55, 0.4), 14, 0.3)
	lump(b, v(0.16, 0.3, 0.14), v(0.36, 0.5, 0.36), 15, 0.3)
	return finish(b)
end

local function farSpires(): Shape
	local b = new()
	for i, at in { v(-0.2, 1, -0.16), v(0.22, 0.86, -0.08), v(0, 0.93, 0.24) } do
		for k = 0, 3 do
			local a, c = (k + i * 0.3) * math.pi / 2, (k + 1 + i * 0.3) * math.pi / 2
			local center = v(at.x, 0, at.z)
			triangle(
				b,
				center + v(math.cos(a), 0, math.sin(a)) * 0.29,
				center + v(math.cos(c), 0, math.sin(c)) * 0.29,
				at,
				center,
				0.2
			)
		end
	end
	return finish(b)
end

Shapes.MESHES = {
	cedar = cedar(),
	cedar_b = cedarB(),
	broad = broad(),
	pine = pine(),
	cherry = cherry(),
	bamboo = bamboo(CULMS, { { 0.4, 0.5, 0.84, 1.35 }, { 0.64, 0.72, 1, 1.1 } }, 0),
	bamboo_b = bamboo(OTHER_CULMS, { { 0.45, 0.62, 0.8, 1.5 }, { 0.6, 0.8, 0.97, 1.35 } }, 40),
	shrub = shrub(),
	hedge = hedge(),
	grass = blades(22, 1.35, 0.45, 0.16, 0.42, 0.13, 0.16, 1),
	reed = blades(24, 1.2, 0.9, 1.2, 2.2, 0.17, 0.35, 2),
	sasa = sasa(),
	rice = rice(),
	beds = beds(),
	far_broad = farBroad(),
	far_cedar = farCedar(),
	far_clump = farClump(),
	far_spires = farSpires(),
} :: { [string]: Shape }

-- Corners of the lower edge: those no other corner lies below, seen from above within a tenth of the mesh
function Shapes.rim(name: string): { vector }
	local result: { vector } = {}
	local shape = Shapes.MESHES[name]
	for _, p in shape.positions do
		local lowest = p.y < 0.16 * shape.high.y
		for _, q in shape.positions do
			lowest = lowest and not (q.y < p.y - 1e-6 and (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 < 0.01)
		end
		if lowest and not table.find(result, p) then
			table.insert(result, p)
		end
	end
	return result
end

function Shapes.triangles(name: string): number
	return #Shapes.MESHES[name].positions // 3
end

return table.freeze(Shapes)
