--!strict
--[[
	Prints the built town as plain lines for tools/world/render_town.py, which draws plan and street views.
	  luau tools/world/render_town.luau -a scene    lines for the renderer
	  luau tools/world/render_town.luau -a table    figures for docs/world-design/buildings.md
]]
local FirstDistrict = require("../../src/world/roads/FirstDistrict")
local FirstDistrictGround = require("../../src/world/ground/FirstDistrictGround")
local Ground = require("../../src/world/ground/Ground")
local Plots = require("../../src/world/buildings/Plots")
local RoadNetwork = require("../../src/world/roads/RoadNetwork")
local RoadParts = require("../../src/world/ground/RoadParts")
local RoadSurface = require("../../src/world/roads/RoadSurface")
local Town = require("../../src/world/buildings/Town")

local net = RoadNetwork.build(FirstDistrict)
local ground = Ground.build(net, FirstDistrictGround)
local function height(x: number, z: number): number
	return Ground.height(ground, x, z)
end
local town = Town.generate(net, height)

if (...) == "table" then
	type Row = { count: number, parts: number, solid: number }
	local rows: { [string]: Row } = {}
	local order: { string } = {}
	for _, b in town.buildings do
		local row = rows[b.use]
		if not row then
			row = { count = 0, parts = 0, solid = 0 }
			rows[b.use] = row
			table.insert(order, b.use)
		end
		row.count += 1
		row.parts += b.last - b.first + 1
		for i = b.first, b.last do
			row.solid += if town.primitives[i].group == "barrier" then 1 else 0
		end
	end
	table.sort(order)
	print("| Use | Buildings | Parts each | Solid parts, all |")
	print("|---|---|---|---|")
	local parts = 0
	for _, use in order do
		local row = rows[use]
		parts += row.parts
		print(string.format("| %s | %d | %.1f | %d |", use, row.count, row.parts / row.count, row.solid))
	end
	local solid = 0
	for _, p in town.primitives do
		solid += if p.group == "barrier" then 1 else 0
	end
	print(
		string.format(
			"\n%d primitives, %d of them solid; %d plots, %d buildings, %.1f parts per building, %d parts of street furniture",
			#town.primitives,
			solid,
			#town.plots,
			#town.buildings,
			parts / #town.buildings,
			#town.primitives - parts
		)
	)
	return
end

for name, style in Town.STYLES do
	local c = style.color
	print(`S {name} {c[1]} {c[2]} {c[3]} {if style.material == "Neon" then 1 else 0} {style.transparency or 0}`)
end
local function number(value: number): string
	return string.format("%.3f", value)
end
local function part(kind: string, p: any)
	local list = { kind, p.shape, p.group, p.style }
	for _, v in { p.position, p.right, p.up, p.back, p.size } do
		table.insert(list, number(v.x))
		table.insert(list, number(v.y))
		table.insert(list, number(v.z))
	end
	table.insert(list, p.text or "-")
	print(table.concat(list, " "))
end
for _, p in town.primitives do
	part("P", p)
end
for _, p in RoadParts.generate(net, ground) do
	part("R", p)
end
for _, plot in town.plots do
	local r = plot.rect
	print(`L {plot.use} {r.x} {r.z} {r.rx} {r.rz} {r.halfWidth} {r.halfDepth}`)
end
for _, b in town.buildings do
	print(`E {b.entrance.x} {b.entrance.z} {b.facing.x} {b.facing.z}`)
end
-- Terrain in the town, coarse
local step = 8
for x = -640, 632, step do
	for z = -380, 460, step do
		local a, b, c, d = height(x, z), height(x + step, z), height(x + step, z + step), height(x, z + step)
		print(`G {x} {z} {step} {number(a)} {number(b)} {number(c)} {number(d)}`)
	end
