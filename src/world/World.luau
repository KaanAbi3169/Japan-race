--!strict
--[[
	The two worlds a server can run, behind one interface: the first district (the game) and the proving ground (tests
	and measuring). Pure and deterministic. Server and client build the same world from its id, so nothing about roads
	has to be sent.
]]
local FirstDistrict = require("./roads/FirstDistrict")
local FirstDistrictGround = require("./ground/FirstDistrictGround")
local Ground = require("./ground/Ground")
local Primitives = require("./Primitives")
local ProvingGroundLayout = require("./ProvingGroundLayout")
local RoadNetwork = require("./roads/RoadNetwork")
local RoadParts = require("./ground/RoadParts")
local RoadSurface = require("./roads/RoadSurface")
local RoadTypes = require("./roads/RoadTypes")
local SignalParts = require("./traffic/SignalParts")
local Town = require("./buildings/Town")
local Track = require("./Track")
local Vegetation = require("./vegetation/Vegetation")

export type Id = "district" | "proving_ground"
export type Station = { id: string, position: vector, heading: number }
-- Exact surface behind a part tagged with a smooth id: distance along the ray, normal, hint for the next call.
export type Refine = (
	id: string,
	hint: number,
	origin: vector,
	direction: vector,
	distance: number
) -> (number?, vector?, number)
export type World = {
	id: Id,
	stations: { Station },
	low: vector, -- a car outside of this box has left the world
	high: vector,
	provingGround: ProvingGroundLayout.Layout?,
	network: RoadTypes.Network?,
}

local World = {}

World.DEFAULT = "district" :: Id

local LOOK = 0.3 -- m a facet may lie above the exact surface

-- Places to return to: the two lots, then a lane of a street at each of these nodes.
local DISTRICT_STATIONS = {
	{ id = "station_square", node = "west_station" },
	{ id = "bypass", node = "bypass_centre" },
	{ id = "shrine", node = "shrine" },
	{ id = "summit", node = "summit" },
	{ id = "riverside", node = "river_landing" },
}
local FROM_JUNCTION = 45 -- m

local function district(): World
	local net = RoadNetwork.build(FirstDistrict)
	local stations: { Station } = { { id = "garage", position = net.spawn.position, heading = net.spawn.heading } }
	for _, wanted in DISTRICT_STATIONS do
		local node = net.nodeById[wanted.node]
		assert(node, `no node {wanted.node}`)
		-- The longest lane that leaves the node: room for cars behind each other
		local best: RoadTypes.Lane? = nil
		for _, lane in net.lanes do
			local edge = net.edges[lane.edge]
			local from = if lane.direction > 0 then edge.from else edge.to
			if from == node.index then
				if not best or RoadNetwork.laneLength(net, lane) > RoadNetwork.laneLength(net, best) then
					best = lane
				end
			end
		end
		assert(best, `no lane leaves {wanted.node}`)
		local position, heading = RoadNetwork.lanePoint(net, best, FROM_JUNCTION)
		table.insert(stations, { id = wanted.id, position = position, heading = heading })
	end
	local plan = FirstDistrictGround
	local margin = 20
	return {
		id = "district",
		stations = stations,
		low = vector.create(plan.x0 + margin, -30, plan.z0 + margin),
		high = vector.create(
			plan.x0 + (plan.nx - 1) * Ground.STEP - margin,
			440,
			plan.z0 + (plan.nz - 1) * Ground.STEP - margin
		),
		network = net,
	}
end

local function provingGround(): World
	local layout = ProvingGroundLayout.generate()
	return {
		id = "proving_ground",
		stations = layout.stations,
		low = vector.create(-layout.bounds, -20, -layout.bounds),
		high = vector.create(layout.bounds, 80, layout.bounds),
		provingGround = layout,
	}
end

function World.isId(value: unknown): boolean
	return value == "district" or value == "proving_ground"
end

function World.load(id: Id): World
	return if id == "district" then district() else provingGround()
end

-- The parts of the world, its terrain and plants if it has some, and the houses alone (they block the view). Only the server needs them.
function World.build(
	world: World
): ({ Primitives.Primitive }, Ground.Ground?, Vegetation.Planting?, { Primitives.Primitive }?)
	local net, layout = world.network, world.provingGround
	if net then
		local ground = Ground.build(net, FirstDistrictGround)
		local town = Town.generate(net, function(x: number, z: number): number
			return Ground.height(ground, x, z)
		end)
		local primitives = RoadParts.generate(net, ground, Town.driveways(town))
		table.move(town.primitives, 1, #town.primitives, #primitives + 1, primitives)
		local signals = SignalParts.generate(net)
		table.move(signals.primitives, 1, #signals.primitives, #primitives + 1, primitives)
		local plants = Vegetation.generate(net, ground, primitives, town.plots)
		table.move(plants.primitives, 1, #plants.primitives, #primitives + 1, primitives)
		ground.cover = plants.cover
		return primitives, ground, plants.planting, town.primitives
	end
	return (layout :: ProvingGroundLayout.Layout).primitives, nil, nil, nil
end

-- One per car: roads remember where each wheel was.
function World.newRefine(world: World): Refine
	local net, layout = world.network, world.provingGround
	if layout then
		return function(id, hint, origin, direction, distance)
			return ProvingGroundLayout.refine(layout, id, hint, origin, direction, distance)
		end
	end
	local field = (net :: RoadTypes.Network).field
	local hint = RoadSurface.newHint()
	return function(_, _, origin, direction, distance)
		local exact, normal = RoadSurface.cast(field, hint, origin, direction, distance + LOOK)
		return exact, normal, 0
	end
end

--[[
	A place beside or behind a station, seen in its driving direction, or nil where there is no pavement.
	The first two results are the position on the ground and its normal.
]]
function World.place(world: World, station: Station, across: number, behind: number): (vector?, vector?)
	local net = world.network
	local forward = Track.forward(station.heading)
	local right = vector.create(-forward.z, 0, forward.x)
	local position = station.position + right * across - forward * behind
	if not net then
		return position, vector.create(0, 1, 0)
	end
	local y, normal =
		RoadSurface.sample(net.field, position.x, station.position.y + 3, position.z, RoadSurface.newHint())
	if not y then
		return nil, nil
	end
	return vector.create(position.x, y, position.z), normal
end

-- Direction away from the ground at a place of a car on the road.
function World.normal(world: World, position: vector): vector
	local net = world.network
	if net then
		local _, normal = RoadSurface.sample(net.field, position.x, position.y + 1, position.z, RoadSurface.newHint())
		return normal or vector.create(0, 1, 0)
	end
	return vector.create(0, 1, 0)
end

--[[
	For the lap timer: fraction of the lap at a position, or nil beside the track. Only the proving ground has a track
	that is timed all the time; in the district the races do that.
]]
function World.lap(world: World, position: vector, hint: number?): (number?, number?)
	local layout = world.provingGround
	if not layout then
		return nil, nil
	end
	local s, u = Track.locate(layout.track, position, hint)
	if u > -1 and u < layout.track.width + 1 then
		return s / layout.track.length, s
	end
	return nil, nil
end

return table.freeze(World)
