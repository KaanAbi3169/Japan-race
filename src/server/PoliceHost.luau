--!strict
--[[
	Runs the police of the district (src/world/emergency) in the game. Ten times a second, right before the traffic
	sends its snapshots: tells Perception where every player is, lets the Dispatcher decide, moves the units along the lanes
	(LaneDriver, no engine physics) and hands them to TrafficHost, which shows and collides them like vehicles of the
	traffic. This module knows the true state of the players and nothing of it reaches a decision except through
	`Perception.observe`. What a case costs is applied by GameServer through `Host.fine`.
]]
local Cases = require("@game/ReplicatedStorage/Redline/world/emergency/Cases")
local Consequences = require("@game/ReplicatedStorage/Redline/world/emergency/Consequences")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Dispatcher = require("@game/ReplicatedStorage/Redline/world/emergency/Dispatcher")
local EmergencyTypes = require("@game/ReplicatedStorage/Redline/world/emergency/EmergencyTypes")
local Config = require("@game/ReplicatedStorage/Redline/world/emergency/EmergencyConfig")
local FirstDistrictPosts = require("@game/ReplicatedStorage/Redline/world/emergency/FirstDistrictPosts")
local Footprint = require("@game/ReplicatedStorage/Redline/shared/Footprint")
local LaneDriver = require("@game/ReplicatedStorage/Redline/world/emergency/LaneDriver")
local LaneGraph = require("@game/ReplicatedStorage/Redline/world/traffic/LaneGraph")
local Perception = require("@game/ReplicatedStorage/Redline/world/emergency/Perception")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RoadClasses = require("@game/ReplicatedStorage/Redline/world/roads/RoadClasses")
local RoadTypes = require("@game/ReplicatedStorage/Redline/world/roads/RoadTypes")
local Sight = require("@game/ReplicatedStorage/Redline/world/racing_ai/Sight")
local Sightlines = require("@game/ReplicatedStorage/Redline/world/emergency/Sightlines")
local Signals = require("@game/ReplicatedStorage/Redline/world/traffic/Signals")
local Streets = require("@game/ReplicatedStorage/Redline/world/emergency/Streets")
local TouchWatch = require("@game/ReplicatedStorage/Redline/network/TouchWatch")
local TrafficHost = require("./TrafficHost")
local VehicleKinds = require("@game/ReplicatedStorage/Redline/world/traffic/VehicleKinds")

-- A player's car as it is
export type Suspect = {
	id: number, -- UserId, > 0
	root: BasePart,
	size: vector, -- m, width, height, length
	body: string, -- what a witness sees
	colour: string,
	plate: string,
	lamps: boolean,
	permit: boolean, -- in an organised race, or held by the server
	solid: boolean,
}
export type Host = {
	suspects: () -> { Suspect }, -- EVERY player with a car, also held and waiting ones
	others: () -> { TrafficHost.Driver }, -- opponents: cars, never anybody to charge
	conditions: () -> Perception.Conditions,
	-- Charges him and holds his car; returns what he paid, nil if there is nobody to pay
	fine: (player: number, outcome: Consequences.Outcome, level: number) -> number?,
	tell: (player: number, message: Protocol.PoliceMessage) -> (),
	report: (message: string) -> (),
}
type Unit = {
	id: number, -- of the dispatcher
	car: LaneDriver.Car,
	shown: TrafficHost.PatrolCar,
	standing: number, -- s behind something that stands
	passing: boolean,
	blocked: number, -- s it could not move without touching somebody
	waited: number, -- s for a gap in the traffic to turn round
	onward: number?, -- the way on which it has given that up
	shut: number, -- s in a street that is closed for a race
	turn: { position: vector, heading: number, total: number }?, -- while it turns round
}
type Body = {
	shape: Footprint.Footprint,
	speed: number,
	velocity: vector,
	spot: Spot?,
	side: number,
	unit: number?,
	player: boolean,
}
type Spot = EmergencyTypes.Spot
type Fields = {
	_host: Host,
	_traffic: TrafficHost.TrafficHost,
	perception: Perception.Perception,
	world: Dispatcher.World,
	_streets: Streets.Streets,
	_program: Signals.Program,
	_units: { [number]: Unit },
	_nextId: number,
	_visible: { [string]: number }, -- player/unit -> until when he may be told
	_touches: TouchWatch.Watch,
	_told: { [number]: number }, -- by player: the case he has been spoken to about
	_lone: { [number]: number }, -- by player: s for which he has been spoken to and no case is about him
	_barriers: string,
	_off: boolean, -- after repeated errors
	_settled: { [number]: number }, -- track -> when its account was settled ahead of the rules
	_time: number, -- of the last step, shared clock
	_problems: number,
}

