--!strict
--[[
	Writes the first district (terrain, roads and optionally the town) as text for render_scene.py:
	  t nx nz step x0 z0 | heights ...          terrain
	  s name r g b                               style, followed by its boxes and wedges
	  b px py pz  rx ry rz  ux uy uz  bx by bz  sx sy sz   (b = box, w = wedge, c = cylinder)
	Usage: luau tools/world/export_scene.luau
]]
local FirstDistrict = require("../../src/world/roads/FirstDistrict")
local FirstDistrictGround = require("../../src/world/ground/FirstDistrictGround")
local Ground = require("../../src/world/ground/Ground")
local RoadNetwork = require("../../src/world/roads/RoadNetwork")
local Town = require("../../src/world/buildings/Town")
local World = require("../../src/world/World")

local net = RoadNetwork.build(FirstDistrict)
local ground = Ground.build(net, FirstDistrictGround)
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
local byStyle: { [string]: { string } } = {}
for _, p in World.build(World.load("district")) do
	local list = byStyle[p.style] or {}
	byStyle[p.style] = list
	local numbers: { string } = {}
	for _, v in { p.position, p.right, p.up, p.back, p.size } do
		table.insert(numbers, string.format("%.4f %.4f %.4f", v.x, v.y, v.z))
	end
	table.insert(
		list,
		`{if p.shape == "wedge" then "w" elseif p.shape == "cylinder" then "c" else "b"} {table.concat(numbers, " ")}`
	)
end
for style, list in byStyle do
	local look = (Town.STYLES :: any)[style]
	table.insert(out, if look then `s {style} {table.concat(look.color, " ")}` else `s {style}`)
	table.insert(out, table.concat(list, "\n"))
end
print(table.concat(out, "\n"))
