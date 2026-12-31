--!strict
--[[
	Whole pursuits in the CLI for the specs of the emergency package: units and suspects drive along the lanes
	(LaneDriver), everything else is the real package on the real district. No traffic, no contact between cars.
]]
local Cases = require("../src/world/emergency/Cases")
local Dispatcher = require("../src/world/emergency/Dispatcher")
local EmergencyTypes = require("../src/world/emergency/EmergencyTypes")
local FirstDistrictGround = require("../src/world/ground/FirstDistrictGround")
local FirstDistrictPosts = require("../src/world/emergency/FirstDistrictPosts")
local Ground = require("../src/world/ground/Ground")
local LaneDriver = require("../src/world/emergency/LaneDriver")
local LaneGraph = require("../src/world/traffic/LaneGraph")
local Perception = require("../src/world/emergency/Perception")
local RoadTypes = require("../src/world/roads/RoadTypes")
local Rng = require("../src/core/Rng")
local Sightlines = require("../src/world/emergency/Sightlines")
local Signals = require("../src/world/traffic/Signals")
local Streets = require("../src/world/emergency/Streets")
local Town = require("../src/world/buildings/Town")
local World = require("../src/world/World")

--[[
	complies  speeds, pulls over when asked
	stubborn  a little too fast all the time, never stops, prefers to go straight on
	fast      as fast as it goes, straight on
	turner    flees with a turn at most junctions
	careless  as fast, spins now and then (once a minute on average, stands for 8 s), takes no notice of roadblocks
	hider     as turner; once out of sight for 5 s he drives normally, and stops at the side after two more corners
]]
export type Kind = "complies" | "stubborn" | "fast" | "careless" | "turner" | "hider"
export type Suspect = {
	kind: Kind,
	car: LaneDriver.Car,
	truth: Perception.Truth,
	rng: Rng.Rng,
	asked: boolean,
	unseen: number,
	corners: number, -- since he got out of sight
	brake: boolean, -- stands as fast as tires can
	spin: number, -- s he still stands
	factor: number?, -- times the limit; then he stops when asked and drives on when the case is over
}
export type Sim = {
	perception: Perception.Perception,
	world: Dispatcher.World,
	units: { [number]: LaneDriver.Car },
	suspects: { Suspect },
	weather: Perception.Conditions,
	witnesses: { vector },
	time: number,
	observations: EmergencyTypes.Observations,
	poses: { [number]: EmergencyTypes.Pose },
	events: { { time: number, event: Cases.Event } },
	-- What the units are told to be true instead of the real state
	disguise: ((Sim, Suspect) -> Perception.Truth)?,
	admitted: { vector },
	police: number, -- s of computing in the package
	worst: number, -- in one step
	steps: number,
	blocks: number, -- roadblocks that stood in time
	passed: number, -- steps a suspect was beside one
}

local Sim = {}

Sim.DT = 0.1
Sim.DAY = { daylight = 1, rain = 0, fog = 0 } :: Perception.Conditions

local net = World.load("district").network :: RoadTypes.Network
local ground = Ground.build(net, FirstDistrictGround)
local function height(x: number, z: number): number
	return Ground.height(ground, x, z)
end
Sim.net = net
Sim.height = height
Sim.town = Town.generate(net, height)
Sim.lines = Sightlines.new(Sightlines.boxes(Sim.town.primitives), height)
Sim.streets = Streets.new(LaneGraph.new(net))
Sim.program = Signals.new(net)

function Sim.new(seed: number, limit: number?): Sim
	local streets = Sim.streets
	return {
		perception = Perception.new(streets, Sim.lines, FirstDistrictPosts.cameras(streets), seed),
		world = Dispatcher.new(streets, Sim.program, {
			seed = seed,
			stations = FirstDistrictPosts.stations(streets),
			limit = limit,
		}),
		units = {},
		suspects = {},
		weather = Sim.DAY,
		witnesses = {},
		time = 1000 + seed,
		observations = { time = 0, sightings = {}, reports = {} },
		poses = {},
		events = {},
		disguise = nil,
		admitted = {},
		police = 0,
		worst = 0,
		steps = 0,
		blocks = 0,
		passed = 0,
	}