local PoliceHost = {}
PoliceHost.__index = PoliceHost
export type PoliceHost = typeof(setmetatable({} :: Fields, PoliceHost))

local KIND = VehicleKinds.POLICE
local BODY = VehicleKinds.KINDS[KIND]
local STAND_GAP = 4 -- m between bumpers behind a vehicle
local LOOK = 90 -- m of the way in which a unit looks for vehicles
local LANE = 2.2 -- m beside its lane somebody is not in its way
local PASS_AFTER, PASS_REACH, PASS_CLEAR = 3, 26, 60 -- s, m, m: past a standing queue with lights on
local PASS_SIDE, PASS_WIDTH = 2.9, 5.4 -- m, as in Dispatcher
local LINE_GAP = 3.3 -- m from the middle of a unit to the stop line
local TURN_TIME, TURN_ROOM = 7, 8 -- s, m
local GAP_TIME, RELEASE = 20, 1.5 -- s it waits for a gap; s without a case, the rules lag behind, until he may go
local SLOW = 2 -- m/s, about to stand: more than it loses in one step
local TOUCH = 0.25 -- m each side
local STUCK = 12 -- s, then a unit nobody sees is taken off the road
local HEAR = 60 -- m, so near one hears a car behind a house
local SHOW, KEEP = 420, 1 -- m; s a unit stays in the snapshots of somebody who lost sight of it
local EYES = vector.create(0, 3, 0) -- the camera is above the car
local SOON = 0.7 -- s: what he is about to see
local SETTLED = 60 -- s
local MAX_PROBLEMS = 5
local RELEASED, UNPAID, MOVED = "police.outcome.released", "police.outcome.unpaid", "police.outcome.moved"
local PUSHED = 2 -- s after a push in which he is excused; after a blow see EmergencyConfig
local BLOW = 1.5 -- m/s against each other
local WITHDRAW = 5 -- s until a unit is taken out of a street that was closed for a race; the lobby alone takes longer
local ROUTES = 6 -- streets whose routes are found anew in one step

local function headingOf(root: BasePart): number
	local look = root.CFrame.LookVector
	return math.atan2(-look.X, -look.Z)
end

local function shapeOf(root: BasePart, size: vector): Footprint.Footprint
	return {
		position = Convert.meters(root.Position),
		heading = headingOf(root),
		halfWidth = size.x / 2,
		halfLength = size.z / 2,
	}
end

local function unitShape(unit: TrafficHost.PatrolCar): Footprint.Footprint
	return {
		position = unit.position,
		heading = unit.heading,
		halfWidth = BODY.width / 2,
		halfLength = BODY.length / 2,
	}
end

