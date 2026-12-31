--!strict
--[[
	Writes the first district (terrain, roads, town and plants) as text for render_scene.py:
	  t nx nz step x0 z0 | heights ...          terrain
	  k one number per point of the terrain      1 grass 2 lawn 3 forest 4 earth 5 mud 6 shingle 7 rock 8 bed 9 crowns from afar
	  s name r g b                               style, followed by its boxes and wedges
	  b px py pz  rx ry rz  ux uy uz  bx by bz  sx sy sz   (b = box, w = wedge, c = cylinder)
	  g name | x y z nx ny nz ...               mesh of a plant, three corners per triangle
	  p stage mesh x y z turn scale r g b n      plant: 1 forest, 2 single tree, 3 ground; n-th of its square
	  d edge ...                                 trunk the device builds, edge = seen from afar, then like b
	  m mesh x y z ux uy uz sx sy sz r g b       piece of forest far away
	  r tier forest lone ground masses bits thin Vegetation.TIERS
	Usage: luau tools/world/export_scene.luau
]]
local FirstDistrict = require("../../src/world/roads/FirstDistrict")
local FirstDistrictGround = require("../../src/world/ground/FirstDistrictGround")
local Ground = require("../../src/world/ground/Ground")
local Primitives = require("../../src/world/Primitives")
local RoadNetwork = require("../../src/world/roads/RoadNetwork")
local Shapes = require("../../src/world/vegetation/Shapes")
local Species = require("../../src/world/vegetation/Species")
local Town = require("../../src/world/buildings/Town")
local Vegetation = require("../../src/world/vegetation/Vegetation")
local World = require("../../src/world/World")

local net = RoadNetwork.build(FirstDistrict)
local ground = Ground.build(net, FirstDistrictGround)
local primitives, planted, planting = World.build(World.load("district"))
local cover = assert(assert(planted).cover)
local out: { string } = {}
local heights: { string } = {}
for i, h in ground.heights do
	heights[i] = string.format("%.2f", if ground.water[i] > h then h else h)
end
table.insert(out, `t {ground.nx} {ground.nz} {ground.step} {ground.x0} {ground.z0} {table.concat(heights, " ")}`)
local water: { string } = {}
for i, y in ground.water do
	water[i] = if y > -1000 then string.format("%.2f", y) else "n"
end
table.insert(out, `v {table.concat(water, " ")}`)
-- The rules of Voxels, at the points of the ground
local KINDS = { "1", "2", "3", "4", "4", "1", "5", "4", "6", "9" }
local kinds: { string } = {}
for i, h in ground.heights do
	local x, z = (i - 1) % ground.nx, (i - 1) // ground.nx
	local a, b = math.min(x * 2, cover.nx - 1), math.min(z * 2, (ground.nz - 1) * 2 - 1)
	local dx = ground.heights[if x + 1 < ground.nx then i + 1 else i] - h
	local dz = (ground.heights[i + ground.nx] or h) - h
	local steep = (dx * dx + dz * dz) / ground.step ^ 2
	kinds[i] = if ground.water[i] > h
		then "8"
		elseif steep > 0.9 then "7"
		elseif steep > 0.42 and buffer.readu8(cover.kinds, b * cover.nx + a) ~= 10 then "4"
		else KINDS[buffer.readu8(cover.kinds, b * cover.nx + a)]
end
table.insert(out, `k {table.concat(kinds, "")}`)
local byStyle: { [string]: { string } } = {}
local function box(p: Primitives.Primitive): string
	local numbers: { string } = {}
	for _, v in { p.position, p.right, p.up, p.back, p.size } do
		table.insert(numbers, string.format("%.4f %.4f %.4f", v.x, v.y, v.z))
	end
	return table.concat(numbers, " ")
end
for _, p in primitives do
	local list = byStyle[p.style] or {}
	byStyle[p.style] = list
	table.insert(list, `{if p.shape == "wedge" then "w" elseif p.shape == "cylinder" then "c" else "b"} {box(p)}`)
end
for style, list in byStyle do
	local look = (Town.STYLES :: any)[style] or (Species.STYLES :: any)[style]
	table.insert(out, if look then `s {style} {table.concat(look.color, " ")}` else `s {style}`)
	table.insert(out, table.concat(list, "\n"))
end
for name, shape in Shapes.MESHES do
	local corners: { string } = {}
	for i, p in shape.positions do
		local n = shape.normals[i]
		corners[i] = string.format("%.3f %.3f %.3f %.2f %.2f %.2f", p.x, p.y, p.z, n.x, n.y, n.z)
	end
	table.insert(out, `g {name} {table.concat(corners, " ")}`)
end
for tier, r in Vegetation.TIERS do
	table.insert(out, `r {tier} {r.forest} {r.lone} {r.ground} {r.masses} {r.bits} {r.thin}`)
end
local plants = assert(planting)
for index = 0, plants.columns * plants.rows - 1 do
	local cell = Vegetation.decode(plants, index)
	if not cell then
		continue
	end
	for stage, list in { cell.forest, cell.lone, cell.ground } do
		for i, plant in list do
			local species, at = Species.KINDS[plant.species], plant.position
			local scale, turn, tint = Species.look(species, plant.byte, at.x, at.z)
			local numbers = string.format("%.2f %.2f %.2f %.3f %.3f", at.x, at.y, at.z, turn, scale)
			table.insert(out, `p {stage} {Species.meshOf(species, plant.byte)} {numbers} {table.concat(tint, " ")} {i}`)
			if not plant.served then
				for _, trunk in Vegetation.trunks(plant) do
					table.insert(out, `d {if plant.edge then 1 else 0} {box(trunk)}`)
				end
			end
		end
	end
	for _, mass in cell.masses do
		local at, up, size = mass.position, mass.up, mass.size
		local numbers = string.format("%.2f %.2f %.2f %.3f %.3f %.3f", at.x, at.y, at.z, up.x, up.y, up.z)
		local extent = string.format("%.2f %.2f %.2f", size.x, size.y, size.z)
		table.insert(out, `m {mass.mesh} {numbers} {extent} {table.concat(mass.tint, " ")}`)
	end
end
print(table.concat(out, "\n"))
