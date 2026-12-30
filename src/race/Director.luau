--!strict
--[[
	Runs the events of one server: waiting list -> grid -> race -> result. Every event has at most one race at a
	time, every player is in at most one. Free of Roblox APIs; the host moves cars and pays prizes.

	Contract with the host: `grid` puts the car on its place and holds it until `greenAt`. Every later movement by the
	server has to be reported with `moved`. `step` is called every frame, also when nothing happens.
	`guests` (src/server/Opponents.luau) fills free places with cars of the server. They are judged like players, but
	hear nothing and are paid nothing, and a race without a player in it ends.
	Callbacks must not yield. An error in one of them concerns only that player; it goes to `report`.
]]
local Events = require("./Events")
local Performance = require("../vehicles/Performance")
local Race = require("./Race")
local Rewards = require("./Rewards")

export type Ticket = { rating: Performance.Rating, topSpeed: number, quarterMile: number? }
export type Message =
	{ phase: "lobby", event: string, startsIn: number, entrants: number }
	| { phase: "grid", event: string, greenIn: number }
	| {
		phase: "racing",
		event: string,
		status: Race.Status,
		lap: number,
		laps: number,
		gate: number, -- next gate
		missed: boolean,
		place: number,
		field: number,
		time: number?, -- of a finished car
	}
	| {
		phase: "result",
		event: string,
		status: Race.Status,
		place: number,
		field: number,
		time: number?,
		penalty: number,
		reward: number,
	}
	| { phase: "left", event: string, code: string? }
	| { phase: "refused", code: string } -- the request changed nothing
-- An opponent of the server. rating: of the players he drives against. level: see Rewards.against
export type Guest = { id: string, rating: Performance.Rating, topSpeed: number, level: number }
export type Guests = {
	-- At most `free` opponents for the players on the grid, and how many of them, the first ones, start ahead of them
	fill: (
		event: Events.Event,
		players: { { id: string, rating: Performance.Rating } },
		free: number,
		greenAt: number
	) -> ({ Guest }, number),
	grid: (id: string, event: Events.Event, place: Events.Place, greenAt: number) -> (),
	position: (id: string) -> vector?,
	missed: (id: string, gate: vector) -> (), -- he drove past the gate; repeated until he is through it
	-- He is no longer needed. out: he was taken out of the race and pulls over; otherwise finished, or the race is over
	done: (id: string, out: boolean) -> (),
}
export type Host = {
	guests: Guests?,
	idle: ((id: string) -> ())?, -- the player did not get over the start line in time; his car is in the way there
	tries: ((id: string) -> boolean)?, -- his foot is on the accelerator; without it his car has to leave its place
	-- Asked when the grid is formed. nil and a reason: the player cannot start.
	ticket: (id: string) -> (Ticket?, string?),
	grid: (id: string, event: Events.Event, place: Events.Place, greenAt: number) -> (),
	position: (id: string) -> vector?,
	waits: (id: string) -> boolean, -- the car stands because its ground has not arrived
	wetness: () -> number, -- of the roads now: 0 = dry, 1 = soaked
	send: (id: string, message: Message) -> (),
	pay: (id: string, event: Events.Event, standing: Race.Standing, reward: number, field: number) -> (),
	report: (message: string) -> (),
}

type Progress = {
	passed: number, -- gates
	at: number, -- since when he has time for the next one
	waited: boolean, -- for his ground
	home: vector, -- his grid place
	drives: boolean, -- has shown a sign of life since green
}
type Heat = {
	race: Race.Race,
	ratings: { [string]: Performance.Rating },
	guests: { [string]: Guest },
	gone: { [string]: boolean }, -- left the race and hears nothing more of it
	order: { string }, -- from the first grid place to the last
	progress: { [string]: Progress },
	removed: { [string]: boolean }, -- opponents the game took out: the player still raced against them
	sent: { [string]: string }, -- last state shown to each player
	nextUpdate: number,
	wet: number, -- sum of the samples since green
	samples: number,
}
type Session = {
	event: Events.Event,
	waiting: { string },
	startsAt: number,
	quietUntil: number, -- a list that broke up closes no streets again before
	closes: boolean, -- the waiting list already closes the streets
	rollOutUntil: number, -- the last cars still roll behind the finish; 0 otherwise
	heat: Heat?,
}
type Fields = {
	_host: Host,
	_sessions: { Session },
	_idle: { [string]: number }, -- who never drove off waits until then
	_stuck: { [string]: boolean }, -- tried, but was in the way at the start; a second time in a row counts as idle
	_excused: { [string]: boolean }, -- never drove off for want of ground; a second time in a row counts as idle
}