function PoliceHost.new(
	net: RoadTypes.Network,
	houses: { any },
	height: Sightlines.Height?,
	seed: number,
	traffic: TrafficHost.TrafficHost,
	host: Host
): PoliceHost
	local streets = Streets.new(LaneGraph.new(net))
	local program = Signals.new(net)
	local self = setmetatable(
		{
			_host = host,
			_traffic = traffic,
			perception = Perception.new(
				streets,
				Sightlines.new(Sightlines.boxes(houses), height),
				FirstDistrictPosts.cameras(streets),
				seed
			),
			world = Dispatcher.new(streets, program, { seed = seed, stations = FirstDistrictPosts.stations(streets) }),
			_streets = streets,
			_program = program,
			_units = {},
			_nextId = TrafficHost.FIRST_UNIT,
			_visible = {},
			_touches = TouchWatch.new(),
			_told = {},
			_lone = {},
			_barriers = "",
			_off = false,
			_settled = {},
			_time = 0,
			_problems = 0,
		} :: Fields,
		PoliceHost
	)
	traffic.before = function(sharedTime, _, dt)
		local ok, problem = pcall(self.step, self, sharedTime, dt)
		if ok then
			self._problems = 0
			return
		end
		self._problems += 1
		if self._problems == 1 then
			host.report(tostring(problem))
		elseif self._problems == MAX_PROBLEMS then
			host.report("switched off after repeated errors")
			self._off, traffic.before = true, nil
			table.clear(traffic.units)
			table.clear(traffic.hits)
			for player in self._told do
				host.tell(player, { key = RELEASED })
			end
			table.clear(self._told)
		end
	end
	traffic.shows = function(player, unit)
		return (self._visible[`{player}/{unit}`] or 0) > self._time
	end
	traffic.impactVelocity = function(player: number, unit: TrafficHost.PatrolCar): vector
		for _, suspect in host.suspects() do
			if suspect.id == player then
				local line = TouchWatch.normal(shapeOf(suspect.root, suspect.size), unitShape(unit))
				return (TouchWatch.before(self._touches, player, line))
			end
		end
		return Footprint.axes(unit.heading) * unit.speed -- as if standing still beside it: nothing happens
	end
	return self
end

local function pushOf(contact: Perception.Contact): number
	return vector.dot(contact.own - contact.other, contact.toward)
end

--[[
	The hardest contact of every player since the last step, with the velocities from before the touch. Whoever is struck or
	pushed meanwhile is noted: what happens to him next is not his doing.
]]
local function contacts(self: PoliceHost, suspects: { Suspect }, time: number): { [number]: Perception.Contact }
	local out: { [number]: Perception.Contact } = {}
	local watch = self._touches
	local function add(player: number, contact: Perception.Contact)
		local known = out[player]
		if not known or pushOf(contact) > pushOf(known) then
			out[player] = contact
		end
		local own, other = vector.dot(contact.own, contact.toward), -vector.dot(contact.other, contact.toward)
		if other >= own and own + other >= BLOW then
			-- Whoever hardly moved himself is excused by every blow, also in the rest after the last one
			if vector.magnitude(contact.own) < Config.COLLISION then
				TouchWatch.shove(watch, player, time, 0, Config.STRUCK_TIME)
			end
			-- The speed he gets by it is noted while he gets it
			TouchWatch.strike(watch, player, time, Config.STRUCK_TIME, Config.STRUCK_REST)
		end
	end
	local shapes: { [Suspect]: Footprint.Footprint } = {}
	for _, suspect in suspects do
		TouchWatch.note(watch, suspect.id, time, Convert.meters(suspect.root.AssemblyLinearVelocity))
		shapes[suspect] = shapeOf(suspect.root, suspect.size)
	end
	local bodies: { [Suspect]: TouchWatch.Body } = {}
	for suspect, shape in shapes do
		bodies[suspect] = if suspect.solid then { id = suspect.id, shape = shape } else nil :: any
	end
	-- `a` pushes `b` along
	local function press(a: Footprint.Footprint, from: BasePart, id: number, b: Footprint.Footprint, to: BasePart)
		local own, other = Convert.meters(from.AssemblyLinearVelocity), Convert.meters(to.AssemblyLinearVelocity)
		if TouchWatch.pushes(a, own, b, other) then
			TouchWatch.shove(watch, id, time, vector.magnitude(own), PUSHED)
		end
	end
	for i, a in suspects do
		for j = i + 1, #suspects do
			local b = suspects[j]
			if bodies[a] and bodies[b] then
				press(shapes[a], a.root, b.id, shapes[b], b.root)
				press(shapes[b], b.root, a.id, shapes[a], a.root)
			end
			local touch = if bodies[a] and bodies[b] then TouchWatch.touch(watch, bodies[a], bodies[b], time) else nil
			if touch then
				add(a.id, { with = "player", toward = touch.toward, own = touch.own, other = touch.other })
				add(b.id, { with = "player", toward = -touch.toward, own = touch.other, other = touch.own })
			end
		end
	end
	for _, other in self._host.others() do
		TouchWatch.note(watch, other.id, time, Convert.meters(other.root.AssemblyLinearVelocity))
		local theirs = { id = other.id, shape = shapeOf(other.root, other.size) }
		for suspect, body in bodies do
			press(theirs.shape, other.root, body.id, body.shape, suspect.root)
			local touch = TouchWatch.touch(watch, body, theirs, time)
			if touch then
				add(body.id, { with = "vehicle", toward = touch.toward, own = touch.own, other = touch.other })
			end
		end
	end
	for _, hit in self._traffic.hits do
		for suspect, shape in shapes do
			if suspect.id == hit.player then
				local toward = TouchWatch.normal(shape, hit.shape)
				local own = TouchWatch.before(watch, suspect.id, toward)
				add(suspect.id, {
					with = if hit.unit then "unit" else "vehicle",
					toward = toward,
					own = own,
					other = hit.velocity,
				})
			end
		end
	end
	table.clear(self._traffic.hits)
	TouchWatch.sweep(watch, time)
	return out
