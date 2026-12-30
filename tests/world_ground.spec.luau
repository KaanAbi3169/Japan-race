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
local World = require("../src/world/World")
local Catalog = require("../src/vehicles/Catalog")
local Town = require("../src/world/buildings/Town")

local net = RoadNetwork.build(FirstDistrict)
local world = World.load("district")
local started = os.clock()
local ground = Ground.build(net, FirstDistrictGround)
local groundTime = os.clock() - started
local town = Town.generate(net, function(x: number, z: number): number
	return Ground.height(ground, x, z)
end)
local driveways = Town.driveways(town)
started = os.clock()
local parts = RoadParts.generate(net, ground, driveways)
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

-- All parts by the squares of a grid they touch, and an own ray test: does not trust how RoadParts puts them together
local CELL = 10
local cells: { [number]: { any } } = {}
local function key(x: number, z: number): number
	return (x // CELL + 400) * 1000 + z // CELL + 400
end
for _, p in parts do
	local reach = vector.abs(p.right) * p.size.x / 2
		+ vector.abs(p.up) * p.size.y / 2
		+ vector.abs(p.back) * p.size.z / 2
	for x = (p.position.x - reach.x) // CELL, (p.position.x + reach.x) // CELL do
		for z = (p.position.z - reach.z) // CELL, (p.position.z + reach.z) // CELL do
			local k = key(x * CELL, z * CELL)
			local list = cells[k] or {}
			cells[k] = list
			table.insert(list, p)
		end
	end
end
-- Lower and upper end of a box or wedge on the vertical line through x, z
local function span(p: any, x: number, z: number): (number?, number)
	local low, high = -math.huge, math.huge
	local size = p.size / 2
	local o = vector.create(x - p.position.x, -p.position.y, z - p.position.z)
	local function limit(normal: vector, distance: number)
		local a = vector.dot(o, normal)
		if math.abs(normal.y) < 1e-7 then
			if a > distance then
				low, high = 1, 0
			end
		elseif normal.y > 0 then
			high = math.min(high, (distance - a) / normal.y)
		else
			low = math.max(low, (distance - a) / normal.y)
		end
	end
	limit(p.right, size.x)
	limit(-p.right, size.x)
	limit(p.up, size.y)
	limit(-p.up, size.y)
	limit(p.back, size.z)
	limit(-p.back, size.z)
	if p.shape == "wedge" then -- solid at the bottom and at the back
		limit(p.up / p.size.y - p.back / p.size.z, 0)
	end
	if high < low then
		return nil, 0
	end
	return low, high
end
-- Top of the parts of a group that belong to the road at this height
local function topAt(at: vector, group: string): number?
	local best: number? = nil
	for _, p in cells[key(at.x, at.z)] or {} do
		if p.group == group and (p.smooth or group == "marking") then
			local low, high = span(p, at.x, at.z)
			if low and math.abs(high - at.y) < 1 then
				best = math.max(best or -math.huge, high)
			end
		end
	end
	return best
end
local function insideArea(area: any, x: number, z: number): boolean
	local result = false
	local xs, zs = area.xs, area.zs
	local j = #xs
	for i = 1, #xs do
		if (zs[i] > z) ~= (zs[j] > z) and x < (xs[j] - xs[i]) * (z - zs[i]) / (zs[j] - zs[i]) + xs[i] then
			result = not result
		end
		j = i
	end
	return result
end
-- Every paved place, at least `rim` away from its edge
local function eachPavement(step: number, rim: number, visit: (p: vector, name: string, kind: string) -> ())
	for _, road in net.roads do
		for s = 0, road.surface.length, step do
			local left, right = RoadSurface.widths(road.surface, s)
			local n = math.ceil((left + right) / step)
			for k = 0, n do
				local u = -left + rim + (left + right - 2 * rim) * k / n
				visit((RoadSurface.at(road.surface, s, u)), `{road.id} at {math.round(s)} m, {u} m aside`, "road")
			end
		end
	end
	for _, area in net.field.areas do
		local name = net.nodes[area.node].id
		for x = math.min(table.unpack(area.xs)), math.max(table.unpack(area.xs)), step do
			for z = math.min(table.unpack(area.zs)), math.max(table.unpack(area.zs)), step do
				if
					insideArea(area, x - rim, z - rim)
					and insideArea(area, x - rim, z + rim)
					and insideArea(area, x + rim, z - rim)
					and insideArea(area, x + rim, z + rim)
				then
					local y = area.y + (x - area.x) * area.slopeX + (z - area.z) * area.slopeZ
					visit(vector.create(x, y, z), `{name} at {x}, {z}`, "area")
				end
			end
		end
	end
end

T.test("nothing but pavement stands on a road, a junction or a lot", function()
	local count = 0
	eachPavement(0.8, 0.1, function(at, name)
		count += 1
		for _, p in cells[key(at.x, at.z)] or {} do
			if not p.smooth then
				local low, high = span(p, at.x, at.z)
				-- 4.4 m of headroom, below the gallery roofs and the bridges
				if low and high > at.y + (if p.group == "marking" then 0.06 else 0.03) and low < at.y + 4.4 then
					error(`{p.style} rises {high - at.y} m above {name}`)
				end
			end
		end
	end)
	T.truthy(count > 200000, `{count} points`)
end)

T.test("sidewalks are one kerb higher than the road", function()
	local count, missing = 0, 0
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		if road.class.sidewalk > 0 then
			for s = edge.s0 + edge.trim0 + 1, edge.s1 - edge.trim1 - 1, 2 do
				local covered = false
				for _, structure in road.structures do
					covered = covered or (s > structure.from - 0.1 and s < structure.to + 0.1)
				end
				local left, right = RoadSurface.widths(road.surface, s)
				local middle = RoadSurface.at(road.surface, s, 0)
				for _, u in { -left, right } do
					local at = RoadSurface.at(road.surface, s, u)
					local q = at + vector.normalize(vector.create(at.x - middle.x, 0, at.z - middle.z)) * 0.5
					local top = -math.huge
					for _, p in cells[key(q.x, q.z)] or {} do
						if p.style == "sidewalk" then
							local low, high = span(p, q.x, q.z)
							top = if low and low < at.y + 3 then math.max(top, high) else top
						end
					end
					for _, deck in driveways do
						-- Farther from the driveway than its ramps
						local d = q - (deck.left + deck.right) / 2
						local along = vector.normalize(deck.right - deck.left)
						covered = covered
							or vector.magnitude(d) < 40
								and math.abs(vector.dot(d, along)) < vector.magnitude(deck.right - deck.left) / 2 + 1.5
								and math.abs(vector.dot(d, vector.cross(along, vector.create(0, 1, 0)))) < 5
					end
					if not covered then
						count += 1
						missing += if top - at.y > 0.08 and top - at.y < 0.25 then 0 else 1
					end
				end
			end
		end
	end
	T.truthy(count > 1000 and missing == 0, `{missing} of {count}`)
end)

local function groundAt(x: number, z: number, y: number): (number?, number?)
	local smooth: number?, other: number? = nil, nil
	for _, p in cells[key(x, z)] or {} do
		if p.group == "surface" then
			local low, high = span(p, x, z)
			if low and math.abs(high - y) < 0.7 then
				if p.smooth then
					smooth = math.max(smooth or high, high)
				else
					other = math.max(other or high, high)
				end
			end
		end
	end
	return smooth, other
end

T.test("beside the road there is a verge or sidewalk, and no pavement sticks out over it", function()
	local hint = RoadSurface.newHint()
	local count, bare, over, example = 0, 0, 0, ""
	local deep = 0
	local function check(edge: vector, outward: vector, name: string)
		for _, d in { 0.07, 0.15, 0.3 } do
			local q = edge + outward * d
			if RoadSurface.sample(net.field, q.x, q.y + 0.6, q.z, hint) then
				return
			end
			local smooth, other = groundAt(q.x, q.z, q.y)
			count += 1
			if not smooth and not other then
				bare += 1
				example = `nothing beside {name}`
			elseif smooth and smooth > (other or -math.huge) + 0.005 then
				over += 1
				example = `{d} m beside {name}`
			end
		end
	end
	for _, road in net.roads do
		for s = 0.5, road.surface.length - 0.5, 0.25 do
			local covered = false
			for _, structure in road.structures do
				covered = covered or (s > structure.from - 0.4 and s < structure.to + 0.4)
			end
			local left, right = RoadSurface.widths(road.surface, s)
			local middle = RoadSurface.at(road.surface, s, 0)
			for _, u in if covered then {} else { -left, right } do
				local edge = RoadSurface.at(road.surface, s, u)
				local outward = vector.normalize(vector.create(edge.x - middle.x, 0, edge.z - middle.z))
				check(edge, outward, `{road.id} at {s} m, side {math.sign(u)}`)
			end
		end
	end
	for _, node in net.nodes do
		for i, a in node.outline do
			local b = node.outline[i % #node.outline + 1]
			local d = b - a
			if vector.magnitude(d) > 0.05 then
				local outward = vector.normalize(vector.create(d.z, 0, -d.x))
				if vector.dot(outward, (a + b) / 2 - node.position) < 0 then
					outward = -outward
				end
				for k = 1, 3 do
					check(a + d * (k / 4), outward, `junction {node.id}`)
					-- Wheels find no road there, so the floor may not reach far below the sidewalk either
					local q = a + d * (k / 4) + outward * 0.4
					if not RoadSurface.sample(net.field, q.x, q.y + 0.6, q.z, hint) then
						deep += if groundAt(q.x, q.z, q.y) then 1 else 0
					end
				end
			end
		end
	end
	print(`   edges: {count} points, {bare} bare, {over} overhung, {deep} deep below a sidewalk`)
	T.truthy(count > 300000 and over == 0, `{over} of {count}, such as {example}`)
	T.truthy(deep == 0, `{deep} places`)
	T.truthy(bare <= 6, `{bare} of {count}, such as {example}`)
end)

T.test("the face of the kerb is even: nothing stands out that could stop a car sliding along it", function()
	local count, worst, where = 0, 0, ""
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		for _, side in if road.class.sidewalk > 0 then { -1, 1 } else {} do
			local last: number? = nil
			for s = edge.s0 + edge.trim0 + 0.5, edge.s1 - edge.trim1 - 0.5, 0.15 do
				local left, right = RoadSurface.widths(road.surface, s)
				local at = RoadSurface.at(road.surface, s, if side < 0 then -left else right)
				local middle = RoadSurface.at(road.surface, s, 0)
				local outward = vector.normalize(vector.create(at.x - middle.x, 0, at.z - middle.z))
				-- Where the sidewalk begins, seen from the road; only where the kerb is high
				local begins: number? = nil
				for d = -0.12, 0.08, 0.01 do
					local q = at + outward * d
					local _, top = groundAt(q.x, q.z, q.y)
					if not begins and top and top > q.y + 0.1 then
						begins = d
					end
				end
				-- Not where it is lowered
				local behind = at + outward * 0.08
				local _, height = groundAt(behind.x, behind.z, behind.y)
				if not height or height < behind.y + 0.145 then
					begins = nil
				end
				if begins and last then
					count += 1
					if math.abs(begins - last) > worst then
						worst, where = math.abs(begins - last), `{road.id} at {s} m, side {side}`
					end
				end
				last = begins
			end
		end
	end
	print(`   kerb: {count} points, the face jumps by {math.round(worst * 1000)} mm at most ({where})`)
	T.truthy(count > 30000 and worst < 0.025, `{worst} m, {where}`)
end)

T.test("a sidewalk has no steps, also where it is lowered", function()
	local count = 0
	for _, edge in net.edges do
		local road = net.roads[edge.road]
		for _, side in if road.class.sidewalk > 0 then { -1, 1 } else {} do
			for _, d in { 0.3, road.class.sidewalk - 0.3 } do
				local last: number? = nil
				for s = edge.s0 + edge.trim0 + 0.2, edge.s1 - edge.trim1 - 0.2, 0.1 do
					local left, right = RoadSurface.widths(road.surface, s)
					local at = RoadSurface.at(road.surface, s, if side < 0 then -left else right)
					local middle = RoadSurface.at(road.surface, s, 0)
					local q = at + vector.normalize(vector.create(at.x - middle.x, 0, at.z - middle.z)) * d
					local _, top = groundAt(q.x, q.z, q.y)
					local height = if top then top - at.y else nil
					for _, structure in road.structures do
						if s > structure.from - 0.3 and s < structure.to + 0.3 then
							height = nil
						end
					end
					if height and last then
						count += 1
						T.truthy(math.abs(height - last) < 0.035, `{road.id} at {s} m, side {side}: {height - last} m`)
					end
					last = height
				end
			end
		end
	end
	T.truthy(count > 50000, `{count}`)
end)

T.test("every catalogue car drives into every driveway without its belly touching", function()
	-- Everything solid, also of the buildings
	local solid: { [number]: { any } } = table.clone(cells)
	local own: { [number]: boolean } = {}
	for _, p in town.primitives do
		if p.group == "surface" or p.group == "barrier" then
			local reach = vector.abs(p.right) * p.size.x / 2
				+ vector.abs(p.up) * p.size.y / 2
				+ vector.abs(p.back) * p.size.z / 2
			for x = (p.position.x - reach.x) // CELL, (p.position.x + reach.x) // CELL do
				for z = (p.position.z - reach.z) // CELL, (p.position.z + reach.z) // CELL do
					local k = key(x * CELL, z * CELL)
					if not own[k] then
						own[k] = true
						solid[k] = table.clone(solid[k] or {})
					end
					table.insert(solid[k], p)
				end
			end
		end
	end
	local crossings, steepest, least, where = 0, 0, math.huge, ""
	for index, deck in driveways do
		local across = deck.right - deck.left
		local width = vector.magnitude(across)
		local into = vector.normalize(vector.create(deck.back.x, 0, deck.back.z))
		local side = vector.normalize(vector.create(across.x, 0, across.z))
		local ways = 0
		for _, share in if width > 6 then { 0, 0.25, 0.5, 0.75, 1 } else { 0.5 } do
			-- Between the ramps, which lie on the outer 1.2 m of a wide driveway
			local origin = deck.left + across * (if width > 6 then (2.15 + (width - 4.3) * share) / width else share)
			local rows: { [number]: { number } } = {}
			-- Height of the ground every 5 cm along five lines across the kerb, z = 0 at the front of the driveway
			local half = 0.8
			for line = -2, 2 do
				local row: { number } = {}
				for k = -160, 100 do
					local q = origin + side * (half * line / 2) + into * (k * 0.05)
					local verge = false
					local top = -math.huge
					for _, p in solid[key(q.x, q.z)] or {} do
						if p.group == "surface" or p.group == "barrier" then
							local low, high = span(p, q.x, q.z)
							if low and low < origin.y + 0.5 and high > origin.y - 0.8 then
								if high > top then
									top, verge = high, p.style == "verge"
								end
							end
						end
					end
					-- Beyond a narrow lane there is no room for the rear wheels
					row[k + 161] = if verge and k * 0.05 < -3.3 then -math.huge else top
				end
				rows[line] = row
			end
			-- A pole or a wall: the driver takes another way
			local blocked = false
			for line = -2, 2 do
				for k = 61, 241 do
					blocked = blocked or rows[line][k] > origin.y + 1
				end
			end
			if blocked then
				continue
			end
			ways += 1
			for line = -2, 2 do
				local row = rows[line]
				for k = 41, 221 do -- from 6 m in front of it to 3 m inside: no step for the wheel
					if row[k] > -math.huge and row[k + 1] > -math.huge then
						steepest = math.max(steepest, math.abs(row[k + 1] - row[k]))
						T.truthy(
							math.abs(row[k + 1] - row[k]) < 0.045,
							`driveway {index} at {origin}: step of {row[k + 1] - row[k]} m, {(k - 161) * 0.05} m inside`
						)
					end
				end
			end
			for _, entry in Catalog.list() do
				local spec = entry.spec
				local wheelbase = spec.wheelbase
				local clearance = math.clamp(spec.aero.referenceHeight, 0.08, 0.35) -- as ChassisBuilder.shell
				local radius = spec.frontTire.radius
				-- The wheel touches ahead of its axle first
				local function axle(line: number, z: number): number
					local best = -math.huge
					if (rows[line][math.round(z / 0.05) + 161] or best) == best then
						return best -- nothing below the axle
					end
					for k = math.ceil((z - radius * 0.9) / 0.05), math.floor((z + radius * 0.9) / 0.05) do
						local d = k * 0.05 - z
						best = math.max(
							best,
							(rows[line][k + 161] or -math.huge) - radius + math.sqrt(radius * radius - d * d)
						)
					end
					return best
				end
				for front = -2.5, wheelbase + 0.6, 0.1 do
					local rear = front - wheelbase
					local fl, fr, rl, rr = axle(-2, front), axle(2, front), axle(-2, rear), axle(2, rear)
					if math.min(fl, fr, rl, rr) == -math.huge then
						continue -- a narrow lane: that car has to turn in
					end
					crossings += 1
					local middle, half62 = (front + rear) / 2, wheelbase * 0.31
					for line = -2, 2 do
						for k = math.ceil((middle - half62) / 0.05), math.floor((middle + half62) / 0.05) do
							local t = (k * 0.05 - rear) / wheelbase
							local belly = (rl + rr) / 2 * (1 - t) + (fl + fr) / 2 * t
							belly += ((fr - fl) + (rr - rl)) / 2 * (line / 4) + clearance
							local gap = belly - rows[line][k + 161]
							if gap < least then
								least, where = gap, `{entry.id} in driveway {index} at {origin}`
							end
						end
					end
				end
			end
		end
		T.truthy(ways >= (if width > 6 then 2 else 1), `driveway {index} at {deck.left}: {ways} ways in`)
	end
	print(
		`   driveways: {#driveways}, {crossings} poses, step up to {math.round(steepest * 1000)} mm, least gap {math.round(
			least * 1000
		)} mm, {where}`
	)
	T.truthy(#driveways > 80 and crossings > 20000, `{#driveways}, {crossings}`)
	T.truthy(least > 0.01, `{least} m below {where}`)
end)

T.test("junctions, lots and road ends have a floor", function()
	local count, holes, example = 0, 0, ""
	eachPavement(0.8, 0.1, function(at, name)
		local top = topAt(at, "surface")
		count += 1
		if not top or math.abs(top - at.y) > 0.07 then
			holes += 1
			example = name
		end
	end)
	print(`   floor: {count} points, {holes} holes`)
	T.truthy(holes <= 10, `{holes} holes, such as {example}`)
end)

T.test("a barrier stands wherever the ground falls more than 3 m, and along bridges", function()
	local needed = 0
	for _, road in net.roads do
		for s = 1, road.surface.length - 1, 2 do
			local bridge, covered = onBridge(road, s), false
			for _, structure in road.structures do
				covered = covered or (s > structure.from - 0.1 and s < structure.to + 0.1)
			end
			local left, right = RoadSurface.widths(road.surface, s)
			local middle = RoadSurface.at(road.surface, s, 0)
			for _, u in { -left, right } do
				local edge = RoadSurface.at(road.surface, s, u)
				local outward = vector.normalize(vector.create(edge.x - middle.x, 0, edge.z - middle.z))
				local drop = 0
				if not covered then
					for d = 3, 12, 1.5 do
						local q = edge + outward * d
						local y = Ground.height(ground, q.x, q.z)
						for _, p in cells[key(q.x, q.z)] or {} do
							if p.group == "surface" then
								local low, high = span(p, q.x, q.z)
								y = if low and high < edge.y + 3 then math.max(y, high) else y
							end
						end
						drop = math.max(drop, edge.y - y)
					end
				end
				if drop > 3 or bridge then
					needed += 1
					local found = false
					for d = 0.1, if bridge then 0.6 else 5.2, 0.2 do
						local q = edge + outward * d
						for _, p in cells[key(q.x, q.z)] or {} do
							if p.group == "barrier" and not found then
								local low, high = span(p, q.x, q.z)
								found = low ~= nil and high > edge.y + 0.6 and low < edge.y + 0.3
							end
						end
					end
					T.truthy(found, `{road.id} at {s} m: {drop} m deep, no barrier`)
				end
			end
		end
	end
	T.truthy(needed > 500, `{needed} places`)
end)

T.test("the road in front of a bridge stands on a foot", function()
	local high = 0
	for _, road in net.roads do
		for s = 0.5, road.surface.length, 0.5 do
			local covered = false
			for _, structure in road.structures do
				covered = covered or (s > structure.from - 0.1 and s < structure.to + 0.1)
			end
			local left, right = RoadSurface.widths(road.surface, s)
			for _, u in { -left + 0.3, 0.2, right - 0.3 } do
				local at = RoadSurface.at(road.surface, s, u)
				local terrain = Ground.height(ground, at.x, at.z)
				if not covered and at.y - terrain > 1.6 then
					high += 1
					local lowest = math.huge
					for _, p in cells[key(at.x, at.z)] or {} do
						local low, top = span(p, at.x, at.z)
						if low and top < at.y + 0.3 then
							lowest = math.min(lowest, low)
						end
					end
					T.truthy(lowest < terrain + 0.1, `{road.id} at {s} m floats {lowest - terrain} m above the ground`)
				end
			end
		end
	end
	T.truthy(high > 20, `{high} places`)
end)

T.test("the whole road network can be reached from the garage, over steps of 10 cm at most", function()
	local STEP, LAYER = 0.5, 3
	local start = world.stations[1].position
	local seen: { [number]: number } = {}
	local xs, zs, ys = { 0 }, { 0 }, { start.y }
	local function id(i: number, j: number): number
		return (i + 20000) * 100000 + j + 20000
	end
	-- The highest part a car would stand on, nil for no part or a wall
	local function floor(x: number, z: number, y: number): number?
		local top = -math.huge
		for _, p in cells[key(x, z)] or {} do
			if p.group ~= "prop" and p.group ~= "marking" then
				local low, high = span(p, x, z)
				if low and low < y + 0.6 and high > top then
					top = high
				end
			end
		end
		return if math.abs(top - y) <= 0.1 then top else nil
	end
	seen[id(0, 0)] = start.y
	local upper: { [number]: number } = {} -- a second road above or below one that was seen
	local head = 1
	while head <= #xs do
		local i, j, y = xs[head], zs[head], ys[head]
		head += 1
		for side = 0, 3 do
			local ni = i + (if side == 0 then 1 elseif side == 1 then -1 else 0)
			local nj = j + (if side == 2 then 1 elseif side == 3 then -1 else 0)
			local k = id(ni, nj)
			local before = seen[k]
			local map = if before and math.abs(before - y) > LAYER then upper else seen
			if not map[k] then
				local top = floor(start.x + ni * STEP, start.z + nj * STEP, y)
				if top then
					map[k] = top
					table.insert(xs, ni)
					table.insert(zs, nj)
					table.insert(ys, top)
				end
			end
		end
	end
	local function reached(p: vector): boolean
		local i, j = math.round((p.x - start.x) / STEP), math.round((p.z - start.z) / STEP)
		for di = -1, 1 do
			for dj = -1, 1 do
				for _, map in { seen, upper } do
					local y = map[id(i + di, j + dj)]
					if y and math.abs(y - p.y) < 0.5 then
						return true
					end
				end
			end
		end
		return false
	end
	print(`   flood: {#xs} cells`)
	for _, station in world.stations do
		T.truthy(reached(station.position), `{station.id} is cut off from the garage`)
	end
	for _, lane in net.lanes do
		local p = RoadNetwork.lanePoint(net, lane, RoadNetwork.laneLength(net, lane) / 2)
		T.truthy(
			reached(p),
			`lane {lane.index} of {net.roads[net.edges[lane.edge].road].id} is cut off from the garage`
		)
	end
end)

T.test("pavement parts meet without edges that could catch the belly of a car", function()
	local worst, edges, where = 0, 0, ""
	for _, road in net.roads do
		for _, share in { 0.04, 0.25, 0.75, 0.96 } do
			local last: number? = nil
			for s = 0, road.surface.length, 0.25 do
				local left, right = RoadSurface.widths(road.surface, s)
				local p = RoadSurface.at(road.surface, s, -left + (left + right) * share)
				local top = topAt(p, "surface")
				local off = if top then top - p.y else nil
				if off and last then
					local step = math.abs(off - last)
					edges += if step > 0.012 then 1 else 0
					if step > worst then
						worst, where = step, `{road.id} at {s} m`
					end
				end
				last = off
			end
		end
	end
	print(`   seams: {edges} above 12 mm, at most {math.round(worst * 1000)} mm ({where})`)
	T.truthy(worst < 0.03, `{worst} m, {where}`)
	T.truthy(edges < 400, `{edges} edges`)
end)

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
	local palette: Voxels.Palette<string> =
		{ air = "air", grass = "grass", forest = "forest", rock = "rock", earth = "earth", bed = "bed" }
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
