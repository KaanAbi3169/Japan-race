--!strict
--[[
	The races of a world. Prize and reference time depend on the rating of the car, so a slow car earns
	fairly in its own right and a faster one earns more. Also in a mixed field everybody is paid by the own rating;
	otherwise a friend with a fast car would multiply the prize of a slow one.
]]
local Course = require("./Course")
local FirstDistrict = require("../world/roads/FirstDistrict")
local Layout = require("../world/ProvingGroundLayout")
local Performance = require("../vehicles/Performance")
local Rewards = require("./Rewards")
local RoadTypes = require("../world/roads/RoadTypes")
local Routes = require("../world/roads/Routes")
local Track = require("../world/Track")
local World = require("../world/World")

export type Place = { position: vector, heading: number } -- centre of the car on the road
export type Event = {
	id: string,
	course: Course.Course,
	laps: number,
	timeLimit: number, -- s after green
	grid: { Place },
	classes: { [string]: Rewards.Event }, -- by rating
	streets: { number }?, -- of the course
	edges: { number }?, -- all the race needs for itself: also where the cars roll out behind the finish
}

local Events = {}

local RATINGS: { Performance.Rating } = { "E", "D", "C", "B", "A", "S", "X" }
-- About 3 % slower than the simulated full-throttle run of a typical car of the rating
local QUARTER_TIME = { 19.6, 18.1, 16.4, 14.7, 12.9, 11.8, 10.9 }
local LAP_TIME = { 100, 91, 78, 67, 59, 56, 51 }
-- From tools/world/race_times.luau
local ROUTE_TIME: { [string]: { number } } = {
	town_circuit = { 111, 100, 91, 82, 74, 67, 61 },
	pass_run = { 340, 315, 292, 271, 252, 234, 217 },
	ring_circuit = { 147, 133, 121, 110, 100, 91, 83 },
	river_sprint = { 114, 106, 98, 91, 84, 78, 72 },
}
-- Share of time a soaked road costs a typical car, from the same tool
local WET_LOSS: { [string]: number } =
	{ town_circuit = 0.077, pass_run = 0.115, ring_circuit = 0.074, river_sprint = 0.105 }
local PURSE = { 60000, 90000, 130000, 180000, 250000, 350000, 500000 } -- yen
local START_AT = 220 -- m along the oval; the straight is long enough for the grid behind it
local ROW = 9 -- m
local RUN_OUT = 250 -- m behind the finish: from 60 m/s to a stop with room to spare

local function classes(times: { number }, share: number, wetLoss: number?): { [string]: Rewards.Event }
	local out: { [string]: Rewards.Event } = {}
	for i, rating in RATINGS do
		out[rating] = { purse = PURSE[i] * share, referenceTime = times[i], wetLoss = wetLoss }
	end
	return out
end

local function provingGround(layout: Layout.Layout): { Event }
	local strip = layout.elementById.dragstrip.rect
	local middle, startZ = (strip.x0 + strip.x1) / 2, Layout.DRAG_START_Z
	local function line(z: number): Course.Gate
		return {
			center = vector.create(middle, 0, z),
			forward = vector.create(0, 0, -1),
			halfWidth = (strip.x1 - strip.x0) / 2,
			height = 8,
		}
	end
	-- The gates on the way make "drove at least half of it" mean something.
	local quarters: { Course.Gate } = {}
	for i = 0, 4 do
		table.insert(quarters, line(startZ - Layout.QUARTER_MILE * i / 4))
	end
	local lanes: { Place } = {}
	for _, x in { -2, 2, -6, 6 } do
		table.insert(lanes, { position = vector.create(middle + x, 0, startZ + 3.5), heading = 0 })
	end

	local track = layout.track
	local grid: { Place } = {}
	for i = 0, 7 do
		local s = START_AT - 5 - ROW * (i // 2) - (if i % 2 == 1 then ROW / 2 else 0)
		local u = track.width * (if i % 2 == 0 then 0.3 else 0.7)
		table.insert(grid, { position = Track.point(track, s, u), heading = (Track.state(track, s)) })
	end
	return {
		{
			id = "quarter_mile",
			course = Course.new("quarter_mile", false, quarters),
			laps = 1,
			timeLimit = 60,
			grid = lanes,
			classes = classes(QUARTER_TIME, 0.5),
		},
		{
			id = "oval_lap",
			course = Course.fromTrack(track, 16, START_AT),
			laps = 1,
			timeLimit = 240,
			grid = grid,
			classes = classes(LAP_TIME, 1),
		},
	}
end

-- Streets a car may take from a node within `reach` metres, without turning round
local function runOut(net: RoadTypes.Network, node: number, from: number, reach: number, out: { number })
	for _, arm in net.nodes[node].arms do
		if arm.edge == from or reach <= 0 then
			continue
		end
		if not table.find(out, arm.edge) then
			table.insert(out, arm.edge)
		end
		local edge = net.edges[arm.edge]
		runOut(net, if arm.atStart then edge.to else edge.from, arm.edge, reach - (edge.s1 - edge.s0), out)
	end
end

-- Races on public roads. A longer race pays more, so that no route is the only one worth driving.
local function district(net: RoadTypes.Network): { Event }
	local events: { Event } = {}
	for _, plan in FirstDistrict.routes do
		local times = ROUTE_TIME[plan.id]
		assert(times, `no reference times for {plan.id}`)
		local route = Routes.build(net, plan)
		local streets: { number } = {}
		for _, leg in route.legs do
			if not table.find(streets, leg.edge) then
				table.insert(streets, leg.edge)
			end
		end
		local edges = table.clone(streets)
		if not route.circuit then
			local last = route.legs[#route.legs]
			local edge = net.edges[last.edge]
			local node = if last.direction > 0 then edge.to else edge.from
			runOut(net, node, last.edge, RUN_OUT - (last.to - route.finish), edges)
		end
		table.insert(events, {
			id = plan.id,
			course = Course.new(plan.id, route.circuit, route.gates),
			laps = 1,
			timeLimit = math.ceil(times[1] * 2.5),
			grid = route.grid,
			classes = classes(times, times[3] / LAP_TIME[3], WET_LOSS[plan.id]),
			streets = streets,
			edges = edges,
		})
	end
	return events
end

function Events.list(world: World.World): { Event }
	if world.network then
		return district(world.network)
	end
	return provingGround(world.provingGround :: Layout.Layout)
end

return table.freeze(Events)