end

-- A case is over: the owner of the car pays. Once: a case closes once, and what `moved` has settled `announce` skips.
local function settle(self: PoliceHost, event: Cases.Event, player: number, evasion: EmergencyTypes.Evasion?)
	local outcome = event.outcome
	if not outcome then
		return
	end
	local costs = Consequences.of(outcome, event.level, 1e9).fine > 0
	local fine = if costs then self._host.fine(player, outcome, event.level) else nil
	local knows = self._told[player] == event.case
	if fine == 0 then
		self._host.tell(player, { key = UNPAID })
	elseif fine or (not costs and knows) then
		local reason = if knows then nil else event.reason -- the first he hears of it
		self._host.tell(player, {
			key = if evasion == "mail" and outcome == "recorded" then MOVED else `police.outcome.{outcome}`,
			fine = fine,
			reason = reason,
		})
	end
	if knows then
		self._told[player], self._lone[player] = nil, nil
	end
end

--[[
	The server moves the car of a player, or he leaves. Call it BEFORE that. forced: not of his own will. An open case is
	settled at once, the rules follow a moment later: by then he may be gone and his profile closed.
	evasion: what it is for somebody who had fled, because he can bring it about. Parking on a grid is his wish; what may
	be a fault of the game (ground, correction, something in his place) costs him the fine by mail.
]]
function PoliceHost.moved(self: PoliceHost, player: number, forced: boolean, evasion: EmergencyTypes.Evasion?)
	if self._off then
		return
	end
	local tracks = Perception.tracks(self.perception, player)
	if #tracks > 0 then
		local departure = { tracks = tracks, forced = forced, evasion = evasion }
		for _, event in Cases.preview(self.world.cases, departure, self._time) do
			if event.kind == "closed" and event.track and Perception.owner(self.perception, event.track) == player then
				settle(self, event, player, evasion)
			end
		end
		for _, track in tracks do
			self._settled[track] = self._time
		end
	end
	Perception.reset(self.perception, player, forced, evasion)
	TouchWatch.forget(self._touches, player)
end