local Director = {}
Director.__index = Director
export type Director = typeof(setmetatable({} :: Fields, Director))

Director.LOBBY_TIME = 8 -- s for others to join
Director.GRID_TIME = 4 -- s on the grid before green
local UPDATE_INTERVAL = 0.2 -- s
local QUIET_TIME = 30 -- s, otherwise coming and going would keep the streets closed for everybody
local IDLE_TIME = 60 -- s without a race for a driver who kept the streets closed and never started
local GRACE = 30 -- s after the first finish
local ROLL_OUT = 10 -- s the streets stay closed after a race somebody finished
-- A car that does not drive must not keep the event from the others.
-- Without any sign of life: with GRID_TIME that is 12 s to find the pedal. The others wait behind him.
local IDLE_PATIENCE = 8 -- s
local START_PATIENCE, GATE_PATIENCE = 15, 45 -- s to the start line, to every other gate
local LEFT = 1 -- m from the grid place; less may be the suspension
local GROUND_PATIENCE = 10 -- s after green in which a car may wait for its ground before his time to start counts

function Director.new(events: { Events.Event }, host: Host): Director
	local sessions: { Session } = {}
	for _, event in events do
		table.insert(
			sessions,
			{ event = event, waiting = {}, startsAt = 0, quietUntil = 0, closes = false, rollOutUntil = 0 }
		)
	end
	return setmetatable(
		{ _host = host, _sessions = sessions, _idle = {}, _stuck = {}, _excused = {} } :: Fields,
		Director
	)
end

-- Calls the host; false and the message when it failed.
local function ask(self: Director, id: string, callback: (...any) -> ...any, ...: any): (boolean, any, any)
	local ok, first, second = pcall(callback, ...)
	if not ok then
		self._host.report(`{id}: {first}`)
	end
	return ok, first, second
end

local function send(self: Director, id: string, message: Message)
	ask(self, id, self._host.send, id, message)
end

local function sessionOf(self: Director, id: string): Session?
	for _, session in self._sessions do
		if table.find(session.waiting, id) then
			return session
		end
		local entrant = if session.heat then Race.find(session.heat.race, id) else nil
		if entrant and entrant.status == "racing" then
			return session
		end
	end
	return nil
end

-- Waiting, on the grid or driving. Finished cars are free again.
function Director.isBusy(self: Director, id: string): boolean
	return sessionOf(self, id) ~= nil
end

-- On the grid or driving; waiting for the start does not count.
function Director.isRacing(self: Director, id: string): boolean
	local session = sessionOf(self, id)
	return session ~= nil and session.heat ~= nil and not table.find(session.waiting, id)
end

