--!strict
--[[
	Visible dents on the real mesh of the hero car. What must stay whole is measured here from the vehicle data and from
	the mesh itself, not with the helpers of the module.
]]
local Catalog = require("../src/vehicles/Catalog")
local Codec = require("../src/damage/Codec")
local DamageModel = require("../src/damage/DamageModel")
local DamageTypes = require("../src/damage/Types")
local Deformation = require("../src/damage/Deformation")
local MeshCodec = require("../src/roblox/MeshCodec")
local Profile = require("../src/damage/Profile")
local State = require("../src/damage/State")
local T = require("./support/T")
local manifest: any = require("../src/roblox/meshes/tsurugane_setsuna_rs")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local V = vector.create
local profile = Profile.fromSpec(spec)
local ORIGIN = profile.meshOrigin
local FRONT, REAR = profile.centerZ - profile.halfLength, profile.centerZ + profile.halfLength
local W, GROUND = profile.halfWidth, profile.groundY

local parts: { [string]: MeshCodec.Geometry } = {}
for _, part in manifest.parts do
	if not MeshCodec.wheelRole(part.name, MeshCodec.pivot(part)) then
		local pieces = {}
		for i, name in part.chunks do
			pieces[i] = (require :: any)(`../src/roblox/meshes/tsurugane_setsuna_rs/{name}`)
		end
		parts[part.name] = MeshCodec.decode(part, MeshCodec.base64(table.concat(pieces)))
	end
end

local lamps: { Profile.Box } = {}
for _, name in { "light_front", "light_rear" } do
	for side = -1, 1, 2 do
		local low, high = vector.one * math.huge, vector.one * -math.huge
		for _, p in parts[name].positions do
			local at = p + parts[name].center + ORIGIN
			if at.x * side > 0 then
				low, high = vector.min(low, at), vector.max(high, at)
			end
		end
		table.insert(lamps, { center = (low + high) / 2, half = (high - low) / 2 })
	end
end
local plates = Deformation.plates(parts.plates, ORIGIN)
local guard = Deformation.guard(profile, lamps, plates)

type Hit = { p: vector, n: vector, material: string, kmh: number, mass: number?, width: number? }

local function dentsOf(hits: { Hit }): { DamageTypes.Dent }
	local s = State.new()
	for i, hit in hits do
		local n = vector.normalize(hit.n)
		DamageModel.apply(s, profile, {
			position = hit.p,
			normal = n,
			relativeVelocity = n * (-hit.kmh / 3.6),
			otherMass = hit.mass or math.huge,
			otherMaterial = hit.material :: any,
			time = i,
			width = hit.width,
		})
	end
	return s.dents
end

local function front(kmh: number): { Hit }
	return { { p = V(0, 0, FRONT), n = V(0, 0, 1), material = "wall", kmh = kmh } }
end
local function offset(kmh: number): { Hit }
	return { { p = V(-0.5, 0, FRONT), n = V(0.1, 0, 1), material = "vehicle", kmh = kmh, mass = 1300, width = 0.8 } }
end
local function side(kmh: number): { Hit }
	return { { p = V(W, 0, 0.15), n = V(-1, 0, 0), material = "vehicle", kmh = kmh, mass = 1300 } }
end
local function rear(kmh: number): { Hit }
	return { { p = V(0.25, 0.1, REAR), n = V(0, 0, -1), material = "vehicle", kmh = kmh, mass = 1300 } }
end
local function pole(kmh: number): { Hit }
	return { { p = V(0.2, 0, FRONT), n = V(0, 0, 1), material = "pole", kmh = kmh } }
end
local function roof(kmh: number): { Hit }
	return { { p = V(0.2, GROUND + profile.height, 0.2), n = V(0.1, -1, 0), material = "ground", kmh = kmh } }
end

local cases: { { name: string, dents: { DamageTypes.Dent } } } = {}
for _, kmh in { 20, 50, 100, 200 } do
	for name, make in
		{ front = front, offset = offset, side = side, rear = rear, pole = pole, roof = roof } :: { [string]: (number) -> { Hit } }
	do
		table.insert(cases, { name = `{name} {kmh}`, dents = dentsOf(make(kmh)) })
	end
end
-- Wrecks: 2 to 14 hits from anywhere
local random = 4711
local function r(): number
	random = (random * 1103515245 + 12345) % 2147483648
	return random / 2147483648
