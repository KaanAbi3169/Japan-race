--!strict
-- Replication format and visual deformation field.
local Codec = require("../src/damage/Codec")
local DamageModel = require("../src/damage/DamageModel")
local DamageTypes = require("../src/damage/Types")
local Deformation = require("../src/damage/Deformation")
local Profile = require("../src/damage/Profile")
local State = require("../src/damage/State")
local T = require("./support/T")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local profile = Profile.fromSpec(spec)
local V = vector.create

local function wreck(seed: number, hits: number): DamageTypes.DamageState
	math.randomseed(seed)
	local s = State.new()
	for _ = 1, hits do
		local n =
			vector.normalize(V(math.random() - 0.5, 0.2 * (math.random() - 0.5), math.random() - 0.5) + V(0, 0, 1e-3))
		DamageModel.apply(s, profile, {
			position = V((math.random() - 0.5) * 1.8, math.random() * 0.8 - 0.4, (math.random() - 0.5) * 4.4),
			normal = n,
			relativeVelocity = n * (-4 - 14 * math.random()),
			otherMass = math.huge,
			otherMaterial = "pole",
			time = 0,
		})
	end
	s.coolant = math.random()
	s.wheels[2].inflation = math.random()
	return s
end

local function compare(a: any, b: any, tolerance: { [string]: number }, path: string)
	for key, x in a do
		local name = `{path}.{key}`
		if type(x) == "table" then
			local inherited = if tolerance[key] then table.clone(tolerance) else tolerance
			if tolerance[key] then
				inherited["*"] = tolerance[key]
			end
			compare(x, b[key], inherited, name)
		else
			T.near(b[key], x, tolerance[key] or tolerance["*"], name)
		end
	end
end
-- Half of each documented quantisation step.
local TOLERANCE: { [string]: number } = {
	["*"] = 0.5 / 255 + 1e-9,
	zones = 0.0025 + 1e-9,
	health = 0.5 / 65535 + 1e-9,
	coolant = 0.5 / 65535 + 1e-9,
	frame = 0.5 / 65535 + 1e-9,
	frameHistory = 0.5 / 65535 + 1e-9,
	inflation = 0.5 / 65535 + 1e-9,
	toe = 0.5e-5 + 1e-9,
	camber = 0.5e-5 + 1e-9,
	dents = 1e-6, -- created on the grid: lossless
}