end

function Sim.addSuspect(sim: Sim, kind: Kind, spot: EmergencyTypes.Spot, seed: number, speed: number?): Suspect
	local id = #sim.suspects + 1
	local car = LaneDriver.new(Sim.streets, spot, speed)
	local suspect: Suspect = {
		kind = kind,
		car = car,
		truth = {
			id = id,
			position = car.position,
			velocity = vector.zero,
			heading = car.heading,
			body = "coupe",
			colour = ({ "white", "wine", "mint", "navy" })[(id - 1) % 4 + 1],
			plate = `TEST {id}`,
			lamps = true,
		},
		rng = Rng.new(seed):fork(kind),
		asked = false,
		unseen = 0,
		corners = 0,
		brake = false,
		spin = 0,
	}
	table.insert(sim.suspects, suspect)
	return suspect
end

local function pace(suspect: Suspect): number
	local limit = Sim.streets.ways[suspect.car.way].limit
	if suspect.factor then
		return if suspect.asked or suspect.brake then 0 else limit * suspect.factor
	end
	if suspect.brake or suspect.spin > 0 or (suspect.kind == "complies" and suspect.asked) then
		return 0
	elseif suspect.kind == "complies" or suspect.kind == "stubborn" then
		return limit * 1.4 + 1
	elseif suspect.kind == "fast" or suspect.kind == "careless" then
		return 60
	elseif suspect.kind == "hider" and suspect.unseen > 5 then
		return if suspect.corners >= 2 then 0 else limit
	end
	return limit * 2.2
end