end
for run = 2, 14, 2 do
	local hits: { Hit } = {}
	for i = 1, run do
		local yaw = r() * 2 * math.pi
		local n = V(math.sin(yaw), (r() - 0.5) * 0.4, math.cos(yaw))
		local across = math.abs(n.x) > 0.5
		hits[i] = {
			p = V(
				-math.sign(n.x) * W * (if across then 1 else r()),
				GROUND + 0.1 + r(),
				if across then FRONT + r() * (REAR - FRONT) elseif n.z > 0 then FRONT else REAR
			),
			n = n,
			material = ({ "wall", "pole", "vehicle" })[1 + math.floor(r() * 3)],
			kmh = 10 + r() * 150,
			mass = 1300,
		}
	end
	table.insert(cases, { name = `wreck of {run} hits`, dents = dentsOf(hits) })
end

local function shape(dents: { DamageTypes.Dent }): Deformation.Shape
	return Deformation.shape(guard, dents)
end

local function area(a: vector, b: vector, c: vector): vector
	return vector.cross(b - a, c - a)
end

local function slimness(a: vector, b: vector, c: vector): number
	local longest = math.max(vector.magnitude(b - a), vector.magnitude(c - b), vector.magnitude(a - c))
	return if longest > 0 then vector.magnitude(area(a, b, c)) / (longest * longest) else 0
end

local function same(a: vector, b: vector): boolean
	return vector.magnitude(a - b) < 1e-6 -- rounding while the part is centred
end

type Run = {
	name: string,
	part: string,
	base: Deformation.Mesh, -- the original with long edges split, same vertices as `mesh`
	old: { vector },
	new: { vector },
	mesh: Deformation.Mesh,
	dents: number,
}

