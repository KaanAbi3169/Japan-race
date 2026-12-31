--!strict
-- Release of placed cars, look-ahead along the roads and order of the terrain.
local Ground = require("../src/world/ground/Ground")
local LookAhead = require("../src/world/streaming/LookAhead")
local Order = require("../src/world/streaming/Order")
local Release = require("../src/world/streaming/Release")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local RoadTypes = require("../src/world/roads/RoadTypes")
local T = require("./support/T")
local VehicleCatalog = require("../src/vehicles/Catalog")
local Voxels = require("../src/world/ground/Voxels")
local World = require("../src/world/World")

local world = World.load("district")
local net = world.network :: RoadTypes.Network
local _, built = World.build(world)
local ground = built :: Ground.Ground
local spec = (VehicleCatalog.get("tsurugane_yoiyami_rs") :: VehicleCatalog.Entry).spec
local LOW, HIGH = vector.create(-1000, -30, -1000), vector.create(1000, 440, 1000)
local FULL = { floor = 4, terrain = 9 }

-- A car that stands level at the origin with its wheels at y = 0
local function level(position: vector): Release.Frame
	return {
		position = position + vector.create(0, spec.cgHeight, 0),
		right = vector.create(1, 0, 0),
		up = vector.create(0, 1, 0),
		back = vector.create(0, 0, 1),
	}
end

-- Flat floor at y = 0 where `has` says so
local function flat(has: (x: number, z: number, terrain: boolean) -> boolean): Release.Cast
	return function(origin, direction, terrain)
		return origin.y > 0 and origin.y + direction.y <= 0 and has(origin.x, origin.z, terrain)
	end
end

T.test("counts the wheels and the terrain around", function()
	local all = Release.count(
		flat(function()
			return true
		end),
		spec,
		level(vector.zero),
		LOW,
		HIGH,
		true
	)
	T.equal(all.floor, 4)
	T.equal(all.terrain, 9)
	-- The front axle is at -Z. Ground only behind the centre of mass: the two rear wheels.
	local rear = Release.count(
		flat(function(_, z, terrain)
			return z > 0 and not terrain
		end),
		spec,
		level(vector.zero),
		LOW,
		HIGH,
		true
	)
	T.equal(rear.floor, 2)
	T.equal(rear.terrain, 0)
	-- Ground two metres further down does not carry the car.
	local high = Release.count(
		flat(function()
			return true
		end),
		spec,
		level(vector.create(0, 2, 0)),
		LOW,
		HIGH,
		false
	)
	T.equal(high.floor, 0)
end)

T.test("a hairline gap below a wheel is no missing floor", function()
	local z = -spec.wheelbase * (1 - spec.frontWeight)
	local count = Release.count(
		flat(function(_, rz)
			return math.abs(rz - z) > 0.02
		end),
		spec,
		level(vector.zero),
		LOW,
		HIGH,
		false
	)
	T.equal(count.floor, 4)
end)

