--!strict
--[[
	Plants of the first district. The rules are measured again here from the roads, parts and meshes themselves, not from
	the grid (Land) the plants were placed with.
]]
local Alignment = require("../src/world/roads/Alignment")
local FirstDistrictGround = require("../src/world/ground/FirstDistrictGround")
local Ground = require("../src/world/ground/Ground")
local Land = require("../src/world/vegetation/Land")
local MeshCodec = require("../src/roblox/MeshCodec")
local Primitives = require("../src/world/Primitives")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadParts = require("../src/world/ground/RoadParts")
local RoadSurface = require("../src/world/roads/RoadSurface")
local RoadTypes = require("../src/world/roads/RoadTypes")
local Shapes = require("../src/world/vegetation/Shapes")
local SignalParts = require("../src/world/traffic/SignalParts")
local Species = require("../src/world/vegetation/Species")
local T = require("./support/T")
local Town = require("../src/world/buildings/Town")
local Vegetation = require("../src/world/vegetation/Vegetation")
local Voxels = require("../src/world/ground/Voxels")
local World = require("../src/world/World")

local world = World.load("district")
local net = assert(world.network)
local started = os.clock()
local parts, builtGround, builtPlanting = World.build(world)
local buildTime = os.clock() - started
local ground, planting = assert(builtGround), assert(builtPlanting)