local runs: { Run } = {}
local seconds, slowest = 0, 0
for _, case in cases do
	local shaped = shape(case.dents)
	for name, geometry in parts do
		local started = os.clock()
		local mesh = Deformation.mesh(shaped, geometry, ORIGIN)
		seconds += os.clock() - started
		slowest = math.max(slowest, os.clock() - started)
		if mesh then
			local old: { vector }, new: { vector } = {}, {}
			local base = Deformation.refine(shaped, geometry, ORIGIN)
			for i, p in base.positions do
				old[i] = p + geometry.center + ORIGIN
				new[i] = mesh.positions[i] + mesh.center + ORIGIN
			end
			table.insert(
				runs,
				{ name = case.name, part = name, base = base, old = old, new = new, mesh = mesh, dents = #case.dents }
			)
		end
	end
end

T.test("no dents: not a single vertex is touched", function()
	for name, geometry in parts do
		T.equal(Deformation.mesh(shape({}), geometry, ORIGIN), nil, name)
	end
	T.equal(Deformation.displace(shape({}), V(0.3, 0.1, -2)), V(0.3, 0.1, -2))
end)

T.test("driver, server and a late guest compute the same vertices from the list they got", function()
	for _, case in cases do
		local state = State.new()
		state.dents = case.dents
		local byRemote = assert(Codec.decode(Codec.encode(state))).dents
		local byAttribute = assert(Codec.dentsFromText(Codec.dentsToText(byRemote)))
		-- Several pieces in a wreck: their order must not depend on where tables lie in memory.
		for name in if #case.dents > 2 then parts else { body = true, hood = true } :: { [string]: any } do
			local a = Deformation.mesh(shape(byRemote), parts[name], ORIGIN)
			local b = Deformation.mesh(shape(byAttribute), parts[name], ORIGIN, function() end)
			T.equal(a == nil, b == nil)
			if a and b then
				T.equal(a.center, b.center)
				T.equal(#a.normals, #b.normals)
				for i, p in a.positions do
					T.equal(p, b.positions[i])
				end
				for i, n in a.normals do
					T.equal(n, b.normals[i])
				end
			end
		end
	end
end)

T.test("a square hit pushes the bumper in by the depth of the dent, faster hits further", function()
	local previous = 0
	for _, kmh in { 10, 20, 35, 50, 70, 100 } do
		local dents = dentsOf(front(kmh))
		local bumper = Deformation.mesh(shape(dents), parts.bumper_front, ORIGIN)
		assert(bumper)
		local before, after, count = 0, 0, 0
		for i, p in parts.bumper_front.positions do
			local z = p.z + parts.bumper_front.center.z + ORIGIN.z
			if z < FRONT + 0.1 then
				before += z
				after += bumper.positions[i].z + bumper.center.z + ORIGIN.z
				count += 1
			end
		end
		local pushed = (after - before) / count
		T.truthy(pushed > previous + 0.01, `{kmh} km/h: {pushed} m after {previous} m`)
		-- Creases take up to half of it away; soft limit from about 0.3 m on
		T.between(pushed, 0.45 * math.min(dents[1].depth, 0.5), dents[1].depth, `{kmh} km/h`)
		previous = pushed
	end
	T.between(previous, 0.25, 0.6)
end)

T.test("cabin: seats and steering wheel never move, nothing enters the room of the people", function()
	-- Room of the people: what the seats and the wheel in front of the driver occupy
	local low: vector, high: vector = vector.one * math.huge, vector.one * -math.huge
	for _, name in { "seats", "steering_wheel" } do
		for _, p in parts[name].positions do
			low, high = vector.min(low, p + parts[name].center), vector.max(high, p + parts[name].center)
		end
	end
	local from: vector = vector.max(low :: vector, V(-0.5, 0.35, -0.6)) + ORIGIN -- without rear bench and feet
	local to: vector = vector.min(high :: vector, V(0.5, 1.05, 0.9)) + ORIGIN
	for _, run in runs do
		for i, p in run.new do
			local inside = vector.clamp(p, from, to) == p
			if inside then
				T.truthy(same(p, run.old[i]), `{run.name}, {run.part}: moved inside the cabin`)
			end
			if run.part == "steering_wheel" then
				T.truthy(same(p, run.old[i]), `{run.name}: steering wheel`)
			end
		end
	end
end)

T.test("wheels: nothing gets into the space of a turning tire", function()
	for _, run in runs do
		for i, p in run.new do
			if same(p, run.old[i]) then
				continue -- arch liners are close to begin with
			end
			for _, wheel in profile.wheels do
				local dy, dz = p.y - wheel.center.y, p.z - wheel.center.z
				if math.abs(p.x - wheel.center.x) < spec.frontTire.width / 2 + 0.04 then
					T.truthy(
						math.sqrt(dy * dy + dz * dz) > spec.frontTire.radius + 0.04,
						`{run.name}, {run.part}: {math.sqrt(dy * dy + dz * dz)} m from the hub`
					)
				end
			end
		end
	end
end)

T.test("no point below what was the lowest before, or 15 cm above the road", function()
	for _, run in runs do
		for i, p in run.new do
			T.truthy(
				p.y >= math.min(run.old[i].y, GROUND + 0.15) - 1e-5,
				`{run.name}, {run.part}: {p.y - GROUND} m above the road, was {run.old[i].y - GROUND}`
			)
		end
	end
end)

T.test("steps are bounded", function()
	for _, run in runs do
		for i, p in run.new do
			T.truthy(vector.magnitude(p - run.old[i]) <= run.dents * Deformation.MAX_STEP, `{run.name} {run.part}`)
			if run.dents == 1 then
				T.truthy(vector.magnitude(p - run.old[i]) < 0.75, `{run.name} {run.part}`)
			end
		end
	end
end)

T.test("no reversed faces and no new needles", function()
	local faces = 0
	for _, run in runs do
		for _, t in run.base.indices do
			local a, b, c = run.old[t[1]], run.old[t[2]], run.old[t[3]]
			local a2, b2, c2 = run.new[t[1]], run.new[t[2]], run.new[t[3]]
			T.truthy(vector.dot(area(a, b, c), area(a2, b2, c2)) >= 0, `{run.name}, {run.part}: reversed face`)
			local slim = slimness(a2, b2, c2)
			T.truthy(slim > 0.029 or slim > 0.39 * slimness(a, b, c), `{run.name}, {run.part}: needle {slim}`)
			faces += 1
		end
	end
	print(`        {faces} faces in {#runs} parts`)
end)

T.test("nothing folds through itself: the order along a push is kept", function()
	-- Independent of the mesh: neighbouring points of a lattice keep a positive volume.
	local h = 1e-3
	for _, case in cases do
		if #case.dents ~= 1 then
			continue
		end
		local s = shape(case.dents)
		for x = -0.95, 0.95, 0.1 do
			for y = GROUND + 0.1, GROUND + 1.3, 0.05 do
				for z = FRONT - 0.1, REAR + 0.1, 0.11 do
					local p = Deformation.displace(s, V(x, y, z))
					local a = Deformation.displace(s, V(x + h, y, z)) - p
					local b = Deformation.displace(s, V(x, y + h, z)) - p
					local c = Deformation.displace(s, V(x, y, z + h)) - p
					local volume = vector.dot(vector.cross(a, b), c) / (h * h * h)
					T.truthy(volume > 0.12, `{case.name} at {x} {y} {z}: {volume}`)
				end
			end
		end
	end
end)

T.test("lamps are pushed, not crumpled", function()
	-- How much a lens leaves the straight line between points 6 cm apart, with and without knowing where the lamps are
	local blind = Deformation.guard(profile, nil, plates)
	local with, without = 0, 0
	for _, case in { { "light_front", front }, { "light_front", offset }, { "light_rear", rear } } :: { { any } } do
		for _, kmh in { 50, 100 } do
			local dents = dentsOf(case[2](kmh))
			local g = parts[case[1]]
			local function bend(s: Deformation.Shape, step: vector): number
				local sum = 0
				for _, q in g.positions do
					local p = q + g.center + ORIGIN
					local before = Deformation.displace(s, p - step)
					local after = Deformation.displace(s, p + step)
					sum += vector.magnitude(Deformation.displace(s, p) - (before + after) / 2)
				end
				return sum / #g.positions * 1000
			end
			local along = bend(shape(dents), V(0, 0, 0.03))
			T.truthy(along < 0.8, `{case[1]} {kmh} km/h: {along} mm along the car`)
			local across = V(0.03, 0, 0)
			local known, unknown = bend(shape(dents), across), bend(Deformation.shape(blind, dents), across)
			with += known
			without += unknown
		end
	end
	T.truthy(with < 0.7 * without, `{with} mm, without care {without} mm`)
end)

T.test("shading: unit normals that fit the faces, untouched areas exactly as before", function()
	for _, run in runs do
		local original = run.base
		local fits, against, faces = 0, 0, 0
		local whole, lit0, lit1 = 0, 0, 0
		local normalIndices = assert(run.mesh.normalIndices)
		for _, n in run.mesh.normals do
			T.near(vector.magnitude(n), 1, 1e-4)
		end
		for k, t in original.indices do
			local still = true
			for _, i in t do
				still = still and same(run.old[i], run.new[i])
			end
			local before = area(run.old[t[1]], run.old[t[2]], run.old[t[3]])
			local face = area(run.new[t[1]], run.new[t[2]], run.new[t[3]])
			for at, i in t do
				local normal = run.mesh.normals[normalIndices[k][at]]
				if not still and vector.magnitude(before) > 1e-9 and vector.magnitude(face) > 1e-9 then
					faces += 1
					local size = vector.magnitude(face)
					whole += size
					lit0 += size * vector.dot(vector.normalize(before), original.normals[i])
					lit1 += size * vector.dot(vector.normalize(face), normal)
					against += if vector.dot(before, original.normals[i]) < 0 then 1 else 0
					fits += if vector.dot(face, normal) >= 0 then 1 else 0
				end
			end
		end
		-- Mean cosine between face and shading, compared with the undamaged car
		if whole > 0 then
			T.truthy(lit1 / whole > lit0 / whole - 0.02, `{run.name}, {run.part}: {lit1 / whole} was {lit0 / whole}`)
		end
		T.truthy(faces - fits <= against + 0.02 * faces, `{run.name}, {run.part}: {faces - fits} of {faces} face away`)
	end
	-- Folds are smooth between the creases: most corners share the shading of their neighbours.
	local hood = assert(Deformation.mesh(shape(dentsOf(front(50))), parts.hood, ORIGIN))
	T.between(#hood.normals - #parts.hood.normals, 20, 0.15 * 3 * #parts.hood.indices, "corners at creases")
	-- A hit in front leaves the boot lid alone, and the rear half of the roof keeps its shading.
	local s = shape(dentsOf(front(50)))
	T.equal(Deformation.mesh(s, parts.trunk, ORIGIN), nil)
	local body = assert(Deformation.mesh(s, parts.body, ORIGIN))
	for i, p in parts.body.positions do
		if p.z + parts.body.center.z > 0 then
			T.equal(body.normals[i], parts.body.normals[i])
		end
	end
end)

T.test("only the dents near a part count for it", function()
	for _, case in cases do
		local s = shape(case.dents)
		for name, geometry in parts do
			local radius = 0
			for _, p in geometry.positions do
				radius = math.max(radius, vector.magnitude(p))
			end
			local touching = Deformation.touching(s, geometry.center + ORIGIN, radius)
			local few = Deformation.only(s, touching)
			for i = 1, #geometry.positions, 5 do
				local p = geometry.positions[i] + geometry.center + ORIGIN
				T.equal(Deformation.displace(few, p), Deformation.displace(s, p), `{case.name}, {name}`)
			end
		end
	end
	local s = shape(dentsOf(rear(50)))
	local hood = parts.hood
	T.equal(#Deformation.touching(s, hood.center + ORIGIN, 1), 0, "a rear hit does not rebuild the bonnet")
end)

T.test("a point that one dent moves into another gets both", function()
	-- The side dent ends 15 cm behind the point, the hit in front pushes it there.
	local p = V(0.8, 0, FRONT + 0.05)
	local first = { x = 0.8, y = 0, z = FRONT, dx = 0, dy = 0, dz = 1, depth = 0.6, radius = 0.9 }
	local second = { x = W, y = 0, z = 0, dx = -1, dy = 0, dz = 0, depth = 0.2, radius = 0.4 }
	local moved = Deformation.displace(shape({ first }), p)
	second.z = moved.z + 0.1
	local s = shape({ first, second })
	T.equal(#Deformation.touching(shape({ second }), p, 0.01), 0, "too far away without the first")
	T.equal(#Deformation.touching(s, p, 0.01), 2)
	T.truthy(vector.magnitude(Deformation.displace(s, p) - moved) > 0.005, "and the second does move it")
end)

T.test("a door is pushed in as far as people have room, no less", function()
	local expected = { [20] = 0.08, [50] = 0.13, [100] = 0.13 }
	for kmh, least in expected do
		local door = assert(Deformation.mesh(shape(dentsOf(side(kmh))), parts.door_R, ORIGIN))
		local deepest = 0
		for i, p in parts.door_R.positions do
			deepest = math.max(deepest, p.x + parts.door_R.center.x - door.positions[i].x - door.center.x)
		end
		T.between(deepest, least, 0.28, `{kmh} km/h`)
	end
end)

T.test("number plates stay flat and in front of the metal", function()
	T.equal(#plates, 2)
	for _, case in cases do
		local g = parts.plates
		local mesh = Deformation.mesh(shape(case.dents), g, ORIGIN)
		if not mesh then
			continue
		end
		for _, box in plates do
			local low, high = box.center - box.half - vector.one * 0.002, box.center + box.half + vector.one * 0.002
			local corners: { { vector } } = {}
			for i, p in g.positions do
				local at = p + g.center + ORIGIN
				if vector.clamp(at, low, high) == at then
					table.insert(corners, { at, mesh.positions[i] + mesh.center + ORIGIN })
				end
			end
			T.truthy(#corners >= 8, "found the plate")
			local worst, least = 0, math.huge
			for _, a in corners do
				for _, b in corners do
					local was, is = vector.magnitude(a[1] - b[1]), vector.magnitude(a[2] - b[2])
					if was > 0.1 then
						worst = math.max(worst, is / was)
						least = math.min(least, is / was)
					end
				end
			end
			T.between(least, 0.95, 1.13, `{case.name}: shortest`)
			T.between(worst, 0.95, 1.13, `{case.name}: longest`)
		end
	end
end)

T.test("long edges bend with their neighbours", function()
	-- The black strip under the door, compared with where the metal at the middle of each edge goes
	for _, kmh in { 50, 100 } do
		local s = shape(dentsOf(side(kmh)))
		local worst, long = 0, 0
		local mesh = Deformation.refine(s, parts.trim, ORIGIN)
		T.truthy(#mesh.positions > #parts.trim.positions and #mesh.indices < 2 * #parts.trim.indices)
		for _, t in mesh.indices do
			for k = 1, 3 do
				local a = mesh.positions[t[k]] + mesh.center + ORIGIN
				local b = mesh.positions[t[k % 3 + 1]] + mesh.center + ORIGIN
				if vector.magnitude(a - b) > 0.13 and a.x > 0.7 and b.x > 0.7 then
					local straight = (Deformation.displace(s, a) + Deformation.displace(s, b)) / 2
					worst = math.max(worst, vector.magnitude(Deformation.displace(s, (a + b) / 2) - straight))
					long += 1
				end
			end
		end
		T.truthy(long > 0 and worst < 0.03, `{kmh} km/h: {worst} m beside the metal`)
	end
	local area0, area1 = 0, 0
	local fine = Deformation.refine(shape(dentsOf(front(100))), parts.trim, ORIGIN)
	for _, t in parts.trim.indices do
		area0 += vector.magnitude(
			area(parts.trim.positions[t[1]], parts.trim.positions[t[2]], parts.trim.positions[t[3]])
		)
	end
	for _, t in fine.indices do
		area1 += vector.magnitude(area(fine.positions[t[1]], fine.positions[t[2]], fine.positions[t[3]]))
	end
	T.near(area1, area0, 1e-4 * area0, "splitting neither loses nor doubles a face")
end)

T.test("boxes only get shorter, on the side that was hit", function()
	local center, size = V(-0.55, GROUND + 0.4, FRONT + 0.4), V(0.55, 0.5, 0.8)
	local s = shape(dentsOf(offset(60)))
	local newCenter, newSize, hurt = Deformation.box(s, center, size)
	T.truthy(newSize.z < 0.9 * size.z and newSize.z > 0.2 * size.z, `length {newSize.z}`)
	T.near(newCenter.z + newSize.z / 2, center.z + size.z / 2, 0.02, "its rear end stays")
	T.between(hurt, 0.3, 1)
	local _, other = Deformation.box(s, V(0.55, center.y, center.z), size)
	T.truthy(other.z > newSize.z + 0.05, "the other side is hit less")
	for _, case in cases do
		local c, z, h = Deformation.box(shape(case.dents), center, size)
		local low, high = c - z / 2, c + z / 2
		T.truthy(vector.min(low, center - size / 2 - vector.one * 1e-5) == center - size / 2 - vector.one * 1e-5)
		T.truthy(vector.max(high, center + size / 2 + vector.one * 1e-5) == center + size / 2 + vector.one * 1e-5)
		T.truthy(z.x > 0 and z.y > 0 and z.z > 0 and h >= 0 and h <= 1)
	end
	local c, z, h = Deformation.box(shape({}), center, size)
	T.near(vector.magnitude(c - center) + vector.magnitude(z - size), 0, 1e-6)
	T.equal(h, 0)
end)

T.test("nonsense in the list does nothing", function()
	local nan = 0 / 0
	local function dent(dx: number, depth: number, radius: number): DamageTypes.Dent
		return { x = 0, y = 0, z = FRONT, dx = dx, dy = 0, dz = 0, depth = depth, radius = radius }
	end
	local list = { dent(0, 0.3, 0.8), dent(nan, 0.3, 0.8), dent(1, nan, 0.8), dent(1, 0.3, nan), dent(1, 0, 0.8) }
	T.equal(#shape(list).pushes, 0)
	for _, value in { nan, math.huge, -math.huge } do
		for _, key in { "x", "y", "z", "dx", "dy", "dz", "depth", "radius" } do
			local bad: any = dent(1, 0.3, 0.8)
			bad[key] = value
			T.equal(#shape({ bad }).pushes, 0, `{key} = {value}`)
		end
	end
end)

T.test("all cars of the catalogue have a guard that fits them", function()
	for _, entry in Catalog.list() do
		local p = Profile.fromSpec(entry.spec)
		local g = Deformation.guard(p)
		T.truthy(g.high.x < p.halfWidth and g.high.y < p.groundY + p.height and g.low.z > p.centerZ - p.halfLength)
		T.equal(Deformation.room(g, (g.low + g.high) / 2), 0)
		for _, wheel in p.wheels do
			T.equal(Deformation.room(g, wheel.center), 0)
		end
	end
end)

print(
	string.format(
		"        this machine: %.1f ms per wrecked car on average, slowest part %.1f ms",
		seconds / #cases * 1000,
		slowest * 1000
	)
)
T.finish()