local function announce(self: PoliceHost, time: number, dt: number)
	for _, event in self.world.cases.events do
		local track = event.track
		local player = if track then Perception.owner(self.perception, track) else nil
		if not player or not track or self._settled[track] then
			continue
		elseif event.kind == "closed" then
			settle(self, event, player)
		elseif event.message and (event.kind == "stop_request" or self._told[player] == event.case) then
			-- Whoever only looks like somebody hears nothing until he is asked himself
			local asked = event.kind == "stop_request"
			self._told[player] = event.case
			self._host.tell(player, {
				key = event.message,
				stays = asked or nil,
				reason = if asked or event.kind == "level" then event.reason else nil,
			})
		end
	end
	-- Whoever was spoken to and turns out to be somebody else is told so.
	for player, id in self._told do
		local current: number? = nil
		local mine = Perception.tracks(self.perception, player)
		for _, case in self.world.cases.list do
			for _, track in mine do
				if case.tracks[track] or (case.wanted and case.wanted.tracks[track]) then
					current = if case.id == id then id else current or case.id
				end
			end
		end
		-- Moved without a word from the server: the bill for that is on its way
		local lone = if current then 0 else (self._lone[player] or 0) + dt
		self._lone[player] = if current then nil else lone
		self._told[player] = current or (if lone < RELEASE then id else nil)
		if not self._told[player] then
			self._lone[player] = nil
			self._host.tell(player, { key = RELEASED })
		end
	end
	for track, since in self._settled do
		if time - since > SETTLED or time < since then
			self._settled[track] = nil
		end
	end
end

local function spotOf(self: PoliceHost, body: Body): Spot?
	if not body.spot then
		body.spot, body.side = Streets.locate(self._streets, body.shape.position, body.shape.heading)
	end
	return body.spot
end

-- Is one of the vehicles nobody plays going to be here before the unit has turned round?
local function comes(self: PoliceHost, unit: Unit, bodies: { Body }): boolean
	local car = unit.car
	local way = self._streets.ways[car.way]
	for _, body in bodies do
		if body.player or body.unit == unit.id or body.speed < 1 then
			continue
		end
		local reach = body.speed * TURN_TIME + TURN_ROOM
		local d = car.position - body.shape.position
		if math.abs(d.y) > 20 or vector.dot(d, d) > reach * reach then
			continue
		end
		local spot = spotOf(self, body)
		local rest = if spot and spot.way == way.index
			then car.along - spot.along
			elseif spot and spot.way == way.opposite then way.length - car.along - spot.along
			else vector.dot(d, body.velocity) / body.speed -- out of another street: straight towards it
		if rest > -TURN_ROOM and rest < reach then
			return true
		end
	end
	return false
end

