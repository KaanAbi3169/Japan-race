--!strict
--[[
	Runs the events of one server: waiting list -> grid -> race -> result. Every event has at most one race at a
	time, every player is in at most one. Free of Roblox APIs; the host moves cars and pays prizes.

	Contract with the host: `grid` puts the car on its place and holds it until `greenAt`. Every later movement by the
	server has to be reported with `moved`. `step` is called every frame, also when nothing happens.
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
export type Host = {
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

type Heat = {
	race: Race.Race,
	ratings: { [string]: Performance.Rating },
	gone: { [string]: boolean }, -- left the race and hears nothing more of it
	progress: { [string]: { passed: number, at: number, waited: boolean } }, -- last gate; waited: for its ground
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
local START_PATIENCE, GATE_PATIENCE = 15, 45 -- s to the start line, to every other gate
local GROUND_PATIENCE = 10 -- s after green in which a car may wait for its ground before START_PATIENCE counts

function Director.new(events: { Events.Event }, host: Host): Director
	local sessions: { Session } = {}
	for _, event in events do
		table.insert(
			sessions,
			{ event = event, waiting = {}, startsAt = 0, quietUntil = 0, closes = false, rollOutUntil = 0 }
		)
	end
	return setmetatable({ _host = host, _sessions = sessions, _idle = {}, _excused = {} } :: Fields, Director)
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

-- The player gives up, or is gone (then `send` reaches nobody).
function Director.leave(self: Director, id: string, now: number)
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
		Race.retire(session.heat.race, id)
		session.heat.gone[id] = true
	end
	send(self, id, { phase = "left" :: "left", event = session.event.id })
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

local function start(self: Director, session: Session, now: number)
	local host, event = self._host, session.event
	local race = Race.new(event.course, {
		laps = event.laps,
		greenAt = now + Director.GRID_TIME,
		timeLimit = event.timeLimit,
		graceAfterFirst = GRACE,
	})
	local heat: Heat =
		{ race = race, ratings = {}, gone = {}, progress = {}, sent = {}, nextUpdate = 0, wet = 0, samples = 0 }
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
		heat.progress[id] = { passed = 0, at = race.greenAt, waited = false }
		if not (ask(self, id, host.grid, id, event, event.grid[#race.entrants], race.greenAt)) then
			Race.retire(race, id)
			heat.gone[id] = true
			send(self, id, { phase = "left" :: "left", event = event.id, code = "no_car" })
			continue
		end
		send(self, id, { phase = "grid" :: "grid", event = event.id, greenIn = Director.GRID_TIME })
	end
	session.heat = if #race.entrants > 0 then heat else nil
end

local function pay(self: Director, session: Session, heat: Heat, standing: Race.Standing): number
	local id, field = standing.id, Race.competitors(heat.race)
	local reward =
		Rewards.amount(session.event.classes[heat.ratings[id]], standing, field, heat.wet / math.max(heat.samples, 1))
	ask(self, id, self._host.pay, id, session.event, standing, reward, field)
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
	local ok, position = ask(self, id, self._host.position, id)
	if ok and position then
		Race.sample(race, id, position, now)
	end
	local progress = heat.progress[id]
	if progress.passed == 0 and now > race.greenAt and now <= race.greenAt + GROUND_PATIENCE then
		local known, waits = ask(self, id, self._host.waits, id)
		if known and waits then
			progress.at, progress.waited = now, true
		end
	end
	if entrant.passed ~= progress.passed then
		progress.passed, progress.at = entrant.passed, now
		self._excused[id] = nil
	elseif now > progress.at + (if progress.passed == 0 then START_PATIENCE else GATE_PATIENCE) then
		Race.retire(race, id)
		if progress.passed == 0 then
			if progress.waited and not self._excused[id] then
				self._excused[id] = true
			else
				self._idle[id] = now + IDLE_TIME
			end
		end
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
				end
			end
			if Race.step(heat.race, now) then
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