T.test("round trip stays within half a step, sizes as documented", function()
	T.equal(buffer.len(Codec.encode(State.new())), 109)
	T.equal(Codec.MAX_SIZE, 241)
	for seed = 1, 100 do
		local s = wreck(seed, seed % 20)
		local data = Codec.encode(s)
		T.equal(buffer.len(data), 109 + 11 * #s.dents)
		local decoded, reason = Codec.decode(data)
		assert(decoded, reason)
		T.equal(#decoded.dents, #s.dents)
		compare(s, decoded, TOLERANCE, "state")
		compare(decoded, s, TOLERANCE, "decoded")
		-- No drift over repeated save/load
		T.equal(buffer.tostring(Codec.encode(decoded)), buffer.tostring(data), "re-encoding differs")
	end
end)

T.test("every single corrupted byte is rejected", function()
	local data = Codec.encode(wreck(5, 6))
	for i = 0, buffer.len(data) - 1 do
		local copy = buffer.fromstring(buffer.tostring(data))
		buffer.writeu8(copy, i, bit32.bxor(buffer.readu8(copy, i), 0x41))
		local state, reason = Codec.decode(copy)
		T.equal(state, nil, `byte {i}`)
		T.truthy(reason)
	end
end)

T.test("truncated, random and non-buffer input is rejected without errors", function()
	for _, x in { 0, "text", {}, true, vector.zero } :: { any } do
		T.equal((Codec.decode(x)), nil)
	end
	T.equal((Codec.decode(nil)), nil)
	local data = Codec.encode(wreck(5, 6))
	for length = 0, buffer.len(data) - 1 do
		local cut = buffer.create(length)
		buffer.copy(cut, 0, data, 0, length)
		T.equal((Codec.decode(cut)), nil, `length {length}`)
	end
	math.randomseed(1)
	for _ = 1, 500 do
		local noise = buffer.create(109 + 11 * math.random(0, 12))
		for i = 1, buffer.len(noise) - 1 do
			buffer.writeu8(noise, i, math.random(0, 255))
		end
		buffer.writeu8(noise, 0, 1)
		T.equal((Codec.decode(noise)), nil)
	end
end)

T.test("a valid checksum does not excuse impossible values", function()
	local function crc(data: buffer, length: number): number
		local value = 0xFFFF
		for i = 0, length - 1 do
			value = bit32.bxor(value, buffer.readu8(data, i) * 256)
			for _ = 1, 8 do
				value = if value >= 0x8000 then bit32.bxor(value * 2 % 65536, 0x1021) else value * 2
			end
		end
		return value
	end
	local data = Codec.encode(State.new())
	T.equal(crc(data, 107), buffer.readu16(data, 107), "independent CRC agrees")
	buffer.writeu8(data, 1, 255) -- 1.275 m of crush
	buffer.writeu16(data, 107, crc(data, 107))
	local state, reason = Codec.decode(data)
	T.equal(state, nil)
	T.equal(reason, "value out of range")
end)

T.test("encode and sanitize survive hostile tables", function()
	local nan = 0 / 0
	local hostile: { any } = {
		{},
		{ zones = 3, health = { nan, "x", -5, 99 }, wheels = { { toe = nan, attached = "no" }, 7 } },
		{
			dents = { { x = nan, depth = math.huge, radius = 1 }, { depth = 1 } },
			coolant = nan,
			frame = 1,
			frameHistory = 0,
		},
	}
	for _, input in hostile do
		T.truthy((Codec.decode(Codec.encode(input))))
	end
	T.truthy((Codec.decode(Codec.encode(nil :: any))))
end)

local function dent(x: number, depth: number, radius: number): DamageTypes.Dent
	return { x = x, y = 0, z = 0, dx = 0, dy = 0, dz = 1, depth = depth, radius = radius }
end

T.test("displacement: full depth in the centre, zero from the radius on", function()
	local dents = { dent(0, 0.3, 0.8) }
	T.near(Deformation.displace(vector.zero, dents).z, 0.3, 0.001)
	-- Half radius: 0.3 * (1 - 0.25)^2 = 0.16875
	T.near(Deformation.displace(V(0.4, 0, 0), dents).z, 0.16875, 0.001)
	for _, p in { V(0.8, 0, 0), V(0, 0.81, 0), V(3, 1, 2) } do
		T.equal(Deformation.displace(p, dents), p)
	end
	T.equal(Deformation.displace(V(1, 2, 3), {}), V(1, 2, 3))
end)

T.test("displacement is smooth and bounded when dents pile up", function()
	local dents = {}
	for i = 1, 12 do
		dents[i] = dent(i * 0.05, 1.2, 1.2)
	end
	local step = 0.002
	local previous: number? = nil
	for x = -1.6, 2.4, step do
		local z = Deformation.displace(V(x, 0, 0), dents).z
		T.between(z, 0, Deformation.MAX_DISPLACEMENT + 1e-4)
		if previous then
			-- Steepest slope of one kernel is 1.54*depth/radius; twelve full ones bound the sum.
			T.truthy(math.abs(z - previous) <= 12 * 1.54 * step + 1e-5, `jump at {x}`)
		end
		previous = z
	end
end)

T.test("a crash pushes the nose backwards by about the crush depth", function()
	local s = State.new()
	local nose = V(0, 0, profile.centerZ - profile.halfLength)
	DamageModel.apply(s, profile, {
		position = nose,
		normal = V(0, 0, 1),
		relativeVelocity = V(0, 0, -50 / 3.6),
		otherMass = math.huge,
		otherMaterial = "wall",
		time = 0,
	})
	T.near(Deformation.displace(nose, s.dents).z - nose.z, s.zones[DamageTypes.Zone.frontCenter], 0.02)
end)

T.test("dents that would round to zero are dropped, not written", function()
	for _, bad in { { 0.002, 0.3 }, { 0.1, 0.001 } } do
		local s = State.new()
		s.dents = { dent(0, bad[1], bad[2]), dent(1, 0.1, 0.3) }
		local decoded, reason = Codec.decode(Codec.encode(s))
		assert(decoded, reason)
		T.equal(#decoded.dents, 1)
		T.near(decoded.dents[1].x, 1, 1e-6)
	end
end)

T.finish()