--[[
	What the rules do not know: the signal ahead, level crossings, and vehicles that are not players. Returns the goal,
	with the nearest of all these as `ahead` if it is stricter than what the goal says.
]]
local function regard(
	self: PoliceHost,
	unit: Unit,
	goal: EmergencyTypes.Goal,
	bodies: { Body },
	time: number,
	dt: number
): EmergencyTypes.Goal
	local streets, car = self._streets, unit.car
	local best: EmergencyTypes.Ahead? = goal.ahead
	local function consider(ahead: EmergencyTypes.Ahead)
		if
			not best
			or LaneDriver.safe(car.figures.brake, ahead) < LaneDriver.safe(car.figures.brake, best)
			or (ahead.meters < best.meters and ahead.aside)
		then
			best = ahead
		end
	end
	if car.link == 0 then
		local way = streets.ways[car.way]
		local rest = way.stop - car.along
		local shut = Signals.barrier(self._program, way.node, time) == "closed"
			or (goal.signal == "off" and Signals.aspect(self._program, way.node, way.group, time) ~= "green")
		if shut and rest > 1.5 and (car.speed < 1 or car.speed ^ 2 / (2 * car.figures.brake) < rest) then
			consider({ place = car.position, meters = rest, speed = 0, gap = LINE_GAP })
		end
	end
	local own = self.world.units[unit.id].spot
	local _, side = Streets.locate(streets, car.position, car.heading, own)
	local next: Body?, meters = nil, math.huge
	for _, body in bodies do
		local d = body.shape.position - car.position
		if body.player or body.unit == unit.id or math.abs(d.y) > 4 or vector.dot(d, d) > LOOK * LOOK then
			continue
		end
		local spot = spotOf(self, body)
		if not spot or math.abs(body.side - (if spot.way == own.way then side else 0)) > LANE then
			continue
		end
		local ahead = Streets.ahead(streets, own, goal.spot, spot, LOOK, 0, false)
		if ahead and ahead > 0 and ahead < meters then
			next, meters = body, ahead
		end
	end
	local gap = if next then STAND_GAP + BODY.length / 2 + next.shape.halfLength else 0
	if next and next.speed < 1 and meters < PASS_REACH then
		unit.standing += dt
		if not unit.passing and unit.standing > PASS_AFTER and goal.signal ~= "off" then
			local net = streets.graph.net
			local spot = next.spot :: Spot
			local class = net.roads[net.edges[streets.ways[spot.way].edge].road].class
			local free = 2 * RoadClasses.halfWidth(class) >= PASS_WIDTH
			for _, body in bodies do
				local near = vector.magnitude(body.shape.position - next.shape.position) < PASS_CLEAR
				local theirs = if near and body.speed >= 1 and body.unit ~= unit.id then spotOf(self, body) else nil
				free = free and not (theirs and theirs.way ~= own.way)
			end
			unit.passing = free
		end
	else
		unit.standing, unit.passing = 0, false
	end
	if next then
		consider({
			place = next.shape.position,
			meters = meters,
			speed = next.speed,
			gap = gap,
			aside = if unit.passing then next.side + PASS_SIDE else nil,
		})
	end
	local wait = car.turning <= 0 and goal.turn and car.speed < SLOW and comes(self, unit, bodies)
	unit.waited = if wait then unit.waited + dt else 0
	if unit.onward ~= car.way then
		unit.onward = nil
	end
	if unit.waited > GAP_TIME and Streets.onward(streets, streets.ways[car.way]) > 0 then
		unit.onward, unit.waited = car.way, 0
	end
	local onward = unit.onward ~= nil and car.turning <= 0
	if best == goal.ahead and car.turning <= 0 and not wait and not onward then
		return goal
	end
	local changed = table.clone(goal)
	changed.ahead, changed.wait, changed.onward = best, wait and not onward, onward
	changed.turn = (goal.turn and not onward) or car.turning > 0 -- once it turns round it goes on; `blocked` keeps it off everybody
	return changed
end

-- Pose for everybody to see. LaneDriver changes the lane in an instant when it turns round; here it takes the whole time.
local function pose(self: PoliceHost, unit: Unit): (vector, number)
	local car, streets = unit.car, self._streets
	if car.turning <= 0 then
		unit.turn = nil
		return car.position, car.heading
	end
	local turn = unit.turn or { position = car.position, heading = car.heading, total = car.turning }
	unit.turn = turn
	local way = streets.ways[car.way]
	if not way.opposite then
		return car.position, car.heading
	end
	local share = 1 - math.clamp(car.turning / turn.total, 0, 1)
	share = share * share * (3 - 2 * share)
	local place, heading = Streets.place(streets, { way = way.opposite, along = way.length - car.along })
	local round = (heading - turn.heading) % (2 * math.pi) - 2 * math.pi -- to the right, across the road
	return turn.position + (place - turn.position) * share, turn.heading + round * share
end

-- Would the unit now drive into somebody? Whoever drives into the unit is not its fault, and of two units one goes first.
local function meets(unit: Unit, position: vector, heading: number, bodies: { Body }): boolean
	local shown = unit.shown
	local there: Footprint.Footprint =
		{ position = position, heading = heading, halfWidth = BODY.width / 2, halfLength = BODY.length / 2 }
	for _, body in bodies do
		local d = body.shape.position - position
		if math.abs(d.y) > 2.5 or vector.dot(d, d) > 144 or (body.unit and body.unit >= unit.id) then
			continue
		end
		local nearer = vector.magnitude(d) < vector.magnitude(body.shape.position - shown.position) - 1e-3
		if (nearer or unit.car.turning > 0) and Footprint.touching(there, body.shape, TOUCH) then
			return true
		end
	end
	return false
end

