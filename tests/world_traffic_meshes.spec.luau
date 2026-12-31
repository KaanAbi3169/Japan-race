--!nocheck
-- The generated bodies of the civilian vehicles (tools/blender/traffic.py) against the sizes of the simulation.
local MeshCodec = require("../src/roblox/MeshCodec")
local T = require("./support/T")
local VehicleKinds = require("../src/world/traffic/VehicleKinds")
local VehicleShapes = require("../src/world/traffic/VehicleShapes")

local MARGIN = 0.06

local function load(id: string)
	local folder = "../src/roblox/traffic_meshes/" .. id
	local manifest = require(folder)
	local scale = manifest.scale or 1
	local meshes, characters = {}, 0
	for _, part in manifest.parts do
		local pieces = {}
		for i, name in part.chunks do
			pieces[i] = require(folder .. "/" .. name)
			characters += #pieces[i]
		end
		local geometry = MeshCodec.decode(part, MeshCodec.base64(table.concat(pieces)))
		local pivot = MeshCodec.pivot(part)
		for i, p in geometry.positions do
			geometry.positions[i] = (p + geometry.center - pivot) * scale + pivot * scale
		end
		assert(#geometry.positions == part.vertices and #geometry.indices == part.triangles)
		meshes[part.name] = geometry
	end
	return manifest, meshes, characters
end

-- Everything that is drawn, as triangles in the frame of the vehicle: the rims on both axles, the tires as boxes
local function drawn(i: number, meshes)
	local kind = VehicleKinds.KINDS[i]
	local triangles = {}
	for name, geometry in meshes do
		local offsets = { vector.zero }
		if name == "wheel" then
			offsets = {}
			for _, piece in VehicleShapes.SHAPES[i] do
				if piece.role == "axle" then
					table.insert(offsets, piece.center)
				end
			end
		end
		for _, offset in offsets do
			for _, t in geometry.indices do
				table.insert(triangles, {
					geometry.positions[t[1]] + offset,
					geometry.positions[t[2]] + offset,
					geometry.positions[t[3]] + offset,
					normal = geometry.normals[t[1]] + geometry.normals[t[2]] + geometry.normals[t[3]],
					id = `{kind.id}/{name}`,
				})
			end
		end
	end
	return triangles
end

-- The first triangle along a ray: its distance and whether it faces the eye
local function cast(triangles, from: vector, way: vector): (number?, boolean?, string?)
	local nearest, front, id = math.huge, false, nil
	for _, t in triangles do
		local e1, e2 = t[2] - t[1], t[3] - t[1]
		local p = vector.cross(way, e2)
		local det = vector.dot(e1, p)
		if math.abs(det) < 1e-9 then
			continue
		end
		local s = from - t[1]
		local u = vector.dot(s, p) / det
		if u < -1e-5 or u > 1 + 1e-5 then
			continue
		end
		local q = vector.cross(s, e1)
		local v = vector.dot(way, q) / det
		if v < -1e-5 or u + v > 1 + 1e-5 then
			continue
		end
		local d = vector.dot(e2, q) / det
		if d > 0 and d < nearest - 1e-4 then
			nearest, front, id = d, det > 0, t.id
		elseif d > 0 and d < nearest + 1e-4 then
			front = front or det > 0
		end
	end
	if id then
		return nearest, front, id
	end
	return nil
end

-- Squared distance of a point to a triangle (closest point by the regions of the triangle)
local function toTriangle(p: vector, t): number
	local a, b, c = t[1], t[2], t[3]
	local ab, ac, ap = b - a, c - a, p - a
	local d1, d2 = vector.dot(ab, ap), vector.dot(ac, ap)
	local q
	local bp, cp = p - b, p - c
	local d3, d4 = vector.dot(ab, bp), vector.dot(ac, bp)
	local d5, d6 = vector.dot(ab, cp), vector.dot(ac, cp)
	local va, vb, vc = d3 * d6 - d5 * d4, d5 * d2 - d1 * d6, d1 * d4 - d3 * d2
	if d1 <= 0 and d2 <= 0 then
		q = a
	elseif d3 >= 0 and d4 <= d3 then
		q = b
	elseif d6 >= 0 and d5 <= d6 then
		q = c
	elseif vc <= 0 and d1 >= 0 and d3 <= 0 then
		q = a + ab * (d1 / (d1 - d3))
	elseif vb <= 0 and d2 >= 0 and d6 <= 0 then
		q = a + ac * (d2 / (d2 - d6))
	elseif va <= 0 and d4 >= d3 and d5 >= d6 then
		q = b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	else
		q = a + ab * (vb / (va + vb + vc)) + ac * (vc / (va + vb + vc))
	end
	return vector.dot(p - q, p - q)
end

local function betweenSegments(p: vector, q: vector, r: vector, s: vector): number
	local d1, d2, w = q - p, s - r, p - r
	local a, e, f = vector.dot(d1, d1), vector.dot(d2, d2), vector.dot(d2, w)
	local c, b = vector.dot(d1, w), vector.dot(d1, d2)
	local denom = a * e - b * b
	local u = if denom > 1e-12 then math.clamp((b * f - c * e) / denom, 0, 1) else 0
	local v = (b * u + f) / e
	if v < 0 then
		u, v = math.clamp(-c / a, 0, 1), 0
	elseif v > 1 then
		u, v = math.clamp((b - c) / a, 0, 1), 1
	end
	local gap = w + d1 * u - d2 * v
	return vector.dot(gap, gap)
end

local function near(t, other, limit: number): boolean
	local square = limit * limit
	for _, pair in { { t, other }, { other, t } } do
		local x, y = pair[1], pair[2]
		for i = 1, 3 do
			local a, b = x[i], x[i % 3 + 1]
			if toTriangle(a, y) <= square then
				return true
			end
			-- the edge passes through the other triangle
			local way = b - a
			local d = cast({ y }, a, way)
			if d and d <= 1 then
				return true
			end
			for j = 1, 3 do
				if betweenSegments(a, b, y[j], y[j % 3 + 1]) <= square then
					return true
				end
			end
		end
	end
	return false
end

-- Connected pieces: triangles that share a corner. open: a sheet with a rim, which lies on a surface.
local function pieces(triangles)
	local parent = {}
	local function find(x)
		while parent[x] ~= x do
			parent[x] = parent[parent[x]]
			x = parent[x]
		end
		return x
	end
	local function key(p: vector): string
		return string.format("%.3f %.3f %.3f", p.x, p.y, p.z)
	end
	local edges = {}
	for _, t in triangles do
		local k = { key(t[1]), key(t[2]), key(t[3]) }
		for i = 1, 3 do
			parent[k[i]] = parent[k[i]] or k[i]
		end
		for i = 1, 3 do
			local a, b = k[i], k[i % 3 + 1]
			parent[find(a)] = find(b)
			local edge = if a < b then `{a}|{b}` else `{b}|{a}`
			edges[edge] = (edges[edge] or 0) + 1
		end
		t.keys = k
	end
	local byRoot, list = {}, {}
	for _, t in triangles do
		local root = find(t.keys[1])
		local piece = byRoot[root]
		if not piece then
			piece = { open = false, lo = t[1], hi = t[1] }
			byRoot[root] = piece
			table.insert(list, piece)
		end
		table.insert(piece, t)
		for i = 1, 3 do
			piece.lo, piece.hi = vector.min(piece.lo, t[i]), vector.max(piece.hi, t[i])
			local a, b = t.keys[i], t.keys[i % 3 + 1]
			local edge = if a < b then `{a}|{b}` else `{b}|{a}`
			piece.open = piece.open or edges[edge] == 1
		end
	end
	return list
end

-- The tires are parts of the engine; a prism of 16 sides stands for each
local function tires(i: number)
	local triangles = {}
	for _, piece in VehicleShapes.SHAPES[i] do
		if piece.role ~= "tire" then
			continue
		end
		local c, half, r = piece.center, piece.size.x / 2, piece.size.y / 2
		local function at(side: number, k: number): vector
			local a = k / 16 * 2 * math.pi
			return c + vector.create(side * half, r * math.sin(a), r * math.cos(a))
		end
		for k = 1, 16 do
			local hub0, hub1 = c - vector.create(half, 0, 0), c + vector.create(half, 0, 0)
			table.insert(triangles, { at(-1, k), at(1, k), at(1, k + 1), id = "tire" })
			table.insert(triangles, { at(-1, k), at(1, k + 1), at(-1, k + 1), id = "tire" })
			table.insert(triangles, { hub0, at(-1, k), at(-1, k + 1), id = "tire" })
			table.insert(triangles, { hub1, at(1, k + 1), at(1, k), id = "tire" })
		end
	end
	return triangles
end

local TOUCH = 0.005
local SHEET = 0.013 -- windows and seams lie this far over the wall behind them

-- The pieces that nothing joins to the lower body, not even through other pieces
local function floating(triangles)
	local list = pieces(triangles)
	table.sort(list, function(a, b)
		return #a > #b
	end)
	local queue, reached = { list[1] }, { [list[1]] = true }
	while #queue > 0 do
		local from = table.remove(queue)
		for _, piece in list do
			if reached[piece] then
				continue
			end
			local limit = if piece.open or from.open then SHEET else TOUCH
			local room = vector.create(limit, limit, limit)
			local lo, hi = vector.max(piece.lo, from.lo - room), vector.min(piece.hi, from.hi + room)
			if lo.x > hi.x + limit or lo.y > hi.y + limit or lo.z > hi.z + limit then
				continue
			end
			local joined = false
			for _, t in ipairs(piece) do
				for _, other in ipairs(from) do
					if near(t, other, limit) then
						joined = true
						break
					end
				end
				if joined then
					break
				end
			end
			if joined then
				reached[piece] = true
				table.insert(queue, piece)
			end
		end
	end
	local out = {}
	for _, piece in list do
		if not reached[piece] then
			local c = (piece.lo + piece.hi) / 2
			table.insert(out, `{piece[1].id} at {string.format("%.2f %.2f %.2f", c.x, c.y, c.z)}`)
		end
	end
	return out
end

for i, kind in VehicleKinds.KINDS do
	local manifest, meshes, characters = load(kind.id)

	T.test(`{kind.id}: every piece hangs on the rest`, function()
		local triangles = drawn(i, meshes)
		table.move(tires(i), 1, 4 * 64, #triangles + 1, triangles)
		local loose = floating(triangles)
		T.truthy(#loose == 0, `floating: {table.concat(loose, "; ")}`)
	end)

	T.test(`{kind.id}: rims around the axle, sill of one height, lamps clear of the paint`, function()
		local lo, hi = vector.create(9, 9, 9), vector.create(-9, -9, -9)
		for _, p in meshes.wheel.positions do
			lo, hi = vector.min(lo, p), vector.max(hi, p)
		end
		T.near((lo.y + hi.y) / 2, 0, 0.005, "rims above or below the axle")
		T.near((lo.z + hi.z) / 2, 0, 0.005, "rims before or behind the axle")
		local triangles = drawn(i, meshes)
		if kind.id ~= "light_truck" then
			-- just above the sill the side is paint from arch to arch
			local reach = kind.wheelbase / 2 - VehicleShapes.SHAPES[i][2].size.y
			for _, piece in VehicleShapes.SHAPES[i] do
				if piece.role == "tire" then
					reach = kind.wheelbase / 2 - piece.size.y / 2 - 0.09
				end
			end
			for _, share in { -0.98, -0.6, -0.1, 0.5, 0.98 } do
				local from = vector.create(10, kind.clearance + 0.17, share * reach)
				local _, _, id = cast(triangles, from, vector.create(-1, 0, 0))
				T.equal(id, `{kind.id}/paint`, `above the sill at z {share * reach}`)
			end
		end
		if kind.id == "bus" or kind.id == "light_truck" then
			local paint = {}
			for _, t in triangles do
				if t.id == `{kind.id}/paint` then
					table.insert(paint, t)
				end
			end
			for _, name in { "left", "right" } do
				for _, t in triangles do
					local face = vector.normalize(vector.cross(t[2] - t[1], t[3] - t[1]))
					if t.id ~= `{kind.id}/{name}` or math.abs(face.z) < 0.99 then
						continue
					end
					local centre = (t[1] + t[2] + t[3]) / 3
					for k = 1, 3 do
						local point = t[k] + (centre - t[k]) * 0.05
						local d = cast(paint, point + face * 0.008, -face)
						T.truthy(not d or d > 0.016, `{kind.id}/{name} within 8 mm of the paint`)
					end
				end
			end
		end
	end)

	T.test(`{kind.id}: roles, triangles, size and parts`, function()
		T.equal(manifest.vehicle, kind.id)
		local roles = { "paint", "glass", "dark", "wheel", "front", "rear", "left", "right" }
		if i == VehicleKinds.POLICE then
			table.move({ "band", "beacon_left", "beacon_right" }, 1, 3, #roles + 1, roles)
		else
			table.insert(roles, "cargo")
			if kind.id == "taxi" then
				table.insert(roles, "sign")
			end
		end
		for _, role in roles do
			T.truthy(meshes[role], `{role} is missing`)
		end
		T.equal(#manifest.parts, #roles, "nothing else")
		local triangles = #drawn(i, meshes)
		T.truthy(triangles <= 1200, `{triangles} triangles beside the tires`)
		T.truthy(characters <= 40 * 1024, `{characters} characters`)
		-- body, four tires, the meshes and the second pair of rims
		T.truthy(1 + 4 + #manifest.parts + 1 <= VehicleShapes.MAX_PIECES, "parts")
	end)

	T.test(`{kind.id}: inside the collision box, facing outward, no holes from outside`, function()
		local triangles = drawn(i, meshes)
		for _, t in triangles do
			for k = 1, 3 do
				local p = t[k]
				T.truthy(math.abs(p.x) <= kind.width / 2 + MARGIN, `{t.id} too wide: {p.x}`)
				T.truthy(math.abs(p.z) <= kind.length / 2 + MARGIN, `{t.id} too long: {p.z}`)
				T.truthy(p.y >= 0 and p.y <= kind.height + MARGIN, `{t.id} too high or low: {p.y}`)
			end
			local face = vector.cross(t[2] - t[1], t[3] - t[1])
			T.truthy(vector.dot(face, t.normal) > 0, `{t.id}: winding against the normals`)
		end
		-- Points inside the shell: seen from anywhere around and above, the first thing hit faces the eye
		local inside = {}
		for _, x in { -0.21, 0.03, 0.19 } do
			for _, along in { -0.27, 0.02, 0.24 } do
				table.insert(inside, vector.create(x, 0.57, along * kind.length))
			end
			local along = if kind.id == "light_truck" then 0.1 else 0.02
			table.insert(inside, vector.create(x, kind.height - 0.33, along * kind.length))
		end
		for azimuth = 7, 360, 30 do
			for _, elevation in { 1, 12, 40 } do
				local a, e = math.rad(azimuth), math.rad(elevation)
				local toEye = vector.create(math.sin(a) * math.cos(e), math.sin(e), math.cos(a) * math.cos(e))
				for _, point in inside do
					local distance, front, id = cast(triangles, point + toEye * 20, -toEye)
					T.truthy(distance and distance < 20, `nothing covers {point} from {azimuth}/{elevation}`)
					T.truthy(front, `a back face of {id} from {azimuth}/{elevation} towards {point}`)
				end
			end
		end
	end)
end

T.finish()