T.test("no terrain is expected beyond the map", function()
	T.equal(#Release.around(vector.create(0, 0, 0), LOW, HIGH), 9)
	T.equal(#Release.around(vector.create(999, 0, 0), LOW, HIGH), 6)
	T.truthy(Release.RADIUS < 128 * 0.28, "the ring has to lie inside of StreamingMinRadius")
end)

T.test("release: floor always, terrain up to the limit", function()
	local before, after = 1, Release.LIMIT
	T.equal(Release.decide(FULL, FULL, 9, before), "go")
	T.equal(Release.decide(FULL, nil, 9, before), "wait", "no report")
	T.equal(Release.decide(FULL, nil, 9, 1000), "wait", "a device that says nothing never gets the car")
	T.equal(Release.decide(FULL, { floor = 0, terrain = 9 }, 9, 1000), "wait", "never without floor")
	T.equal(Release.decide(FULL, { floor = 3, terrain = 9 }, 9, before), "wait")
	T.equal(Release.decide(FULL, { floor = 3, terrain = 9 }, 9, after), "go", "three wheels carry")
	T.equal(Release.decide(FULL, { floor = 4, terrain = 8 }, 9, before), "wait")
	T.equal(Release.decide(FULL, { floor = 4, terrain = 8 }, 9, after), "late")
	-- The server has not written the terrain yet: what the device reports cannot be more.
	T.equal(Release.decide({ floor = 4, terrain = 2 }, { floor = 4, terrain = 2 }, 9, before), "wait")
	T.equal(Release.decide({ floor = 0, terrain = 0 }, { floor = 0, terrain = 0 }, 9, before), "wait")
	T.equal(Release.decide({ floor = 0, terrain = 9 }, { floor = 0, terrain = 9 }, 9, after), "lost")
	-- Half over an edge on the server as well: that is all there is.
	T.equal(Release.decide({ floor = 2, terrain = 9 }, { floor = 2, terrain = 9 }, 9, before), "go")
end)

T.test("reports of a device are checked", function()
	T.equal((Release.parse(4, 9) :: any).terrain, 9)
	for _, bad in
		{ { 5, 0 }, { -1, 0 }, { 0 / 0, 0 }, { 1.5, 0 }, { 4, 10 }, { "4", 0 }, { 4 }, { 4, math.huge } } :: { { any } }
	do
		T.equal(Release.parse(bad[1], bad[2]), nil)
	end
end)

T.test("terrain covers the whole map between its lowest and highest place", function()
	local columns, rows = Voxels.count(ground)
	T.truthy(world.low.x > ground.x0 and world.low.z > ground.z0)
	T.truthy(world.high.x < ground.x0 + columns * Voxels.CHUNK * Voxels.SIZE, "written to the edge in x")
	T.truthy(world.high.z < ground.z0 + rows * Voxels.CHUNK * Voxels.SIZE, "written to the edge in z")
	for x = world.low.x, world.high.x, 8 do
		for z = world.low.z, world.high.z, 8 do
			local height = Ground.height(ground, x, z)
			T.truthy(height > world.low.y and height < world.high.y, `{x}, {z}: {height}`)
		end
	end
end)

T.test("look-ahead: four seconds along the lane, on every street", function()
	local checked, longest = 0, 0
	for _, lane in net.lanes do
		for along = 1, RoadNetwork.laneLength(net, lane), 25 do
			local position, heading = RoadNetwork.lanePoint(net, lane, along)
			local forward = vector.create(-math.sin(heading), 0, -math.cos(heading))
			for _, speed in { 26, 90 } do
				local point = assert(LookAhead.point(net, position, forward * speed, 4))
				local gone = vector.magnitude(point - position)
				T.truthy(gone <= speed * 4 + 60, `{gone} m at {speed} m/s`)
				longest = math.max(longest, gone)
				checked += 1
				local y = RoadSurface.sample(net.field, point.x, point.y + 1, point.z, RoadSurface.newHint())
				T.truthy(y and math.abs(y - point.y) < 0.3, `the point {point} is not on a road`)
			end
		end
	end
	T.truthy(checked > 500, tostring(checked))
	T.between(longest, 340, 420, "90 m/s for 4 s on a straight road")
end)

T.test("look-ahead: distance on one long lane is speed times time", function()
	local best = net.lanes[1]
	for _, lane in net.lanes do
		best = if RoadNetwork.laneLength(net, lane) > RoadNetwork.laneLength(net, best) then lane else best
	end
	local position, heading = RoadNetwork.lanePoint(net, best, 10)
	local point =
		assert(LookAhead.point(net, position, vector.create(-math.sin(heading), 0, -math.cos(heading)) * 60, 4))
	T.near(vector.magnitude(point - (RoadNetwork.lanePoint(net, best, 250))), 0, 1)
end)

T.test("look-ahead: slow cars, no roads, broken numbers", function()
	local east = vector.create(30, -5, 0)
	T.equal(LookAhead.point(net, vector.zero, vector.create(5, 0, 0), 4), nil)
	T.equal(LookAhead.point(net, vector.zero, vector.create(0 / 0, 0, 0), 4), nil)
	T.equal(LookAhead.point(net, vector.zero, vector.create(math.huge, 0, 0), 4), nil)
	T.equal(LookAhead.point(nil, vector.zero, east, 4), vector.create(120, 0, 0))
end)

T.test("look-ahead: straight on through a junction, not the first turn", function()
	local checked = 0
	for _, lane in net.lanes do
		local straight: RoadTypes.Link?, others = nil, 0
		for _, index in lane.links do
			local link = net.links[index]
			if link.movement == "straight" then
				straight = straight or link
			else
				others += 1
			end
		end
		local length = RoadNetwork.laneLength(net, lane)
		if not straight or others == 0 or length < 20 or RoadNetwork.laneLength(net, net.lanes[straight.to]) < 15 then
			continue
		end
		local position, heading = RoadNetwork.lanePoint(net, lane, length - 5)
		local speed = (5 + straight.length + 10) / 4
		if speed < LookAhead.SLOW then
			speed = LookAhead.SLOW + 1
		end
		local time = (5 + straight.length + 10) / speed
		local forward = vector.create(-math.sin(heading), 0, -math.cos(heading))
		local point = assert(LookAhead.point(net, position, forward * speed, time))
		local expected = RoadNetwork.lanePoint(net, net.lanes[straight.to], 10)
		T.near(vector.magnitude(point - expected), 0, 0.5, `lane {lane.index}`)
		checked += 1
	end
	T.truthy(checked > 20, tostring(checked))
end)

T.test("look-ahead: the longer between two requests, the further ahead", function()
	T.near(LookAhead.time(0.5), 4, 1e-9)
	T.near(LookAhead.time(0), 4, 1e-9)
	T.near(LookAhead.time(2), 5.5, 1e-9)
	T.near(LookAhead.time(1000), 4, 1e-9, "the car was slow before")
end)

T.test("positions no car can have end at once", function()
	local bad = { 1e6, 1e18, -1e18, 1e30, math.huge, -math.huge, 0 / 0 }
	for _, value in bad do
		for _, position in
			{ vector.create(value, 0, 0), vector.create(0, 0, value), vector.create(value, value, value) }
		do
			T.equal(LookAhead.point(net, position, vector.create(50, 0, 0), 4), nil)
			local lane = RoadNetwork.nearestLane(net, position, 0, 20)
			T.equal(lane, nil)
		end
	end
	T.equal(LookAhead.point(net, vector.create(0, 1e18, 0), vector.create(50, 0, 0), 4), nil)
	local order = Order.new({ { i = 0, j = 0, x = 0, z = 0 }, { i = 1, j = 0, x = 70, z = 0 } })
	T.truthy(order:take({ vector.create(0 / 0, 0, 0), vector.create(math.huge, 0, 0) }))
	T.truthy(order:take({}))
	T.equal(order:take({}), nil)
end)

T.test("the ground is written near the players first, every piece once", function()
	local pieces: { Order.Piece } = {}
	for i = 0, 9 do
		for j = 0, 9 do
			table.insert(pieces, { i = i, j = j, x = i * 70, z = j * 70 })
		end
	end
	local order = Order.new(pieces)
	local a, b = vector.create(0, 0, 0), vector.create(630, 0, 630)
	local function take(places: { vector }): string
		local piece = assert(order:take(places))
		return `{piece.i},{piece.j}`
	end
	T.equal(take({ a }), "0,0")
	T.equal(take({ a, b + vector.create(1, 0, 0) }), "9,9")
	-- He drove somewhere else meanwhile.
	T.equal(take({ vector.create(350, 0, 70) }), "5,1")
	local seen: { [string]: boolean } = { ["0,0"] = true, ["9,9"] = true, ["5,1"] = true }
	for _ = 4, 100 do
		local id = take({ a })
		T.truthy(not seen[id], `{id} twice`)
		seen[id] = true
	end
	T.equal(order:take({ a }), nil)
end)

T.finish()
