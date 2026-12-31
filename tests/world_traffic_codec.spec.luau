--!strict
-- Wire format of the traffic and its smooth display on the client.
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local Rng = require("../src/core/Rng")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local T = require("./support/T")
local Traffic = require("../src/world/traffic/Traffic")
local TrafficCodec = require("../src/world/traffic/TrafficCodec")
local TrafficView = require("../src/world/traffic/TrafficView")

local net = RoadNetwork.build(FirstDistrict)
local TOWN = vector.create(0, 8, 50)

local function angle(a: number, b: number): number
	return math.abs((a - b + math.pi) % (2 * math.pi) - math.pi)
end

local function busy(seed: number, where: vector, cap: number?): Traffic.World
	local world = Traffic.new(net, { seed = seed, cap = cap or 24, perPlayer = cap or 24 })
	for i = 1, 1200 do
		Traffic.step(world, i * 0.1, 0.1, { where }, {})
	end
	return world
end

T.test("a snapshot keeps every vehicle within the resolution of the format", function()
	for _, where in { TOWN, vector.create(500, 120, -900) } do
		local world = busy(1, where)
		T.truthy(#world.vehicles > 20)
		local payload = TrafficCodec.encode(1.76e9 + 0.123, world.vehicles)
		T.equal(buffer.len(payload), 10 + 13 * #world.vehicles)
		local snapshot = assert(TrafficCodec.decode(payload))
		T.near(snapshot.time, 1.76e9 + 0.123, 1e-6)
		T.equal(#snapshot.vehicles, #world.vehicles)
		for i, v in world.vehicles do
			local s = snapshot.vehicles[i]
			T.equal(s.id, v.id)
			T.equal(s.kind, v.kind)
			T.equal(s.colour, v.colour)
			T.equal(s.brake, v.brake)
			T.equal(s.indicator, v.indicator)
			T.near(s.position.x, v.position.x, 0.026)
			T.near(s.position.y, v.position.y, 0.0051)
			T.near(s.position.z, v.position.z, 0.026)
			T.near(angle(s.heading, v.heading), 0, 1e-4)
			T.near(s.pitch, v.pitch, 0.0011)
			T.near(s.roll, v.roll, 0.0011)
			T.near(s.speed, v.speed, 0.126)
		end
	end
end)

T.test("the format covers the whole map", function()
	for _, node in net.nodes do
		T.between(node.position.x, -1600, 1600)
		T.between(node.position.z, -1600, 1600)
		T.between(node.position.y, -40, 600)
	end
end)

T.test("a snapshot fits into an unreliable event, and can be cut to a radius", function()
	local world = busy(2, TOWN, 96)
	T.truthy(#world.vehicles > 80)
	local all = TrafficCodec.encode(5, world.vehicles)
	T.truthy(buffer.len(all) < 1000, "limit of unreliable events")
	T.equal(buffer.readu8(all, 1), TrafficCodec.MAX_VEHICLES)
	local near = assert(TrafficCodec.decode(TrafficCodec.encode(5, world.vehicles, TOWN, 200)))
	local expected = 0
	for _, v in world.vehicles do
		local dx, dz = v.position.x - TOWN.x, v.position.z - TOWN.z
		expected += if dx * dx + dz * dz <= 200 * 200 then 1 else 0
	end
	T.equal(#near.vehicles, expected)
	T.equal(#assert(TrafficCodec.decode(TrafficCodec.encode(5, {}))).vehicles, 0)
end)

T.test("malformed payloads give nil and never an error", function()
	local world = busy(3, TOWN)
	local good = TrafficCodec.encode(9, world.vehicles)
	for _, payload in { false, 5, "text", {}, buffer.create(0), buffer.create(9), buffer.create(10) } :: { unknown } do
		T.equal(TrafficCodec.decode(payload), nil)
	end
	T.equal(TrafficCodec.decode(nil), nil)
	for size = 0, buffer.len(good) - 1 do
		local cut = buffer.create(size)
		buffer.copy(cut, 0, good, 0, size)
		T.equal(TrafficCodec.decode(cut), nil, `cut to {size}`)
	end
	local function changed(change: (buffer) -> ()): buffer
		local copy = buffer.create(buffer.len(good))
		buffer.copy(copy, 0, good)
		change(copy)
		return copy
	end
	local bad = {
		changed(function(b)
			buffer.writeu8(b, 0, 2)
		end),
		changed(function(b)
			buffer.writeu8(b, 1, 255)
		end),
		changed(function(b)
			buffer.writef64(b, 2, 0 / 0)
		end),
		changed(function(b)
			buffer.writef64(b, 2, math.huge)
		end),
		changed(function(b)
			buffer.writeu8(b, 10, 0) -- id 0
		end),
		changed(function(b)
			buffer.writeu8(b, 23, buffer.readu8(b, 10)) -- the same id twice
		end),
		changed(function(b)
			buffer.writeu8(b, 11, 7) -- unknown kind
		end),
		changed(function(b)
			buffer.writeu8(b, 11, 3 * 64) -- unknown indicator
		end),
	}
	for i, payload in bad do
		T.equal(TrafficCodec.decode(payload), nil, `case {i}`)
	end
	local rng = Rng.new(4)
	local accepted = 0
	for _ = 1, 20000 do
		local noise = changed(function(b)
			for _ = 1, rng:int(1, 6) do
				buffer.writeu8(b, rng:int(0, buffer.len(b) - 1), rng:int(0, 255))
			end
		end)
		local snapshot = TrafficCodec.decode(noise)
		if snapshot then
			accepted += 1
			for _, s in snapshot.vehicles do
				local sum = s.position.x + s.position.y + s.position.z + s.heading + s.pitch + s.roll + s.speed
				T.truthy(sum == sum and math.abs(sum) < 1e5)
			end
		end
	end
	T.truthy(accepted > 0)
end)

T.test("the client shows the real motion 0.2 s late, also with losses and wrong order", function()
	local world = busy(6, TOWN)
	local view = TrafficView.new()
	local rng = Rng.new(1)
	local history: { [string]: vector } = {}
	local pending: { { at: number, payload: buffer } } = {}
	local worst, compared, jumps, sum = 0, 0, 0, 0
	local last: { [number]: vector } = {}
	-- World at 60 Hz, so that the truth between two snapshots is known
	for tick = 1, 60 * 60 do
		local time = 120 + tick / 60
		Traffic.step(world, time, 1 / 60, { TOWN }, {})
		for _, v in world.vehicles do
			history[`{tick} {v.id}`] = v.position
		end
		if tick % 6 == 0 and rng:next() > 0.05 then
			-- 40 to 120 ms on the way: some overtake others
			table.insert(
				pending,
				{ at = time + rng:range(0.04, 0.12), payload = TrafficCodec.encode(time, world.vehicles) }
			)
		end
		for i = #pending, 1, -1 do
			if pending[i].at <= time then
				TrafficView.push(view, TrafficCodec.decode(pending[i].payload))
				TrafficView.push(view, nil)
				table.remove(pending, i)
			end
		end
		TrafficView.update(view, time)
		for id, item in view.items do
			local truth = history[`{tick - 12} {id}`]
			if truth then
				local off = vector.magnitude(item.position - truth)
				worst = math.max(worst, off)
				sum += off
				compared += 1
			end
			local previous = last[id]
			if previous and not item.fresh then
				-- 18 m/s is 0.3 m per frame
				jumps += if vector.magnitude(item.position - previous) > 0.6 then 1 else 0
			end
			last[id] = item.position
		end
		for _, id in view.removed do
			last[id] = nil :: any
		end
	end
	print(string.format("        %d comparisons, mean error %.3f m, worst %.2f m", compared, sum / compared, worst))
	T.truthy(compared > 40000)
	T.truthy(sum / compared < 0.05)
	T.truthy(worst < 0.7)
	T.equal(jumps, 0)
end)

local function state(id: number, x: number, speed: number, kind: number?): TrafficCodec.State
	return {
		id = id,
		kind = kind or 1,
		colour = 1,
		position = vector.create(x, 0, 0),
		heading = -math.pi / 2,
		pitch = 0,
		roll = 0,
		speed = speed,
		brake = false,
		indicator = 0,
	}
end

T.test("without news a vehicle rolls on for a moment and then stands", function()
	local view = TrafficView.new()
	TrafficView.update(view, 10)
	T.equal(next(view.items), nil)
	TrafficView.push(view, { time = 10, vehicles = { state(1, 0, 10) } })
	TrafficView.update(view, 10.3)
	T.near(view.items[1].position.x, 1, 1e-6, "0.1 s at 10 m/s")
	T.truthy(view.items[1].fresh)
	TrafficView.update(view, 15)
	T.near(view.items[1].position.x, 3, 1e-6, "0.3 s at most")
	T.equal(view.items[1].speed, 0)
	T.truthy(not view.items[1].fresh)
end)

T.test("vanished and reused ids", function()
	local view = TrafficView.new()
	TrafficView.push(view, { time = 1, vehicles = { state(1, 0, 0), state(2, 50, 0) } })
	TrafficView.push(view, { time = 1.1, vehicles = { state(1, 300, 0, 2) } })
	TrafficView.update(view, 1.25)
	T.near(view.items[1].position.x, 0, 1e-6, "does not fly over to its successor")
	T.truthy(view.items[2])
	TrafficView.update(view, 1.35)
	T.equal(view.items[2], nil)
	T.equal(view.removed[1], 2)
	T.equal(view.items[1].kind, 2)
	T.truthy(view.items[1].fresh)
	T.near(view.items[1].position.x, 300, 1e-6)
	-- Older and repeated snapshots change nothing
	TrafficView.push(view, { time = 1.1, vehicles = {} })
	T.equal(#view.snapshots, 2)
end)

T.finish()
