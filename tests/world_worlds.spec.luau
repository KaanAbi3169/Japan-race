--!strict
-- The worlds of the game behind one interface, and the races that take place in them.
local Events = require("../src/race/Events")
local Ground = require("../src/world/ground/Ground")
local Localization = require("../src/roblox/Localization")
local RoadParts = require("../src/world/ground/RoadParts")
local T = require("./support/T")
local Town = require("../src/world/buildings/Town")
local World = require("../src/world/World")

local worlds: { World.World } = { World.load("district"), World.load("proving_ground") }

local function inside(world: World.World, p: vector): boolean
	return vector.clamp(p, world.low, world.high) == p
end

T.test("names of worlds from outside are checked", function()
	T.truthy(World.isId(World.DEFAULT))
	T.equal(World.isId("moon"), false)
	T.equal(World.isId(nil), false)
end)

T.test("stations: inside the world, named, with room for the first cars", function()
	for _, world in worlds do
		local seen: { [string]: boolean } = {}
		for _, station in world.stations do
			T.equal(seen[station.id], nil, station.id)
			seen[station.id] = true
			T.truthy(inside(world, station.position), station.id)
			T.truthy(Localization.STRINGS[`station.{station.id}`], station.id)
			local first = World.place(world, station, 0, 0)
			T.truthy(first, station.id)
			T.near((first :: vector).y, station.position.y, 0.1, station.id)
			local free = 0
			for row = 0, 3 do
				if World.place(world, station, 0, row * 7) then
					free += 1
				end
			end
			T.truthy(free >= 3, `{station.id}: {free} places`)
		end
	end
end)

T.test("district: no place beside the road", function()
	local world = worlds[1]
	local station = world.stations[3]
	T.equal((World.place(world, station, 60, 0)), nil)
end)

T.test("district: the kerb is low in front of the driveways the town has", function()
	local world = worlds[1]
	local net = assert(world.network)
	local primitives, ground = World.build(world)
	local town = Town.generate(net, function(x: number, z: number): number
		return Ground.height(assert(ground), x, z)
	end)
	local driveways = Town.driveways(town)
	local parts = RoadParts.generate(net, assert(ground), driveways)
	T.truthy(#driveways > 50 and #parts ~= #RoadParts.generate(net, assert(ground)))
	for i, part in parts do
		T.equal(primitives[i].position, part.position, `part {i}`)
		T.equal(primitives[i].size, part.size, `part {i}`)
	end
end)

T.test("exact road surface behind a facet", function()
	local world = worlds[1]
	local station = world.stations[2]
	local refine = World.newRefine(world)
	local origin = station.position + vector.create(0, 0.5, 0)
	local distance, normal = refine("road", 0, origin, vector.create(0, -1, 0), 0.55)
	T.near(distance or 0, 0.5, 0.01)
	T.truthy(normal and normal.y > 0.9)
end)

T.test("races: named, grids on the ground of the world, faster ratings have less time", function()
	for _, world in worlds do
		for _, event in Events.list(world) do
			T.truthy(Localization.STRINGS[`event.{event.id}`], event.id)
			T.truthy(Localization.STRINGS[`event.{event.id}.note`], event.id)
			for _, place in event.grid do
				T.truthy(inside(world, place.position), event.id)
			end
			local last = math.huge
			for _, rating in { "E", "D", "C", "B", "A", "S", "X" } do
				local class = (event.classes :: any)[rating]
				T.truthy(class.referenceTime < last, `{event.id} {rating}`)
				T.truthy(class.referenceTime < event.timeLimit, `{event.id} {rating}`)
				last = class.referenceTime
			end
		end
	end
end)

T.finish()
