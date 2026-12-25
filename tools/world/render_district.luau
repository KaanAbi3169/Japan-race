--!strict
--[[
	Draws the plan of the first district from the generated network (SVG on stdout) or prints its figures.
	  luau tools/world/render_district.luau > docs/world-design/first-district.svg
	  luau tools/world/render_district.luau -a table
	tools/world/render_district.sh writes the SVG and a PNG for phones.
]]
local Alignment = require("../../src/world/roads/Alignment")
local FirstDistrict = require("../../src/world/roads/FirstDistrict")
local GradeLine = require("../../src/world/roads/GradeLine")
local RoadNetwork = require("../../src/world/roads/RoadNetwork")
local RoadSurface = require("../../src/world/roads/RoadSurface")
local RoadTypes = require("../../src/world/roads/RoadTypes")
local Routes = require("../../src/world/roads/Routes")

local mode = (...)
local net = RoadNetwork.build(FirstDistrict)

type Figures = { length: number, low: number, high: number, radius: number, grade: number }
local function figures(road: RoadTypes.Road): Figures
	local result = { length = road.alignment.length, low = math.huge, high = -math.huge, radius = math.huge, grade = 0 }
	for _, curve in road.alignment.curves do
		result.radius = math.min(result.radius, curve.radius)
	end
	for s = 0, road.alignment.length do
		local height, grade = RoadSurface.relief(road.surface, s, 0)
		result.low, result.high = math.min(result.low, height), math.max(result.high, height)
		result.grade = math.max(result.grade, math.abs(grade))
	end
	return result
end