-- Events whose streets are closed: with a waiting list, on the grid, driving or rolling out
function Director.running(self: Director): { string }
	local out: { string } = {}
	for _, session in self._sessions do
		if session.heat or session.rollOutUntil > 0 or (#session.waiting > 0 and session.closes) then
			table.insert(out, session.event.id)
		end
	end
	return out
end

local function announce(self: Director, session: Session, now: number)
	for _, id in session.waiting do
		send(self, id, {
			phase = "lobby" :: "lobby",
			event = session.event.id,
			startsIn = math.max(0, session.startsAt - now),
			entrants = #session.waiting,
		})
	end
end

-- nil = on the waiting list
function Director.enter(self: Director, id: string, eventId: unknown, now: number): string?
	if sessionOf(self, id) then
		return "already_racing"
	end
	local idle = self._idle[id]
	if idle and now < idle then
		return "event_pause"
	end
	self._idle[id] = nil
	for _, session in self._sessions do
		if session.event.id == eventId then
			if session.heat then
				return "event_running"
			elseif #session.waiting >= #session.event.grid then
				return "event_full"
			end
			if #session.waiting == 0 then
				session.startsAt = now + Director.LOBBY_TIME
				session.closes = now >= session.quietUntil
			end
			table.insert(session.waiting, id)
			announce(self, session, now)
			return nil
		end
	end
	return "unknown_event"
end

-- A car went off the grid: whoever stood behind it could not help it and gets his whole time again.
local function refresh(heat: Heat, now: number)
	for _, progress in heat.progress do
		if progress.passed == 0 then
			progress.at = math.max(progress.at, now)
		end
	end
end

-- He never drove off: a pause, unless his ground was missing for the first time in a row.
local function pause(self: Director, heat: Heat, id: string, now: number)
	if heat.progress[id].waited and not self._excused[id] then
		self._excused[id] = true
	else
		self._idle[id] = now + IDLE_TIME
	end
end

-- The player is gone (then `send` reaches nobody), or his car is; see `quit` for his own wish. fault: an opponent the server could not keep.
function Director.leave(self: Director, id: string, now: number, fault: boolean?)
	local session = sessionOf(self, id)
	if not session then
		return
	end
	local index = table.find(session.waiting, id)
	if index then
		table.remove(session.waiting, index)
		if #session.waiting == 0 then
			session.quietUntil = now + QUIET_TIME
		end
		announce(self, session, now)
	elseif session.heat then
		local entrant = Race.find(session.heat.race, id)
		if entrant and entrant.passed == 0 then
			refresh(session.heat, now)
		end
		Race.retire(session.heat.race, id)
		session.heat.gone[id] = true
		if session.heat.guests[id] then
			session.heat.removed[id] = fault or nil
			return
		end
	end
	send(self, id, { phase = "left" :: "left", event = session.event.id })
end

-- The player gives up. True: his car still stands at the start and the host has to take it away.
function Director.quit(self: Director, id: string, now: number): boolean
	local session = sessionOf(self, id)
	local heat = if session then session.heat else nil
	local entrant = if heat then Race.find(heat.race, id) else nil
	local inTheWay = heat ~= nil and entrant ~= nil and entrant.status == "racing" and entrant.passed == 0
	if heat and inTheWay and now > heat.race.greenAt and not heat.progress[id].drives then
		pause(self, heat, id, now)
	end
	Director.leave(self, id, now)
	return inTheWay
end

function Director.moved(self: Director, id: string)
	local session = sessionOf(self, id)
	if session and session.heat then
		Race.moved(session.heat.race, id)
	end
end

local function isValid(event: Events.Event, ticket: any): boolean
	if type(ticket) ~= "table" or type(ticket.topSpeed) ~= "number" then
		return false
	end
	return event.classes[ticket.rating] ~= nil and ticket.topSpeed > 0 and ticket.topSpeed < math.huge
end

-- Asks for opponents; returns the ids of all cars from the first grid place to the last.
local function invite(self: Director, event: Events.Event, heat: Heat): { string }
	local guests, race = self._host.guests, heat.race
	local players: { { id: string, rating: Performance.Rating } } = {}
	local order: { string } = {}
	for _, entrant in race.entrants do
		table.insert(players, { id = entrant.id, rating = heat.ratings[entrant.id] })
		table.insert(order, entrant.id)
	end
	local free = #event.grid - #players
	-- Also asked when the grid is full: cars of the last race may still be rolling out.
	if not guests or #players == 0 then
		return order
	end
	local ok, invited, ahead = ask(self, event.id, guests.fill, event, players, free, race.greenAt)
	for i, guest: Guest in if ok then invited else {} do
		if i > free then
			break
		end
		local id = guest.id
		Race.join(race, id, guest.topSpeed, nil, true)
		heat.guests[id], heat.ratings[id] = guest, guest.rating
		table.insert(order, if i <= ahead then i else #order + 1, id)
	end
	return order
end

local function start(self: Director, session: Session, now: number)
	local host, event = self._host, session.event
	local race = Race.new(event.course, {
		laps = event.laps,
		greenAt = now + Director.GRID_TIME,
		timeLimit = event.timeLimit,
		graceAfterFirst = GRACE,
	})
	local heat: Heat = {
		race = race,
		ratings = {},
		guests = {},
		gone = {},
		order = {},
		progress = {},
		removed = {},
		sent = {},
		nextUpdate = 0,
		wet = 0,
		samples = 0,
	}
	local waiting = session.waiting
	session.waiting = {}
	for _, id in waiting do
		local ok, ticket, problem = ask(self, id, host.ticket, id)
		if not ok or (ticket and not isValid(event, ticket)) then
			ticket, problem = nil, "no_car"
		end
		if not ticket then
			send(self, id, { phase = "left" :: "left", event = event.id, code = problem })
			continue
		end
		Race.join(race, id, ticket.topSpeed, ticket.quarterMile)
		heat.ratings[id] = ticket.rating
	end
	heat.order = invite(self, event, heat)
	for place, id in heat.order do
		local guests = if heat.guests[id] then host.guests else nil
		heat.progress[id] = {
			passed = 0,
			at = race.greenAt,
			waited = false,
			home = event.grid[place].position,
			drives = false,
		}
		local fine =
			ask(self, id, if guests then guests.grid else host.grid, id, event, event.grid[place], race.greenAt)
		if not fine then
			Race.retire(race, id)
		end
		if guests then
			if not fine then
				heat.removed[id] = true
				ask(self, id, guests.done, id, true)
			end
		elseif fine then
			send(self, id, { phase = "grid" :: "grid", event = event.id, greenIn = Director.GRID_TIME })
		else
			heat.gone[id] = true
			send(self, id, { phase = "left" :: "left", event = event.id, code = "no_car" })
		end
	end
	session.heat = if #race.entrants > 0 then heat else nil
end

-- Place and field among the players, with the opponents who drove for `rating` if it is given; and their mean level.
local function among(
	heat: Heat,
	standings: { Race.Standing },
	own: Race.Standing,
	rating: Performance.Rating?
): (Race.Standing, number, number)
	local place, field, level, guests = 1, 0, 0, 0
	for _, standing in standings do
		local guest = heat.guests[standing.id]
		if guest and guest.rating ~= rating then
			continue
		end
		if standing.place < own.place then
			place += 1
		end
		if heat.removed[standing.id] or Race.competed(heat.race, assert(Race.find(heat.race, standing.id))) then
			field += 1
			if guest then
				guests += 1
				level += guest.level
			end
		end
	end
	local out = table.clone(own)
	out.place = place
	return out, field, if guests > 0 then level / guests else 1
end

local function pay(self: Director, session: Session, heat: Heat, standing: Race.Standing): number
	local id = standing.id
	local rating, wetness = heat.ratings[id], heat.wet / math.max(heat.samples, 1)
	local class, standings = session.event.classes[rating], Race.standings(heat.race)
	local own, field = among(heat, standings, standing)
	local reward = Rewards.amount(class, own, field, wetness)
	if next(heat.guests) then
		-- Never less than the same race would have paid without them
		local level: number
		own, field, level = among(heat, standings, standing, rating)
		reward = math.max(reward, Rewards.against(class, own, field, level, wetness))
	end
	ask(self, id, self._host.pay, id, session.event, own, reward, field)
	return reward
end

-- The player is about to go. Who has finished gets the prize at once, by the present order, and hears no more.
function Director.settle(self: Director, id: string)
	for _, session in self._sessions do
		local heat = session.heat
		if heat and Race.takeReward(heat.race, id, true) then
			heat.gone[id] = true
			for _, standing in Race.standings(heat.race) do
				if standing.id == id then
					pay(self, session, heat, standing)
				end
			end
		end
	end
end

local function finish(self: Director, session: Session, heat: Heat, now: number)
	session.heat = nil
	local race = heat.race
	for _, standing in Race.standings(race) do
		local id, reward = standing.id, 0
		if heat.guests[id] then
			ask(self, id, assert(self._host.guests).done, id, heat.removed[id] == true)
			continue
		end
		if standing.status == "finished" then
			session.rollOutUntil = now + ROLL_OUT
		end
		if Race.takeReward(race, id) then
			reward = pay(self, session, heat, standing)
		end
		if not heat.gone[id] then
			send(self, id, {
				phase = "result" :: "result",
				event = session.event.id,
				status = standing.status,
				place = standing.place,
				field = #race.entrants,
				time = standing.time,
				penalty = standing.penalty,
				reward = reward,
			})
		end
	end
end

local function update(self: Director, session: Session, heat: Heat)
	local race = heat.race
	for _, standing in Race.standings(race) do
		local id = standing.id
		local entrant = assert(Race.find(race, id))
		if heat.guests[id] then
			if entrant.missed and entrant.status == "racing" then
				ask(self, id, assert(self._host.guests).missed, id, race.course.gates[entrant.gate].center)
			end
			continue
		end
		local state = `{standing.status} {entrant.lap} {entrant.gate} {entrant.missed} {standing.place}`
		if heat.sent[id] ~= state and not heat.gone[id] then
			heat.sent[id] = state
			send(self, id, {
				phase = "racing" :: "racing",
				event = session.event.id,
				status = standing.status,
				lap = math.min(entrant.lap, race.laps),
				laps = race.laps,
				gate = entrant.gate,
				missed = entrant.missed,
				place = standing.place,
				field = #race.entrants,
				time = standing.time,
			})
		end
	end
end

local function sample(self: Director, heat: Heat, entrant: Race.Entrant, now: number)
	local race, id = heat.race, entrant.id
	local guests = if heat.guests[id] then self._host.guests else nil
	local ok, position = ask(self, id, if guests then guests.position else self._host.position, id)
	if ok and position then
		Race.sample(race, id, position, now)
	end
	local progress = heat.progress[id]
	if not guests and entrant.passed == 0 and now > race.greenAt then
		if now <= race.greenAt + GROUND_PATIENCE then
			local known, waits = ask(self, id, self._host.waits, id)
			if known and waits then
				progress.at, progress.waited = now, true
			end
		end
		if not progress.drives then
			local tries = self._host.tries
			local known, pressed = false, false
			if tries then
				known, pressed = ask(self, id, tries, id)
			end
			-- A host that knows the pedal is believed: an idle car may also have been pushed by the one behind it.
			if tries then
				progress.drives = known and pressed == true
			else
				progress.drives = position ~= nil and vector.magnitude(position - progress.home) > LEFT
			end
		end
	end
	if entrant.passed ~= progress.passed then
		progress.passed, progress.at = entrant.passed, now
		self._excused[id], self._stuck[id] = nil, nil
	elseif progress.passed > 0 and now > progress.at + GATE_PATIENCE then
		Race.retire(race, id)
		heat.removed[id] = guests ~= nil or nil
	end
end

--[[
	Takes away who does not get over the start line. Whoever stands behind such a car could not help it: he gets his whole
	time again. So the cars that show no life go at once, of the others only the foremost.
]]
local function clearStart(self: Director, heat: Heat, now: number)
	local cleared = false
	for _, id in heat.order do
		local entrant, progress, guest = Race.find(heat.race, id), heat.progress[id], heat.guests[id] ~= nil
		if not entrant or entrant.status ~= "racing" or entrant.passed > 0 then
			continue
		end
		local alive = guest or progress.drives
		if now <= progress.at + (if alive then START_PATIENCE else IDLE_PATIENCE) or alive and cleared then
			continue
		end
		cleared = true
		Race.retire(heat.race, id)
		if guest then
			heat.removed[id] = true
			ask(self, id, assert(self._host.guests).done, id, true)
			continue
		end
		if self._host.idle then
			ask(self, id, self._host.idle, id)
		end
		if not alive then
			pause(self, heat, id, now)
		elseif self._stuck[id] then
			self._idle[id] = now + IDLE_TIME
		else
			self._stuck[id] = true
		end
	end
	if cleared then
		refresh(heat, now)
	end
end

function Director.step(self: Director, now: number)
	for _, session in self._sessions do
		if now >= session.rollOutUntil then
			session.rollOutUntil = 0
		end
		local heat = session.heat
		if heat then
			for _, entrant in heat.race.entrants do
				if entrant.status == "racing" then
					sample(self, heat, entrant, now)
					if entrant.status ~= "racing" and heat.guests[entrant.id] then
						ask(self, entrant.id, assert(self._host.guests).done, entrant.id, entrant.status ~= "finished")
					end
				end
			end
			clearStart(self, heat, now)
			local player = next(heat.guests) == nil -- does one still drive?
			for _, entrant in heat.race.entrants do
				player = player or (entrant.status == "racing" and not heat.guests[entrant.id])
			end
			if not player then
				Race.stop(heat.race)
			end
			if heat.race.over or Race.step(heat.race, now) then
				finish(self, session, heat, now)
			elseif now >= heat.race.greenAt and now >= heat.nextUpdate then
				heat.nextUpdate = now + UPDATE_INTERVAL
				heat.wet += self._host.wetness()
				heat.samples += 1
				update(self, session, heat)
			end
		elseif #session.waiting > 0 and (now >= session.startsAt or #session.waiting == #session.event.grid) then
			start(self, session, now)
		end
	end
end

return table.freeze(Director)
