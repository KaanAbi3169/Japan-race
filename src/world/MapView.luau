--!strict
--[[
	Street map around a car, driving direction up. Pure: turns the network into straight pieces once and cuts out what
	lies inside a circle for every picture. All results are in units of the circle: centre 0,0, edge at distance 1,
	x to the right, y down as on a screen.
]]
local Alignment = require("./roads/Alignment")
local RoadNetwork = require("./roads/RoadNetwork")
local RoadTypes = require("./roads/RoadTypes")

export type Kind = "road" | "rail" | "river"
export type Line = { ax: number, az: number, bx: number, bz: number, width: number, kind: Kind, edge: number }
export type Map = { lines: { Line } }
-- angle in degrees, + = clockwise, 0 = along x
export type Piece = { x: number, y: number, length: number, angle: number, width: number, kind: Kind, edge: number }

local MapView = {}

local TOLERANCE = 2.5 -- m between a curve and its straight pieces
local LONGEST = 160 -- m
local CORRIDOR_STEP = 40 -- m

function MapView.new(net: RoadTypes.Network): Map
	local lines: { Line } = {}
	local function add(a: vector, b: vector, width: number, kind: Kind, edge: number)
		table.insert(lines, { ax = a.x, az = a.z, bx = b.x, bz = b.z, width = width, kind = kind, edge = edge })
	end
	for _, corridor in net.corridors do
		local length = corridor.alignment.length
		local count = math.ceil(length / CORRIDOR_STEP)
		local last: vector? = nil
		for i = 0, count do
			local x, z = Alignment.point(corridor.alignment, length * i / count)
			local p = vector.create(x, 0, z)
			if last then
				add(last, p, corridor.halfWidth * 2, corridor.kind, 0)
			end
			last = p
		end
	end
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		local stations = RoadNetwork.stations(road, edge.s0, edge.s1, TOLERANCE, LONGEST)
		for i = 2, #stations do
			local a, b = RoadNetwork.section(road, stations[i - 1]), RoadNetwork.section(road, stations[i])
			add(a.center, b.center, a.leftWidth + a.rightWidth, "road", edge.index)
		end
	end
	return { lines = lines }
end

-- A place on the picture and its distance from the centre (1 = edge).
function MapView.point(center: vector, heading: number, radius: number, place: vector): (number, number, number)
	local dx, dz = (place.x - center.x) / radius, (place.z - center.z) / radius
	local s, c = math.sin(heading), math.cos(heading)
	-- right = (c, -s), forward = (-s, -c)
	local x, y = dx * c - dz * s, dx * s + dz * c
	return x, y, math.sqrt(x * x + y * y)
end

--[[
	Pieces inside the circle, cut at its edge, rivers and rails first. At most `limit`; `out` is reused, its entries
	beyond the returned count are old.
]]
function MapView.cut(map: Map, center: vector, heading: number, radius: number, limit: number, out: { Piece }): number
	local s, c = math.sin(heading), math.cos(heading)
	local count = 0
	for _, line in map.lines do
		if count >= limit then
			break
		end
		local ax, az, bx, bz = line.ax - center.x, line.az - center.z, line.bx - center.x, line.bz - center.z
		local dx, dz = bx - ax, bz - az
		local square = dx * dx + dz * dz
		if square < 1e-6 then
			continue
		end
		-- Where the line enters and leaves the circle
		local middle = -(ax * dx + az * dz) / square
		local nx, nz = ax + dx * middle, az + dz * middle
		local rest = radius * radius - nx * nx - nz * nz
		if rest <= 0 then
			continue
		end
		local half = math.sqrt(rest / square)
		local from, to = math.max(0, middle - half), math.min(1, middle + half)
		if to - from <= 1e-4 then
			continue
		end
		local mx, mz = (ax + dx * (from + to) / 2) / radius, (az + dz * (from + to) / 2) / radius
		local tx, ty = dx * c - dz * s, dx * s + dz * c
		count += 1
		local piece = out[count]
		if not piece then
			piece = { x = 0, y = 0, length = 0, angle = 0, width = 0, kind = line.kind, edge = 0 }
			out[count] = piece
		end
		piece.x, piece.y = mx * c - mz * s, mx * s + mz * c
		piece.length = math.sqrt(square) * (to - from) / radius
		piece.angle = math.deg(math.atan2(ty, tx))
		piece.width = line.width / radius
		piece.kind, piece.edge = line.kind, line.edge
	end
	return count
end

return table.freeze(MapView)