local function drive(
	self: PoliceHost,
	unit: Unit,
	goal: EmergencyTypes.Goal,
	bodies: { Body },
	time: number,
	dt: number
)
	local car, shown = unit.car, unit.shown
	local before = table.clone(car)
	LaneDriver.follow(car, self._streets, regard(self, unit, goal, bodies, time, dt), dt)
	local position, heading = pose(self, unit)
	if meets(unit, position, heading, bodies) then
		for key, value in before :: any do
			(car :: any)[key] = value
		end
		car.speed = 0
		unit.blocked += dt
		position, heading = shown.position, shown.heading
	else
		unit.blocked = 0
	end
	local step = position - shown.position
	local flat = vector.magnitude(step * vector.create(1, 0, 1))
	if flat > 0.2 and car.turning <= 0 then
		local pitch = math.clamp(math.atan2(step.y, flat), -0.2, 0.2)
		shown.pitch += (pitch - shown.pitch) * 0.4
	end
	shown.brake = car.speed < shown.speed - 1.5 * dt or car.speed < 0.1
	shown.position, shown.heading, shown.speed = position, heading, car.speed
	shown.indicator = if goal.signal == "siren" then 2 elseif goal.signal == "lights" or car.turning > 0 then 1 else 0
end

local function freshId(self: PoliceHost): number
	local first = TrafficHost.FIRST_UNIT
	for _ = first, 255 do
		local id = self._nextId
		self._nextId = if id >= 255 then first else id + 1
		local used = self._traffic:isWreck(id)
		for _, unit in self._units do
			used = used or unit.shown.id == id
		end
		if not used then
			return id
		end
	end
	return first
end

-- Puts a unit on the road at once. The rules do it unseen; directly only for staged scenes and tests.
function PoliceHost.put(self: PoliceHost, id: number, spot: Spot, speed: number)
	local car = LaneDriver.new(self._streets, spot, speed)
	self._units[id] = {
		id = id,
		car = car,
		shown = {
			id = freshId(self),
			kind = KIND,
			colour = 1,
			position = car.position,
			heading = car.heading,
			pitch = 0,
			roll = 0,
			speed = speed,
			brake = false,
			indicator = 0,
			body = BODY,
		},
		standing = 0,
		passing = false,
		blocked = 0,
		waited = 0,
		shut = 0,
	}
	table.insert(self._traffic.units, self._units[id].shown)
end

-- Whom may a player be told about? Units he can see or is about to see, and those so near that he hears them.
local function look(self: PoliceHost, suspects: { Suspect }, time: number)
	local lines, up = self.perception.lines, vector.create(0, 1.2, 0)
	for _, suspect in suspects do
		local position = Convert.meters(suspect.root.Position)
		local soon = position + Convert.meters(suspect.root.AssemblyLinearVelocity) * SOON
		for _, unit in self._units do
			local place = unit.shown.position
			local distance = vector.magnitude(place - position)
			if
				distance < HEAR
				or (
					distance < SHOW
					and (
						Sightlines.clear(lines, position + EYES, place + up)
						or Sightlines.clear(lines, soon + EYES, place + up)
					)
				)
			then
				self._visible[`{suspect.id}/{unit.shown.id}`] = time + KEEP
			end
		end
	end
	for key, till in self._visible do
		if till <= time or till > time + KEEP then
			self._visible[key] = nil
		end
	end
end