end
-- Cameras at the eye of a driver: road, arc length, direction, metres right of the centre line
type View = { name: string, road: string, s: number, way: number, u: number, up: number?, down: number?, turn: number? }
local VIEWS: { View } = {
	{ name = "station_avenue", road = "station_avenue", s = 95, way = -1, u = -1.6 },
	{ name = "station_street", road = "station_street", s = 440, way = 1, u = -1.6 },
	{ name = "market_street", road = "market_street", s = 20, way = 1, u = -1.4 },
	{ name = "temple_lane", road = "temple_lane", s = 60, way = 1, u = -1.4 },
	{ name = "shrine_approach", road = "shrine_approach", s = 6, way = 1, u = -1.5 },
	{ name = "middle_street", road = "middle_street", s = 175, way = -1, u = -1.4 },
	{ name = "bypass", road = "bypass", s = 1010, way = 1, u = -5 },
	{ name = "overview", road = "station_avenue", s = 150, way = -1, u = -60, up = 48, down = 24, turn = -20 },
}
for _, view in VIEWS do
	local road = net.roadById[view.road]
	local at = RoadSurface.at(road.surface, view.s, view.u * view.way)
	local ahead = RoadSurface.at(road.surface, view.s + view.way * 4, view.u * view.way)
	print(
		`V {view.name} {at.x} {at.y + (view.up or 1.25)} {at.z} {ahead.x - at.x} {ahead.z - at.z} {view.down or 0} {view.turn or 0}`
	)
end
-- Eye-level views of single buildings from the far side of their street
local shown: { [string]: boolean } = {}
for _, b in town.buildings do
	local kind = b.use
	if not shown[kind] and (kind ~= "house" or b.road == "temple_lane") then
		shown[kind] = true
		local away = if b.use == "station" then 6 else b.plot.toPavement + 6.5
		local target = b.plot.front - b.facing * (b.plot.depth * 0.5)
		local eye = b.plot.front + b.facing * away + b.plot.right * (b.plot.width * 0.55)
		local look = target - eye
		print(`V {kind} {eye.x} {b.plot.street + 1.5} {eye.z} {look.x} {look.z} -4 0`)
	end
end
-- Close views: outside stairs, station square, platform, a forecourt behind a sidewalk
local function look(name: string, eye: vector, target: vector)
	local way = target - eye
	local down = -math.deg(math.atan2(way.y, math.sqrt(way.x ^ 2 + way.z ^ 2)))
	print(`V {name} {eye.x} {eye.y} {eye.z} {way.x} {way.z} {down} 0`)
end
local done: { [string]: boolean } = {}
for _, b in town.buildings do
	local plot = b.plot
	local function at(x: number, y: number, z: number): vector
		return plot.front + plot.right * x - b.facing * z + vector.create(0, b.floor - plot.front.y + y, 0)
	end
	local name = if b.use == "apartment" then `stairs{b.storeys}` else b.use
	if done[name] then
		continue
	end
	done[name] = true
	if b.use == "apartment" then
		look(name, at(11, 3.2, -9), at(0, 2.6, 3))
	elseif b.use == "station" then
		look("square", at(22, 1.6, 1), at(-6, 0.6, 26))
		look("bays", at(6, 1.7, 7), at(16, 0, 17))
		look("platform", at(22, 5, 59), at(2, 0.5, 66))
	elseif b.use == "store" then
		look("forecourt", at(-15, 1.6, -5), at(4, 0, 9))
	elseif b.use == "warehouse" then
		look("ramp", at(-16, 1.6, -5), at(4, 0.4, 5))
	end
end
for _, road in net.roads do
	local points = {}
	for s = 0, road.alignment.length, 4 do
		local p = RoadSurface.at(road.surface, s, 0)
		table.insert(points, string.format("%.1f,%.1f", p.x, p.z))
	end
	local left, right = RoadSurface.widths(road.surface, 0)
	print(`W {road.id} {left + right} {Plots.walkway(road.class)} {table.concat(points, " ")}`)
end
for _, corridor in net.corridors do
	local points = {}
	for i = 1, #corridor.alignment.xs, 6 do
		table.insert(points, string.format("%.1f,%.1f", corridor.alignment.xs[i], corridor.alignment.zs[i]))
	end
	print(`C {corridor.kind} {corridor.halfWidth * 2} {table.concat(points, " ")}`)
end
