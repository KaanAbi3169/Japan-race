--!strict
local Layout = require("../src/world/ProvingGroundLayout")
local Primitives = require("../src/world/Primitives")
local Profile = require("../src/world/Profile")
local T = require("./support/T")
local Track = require("../src/world/Track")

local layout = Layout.generate()
local track = layout.track

local function angle(a: vector, b: vector): number
	return math.deg(math.acos(math.clamp(vector.dot(a, b), -1, 1)))
end

-- Point-in-solid test in the primitive's own frame (wedge keeps -up/+back).
local function contains(p: Primitives.Primitive, point: vector): boolean
	local d = point - p.position
	local x, y, z = vector.dot(d, p.right), vector.dot(d, p.up), vector.dot(d, p.back)
	local e = 1e-4
	if math.abs(x) > p.size.x / 2 + e or math.abs(y) > p.size.y / 2 + e or math.abs(z) > p.size.z / 2 + e then
		return false
	end
	return p.shape ~= "wedge" or y / p.size.y <= z / p.size.z + 1e-3
end

T.test("a constant curvature track is a circle", function()
	local r = 80
	local circle = Track.new({
		id = "c",
		width = 10,
		closed = true,
		segments = { { length = 2 * math.pi * r, curvature = 1 / r, bank = 0 } },
	})
	local center = vector.create(-r, 0, 0) -- left turn starting along -Z
	for s = 0, circle.length, 7.3 do
		T.near(vector.magnitude(Track.center(circle, s) - center), r, 1e-3)
		T.near(vector.magnitude(Track.point(circle, s, 10) - center), r + 10, 1e-3, "u grows outwards")
	end
end)