local function chooseExit(suspect: Suspect)
	local car = suspect.car
	local exits = Sim.streets.ways[car.way].exits
	if car.link > 0 or car.exit > 0 or #exits == 0 then
		return
	end
	local straight, turns = 0, {}
	for i, exit in exits do
		if exit.movement == "straight" then
			straight = i
		else
			table.insert(turns, i)
		end
	end
	local wantsTurn = (suspect.kind == "turner" or suspect.kind == "hider") and suspect.rng:next() < 0.75
	car.exit = if straight > 0 and (#turns == 0 or not wantsTurn) then straight else turns[suspect.rng:int(1, #turns)]
end

function Sim.drive(suspect: Suspect, seen: boolean, dt: number)
	local car = suspect.car
	if seen then
		suspect.unseen, suspect.corners = 0, 0
	else
		suspect.unseen += dt
	end
	suspect.spin = math.max(suspect.spin - dt, 0)
	if suspect.kind == "careless" and suspect.rng:next() < dt / 60 then
		suspect.spin = 8
	end
	chooseExit(suspect)
	local way = car.way
	LaneDriver.advance(car, Sim.streets, dt, pace(suspect), math.huge, 0)
	if car.way ~= way then
		suspect.corners += 1
	end
	local truth = suspect.truth
	truth.position, truth.heading = car.position, car.heading
	truth.velocity = vector.create(-math.sin(car.heading), 0, -math.cos(car.heading)) * car.speed
end

function Sim.step(sim: Sim)
	local dt = Sim.DT
	sim.time += dt
	sim.steps += 1
	local inView: { [number]: boolean } = {}
	for _, seen in sim.observations.sightings do
		inView[Perception.owner(sim.perception, seen.track) :: number] = true
	end
	local truths: { Perception.Truth }, viewers: { vector } = {}, {}
	for _, suspect in sim.suspects do
		Sim.drive(suspect, inView[suspect.truth.id] == true, dt)
		table.insert(viewers, suspect.truth.position)
		table.insert(truths, if sim.disguise then sim.disguise(sim, suspect) else suspect.truth)
	end
	local eyes: { Perception.Eye }, poses: { [number]: EmergencyTypes.Pose } = {}, {}
	for id, car in sim.units do
		table.insert(eyes, { id = id, position = car.position, heading = car.heading })
		poses[id] = { position = car.position, heading = car.heading, speed = car.speed }
	end
	sim.poses = poses
	local clock = os.clock()
	sim.observations = Perception.observe(sim.perception, sim.time, truths, eyes, sim.witnesses, sim.weather)
	Dispatcher.step(sim.world, sim.time, dt, sim.observations, poses)
	clock = os.clock() - clock
	sim.police += clock
	sim.worst = math.max(sim.worst, clock)
	for _, event in sim.world.cases.events do
		table.insert(sim.events, { time = sim.time, event = event })
		if event.kind == "closed" then
			local owner = if event.track then Perception.owner(sim.perception, event.track) else nil
			for _, suspect in sim.suspects do
				suspect.asked = suspect.asked and not (suspect.factor and owner == suspect.truth.id)
			end
		end
		if event.kind == "stop_request" and event.track then
			local owner = Perception.owner(sim.perception, event.track)
			for _, suspect in sim.suspects do
				suspect.asked = suspect.asked or suspect.truth.id == owner
			end
		end
	end
	for _, block in sim.world.blocks do
		-- Over the tire strip: the careless ones do not look for the gap
		for _, suspect in sim.suspects do
			local near = vector.magnitude(suspect.car.position - block.place) < 12
			if near and block.ready and suspect.car.way == block.spot.way then
				sim.passed += 1
				if block.strip and suspect.kind == "careless" then
					suspect.brake = true
				end
			end
		end
		sim.blocks += if block.ready == sim.time then 1 else 0
	end
	for _, goal in sim.world.goals do
		LaneDriver.follow(sim.units[goal.unit], Sim.streets, goal, dt)
	end
	for _, enter in sim.world.enters do
		if Perception.hidden(sim.perception, enter.position, viewers) then
			local spot = Streets.locate(Sim.streets, enter.position, enter.heading) :: EmergencyTypes.Spot
			sim.units[enter.unit] = LaneDriver.new(Sim.streets, spot)
			table.insert(sim.admitted, enter.position)
		end
	end
	for id in sim.world.leaving do
		local car = sim.units[id]
		if car and Perception.hidden(sim.perception, car.position, viewers) then
			sim.units[id] = nil
		end
	end
end

-- Puts a unit on the road, for scenes that begin with one beside the suspect.
function Sim.placeUnit(sim: Sim, id: number, spot: EmergencyTypes.Spot, speed: number)
	local unit = sim.world.units[id]
	unit.state = "duty"
	sim.units[id] = LaneDriver.new(Sim.streets, spot, speed)
end

--[[
	A pursuit that begins at a level with one unit `behind` m after the suspect and the others where they patrol.
	Returns the outcome, its length and the time out of sight at the end.
]]
export type Chase = {
	kind: Kind,
	level: number,
	start: EmergencyTypes.Spot,
	seed: number,
	behind: number?,
	limit: number?,
}
function Sim.chase(chase: Chase, longest: number): (string, number, Sim)
	local streets = Sim.streets
	local sim = Sim.new(chase.seed)
	local start = chase.start
	local speed = streets.ways[start.way].limit
	local suspect = Sim.addSuspect(sim, chase.kind, start, chase.seed, speed)
	Sim.placeUnit(sim, 1, { way = start.way, along = math.max(start.along - (chase.behind or 30), 0) }, speed)
	local list = streets.list
	for id = 2, chase.level do
		local way = list[suspect.rng:int(1, #list)]
		Sim.placeUnit(sim, id, { way = way.index, along = way.length / 2 }, 5)
	end
	Sim.step(sim)
	local seen = sim.observations.sightings[1]
	assert(seen, "the unit behind sees him")
	table.clear(sim.world.cases.list)
	Cases.stage(sim.world.cases, seen, chase.level)
	suspect.asked = chase.level >= 2
	local from = sim.time
	while sim.time - from < longest do
		Sim.step(sim)
		local outcome
		for _, event in sim.world.cases.events do
			outcome = if event.kind == "closed" then event.outcome else outcome
		end
		-- "released" in doubt is not the end: the wanted one is still searched
		if outcome and #sim.world.cases.list == 0 then
			return outcome, sim.time - from, sim
		end
	end
	return "open", longest, sim
end

return Sim