if mode == "table" then
	local total, lanes, seconds = 0, 0, 0
	print("| Road | Class | Length m | Lanes | Paved m | Limit km/h | Height m | Tightest radius m | Steepest % |")
	print("|---|---|---|---|---|---|---|---|---|")
	for _, road in net.roads do
		local f = figures(road)
		total += f.length
		seconds += f.length / (road.class.limit / 3.6)
		local left, right = RoadSurface.widths(road.surface, 0)
		print(
			string.format(
				"| %s | %s | %.0f | %d | %.1f | %d | %.0f to %.0f | %s | %.1f |",
				road.id,
				road.class.id,
				f.length,
				road.class.forward + road.class.backward,
				left + right,
				road.class.limit,
				f.low,
				f.high,
				if f.radius < math.huge then string.format("%.0f", f.radius) else "straight",
				f.grade * 100
			)
		)
	end
	for _, lane in net.lanes do
		lanes += RoadNetwork.laneLength(net, lane)
	end
	print(
		string.format(
			"\ntotal %.0f m road, %.0f m lane, %d roads, %d nodes, %d edges, %d lanes, %d links",
			total,
			lanes,
			#net.roads,
			#net.nodes,
			#net.edges,
			#net.lanes,
			#net.links
		)
	)
	print(string.format("every road once at its speed limit: %.0f min", seconds / 60))
	for _, source in FirstDistrict.routes do
		local route = Routes.build(net, source)
		print(string.format("route %s: %.0f m, %d gates", route.id, route.length, #route.gates))
	end
	return
end

local MIN_X, MAX_X, MIN_Z, MAX_Z = -1080, 1060, -1530, 780
local PROFILE = 330 -- height of the elevation strip below the plan
local out: { string } = {}
local function add(text: string)
	table.insert(out, text)
end
local function polyline(points: { vector }, attributes: string, close: boolean?)
	local parts = {}
	for i, q in points do
		parts[i] = string.format("%.1f,%.1f", q.x, q.z)
	end
	add(`<{if close then "polygon" else "polyline"} points="{table.concat(parts, " ")}" {attributes}/>`)
end
local function text(x: number, z: number, size: number, content: string, attributes: string?)
	add(
		string.format(
			'<text x="%.0f" y="%.0f" font-size="%d" %s>%s</text>',
			x,
			z,
			size,
			attributes or 'fill="#E8E6DE" text-anchor="middle"',
			content
		)
	)
end

local COLORS: { [string]: string } = {
	bypass = "#F2C14E",
	arterial = "#8FB8DE",
	main = "#E8E6DE",
	street = "#A9B0BC",
	alley = "#7F8794",
	pass = "#FF8A5B",
	old_lane = "#C58F6A",
}

add(
	string.format(
		'<svg xmlns="http://www.w3.org/2000/svg" viewBox="%d %d %d %d" font-family="sans-serif">',
		MIN_X,
		MIN_Z,
		MAX_X - MIN_X,
		MAX_Z - MIN_Z + PROFILE
	)
)
add(`<rect x="{MIN_X}" y="{MIN_Z}" width="{MAX_X - MIN_X}" height="{MAX_Z - MIN_Z + PROFILE}" fill="#16233F"/>`)
-- Grid of 500 m
for x = -1000, 1000, 500 do
	add(`<line x1="{x}" x2="{x}" y1="{MIN_Z}" y2="{MAX_Z}" stroke="#233457" stroke-width="2"/>`)
end
for z = -1500, 500, 500 do
	add(`<line x1="{MIN_X}" x2="{MAX_X}" y1="{z}" y2="{z}" stroke="#233457" stroke-width="2"/>`)
end
for _, corridor in net.corridors do
	local points = {}
	for s = 0, corridor.alignment.length, 5 do
		local x, z = Alignment.point(corridor.alignment, s)
		table.insert(points, vector.create(x, 0, z))
	end
	if corridor.kind == "river" then
		polyline(points, `fill="none" stroke="#2F5D8C" stroke-width="{corridor.halfWidth * 2}"`)
	else
		polyline(points, 'fill="none" stroke="#0B1222" stroke-width="10"')
		polyline(points, 'fill="none" stroke="#C9CED8" stroke-width="5" stroke-dasharray="14 10"')
	end
end
for _, lot in FirstDistrict.lots do
	local points = {}
	for i, q in RoadNetwork.lotOutline(lot) do
		points[i] = vector.create(q[1], 0, q[2])
	end
	polyline(points, 'fill="#45D194" fill-opacity="0.75"', true)
end
-- Low roads first, so that bridges cover what they cross; true paved width
local order = table.clone(net.roads)
table.sort(order, function(a: RoadTypes.Road, b: RoadTypes.Road)
	local ha, hb = figures(a).high, figures(b).high
	return if ha == hb then a.index < b.index else ha < hb
end)
for _, road in order do
	local left, right = {}, {}
	for s = 0, road.alignment.length, 3 do
		local section = RoadNetwork.section(road, s)
		table.insert(left, section.left)
		table.insert(right, section.right)
	end
	local last = RoadNetwork.section(road, road.alignment.length)
	table.insert(left, last.left)
	table.insert(right, last.right)
	for i = #right, 1, -1 do
		table.insert(left, right[i])
	end
	polyline(left, `fill="{COLORS[road.class.id]}"`, true)
	for _, structure in road.structures do
		local points = {}
		for s = structure.from, structure.to, 2 do
			table.insert(points, (RoadSurface.at(road.surface, s, 0)))
		end
		if structure.kind == "tunnel" then
			polyline(points, 'fill="none" stroke="#16233F" stroke-width="5" stroke-dasharray="10 6"')
		else
			for _, side in { -1, 1 } do
				local rail = {}
				for s = structure.from, structure.to, 2 do
					local l, r = RoadSurface.widths(road.surface, s)
					table.insert(rail, (RoadSurface.at(road.surface, s, if side < 0 then -l - 2 else r + 2)))
				end
				polyline(rail, 'fill="none" stroke="#FFFFFF" stroke-width="3"')
			end
		end
	end
end
for _, node in net.nodes do
	polyline(node.outline, 'fill="#FFFFFF" fill-opacity="0.55"', true)
	if node.control == "signal" then
		add(
			string.format(
				'<circle cx="%.1f" cy="%.1f" r="7" fill="#45D194" stroke="#16233F" stroke-width="2"/>',
				node.position.x,
				node.position.z
			)
		)
	end
end
-- Arrows show the direction of one-way lanes
for _, road in net.roads do
	if road.class.backward == 0 then
		local middle = road.alignment.length / 2
		local q = RoadSurface.at(road.surface, middle * 0.55, 0)
		local h = Alignment.state(road.alignment, middle).heading
		local fx, fz = Alignment.forward(h)
		polyline({
			q + vector.create(fx * 12, 0, fz * 12),
			q + vector.create(-fz * 7, 0, fx * 7),
			q - vector.create(-fz * 7, 0, fx * 7),
		}, 'fill="#FF5A4B"', true)
	end
end
-- Heights along the pass
local pass = net.roadById.pass
for s = 250, pass.alignment.length - 100, 500 do
	local section = RoadNetwork.section(pass, s)
	add(string.format('<circle cx="%.0f" cy="%.0f" r="5" fill="#FFFFFF"/>', section.center.x, section.center.z))
	text(
		section.center.x,
		section.center.z - 14,
		22,
		string.format("%.0f m", section.center.y),
		'fill="#FFFFFF" text-anchor="middle" stroke="#16233F" stroke-width="7" paint-order="stroke"'
	)
end
local LABEL = 'fill="#FFFFFF" text-anchor="middle" font-weight="bold"'
text(-560, 175, 26, "Garage yard (start)", LABEL)
text(0, 8, 24, "Station", LABEL)
text(-330, 420, 28, "Bypass", 'fill="#F2C14E" text-anchor="middle" font-weight="bold"')
text(-560, 470, 28, "Riverside road", 'fill="#8FB8DE" text-anchor="middle" font-weight="bold"')
text(480, -360, 28, "Foothill road", 'fill="#8FB8DE" text-anchor="middle" font-weight="bold"')
text(330, -640, 34, "Pass", 'fill="#FF8A5B" text-anchor="middle" font-weight="bold"')
text(-850, -600, 28, "Old lane", 'fill="#C58F6A" text-anchor="middle" font-weight="bold"')
text(-690, -1290, 26, "Lookout, summit", LABEL)
text(-790, 710, 26, "River", 'fill="#8FB8DE" text-anchor="middle"')
text(480, -60, 22, "Railway", 'fill="#C9CED8" text-anchor="middle"')
text(-1050, -1480, 36, "First district - road plan", 'fill="#FFFFFF" font-weight="bold"')
text(-1050, -1440, 24, "North is up. Drawn from the road data, true widths, grid 500 m.", 'fill="#C9CED8"')
text(-1050, -1406, 24, "Green dot: signal. White: junction area. Red arrow: one-way.", 'fill="#C9CED8"')

-- Elevation of the pass
local baseY = MAX_Z + PROFILE - 60
local width = MAX_X - MIN_X - 200
add(`<rect x="{MIN_X}" y="{MAX_Z}" width="{MAX_X - MIN_X}" height="{PROFILE}" fill="#0F1C36"/>`)
text(MIN_X + 30, MAX_Z + 40, 28, "Height along the pass, shrine to bypass (2.5 times exaggerated)", 'fill="#FFFFFF"')
local scale = width / pass.alignment.length
local function toProfile(s: number, y: number): vector
	return vector.create(MIN_X + 120 + s * scale, 0, baseY - y * scale * 2.5)
end
for y = 0, 200, 100 do
	local q = toProfile(0, y)
	add(`<line x1="{q.x}" x2="{q.x + width}" y1="{q.z}" y2="{q.z}" stroke="#33466E" stroke-width="2"/>`)
	text(q.x - 14, q.z + 8, 24, `{y} m`, 'fill="#C9CED8" text-anchor="end"')
end
for s = 0, pass.alignment.length, 1000 do
	local q = toProfile(s, 0)
	text(q.x, q.z + 34, 24, `{s / 1000} km`, 'fill="#C9CED8" text-anchor="middle"')
end
local heights = {}
for s = 0, pass.alignment.length, 10 do
	table.insert(heights, toProfile(s, (GradeLine.at(pass.grade, s))))
end
polyline(heights, 'fill="none" stroke="#FF8A5B" stroke-width="7"')
add("</svg>")
print(table.concat(out, "\n"))
