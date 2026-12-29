--!strict
local MapView = require("../src/world/MapView")
local T = require("./support/T")
local World = require("../src/world/World")

local net = assert(World.load("district").network)
local map = MapView.new(net)
local HERE = vector.create(0, 0, 0)

T.test("ahead is up, right is right, for every heading", function()
	for _, heading in { 0, 0.7, math.pi / 2, -2.5 } do
		local forward = vector.create(-math.sin(heading), 0, -math.cos(heading))
		local right = vector.create(math.cos(heading), 0, -math.sin(heading))
		local x, y, d = MapView.point(HERE, heading, 100, forward * 50)
		T.near(x, 0, 1e-6)
		T.near(y, -0.5, 1e-6)
		T.near(d, 0.5, 1e-6)
		x, y = MapView.point(HERE, heading, 100, right * 200)
		T.near(x, 2, 1e-6)
		T.near(y, 0, 1e-6)
	end
end)

T.test("a road through the circle is cut at its edge", function()
	local one: MapView.Map =
		{ lines = { { ax = -500, az = -60, bx = 500, bz = -60, width = 10, kind = "road", edge = 7 } } }
	local out: { MapView.Piece } = {}
	T.equal(MapView.cut(one, HERE, 0, 100, 10, out), 1)
	T.near(out[1].x, 0, 1e-6)
	T.near(out[1].y, -0.6, 1e-6, "60 m ahead")
	T.near(out[1].length, 1.6, 1e-6)
	T.near(out[1].angle, 0, 1e-6)
	T.near(out[1].width, 0.1, 1e-9)
	T.equal(out[1].edge, 7)
	T.equal(MapView.cut(one, HERE, 0, 59, 10, out), 0, "out of reach")
	T.equal(MapView.cut(one, vector.create(700, 0, -60), 0, 100, 10, out), 0, "beyond its end")
	-- Turned left by 90 degrees the road crosses from bottom to top on the right
	T.equal(MapView.cut(one, HERE, math.pi / 2, 100, 10, out), 1)
	T.near(out[1].x, 0.6, 1e-6)
	T.near(math.abs(out[1].angle), 90, 1e-4)
end)

T.test("every street of the district is on the map, close to the real road", function()
	local seen: { [number]: number } = {}
	for _, line in map.lines do
		seen[line.edge] = (seen[line.edge] or 0) + math.sqrt((line.ax - line.bx) ^ 2 + (line.az - line.bz) ^ 2)
	end
	for _, edge in net.edges do
		T.near((seen[edge.index] or 0) / (edge.s1 - edge.s0), 1, 0.03, `edge {edge.index}`)
	end
	T.truthy(#map.lines < 900, `{#map.lines} pieces`)
end)

T.test("nothing leaves the circle and the limit is enough at every station", function()
	local out: { MapView.Piece } = {}
	local most = 0
	for _, station in World.load("district").stations do
		for heading = 0, 6 do
			local count = MapView.cut(map, station.position, heading, 220, 1000, out)
			most = math.max(most, count)
			T.truthy(count > 0, station.id)
			for i = 1, count do
				local p = out[i]
				local a = math.rad(p.angle)
				for _, side in { -0.5, 0.5 } do
					local x, y = p.x + math.cos(a) * p.length * side, p.y + math.sin(a) * p.length * side
					T.truthy(x * x + y * y < 1.0001, `{station.id} {i}`)
				end
			end
		end
	end
	-- src/client/Minimap.luau: widest view, centre ahead of the car
	for i = 1, #map.lines, 3 do
		local line = map.lines[i]
		for heading = 0, 5 do
			local ahead = vector.create(-math.sin(heading), 0, -math.cos(heading)) * 340 * 0.3
			local place = vector.create(line.ax, 0, line.az) + ahead
			most = math.max(most, MapView.cut(map, place, heading, 340, 1000, out))
		end
	end
	T.truthy(most > 70 and most <= 96, `{most} pieces at once`)
	T.equal(MapView.cut(map, World.load("district").stations[1].position, 0, 1000, 5, out), 5, "limit")
end)

T.finish()