-- time: shared clock, the same as for signals and trains
function PoliceHost.step(self: PoliceHost, time: number, dt: number)
	local host, traffic, world = self._host, self._traffic, self.world
	dt = math.clamp(dt, 0.01, 0.5)
	self._time = time
	local suspects = host.suspects()
	local barriers, edges, nodes = traffic:barriers()
	if barriers ~= self._barriers then
		self._barriers = barriers
		Streets.close(self._streets, edges, nodes)
	end
	Streets.refresh(self._streets, ROUTES)

	-- A unit that was struck or stood where a car was placed is out of service; it saw what happened to it.
	local eyes: { Perception.Eye }, poses: { [number]: EmergencyTypes.Pose } = {}, {}
	for id, unit in self._units do
		local shown = unit.shown
		table.insert(eyes, { id = id, position = shown.position, heading = shown.heading })
		if table.find(traffic.units, shown) then
			poses[id] = { position = shown.position, heading = shown.heading, speed = shown.speed }
		else
			self._units[id] = nil
		end
	end
	table.clear(traffic.units)

	local touched = contacts(self, suspects, time)
	local truths: { Perception.Truth }, viewers: { vector }, bodies: { Body } = {}, {}, {}
	for _, suspect in suspects do
		local position = Convert.meters(suspect.root.Position)
		local velocity = Convert.meters(suspect.root.AssemblyLinearVelocity)
		table.insert(viewers, position)
		table.insert(truths, {
			id = suspect.id,
			position = position,
			velocity = velocity,
			heading = headingOf(suspect.root),
			body = suspect.body,
			colour = suspect.colour,
			plate = suspect.plate,
			lamps = suspect.lamps,
			permit = suspect.permit,
			contact = touched[suspect.id],
			pushed = TouchWatch.shoved(self._touches, suspect.id, time, vector.magnitude(velocity)),
		})
		if suspect.solid then
			table.insert(bodies, {
				shape = shapeOf(suspect.root, suspect.size),
				speed = vector.magnitude(velocity),
				velocity = velocity,
				side = 0,
				player = true,
			})
		end
	end
	local witnesses: { vector } = {}
	for _, item: Sight.Car in traffic:bodies() do
		table.insert(witnesses, item.position)
		table.insert(bodies, {
			shape = {
				position = item.position,
				heading = math.atan2(item.back.x, item.back.z),
				halfWidth = item.halfWidth,
				halfLength = item.halfLength,
			},
			speed = vector.magnitude(item.velocity),
			velocity = item.velocity,
			side = 0,
			player = false,
		})
	end
	for _, other in host.others() do
		local velocity = Convert.meters(other.root.AssemblyLinearVelocity)
		table.insert(bodies, {
			shape = shapeOf(other.root, other.size),
			speed = vector.magnitude(velocity),
			velocity = velocity,
			side = 0,
			player = false,
		})
	end

	local observations = Perception.observe(self.perception, time, truths, eyes, witnesses, host.conditions())
	Dispatcher.step(world, time, dt, observations, poses)
	announce(self, time, dt)

	for id, unit in self._units do
		local shown = unit.shown
		table.insert(bodies, {
			shape = unitShape(shown),
			speed = shown.speed,
			velocity = Footprint.axes(shown.heading) * shown.speed,
			side = 0,
			unit = id,
			player = false,
		})
	end
	for _, goal in world.goals do
		local unit = self._units[goal.unit]
		if unit then
			drive(self, unit, goal, bodies, time, dt)
		end
	end
	for _, enter in world.enters do
		local free = not self._units[enter.unit]
		for _, body in bodies do
			free = free and vector.magnitude(body.shape.position - enter.position) > 10
		end
		if free and Perception.hidden(self.perception, enter.position, viewers) then
			local spot = Streets.locate(self._streets, enter.position, enter.heading)
			if spot and not Streets.isClosed(self._streets, spot) then
				self:put(enter.unit, spot, 0)
			end
		end
	end
	for id, unit in self._units do
		-- A street closed for a race: gone before the start, unseen if that is possible
		local closed = Streets.isClosed(self._streets, { way = unit.car.way, along = unit.car.along })
		unit.shut = if closed then unit.shut + dt else 0
		local done = world.leaving[id] or unit.blocked > STUCK or unit.waited > GAP_TIME + STUCK or closed
		if unit.shut > WITHDRAW or (done and Perception.hidden(self.perception, unit.shown.position, viewers)) then
			self._units[id] = nil
		end
	end
	look(self, suspects, time)
	table.clear(traffic.units)
	for _, unit in self._units do
		table.insert(traffic.units, unit.shown)
	end
end

-- Not frozen: the scenarios of the stand-in wrap `new` to get hold of the running one.
return PoliceHost
