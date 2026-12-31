--!strict
-- Shared types of the traffic package.
local LaneGraph = require("./LaneGraph")
local Rng = require("../../core/Rng")
local Signals = require("./Signals")
local VehicleKinds = require("./VehicleKinds")

export type Indicator = number -- 0 off, 1 left, 2 right

--[[
	Anything the traffic must respect and does not control: player cars, wrecks, fallen parts.
	size = (width, height, length) in m. Without `heading` a moving obstacle points along its velocity, a standing one
	is treated as a square of its length.
]]
export type Obstacle = {
	id: number?, -- returned in events
	position: vector,
	velocity: vector,
	size: vector,
	heading: number?,
}

-- Why a vehicle waits at its stop line
export type Waiting = "none" | "signal" | "room" | "conflict" | "yield" | "closed" | "behind"

export type Contact = {
	steps: number, -- in a row
	seconds: number,
	hard: boolean, -- it moved faster than a touch at some moment
	seen: boolean, -- in this step
}

-- A standing car with an id, for as long as it stays where it is. Times count while a vehicle
-- has it ahead, near enough to react to it.
export type Standing = {
	position: vector,
	idle: number, -- s without a visible reason to wait
	excused: number, -- s in which only crossing traffic could be the reason
	counted: number, -- time of the last step that was counted
	seen: number, -- time of the last step with this obstacle
}

export type Vehicle = {
	-- Output, valid after every step
	id: number, -- 1..255, not reused soon
	kind: number, -- index in VehicleKinds.KINDS
	colour: number, -- index in VehicleKinds.COLOURS
	position: vector, -- on the road surface, midway between the axles
	heading: number, -- rad, + = left, 0 = -Z
	pitch: number, -- rad, + = nose up
	roll: number, -- rad, + = right side up
	speed: number, -- m/s
	brake: boolean,
	indicator: Indicator,

	-- Way: path[at] is the segment under the front bumper, s its distance from the start of that segment
	body: VehicleKinds.Kind,
	path: { number },
	held: { boolean }, -- parallel to path: junction claim on this link
	at: number,
	s: number,
	-- Lateral position right of the lane centre; the driver steers from side to sideGoal
	side: number,
	sideGoal: number,
	slope: number, -- lateral metres per metre driven
	oldLane: number, -- lane being left during a lane change, or 0
	lead: number, -- m the front axle is further to that side than the middle of the vehicle; its yaw while steering
	passEnd: number, -- while passing an obstacle: distance on the lane where it returns to its side; 0 = not passing
	sole: number, -- node it has for itself, or is waiting to have, to pass an obstacle into the junction; 0 = none
	askUntil: number, -- time at which it gives up waiting for that node, or before which it does not ask again
	-- Driver
	pace: number, -- share of the speed limit
	headway: number, -- s
	patience: number, -- s
	-- State
	nextSpeed: number,
	crowded: boolean, -- needs room behind it to roll back
	asking: boolean, -- wants the junction for itself in this step
	backing: boolean, -- rolls back a little to get room for steering around an obstacle; speed stays 0
	accel: number,
	still: number, -- s since it last moved
	blockedBy: number, -- obstacle index right ahead, or 0
	changeAfter: number, -- time before which it does not change lanes again
	first: boolean, -- nobody without a claim between it and the stop line
	toLine: number, -- m to the next stop line it has no claim for
	nextLink: number, -- link segment behind that line; 0 = none in sight
	blockedLink: number, -- way it has just given up, or 0
	tryRoute: number, -- time before which it does not choose another way
	contacts: { [number]: Contact }, -- by id of the obstacle: overlaps not reported yet
	waiting: Waiting,
	gone: boolean,
}

export type HitEvent = {
	kind: "hit",
	id: number, -- vehicle; it has left the simulation
	vehicle: Vehicle, -- its last pose and speed, to start the physical body with
	obstacle: number, -- index in the obstacle list of this step; 0 = Traffic.release
	obstacleId: number?,
	velocity: vector, -- of the vehicle, m/s
	closing: vector, -- velocity of the obstacle relative to the vehicle
}

export type Config = {
	seed: number,
	cap: number, -- vehicles in total, bodies released after a hit included
	perPlayer: number,
	spawnNear: number, -- m; nothing appears closer to any viewer ...
	spawnFar: number, -- ... or further away from all of them
	despawn: number, -- m; beyond this from every viewer a vehicle is removed
	services: { Signals.Service }?,
}

export type Occupancy = {
	head: { number }, -- by segment, first entry or 0
	following: { number },
	rear: { number },
	front: { number },
	low: { number }, -- lateral extent right of the centre
	high: { number },
	speed: { number }, -- along the segment, may be negative
	vehicle: { Vehicle | false },
	obstacle: { number }, -- index, or 0
	count: number,
	touched: { number },
	touchedCount: number,
}

export type World = {
	config: Config,
	graph: LaneGraph.LaneGraph,
	program: Signals.Program,
	rng: Rng.Rng,
	time: number,
	vehicles: { Vehicle }, -- order is stable while a vehicle lives
	events: { HitEvent }, -- of the last step
	released: { [number]: boolean }, -- hit vehicles that still count, see Traffic.forget
	releasedCount: number,
	occupancy: Occupancy,
	claims: { number }, -- by segment: vehicles that may use this link
	pledged: { number }, -- by lane: metres promised to vehicles on their way in
	wetness: number, -- 0 dry, 1 soaked, and what follows from it: see Traffic.setWetness
	grip: number, -- share of the dry braking
	pace: number, -- share of the dry speed
	caution: number, -- factor on the time headway
	sole: { [number]: Vehicle }, -- by node: the only vehicle that may enter
	standing: { [number]: Standing }, -- by id of the obstacle
	closed: { [number]: boolean }, -- by edge
	anyClosed: boolean,
	blockedNode: { [number]: boolean }, -- a closed route passes through
	avoid: { boolean }, -- by lane: closed, or leads to a barrier only
	exitCost: { number }, -- by closed lane: metres to the next open road
	slots: { number }, -- lane, distance, lane, distance ...
	slotWeights: { number }, -- running sum
	nextId: number,
	stats: { spawned: number, removed: number, hits: number, resolved: number },
}

return {}