-- What the world was before the first plant
local bare = Ground.build(net, FirstDistrictGround)
local town = Town.generate(net, function(x: number, z: number): number
	return Ground.height(bare, x, z)
end)
local before = RoadParts.generate(net, bare, Town.driveways(town))
table.move(town.primitives, 1, #town.primitives, #before + 1, before)
local signals = SignalParts.generate(net).primitives
table.move(signals, 1, #signals, #before + 1, before)

type Item = {
	name: string,
	species: Species.Species,
	at: vector,
	plant: Vegetation.Plant,
	scale: number,
	turn: number,
	radius: number, -- as drawn, from the mesh
	top: number,
	clear: number,
}
local items: { Item } = {}
local masses: { Vegetation.Mass } = {}
local reach: { [string]: number } = {}
for name, shape in Shapes.MESHES do
	local r = 0
	for _, p in shape.positions do
		r = math.max(r, math.sqrt(p.x * p.x + p.z * p.z))
	end
	reach[name] = r
end
for index in planting.cells do
	local cell = assert(Vegetation.decode(planting, index))
	for _, list in { cell.forest, cell.lone, cell.ground } do
		for _, plant in list do
			local species = Species.KINDS[plant.species]
			local at = plant.position
			local scale, turn = Species.look(species, plant.byte, at.x, at.z)
			local name = Species.meshOf(species, plant.byte)
			local shape = Shapes.MESHES[name]
			table.insert(items, {
				name = plant.species,
				species = species,
				at = at,
				plant = plant,
				scale = scale,
				turn = turn,
				radius = reach[name] * scale,
				top = shape.high.y * scale,
				clear = math.max(shape.low.y * scale, 0),
			})
		end
	end
	table.move(cell.masses, 1, #cell.masses, #masses + 1, masses)
end

-- Something by squares on the map
type Bins<V> = { [number]: { V } }
local BIN = 16
local function key(x: number, z: number): number
	return (x // BIN + 512) * 1024 + z // BIN + 512
end
local function insert(bins: any, x: number, z: number, value: any)
	local list = bins[key(x, z)]
	if not list then
		list = {}
		bins[key(x, z)] = list
	end
	table.insert(list, value)
end
local function visit(bins: any, x: number, z: number, r: number, run: (any) -> ())
	for i = (x - r) // BIN, (x + r) // BIN do
		for j = (z - r) // BIN, (z + r) // BIN do
			for _, value in (bins[(i + 512) * 1024 + j + 512] or {}) :: { any } do
				run(value)
			end
		end
	end
end

local tall: Bins<Item> = {} -- plants that can hide a car
local solid: Bins<vector> = {} -- feet of trunks
local soil: { Primitives.Primitive } = {}
for _, item in items do
	if item.top > 0.6 then
		insert(tall, item.at.x, item.at.z, item)
	end
end
for i = #before + 1, #parts do
	table.insert(soil, parts[i])
end
for _, item in items do
	for _, trunk in Vegetation.trunks(item.plant) do
		local foot = trunk.position - trunk.right * (trunk.size.x / 2)
		insert(solid, foot.x, foot.z, foot)
	end
end

local function paved(x: number, z: number): number?
	local best: number? = nil
	-- Bridges and what lies below them have different heights.
	for y = 0, 260, 5 do
		best = best or (RoadSurface.sample(net.field, x, y, z, RoadSurface.newHint()))
	end
	return best
end
-- Cheap answer first: is there a road at all?
local edges: Bins<{ number }> = {}
for _, road in net.roads do
	for s = 0, road.surface.length, 2 do
		local p = RoadSurface.at(road.surface, s, 0)
		local left, right = RoadSurface.widths(road.surface, s)
		insert(edges, p.x, p.z, { p.x, p.z, math.max(left, right) })
	end
end
-- Exact up to `far` (24 m)
local function besideRoad(x: number, z: number, far: number?): number
	local best: number = 99
	visit(edges, x, z, far or 24, function(edge)
		best = math.min(best, math.sqrt((edge[1] - x) ^ 2 + (edge[2] - z) ^ 2) - edge[3])
	end)
	return best
end

T.test("nothing the town, the roads or the signals consist of has changed", function()
	for i, p in before do
		local now = parts[i]
		if now.style ~= p.style or now.position ~= p.position or now.size ~= p.size or now.up ~= p.up then
			error(`part {i} ({p.style}) is different`)
		end
	end
	for i, h in bare.heights do
		if ground.heights[i] ~= h then
			error("the ground has another shape")
		end
	end
end)

T.test("the same world twice, also after the way through text", function()
	local _, again, twice = World.build(world)
	local a, b = Vegetation.write(planting), Vegetation.write(assert(twice))
	T.truthy(buffer.tostring(a) == buffer.tostring(b), "plants")
	T.truthy(
		buffer.tostring(assert(ground.cover).kinds) == buffer.tostring(assert(assert(again).cover).kinds),
		"kinds of ground"
	)
	for _, size in { 0, 1, 2, 3, 4, 255 } do
		local data = buffer.create(size)
		for i = 0, size - 1 do
			buffer.writeu8(data, i, (i * 37 + 200) % 256)
		end
		local text = Vegetation.text(data)
		T.truthy(#text % 4 == 0 and buffer.tostring(MeshCodec.base64(text)) == buffer.tostring(data), `{size} bytes`)
	end
	local back = Vegetation.read(MeshCodec.base64(Vegetation.text(a)))
	T.truthy(buffer.tostring(Vegetation.write(back)) == buffer.tostring(a), "read and write")
end)

T.test("no leaf and no trunk reaches over the pavement", function()
	local checked = 0
	for _, item in items do
		if besideRoad(item.at.x, item.at.z) > item.radius + 3 then
			continue
		end
		checked += 1
		local c, s = math.cos(item.turn), math.sin(item.turn)
		local positions = Shapes.MESHES[Species.meshOf(item.species, item.plant.byte)].positions
		local hint = RoadSurface.newHint()
		for i = 1, #positions, 2 do
			local p = positions[i] * item.scale
			local x, z = item.at.x + p.x * c + p.z * s, item.at.z + p.z * c - p.x * s
			local y = RoadSurface.sample(net.field, x, item.at.y + 1, z, hint)
			if y then
				error(`{item.name} at {item.at}: leaf {p.y + item.at.y - y} m above the road`)
			end
		end
	end
	T.truthy(checked > 5000, `{checked} plants beside roads`)
	for _, mass in masses do
		-- Upright extent; what leans is far away
		local half = mass.size / 2
		for _, at in { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local x, z = mass.position.x + at[1] * half.x * 0.9, mass.position.z + at[2] * half.z * 0.9
			if
				besideRoad(x, z) < 1 and RoadSurface.sample(net.field, x, mass.position.y + 2, z, RoadSurface.newHint())
			then
				error(`a piece of forest covers the road at {x}, {z}`)
			end
		end
	end
end)

T.test("trunks: every tree has one below its crown, 3 m from the pavement, solid", function()
	local served = 0
	-- The server's trunks, to be found again below the crowns the devices build
	local known: { [string]: { vector } } = {}
	local function near(p: vector): { vector }
		local place = `{p.x // 4} {p.z // 4}`
		known[place] = known[place] or {}
		return known[place]
	end
	for _, p in soil do
		if p.group == "barrier" then
			table.insert(near(p.position), p.position)
		end
	end
	for _, item in items do
		local trunks = Vegetation.trunks(item.plant)
		local isTree = item.species.stage ~= "ground"
		T.equal(#trunks > 0, isTree, item.name)
		served += if item.plant.served then #trunks else 0
		for _, trunk in trunks do
			T.equal(trunk.group, "barrier")
			if item.plant.served then
				local off = math.huge
				for _, p in near(trunk.position) do
					local d = p - trunk.position
					off = math.min(off, math.max(math.abs(d.x), math.abs(d.z), math.abs(d.y) / 5))
				end
				T.truthy(off < 0.02, `the trunk of the server stands {off} m beside the crown at {item.at}`)
			end
			T.equal((Species.STYLES[trunk.style] or {} :: any).damage, "tree", trunk.style)
			local top = trunk.position + trunk.right * (trunk.size.x / 2)
			T.truthy(top.y - item.at.y > item.clear, `{item.name}: the crown floats`)
			local distance = besideRoad(trunk.position.x, trunk.position.z)
			if distance < 4 then
				for k = 1, 16 do
					local a = k * math.pi / 8
					local x, z = trunk.position.x + math.cos(a) * 2.4, trunk.position.z + math.sin(a) * 2.4
					T.truthy(
						not RoadSurface.sample(net.field, x, item.at.y + 1, z, RoadSurface.newHint()),
						`{item.name} at {item.at} is too close to the road`
					)
				end
			end
			-- Close ones are known to the server.
			T.truthy(item.plant.served or distance > 10, `the server does not know the tree at {item.at}`)
		end
	end
	local own = 0
	for _, p in soil do
		if p.group == "barrier" then
			own += 1
			T.truthy(p.streams, "a trunk must not be persistent")
		else
			T.equal(p.group, "prop")
		end
	end
	T.equal(own, served, "trunks of the server")
end)

T.test("nothing floats, nothing is buried", function()
	local rice = 0
	for _, item in items do
		local y = Ground.height(ground, item.at.x, item.at.z)
		if item.name == "rice" then
			rice += 1
			T.between(item.at.y - y, -0.02, 0.8, `rice at {item.at}`)
		elseif item.name == "grass" then
			-- Tufts stand on the verge, which lies up to 0.6 m above the terrain.
			T.between(item.at.y - y, -0.45, 0.75, `grass at {item.at}`)
		else
			T.between(item.at.y - y, -0.55, 0.2, `{item.name} at {item.at}`)
		end
		for _, trunk in Vegetation.trunks(item.plant) do
			local foot = trunk.position - trunk.right * (trunk.size.x / 2)
			T.truthy(foot.y < Ground.height(ground, foot.x, foot.z) - 0.1, `{item.name} at {item.at}: trunk in the air`)
		end
	end
	T.truthy(rice > 500, `{rice} squares of rice`)
	for _, p in soil do
		if p.style == "field_bank" or p.style == "paddy_water" then
			local top = p.position.y + p.size.y / 2
			local bottom = p.position.y - p.size.y / 2
			for i = -1, 1 do
				for j = -1, 1 do
					local x = p.position.x + (p.right.x * p.size.x * i + p.back.x * p.size.z * j) / 2
					local z = p.position.z + (p.right.z * p.size.x * i + p.back.z * p.size.z * j) / 2
					local y = Ground.height(ground, x, z)
					T.between(top - y, 0, 0.85, `{p.style} at {x}, {z}`)
					T.truthy(p.style == "paddy_water" or bottom < y, `bank above the ground at {x}, {z}`)
				end
			end
		end
	end
end)

T.test("nothing grows in houses, on tracks or in the river", function()
	local bodies: Bins<Primitives.Primitive> = {}
	for _, p in before do
		if p.style ~= "wire" and (p.group == "barrier" or p.group == "surface") then
			local r = (math.abs(p.right.x) + math.abs(p.right.z)) * p.size.x / 2
				+ (math.abs(p.up.x) + math.abs(p.up.z)) * p.size.y / 2
				+ (math.abs(p.back.x) + math.abs(p.back.z)) * p.size.z / 2
			if p.style ~= "verge" then
				for i = (p.position.x - r) // BIN, (p.position.x + r) // BIN do
					for j = (p.position.z - r) // BIN, (p.position.z + r) // BIN do
						insert(bodies, i * BIN, j * BIN, p)
					end
				end
			end
		end
	end
	local function within(p: Primitives.Primitive, at: vector, margin: number): boolean
		local d = at - p.position
		return math.abs(vector.dot(d, p.right)) < p.size.x / 2 + margin
			and math.abs(vector.dot(d, p.up)) < p.size.y / 2 + margin
			and math.abs(vector.dot(d, p.back)) < p.size.z / 2 + margin
	end
	for _, item in items do
		local tree = item.species.stage ~= "ground"
		for _, p in bodies[key(item.at.x, item.at.z)] or {} do
			for h = 0.1, item.top, 0.8 do
				if within(p, item.at + vector.create(0, h, 0), 0.05) then
					error(`{item.name} at {item.at} stands in {p.style}`)
				end
			end
		end
		if tree then
			for k = 1, 8 do
				local a = k * math.pi / 4
				local leaf = item.at
					+ vector.create(
						math.cos(a) * item.radius * 0.7,
						(item.clear + item.top) / 2,
						math.sin(a) * item.radius * 0.7
					)
				for _, p in bodies[key(leaf.x, leaf.z)] or {} do
					if within(p, leaf, 0) then
						error(`crown of {item.name} at {item.at} reaches into {p.style}`)
					end
				end
			end
		end
	end
	for _, corridor in net.corridors do
		for s = 0, corridor.alignment.length, 2 do
			local x, z = Alignment.point(corridor.alignment, s)
			local y = RoadNetwork.corridorHeight(corridor, s)
			visit(solid, x, z, corridor.halfWidth, function(foot)
				local d = math.sqrt((foot.x - x) ^ 2 + (foot.z - z) ^ 2)
				-- Above the tunnels of the railway there is forest.
				if d < corridor.halfWidth and foot.y < y + 6 then
					error(`trunk in the {corridor.kind} at {foot}`)
				end
			end)
		end
	end
	for _, item in items do
		if item.name ~= "reed" then
			local i = math.round((item.at.x - ground.x0) / ground.step)
			local j = math.round((item.at.z - ground.z0) / ground.step)
			local level = ground.water[j * ground.nx + i + 1]
			T.truthy(
				not level or level < Ground.height(ground, item.at.x, item.at.z) + 0.1,
				`{item.name} at {item.at} in water`
			)
		end
	end
end)

-- What blocks the line from an eye 1.1 m above the road to something `high` m above it?
local function hidden(eye: vector, target: vector): Item?
	local d = target - eye
	local flat = math.sqrt(d.x * d.x + d.z * d.z)
	local found: Item? = nil
	local step = 5
	for t = 0, flat, step do
		local p = eye + d * (t / flat)
		visit(tall, p.x, p.z, 5.5 + step / 2, function(item)
			local along = ((item.at.x - eye.x) * d.x + (item.at.z - eye.z) * d.z) / (flat * flat)
			if along <= 0 or along >= 1 then
				return
			end
			local q = eye + d * along
			local across = math.sqrt((item.at.x - q.x) ^ 2 + (item.at.z - q.z) ^ 2)
			local bottom, top = item.at.y + item.clear, item.at.y + item.top
			-- The middle of the crown; single leaves at its edge hide nothing. Below it stands the trunk.
			if across < item.radius * 0.75 and q.y > bottom and q.y < top then
				found = item
			elseif across < 0.25 and q.y > item.at.y and q.y < top then
				found = item
			end
		end)
	end
	return found
end

local EYE = vector.create(0, 1.1, 0)
local function laneAt(road: RoadTypes.Road, s: number, way: number): vector
	local class = road.class
	local u = if class.backward == 0 then 0 else -way * (class.median / 2 + class.laneWidth / 2)
	return (RoadSurface.at(road.surface, math.clamp(s, 0, road.surface.length), u))
end

T.test("a driver at the speed limit sees far enough to stop, in every bend", function()
	for _, road in net.roads do
		local v = road.class.limit / 3.6
		local stop = 2.5 * v + v * v / (2 * 0.33 * 9.81) -- reaction, then braking on a wet road
		for s = 0, road.surface.length, 7 do
			for _, way in { -1, 1 } do
				local eye, target = laneAt(road, s, way) + EYE, laneAt(road, s + way * stop, way) + EYE
				local item = hidden(eye, target)
				if item then
					error(`{road.id} at {s} m, way {way}: {item.name} at {item.at} hides the road ahead`)
				end
			end
		end
	end
end)

T.test("junctions, crossings and signals are open to view", function()
	local housings: { vector } = {}
	for _, p in signals do
		if p.style == "signal_housing" then
			table.insert(housings, p.position)
		end
	end
	T.truthy(#housings > 10)
	local looks, trains = 0, 0
	local function look(eye: vector, target: vector, what: string)
		looks += 1
		local item = hidden(eye, target)
		if item then
			error(`{what}: {item.name} at {item.at} is in the way`)
		end
	end
	for _, node in net.nodes do
		for i, arm in node.arms do
			local edge = net.edges[arm.edge]
			local road = net.roads[edge.road]
			local from, away = if arm.atStart then edge.s0 else edge.s1, if arm.atStart then 1 else -1
			local eye = laneAt(road, from + away * (arm.stopLine + 2.2), -away) + EYE
			for k, other in node.arms do
				if k ~= i then
					local otherEdge = net.edges[other.edge]
					local otherRoad = net.roads[otherEdge.road]
					local at, way =
						if other.atStart then otherEdge.s0 else otherEdge.s1, if other.atStart then 1 else -1
					for _, d in { 14, 22, 30 } do
						look(eye, laneAt(otherRoad, at + way * d, -way) + EYE, `{node.id}, car {d} m away`)
					end
				end
			end
			for _, housing in housings do
				if node.control == "signal" and vector.magnitude(housing - node.position) < 38 then
					for _, d in { 20, 45, 75 } do
						look(laneAt(road, from + away * (arm.stopLine + d), -away) + EYE, housing, `{node.id}, signal`)
					end
				end
			end
			if node.control == "level_crossing" then
				for _, corridor in net.corridors do
					if corridor.kind == "rail" then
						local s = Alignment.nearest(corridor.alignment, node.position.x, node.position.z)
						for d = -90, 90, 12 do
							local x, z = Alignment.point(corridor.alignment, s + d)
							look(eye, vector.create(x, node.position.y + 1.5, z), `{node.id}, train`)
							trains += 1
						end
					end
				end
			end
		end
	end
	T.truthy(looks > 700 and trains > 60, `{looks} looks, {trains} along the rails`)
end)

T.test("a car that does not follow the bend meets no trunk behind the edge", function()
	local rails: Bins<Primitives.Primitive> = {}
	for _, p in before do
		if p.style == "barrier_collider" then
			for t = -p.size.z / 2, p.size.z / 2, 4 do
				local at = p.position + p.back * t
				insert(rails, at.x, at.z, p)
			end
		end
	end
	local runs = 0
	for _, road in net.roads do
		if road.class.id == "street" or road.class.id == "alley" or road.class.id == "main" then
			continue
		end
		for s = 0, road.surface.length, 11 do
			local dx, dz = Alignment.forward(Alignment.state(road.alignment, s).heading)
			for _, way in { -1, 1 } do
				local start = laneAt(road, s, way)
				local out = 0 -- m driven until beside the road
				for t = 1, 90 do
					local x, z = start.x + dx * way * t, start.z + dz * way * t
					if out == 0 and besideRoad(x, z) > 0.3 and not paved(x, z) then
						out = t
						runs += 1
					end
					local stopped = out > 0 and t > out + 5.5
					visit(rails, x, z, 4, function(p) -- may stand at the very edge
						local d = vector.create(x, p.position.y, z) - p.position
						stopped = stopped
							or math.abs(vector.dot(d, p.right)) < p.size.x / 2 + 0.5
								and math.abs(vector.dot(d, p.back)) < p.size.z / 2 + 0.5
					end)
					if out > 0 or stopped then
						if stopped then
							break
						end
						visit(solid, x, z, 1, function(foot)
							if (foot.x - x) ^ 2 + (foot.z - z) ^ 2 < 1 then
								error(`{road.id} at {s} m, way {way}: trunk at {foot}, {t - out} m behind the edge`)
							end
						end)
					end
				end
			end
		end
	end
	T.truthy(runs > 300, `{runs} runs`)
end)

T.test("the horizon beyond the valley is open from the car park at the summit", function()
	local lot
	for _, candidate in net.plan.lots do
		if candidate.id == "lookout_parking" then
			lot = candidate
		end
	end
	local open, all = 0, 0
	local eye = vector.create(assert(lot).x, net.nodeById.lookout.position.y, assert(lot).z) + EYE
	for degree = -40, 40, 5 do
		local to = net.nodeById.station.position - eye
		local a = math.rad(degree)
		local x, z = to.x * math.cos(a) - to.z * math.sin(a), to.z * math.cos(a) + to.x * math.sin(a)
		local flat = math.sqrt(x * x + z * z)
		-- The shoulder of the mountain itself hides everything below a fall of 0.05 to 0.07.
		local target = eye + vector.create(x / flat, -0.04, z / flat) * 220
		all += 1
		open += if hidden(eye, target) then 0 else 1
	end
	T.truthy(open >= all * 0.8, `{open} of {all} directions`)
end)

T.test("blades of terrain grass stay away from the pavement, paddies are mud", function()
	local cover = assert(ground.cover)
	local count = 0
	for i = 0, buffer.len(cover.kinds) - 1, 3 do
		local kind = buffer.readu8(cover.kinds, i)
		T.between(kind, 1, 10, "kind of ground")
		if kind == Land.COVER.meadow or kind == Land.COVER.clearing then
			local x = cover.x0 + (i % cover.nx + 0.5) * cover.step
			local z = cover.z0 + (i // cover.nx + 0.5) * cover.step
			if besideRoad(x, z) < 1.8 then
				count += 1
				T.truthy(not paved(x, z), `long grass below the road at {x}, {z}`)
			end
		end
	end
	T.truthy(count < 60, `{count} squares of long grass at the edge of a road`)
	for _, p in soil do
		if p.style == "paddy_water" then
			local i = (p.position.x - cover.x0) // cover.step
			local j = (p.position.z - cover.z0) // cover.step
			T.equal(buffer.readu8(cover.kinds, j * cover.nx + i), Land.COVER.paddy)
		end
	end
end)

T.test("pieces of forest stand on the ground, none over the road or the water", function()
	local deepest, sum = 0, 0
	for _, mass in masses do
		local shape = Shapes.MESHES[mass.mesh]
		local right = vector.normalize(vector.create(1, 0, 0) - mass.up * mass.up.x)
		local back = vector.cross(right, mass.up)
		local function at(p: vector): vector
			return mass.position
				+ right * (p.x * mass.size.x)
				+ mass.up * (p.y * mass.size.y)
				+ back * (p.z * mass.size.z)
		end
		local rim = Shapes.rim(mass.mesh)
		local lowest = 0
		for _, p in rim do
			local q = at(p)
			local above = q.y - Ground.height(ground, q.x, q.z)
			lowest = math.min(lowest, above)
			T.truthy(p.y > shape.low.y - 1e-6 and above < 0.1, `{mass.mesh} at {mass.position}: edge {above} m up`)
		end
		T.truthy(#rim >= 6 and #rim <= #shape.positions / 3, `{mass.mesh}: {#rim} corners below`)
		for _, p in shape.positions do
			local q = at(p)
			local i = math.round((q.x - ground.x0) / ground.step)
			local j = math.round((q.z - ground.z0) / ground.step)
			local level = if i >= 0
					and i < ground.nx
					and j >= 0
					and j < ground.nz
				then ground.water[j * ground.nx + i + 1]
				else -math.huge
			T.truthy(level <= Ground.height(ground, q.x, q.z), `{mass.mesh} at {mass.position}: over the water`)
			T.truthy(not paved(q.x, q.z), `{mass.mesh} at {mass.position}: over the road`)
		end
		deepest = math.min(deepest, lowest)
		sum -= lowest
	end
	print(`   {#masses} pieces, lower edge up to {-deepest} m in the slope, mean {sum / #masses}`)
	T.truthy(#masses > 5000, "the forest is seen from afar")
end)

T.test("from afar the ground of a forest has the colour of crowns, at its place in the terrain", function()
	local cover = assert(ground.cover)
	local COVER = Land.COVER
	local deep, brown, lost = 0, 0, 0
	for i = 0, buffer.len(cover.kinds) - 1, 7 do
		local kind = buffer.readu8(cover.kinds, i)
		local x = cover.x0 + (i % cover.nx + 0.5) * cover.step
		local z = cover.z0 + (i // cover.nx + 0.5) * cover.step
		if kind == COVER.canopy then
			deep += 1
			T.truthy(not paved(x, z) and besideRoad(x, z, 48) > 34, `crowns beside the road at {x}, {z}`)
		elseif kind == COVER.cedar or kind == COVER.mixed or kind == COVER.bamboo then
			brown += 1
			lost += if besideRoad(x, z, 60) < 46 then 0 else 1 -- beside car parks, for example
		end
	end
	T.truthy(deep > 5000, `{deep} squares`)
	T.truthy(lost < brown * 0.02, `{lost} of {brown} brown squares of forest are far from any road`)
	local palette = { air = "", rock = "rock", bed = "bed" }
	for _, name in { "grass", "forest", "earth", "lawn", "paddy", "shingle", "canopy" } do
		(palette :: any)[name] = name
	end
	local names = { "grass", "lawn", "forest", "earth", "earth", "grass", "paddy", "earth", "shingle", "canopy" }
	local columns, rows = Voxels.count(ground)
	local same, all, crowns = 0, 0, 0
	for _, place in { { 0.3, 0.3 }, { 0.5, 0.6 }, { 0.6, 0.3 } } do
		local chunk = Voxels.chunk(ground, columns * place[1] // 1, rows * place[2] // 1, palette :: any)
		for a = 1, Voxels.CHUNK, 3 do
			for c = 1, Voxels.CHUNK, 3 do
				local x, z = (chunk.x + a - 0.5) * Voxels.SIZE, (chunk.z + c - 0.5) * Voxels.SIZE
				local top = ""
				for y = 1, chunk.ny do
					local here: any = chunk.material[a][y][c]
					top = if here ~= "" then here else top
				end
				if top == "rock" or top == "bed" then
					continue
				end
				local index = (z - cover.z0) // cover.step * cover.nx + (x - cover.x0) // cover.step
				all += 1
				crowns += if top == "canopy" then 1 else 0
				same += if top == names[buffer.readu8(cover.kinds, index)] then 1 else 0
			end
		end
	end
	T.truthy(all > 800 and crowns > 100 and same > all * 0.93, `{same} of {all} voxels, {crowns} of crowns`)
end)

T.test("a landscape of this region: what grows where", function()
	local count: { [string]: number } = {}
	local cherries: { [string]: number } = {}
	local station, shrine = net.nodeById.station.position, net.nodeById.shrine_temple.position
	local lane = net.roadById.old_lane
	local bamboo = 0
	for _, item in items do
		count[item.name] = (count[item.name] or 0) + 1
		if item.name == "cherry" then
			local where = if vector.magnitude(item.at - station) < 130
				then "station"
				elseif vector.magnitude(item.at - shrine) < 110 then "shrine"
				else "river"
			cherries[where] = (cherries[where] or 0) + 1
		elseif item.name == "bamboo" and bamboo == 0 then
			local _, off = Alignment.nearest(lane.alignment, item.at.x, item.at.z)
			T.truthy(off < 45, "bamboo grows at the old lane")
		end
	end
	for name in Species.KINDS do
		T.truthy((count[name] or 0) > 0, `no {name}`)
	end
	local names: { string } = {}
	for name, n in count do
		table.insert(names, `{name} {n}`)
	end
	table.sort(names)
	print(`   {table.concat(names, ", ")}`)
	T.truthy((cherries.station or 0) >= 3, "cherries at the station")
	T.truthy((cherries.shrine or 0) >= 3, "cherries at the shrine")
	T.truthy((cherries.river or 0) >= 10, "cherries at the river")
	T.truthy(count.cherry < 45, "a few cherries, not a park")
	T.between(count.cedar / (count.cedar + count.broad + count.pine), 0.4, 0.75, "plantations and mixed forest")
	T.truthy(count.bamboo > 150, "bamboo grove")
end)

T.test("budget: what a device shows beside every road, what is sent and what stays in memory", function()
	local persistent, streaming, plain = 0, 0, 0
	for _, p in parts do
		if p.streams then
			streaming += 1
		elseif p.group == "surface" or p.group == "barrier" then
			persistent += 1
		end
	end
	for _, p in before do
		if p.group == "surface" or p.group == "barrier" then
			plain += 1
		end
	end
	T.equal(persistent, plain, "persistent parts")
	T.truthy(#soil < 7500, `{#soil} parts of the server for plants`)
	local limits = { high = { 7000, 230000 }, low = { 3000, 100000 } }
	for _, tier in { "high", "low" } :: { Vegetation.Tier } do
		local mostParts: number, mostTriangles: number = 0, 0
		local sum, places = 0, 0
		for _, road in net.roads do
			for s = 0, road.surface.length, if tier == "high" then 150 else 30 do
				local p = RoadSurface.at(road.surface, s, 0)
				local shown, triangles = Vegetation.shown(planting, p.x, p.z, Vegetation.TIERS[tier])
				mostParts = math.max(mostParts, shown)
				mostTriangles = math.max(mostTriangles, triangles)
				sum += shown
				places += 1
			end
		end
		print(`   {tier}: at most {mostParts} parts, {mostTriangles} triangles; mean {math.round(sum / places)} parts`)
		T.truthy(mostParts < limits[tier][1], `{tier}: {mostParts} parts`)
		T.truthy(mostTriangles < limits[tier][2], `{tier}: {mostTriangles} triangles`)
	end
	local total = 0
	for name in Shapes.MESHES do
		T.truthy(Shapes.triangles(name) <= 170, name)
		total += Shapes.triangles(name)
	end
	T.truthy(total < 1100, `{total} triangles in all meshes`)
	local size = #Vegetation.text(Vegetation.write(planting))
	print(
		`   {#soil} parts of the server ({streaming} trunks), {persistent} persistent as before, {size // 1000} kB of text, {total} triangles in the meshes, world in {math.round(
			buildTime * 1000
		)} ms`
	)
	T.truthy(size < 1.1e6, `{size} characters`)
end)

T.finish()
