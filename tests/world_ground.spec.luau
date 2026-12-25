--!strict
-- Terrain and parts along the roads of the first district.
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local FirstDistrictGround = require("../src/world/ground/FirstDistrictGround")
local Ground = require("../src/world/ground/Ground")
local RoadMarkings = require("../src/world/roads/RoadMarkings")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadParts = require("../src/world/ground/RoadParts")
local RoadSurface = require("../src/world/roads/RoadSurface")
local RoadTypes = require("../src/world/roads/RoadTypes")
local T = require("./support/T")
local Voxels = require("../src/world/ground/Voxels")

local net = RoadNetwork.build(FirstDistrict)
local started = os.clock()
local ground = Ground.build(net, FirstDistrictGround)
local groundTime = os.clock() - started
started = os.clock()
local parts = RoadParts.generate(net, ground)
local partsTime = os.clock() - started

local function onBridge(road: RoadTypes.Road, s: number): boolean
	for _, structure in road.structures do
		if structure.kind == "bridge" and s > structure.from - 0.1 and s < structure.to + 0.1 then
			return true
		end
	end
	return false
end

T.test("the terrain never reaches the pavement of a road", function()
	local points = 0
	for _, road in net.roads do
		for s = 0, road.surface.length, 0.9 do
			local left, right = RoadSurface.widths(road.surface, s)
			for k = 0, 8 do
				local p = RoadSurface.at(road.surface, s, -left + (left + right) * k / 8)
				local gap = p.y - Ground.height(ground, p.x, p.z)
				points += 1
				T.truthy(gap > 0.33, `{road.id} at {s} m: only {gap} m`)
			end
		end
	end
	T.truthy(points > 80000)
end)

T.test("the terrain never reaches junctions and lots", function()
	for _, area in net.field.areas do
		local n = #area.xs
		local cx, cz = 0, 0
		for i = 1, n do
			cx += area.xs[i] / n
			cz += area.zs[i] / n
		end
		for i = 1, n do
			for _, t in { 0.2, 0.6, 1 } do
				local x, z = cx + (area.xs[i] - cx) * t, cz + (area.zs[i] - cz) * t
				local y = area.y + (x - area.x) * area.slopeX + (z - area.z) * area.slopeZ
				T.truthy(y - Ground.height(ground, x, z) > 0.33, `{x}, {z}`)
			end
		end
	end
end)

T.test("roads are carried: by terrain, by a foot or by a bridge", function()
	for _, road in net.roads do
		for s = 0, road.surface.length, 2 do
			if not onBridge(road, s) then
				local p = RoadSurface.at(road.surface, s, 0)
				local gap = p.y - Ground.height(ground, p.x, p.z)
				-- More than this only on the last metres before a bridge, where addPavement builds a foot
				local near = onBridge(road, s + 12) or onBridge(road, s - 12)
				T.truthy(gap < 1.6 or near, `{road.id} at {s} m floats {gap} m`)
			end
		end
	end
end)

T.test("the landscape has no walls and the map no gap in its rim", function()
	local steep, count = 0, 0
	local nx = ground.nx
	for z = 1, ground.nz - 2 do
		for x = 1, nx - 2 do
			local i = z * nx + x + 1
			local h = ground.heights
			T.truthy(h[i] > -20 and h[i] < 420, "height")
			local dx, dz = (h[i + 1] - h[i - 1]) / 2 / Ground.STEP, (h[i + nx] - h[i - nx]) / 2 / Ground.STEP
			count += 1
			steep += if dx * dx + dz * dz > 1 then 1 else 0
		end
	end
	T.truthy(steep / count < 0.006, `{steep / count * 100} % steeper than 45 degrees`)
end)

T.test("the river has water above its bed and stays below the roads", function()
	local wet = 0
	for i, level in ground.water do
		if level > -1000 and level > ground.heights[i] then
			wet += 1
		end
	end
	T.truthy(wet > 3000, `{wet} wet grid points`)
	for _, road in net.roads do
		for s = 0, road.surface.length, 3 do
			local p = RoadSurface.at(road.surface, s, 0)
			local i = math.round((p.z - ground.z0) / Ground.STEP) * ground.nx
				+ math.round((p.x - ground.x0) / Ground.STEP)
				+ 1
			T.truthy(p.y > ground.water[i] + 0.8, `{road.id} at {s} m is under water`)
		end
	end
end)