T.test("oval closes in position, heading and bank", function()
	local first, last = track.samples[1], track.samples[#track.samples]
	T.near(vector.magnitude(first - last), 0, 1e-3)
	local h0 = Track.state(track, 0)
	local h1 = Track.state(track, track.length - 1e-6)
	T.near(h1 - h0, 2 * math.pi, 1e-6)
	-- Hand calculation: 2 straights + full circle + 4 half-weighted transitions
	T.near(track.length, 2 * 900 + 2 * math.pi * 250 + 4 * 200 / 2, 1e-6)
end)

T.test("oval has no jump in position, heading, curvature or bank", function()
	local h = 0.5
	local p0 = Track.point(track, 0, 14)
	local heading0, k0, b0 = Track.state(track, 0)
	for s = h, track.length - h, h do
		local p = Track.point(track, s, 14)
		local heading, k, b = Track.state(track, s)
		T.truthy(vector.magnitude(p - p0) < h * 1.1, `outer edge jumps at {s}`)
		T.truthy(math.abs(heading - heading0) < h / 250 + 1e-9, `heading jumps at {s}`)
		T.truthy(math.abs(k - k0) < 1.5 / 250 / 200 * h * 1.01, `curvature jumps at {s}`)
		T.truthy(math.abs(b - b0) < 1.5 * math.rad(28) / 200 * h * 1.01, `bank jumps at {s}`)
		p0, heading0, k0, b0 = p, heading, k, b
	end
end)

T.test("analytic normal matches finite differences, straight is flat, turn is banked 28 deg", function()
	for s = 0, track.length, 37 do
		for u = 1, 13, 6 do
			local e = 0.1 -- vectors are 32 bit: smaller steps measure rounding
			local along = Track.point(track, s + e, u) - Track.point(track, s - e, u)
			local across = Track.point(track, s, u + e) - Track.point(track, s, u - e)
			local n = vector.normalize(vector.cross(across, along))
			T.truthy(angle(n, Track.normal(track, s, u)) < 0.1, `normal wrong at s={s} u={u}`)
		end
	end
	T.near(Track.normal(track, 450, 7).y, 1, 1e-9)
	T.near(angle(Track.normal(track, 900 + 200 + 200, 7), vector.create(0, 1, 0)), 28, 1e-3)
end)

T.test("locate inverts point, with and without hint", function()
	for s = 3, track.length, 61 do
		for u = 0.5, 13.5, 6.5 do
			local p = Track.point(track, s, u)
			local s1, u1 = Track.locate(track, p)
			T.near(s1, s, 1e-3)
			T.near(u1, u, 1e-3)
			local s2 = Track.locate(track, p, s + 6)
			T.near(s2, s, 1e-3)
		end
	end
end)

T.test("hills reach the nominal grade and height with continuous grade", function()
	for id, grade in { slope_5 = 0.05, slope_10 = 0.10, slope_20 = 0.20 } :: { [string]: number } do
		local profile = layout.elementById[id].profile :: Profile.Profile
		local top, steepest, previous = 0, 0, 0
		for d = 0, profile.length, 0.1 do
			local h, g = Profile.at(profile, d)
			local h1 = Profile.at(profile, math.min(d + 1e-4, profile.length))
			if d < profile.length then
				T.near((h1 - h) / 1e-4, g, 1e-3, "grade is not the derivative of height")
			end
			T.truthy(math.abs(g - previous) < 0.2 / 16 * 0.1 + 1e-9, `{id}: grade step at {d}`)
			previous = g
			top, steepest = math.max(top, h), math.max(steepest, g)
		end
		T.near(top, 5, 1e-6, id)
		T.near(steepest, grade, 1e-9, id)
		T.near((Profile.at(profile, profile.length)), 0, 1e-9, id)
	end
end)

T.test("rough road is smooth and starts and ends flush", function()
	local profile = layout.elementById.rough_road.profile :: Profile.Profile
	T.near((Profile.at(profile, 0)), 0, 1e-12)
	T.near((Profile.at(profile, 200)), 0, 1e-12)
	local peak, last = 0, 0
	for d = 0, 200, 0.01 do
		local h, g = Profile.at(profile, d)
		T.truthy(math.abs(h - last) < 0.001, `step at {d}`)
		T.near((Profile.at(profile, d + 1e-5) - h) / 1e-5, g, 1e-3)
		peak, last = math.max(peak, h), h
	end
	T.near(peak, 0.08, 1e-3)
end)

T.test("elements do not overlap and stay inside the oval", function()
	local list = layout.elements
	for i, a in list do
		for j = i + 1, #list do
			local b = list[j].rect
			local w = math.min(a.rect.x1, b.x1) - math.max(a.rect.x0, b.x0)
			local h = math.min(a.rect.z1, b.z1) - math.max(a.rect.z0, b.z0)
			T.truthy(w <= 1e-9 or h <= 1e-9, `{a.id} overlaps {list[j].id}`)
		end
		for _, x in { a.rect.x0, a.rect.x1 } do
			for z = a.rect.z0, a.rect.z1, 10 do
				local _, u = Track.locate(track, vector.create(x, 0, z))
				if a.id == "apron" then
					T.near(u, 0, 1e-3, "apron must meet the oval edge")
				else
					T.truthy(u < -3, `{a.id} runs into the oval`)
				end
			end
		end
	end
end)

T.test("every lane can be reached from the apron over a shared edge", function()
	local reached = { apron = true } :: { [string]: boolean }
	local changed = true
	while changed do
		changed = false
		for _, a in layout.elements do
			for _, b in layout.elements do
				if reached[a.id] and not reached[b.id] then
					local ra, rb = a.rect, b.rect
					local shared = math.min(ra.x1, rb.x1) - math.max(ra.x0, rb.x0)
					if shared >= 8 and (math.abs(ra.z0 - rb.z1) < 1e-9 or math.abs(ra.z1 - rb.z0) < 1e-9) then
						reached[b.id] = true
						changed = true
					end
				end
			end
		end
	end
	for _, e in layout.elements do
		T.truthy(reached[e.id], `{e.id} is not connected`)
	end
end)

T.test("primitives are valid Roblox parts with orthonormal right-handed frames", function()
	T.truthy(#layout.primitives < 6500, `too many parts: {#layout.primitives}`)
	for i, p in layout.primitives do
		T.near(vector.magnitude(p.right), 1, 1e-4, `right {i} {p.style}`)
		T.near(vector.magnitude(p.up), 1, 1e-4)
		T.truthy(vector.magnitude(vector.cross(p.right, p.up) - p.back) < 1e-4, `frame {i} {p.style}`)
		for _, d in { p.size.x, p.size.y, p.size.z } do
			T.between(d / 0.28, 0.005, 2048, `size {p.style}`)
		end
	end
	print(`        parts: {#layout.primitives}`)
end)

local surfaceParts = {}
for _, p in layout.primitives do
	if p.group == "surface" and p.style ~= "grass" then
		table.insert(surfaceParts, { p = p, r = vector.magnitude(p.size) / 2 + 0.2 })
	end
end
local function solidAt(point: vector): boolean
	for _, e in surfaceParts do
		if vector.magnitude(e.p.position - point) < e.r and contains(e.p, point) then
			return true
		end
	end
	return false
end

T.test("built oval parts follow the analytic surface without holes or ridges (4 cm)", function()
	for s = 0.7, track.length, 5.3 do
		for u = 0.2, 13.8, 3.4 do
			local p, n = Track.point(track, s, u), Track.normal(track, s, u)
			T.truthy(solidAt(p - n * 0.04), `hole at s={s} u={u}`)
			T.truthy(not solidAt(p + n * 0.04), `ridge at s={s} u={u}`)
		end
	end
end)

T.test("built strips follow the analytic surface (1 cm)", function()
	for _, e in layout.elements do
		if e.profile then
			for z = e.rect.z0 + 0.3, e.rect.z1, 1.73 do
				local x = (e.rect.x0 + e.rect.x1) / 2 + 2
				local point = Layout.smoothPoint(layout, e.id, 0, vector.create(x, 0, z))
				assert(point)
				T.truthy(solidAt(point.position - point.normal * 0.01), `hole in {e.id} at {z}`)
				T.truthy(not solidAt(point.position + point.normal * 0.01), `ridge in {e.id} at {z}`)
			end
		end
	end
end)

T.test("refine returns the exact ray distance from a coarse facet hit", function()
	local s, u = 1000, 9 -- inside a transition
	local p, n = Track.point(track, s, u), Track.normal(track, s, u)
	local origin = p + n * 0.6
	local distance, normal = Layout.refine(layout, "oval", s + 2, origin, -n, 0.6 + 0.02)
	assert(distance and normal)
	T.near(distance, 0.6, 1e-3)
	T.truthy(angle(normal, n) < 0.02)
	-- outside the paved width
	T.equal((Layout.refine(layout, "oval", s, Track.point(track, s, 15.5) + n, -n, 1)), nil)
end)

T.test("test stations lie on paved ground and face -Z", function()
	T.truthy(#layout.stations >= 14)
	for _, station in layout.stations do
		T.truthy(solidAt(station.position - vector.create(0, 0.05, 0)), `{station.id} is not on a road`)
	end
end)

T.finish()