-- Height of the top face of the pavement parts above a point, by an own ray test
local cells: { [number]: { any } } = {}
local function key(x: number, z: number): number
	return (x // 20 + 200) * 1000 + z // 20 + 200
end
for _, p in parts do
	if p.smooth or p.group == "marking" then
		local reach = vector.abs(p.right) * p.size.x / 2
			+ vector.abs(p.up) * p.size.y / 2
			+ vector.abs(p.back) * p.size.z / 2
		for x = p.position.x - reach.x, p.position.x + reach.x + 20, 20 do
			for z = p.position.z - reach.z, p.position.z + reach.z + 20, 20 do
				local k = key(math.min(x, p.position.x + reach.x), math.min(z, p.position.z + reach.z))
				local list = cells[k] or {}
				cells[k] = list
				if list[#list] ~= p then
					table.insert(list, p)
				end
			end
		end
	end
end
local function topAt(at: vector, group: string): number?
	local best: number? = nil
	for _, p in cells[key(at.x, at.z)] or {} do
		if p.group == group and p.up.y > 0.5 then
			-- Down to the plane of the top face (box) or to its bottom plane with the hypotenuse checked (wedge, flat)
			local top = p.position + p.up * p.size.y / 2
			local t = vector.dot(top - at, p.up) / p.up.y
			local q = vector.create(at.x, at.y + t, at.z) - p.position
			if
				math.abs(vector.dot(q, p.right)) <= p.size.x / 2 + 1e-4
				and math.abs(vector.dot(q, p.back)) <= p.size.z / 2 + 1e-4
				and math.abs(t) < 1
			then
				best = math.max(best or -math.huge, at.y + t)
			end
		end
	end
	return best
end

T.test("pavement parts lie on the exact surface without gaps", function()
	local worst, holes, count = 0, 0, 0
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		for s = edge.s0 + edge.trim0 + 0.3, edge.s1 - edge.trim1 - 0.3, 1.9 do
			local left, right = RoadSurface.widths(road.surface, s)
			for _, share in { 0.03, 0.3, 0.52, 0.75, 0.97 } do
				local p = RoadSurface.at(road.surface, s, -left + (left + right) * share)
				local top = topAt(p, "surface")
				count += 1
				if not top then
					holes += 1
				else
					worst = math.max(worst, math.abs(top - p.y))
				end
			end
		end
	end
	print(`   pavement: {count} points, {holes} holes, at most {math.round(worst * 1000)} mm off`)
	T.truthy(holes / count < 0.002, `{holes} holes`)
	T.truthy(worst < 0.1, `{worst} m`)
end)

T.test("paint is visible: above the pavement parts", function()
	local hidden, count, high = 0, 0, 0
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		for _, line in (RoadMarkings.edge(net, edge)) do
			if line.dash > 0 then
				continue
			end
			for s = line.from + 0.5, line.to - 0.5, 3.1 do
				local left, right = RoadSurface.widths(road.surface, s)
				local u = line.offset
					+ (if line.reference == "left" then -left elseif line.reference == "right" then right else 0)
				local p = RoadSurface.at(road.surface, s, u)
				local paint, pavement = topAt(p, "marking"), topAt(p, "surface")
				if paint and pavement then
					count += 1
					hidden += if paint < pavement + 0.002 then 1 else 0
					high += if paint > pavement + 0.05 then 1 else 0
				end
			end
		end
	end
	print(`   paint: {count} points, {hidden} hidden, {high} more than 5 cm above`)
	T.truthy(count > 3000)
	T.truthy(hidden / count < 0.01, `{hidden} of {count} hidden`)
	T.truthy(high / count < 0.01, `{high} of {count} float`)
end)

T.test("parts are finite, thick enough and within the budget", function()
	local groups: { [string]: number } = {}
	for _, p in parts do
		groups[p.group] = (groups[p.group] or 0) + 1
		T.truthy(vector.dot(p.position, p.position) < 1e8, "position")
		T.truthy(
			math.min(p.size.x, p.size.y, p.size.z) >= 0.04 and math.max(p.size.x, p.size.y, p.size.z) < 200,
			p.style
		)
		T.near(vector.magnitude(vector.cross(p.right, p.up) - p.back), 0, 1e-3, "right-handed frame")
	end
	print(
		`   {#parts} parts: surface {groups.surface}, barrier {groups.barrier}, marking {groups.marking}, prop {groups.prop}`
	)
	print(`   ground {math.round(groundTime * 1000)} ms, parts {math.round(partsTime * 1000)} ms`)
	T.truthy(groups.surface + groups.barrier < 12000)
	T.truthy(#parts < 20000)
end)

T.test("voxels carry the height of the ground and the water", function()
	local columns, rows = Voxels.count(ground)
	T.equal(columns, 32)
	T.equal(rows, 37)
	local palette = { air = "air", grass = "grass", forest = "forest", rock = "rock", earth = "earth", bed = "bed" }
	local wet = 0
	for _, at in { { 16, 30 }, { 3, 28 }, { 9, 11 }, { 20, 2 }, { 31, 36 }, { 0, 0 } } do
		local chunk = Voxels.chunk(ground, at[1], at[2], palette)
		for x = 1, Voxels.CHUNK, 7 do
			for z = 1, Voxels.CHUNK, 5 do
				local top, below = nil :: number?, 0
				for y = chunk.ny, 1, -1 do
					local share = chunk.solid[x][y][z]
					if share > 0 then
						T.truthy(chunk.material[x][y][z] ~= "air")
						if not top then
							top = (chunk.y + y - 1 + share) * Voxels.SIZE
						end
						below += 1
					end
				end
				local wx, wz = (chunk.x + x - 0.5) * Voxels.SIZE, (chunk.z + z - 0.5) * Voxels.SIZE
				T.near(top or -99, Ground.height(ground, wx, wz), 0.01, `{wx}, {wz}`)
				T.truthy(below >= 3, "shell")
			end
		end
		wet += if chunk.liquid then 1 else 0
	end
	T.truthy(wet > 0, "a chunk with water")
end)

T.finish()
