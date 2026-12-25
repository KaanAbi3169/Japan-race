--!strict
--[[
	Runs the events of one server: waiting list -> grid -> race -> result. Every event has at most one race at a
	time, every player is in at most one. Free of Roblox APIs; the host moves cars and pays prizes.

	Contract with the host: `grid` puts the car on its place and holds it until `greenAt`. Every later movement by the
	server has to be reported with `moved`. `step` is called every frame, also when nothing happens.
]]
local Events = require("./Events")
local Performance = require("../vehicles/Performance")
local Race = require("./Race")
local Rewards = require("./Rewards")

export type Ticket = { rating: Performance.Rating, topSpeed: number }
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
export type Host = {
	-- Asked when the grid is formed. nil and a reason: the player cannot start.
	ticket: (id: string) -> (Ticket?, string?),
	grid: (id: string, place: Events.Place, greenAt: number) -> (),
	position: (id: string) -> vector?,
	send: (id: string, message: Message) -> (),
	pay: (id: string, event: Events.Event, standing: Race.Standing, reward: number, field: number) -> (),
}

type Session = {
	event: Events.Event,
	waiting: { string },
	startsAt: number,
	race: Race.Race?,
	ratings: { [string]: Performance.Rating },
	sent: { [string]: string }, -- last state shown to each player
	nextUpdate: number,
}
type Fields = { _host: Host, _sessions: { Session } }

local Director = {}
Director.__index = Director
export type Director = typeof(setmetatable({} :: Fields, Director))

Director.LOBBY_TIME = 8 -- s for others to join
Director.GRID_TIME = 4 -- s on the grid before green
local UPDATE_INTERVAL = 0.2 -- s
local GRACE = 30 -- s after the first finish

function Director.new(events: { Events.Event }, host: Host): Director
	local sessions: { Session } = {}
	for _, event in events do
		table.insert(sessions, { event = event, waiting = {}, startsAt = 0, ratings = {}, sent = {}, nextUpdate = 0 })
	end
	return setmetatable({ _host = host, _sessions = sessions } :: Fields, Director)
end

local function sessionOf(self: Director, id: string): Session?
	for _, session in self._sessions do
		if table.find(session.waiting, id) then
			return session
		end
		local entrant = if session.race then Race.find(session.race, id) else nil
		if entrant and (entrant.status == "racing") then
			return session
		end
	end
	return nil
end

-- Waiting, on the grid or driving. Finished cars are free again.
function Director.isBusy(self: Director, id: string): boolean
	return sessionOf(self, id) ~= nil
end

local function announce(self: Director, session: Session, now: number)
	for _, id in session.waiting do
		self._host.send(id, {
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
	for _, session in self._sessions do
		if session.event.id == eventId then
			if session.race then
				return "event_running"
			elseif #session.waiting >= #session.event.grid then
				return "event_full"
			end
			if #session.waiting == 0 then
				session.startsAt = now + Director.LOBBY_TIME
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
		announce(self, session, now)
	elseif session.race then
		Race.retire(session.race, id)
	end
	self._host.send(id, { phase = "left" :: "left", event = session.event.id })
end

function Director.moved(self: Director, id: string)
	local session = sessionOf(self, id)
	if session and session.race then
		Race.moved(session.race, id)
	end
end

local function start(self: Director, session: Session, now: number)
	local host, event = self._host, session.event
	local race = Race.new(event.course, {
		laps = event.laps,
		greenAt = now + Director.GRID_TIME,
		timeLimit = event.timeLimit,
		graceAfterFirst = GRACE,
	})
	local waiting = session.waiting
	session.waiting, session.ratings, session.sent = {}, {}, {}
	for _, id in waiting do
		local ticket, problem = host.ticket(id)
		if not ticket then
			host.send(id, { phase = "left" :: "left", event = event.id, code = problem })
			continue
		end
		Race.join(race, id, ticket.topSpeed)
		session.ratings[id] = ticket.rating
		host.grid(id, event.grid[#race.entrants], race.greenAt)
		host.send(id, { phase = "grid" :: "grid", event = event.id, greenIn = Director.GRID_TIME })
	end
	session.race = if #race.entrants > 0 then race else nil
end

local function finish(self: Director, session: Session, race: Race.Race)
	session.race = nil
	local field = Race.competitors(race)
	for _, standing in Race.standings(race) do
		local id, reward = standing.id, 0
		if Race.takeReward(race, id) then
			reward = Rewards.amount(session.event.classes[session.ratings[id]], standing, field)
			self._host.pay(id, session.event, standing, reward, field)
		end
		self._host.send(id, {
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

local function update(self: Director, session: Session, race: Race.Race)
	for _, standing in Race.standings(race) do
		local entrant = assert(Race.find(race, standing.id))
		local state = `{standing.status} {entrant.lap} {entrant.gate} {entrant.missed} {standing.place}`
		if session.sent[standing.id] ~= state then
			session.sent[standing.id] = state
			self._host.send(standing.id, {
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

function Director.step(self: Director, now: number)
	for _, session in self._sessions do
		local race = session.race
		if race then
			for _, entrant in race.entrants do
				local position = if entrant.status == "racing" then self._host.position(entrant.id) else nil
				if position then
					Race.sample(race, entrant.id, position, now)
				end
			end
			if Race.step(race, now) then
				finish(self, session, race)
			elseif now >= race.greenAt and now >= session.nextUpdate then
				session.nextUpdate = now + UPDATE_INTERVAL
				update(self, session, race)
			end
		elseif #session.waiting > 0 and (now >= session.startsAt or #session.waiting == #session.event.grid) then
			start(self, session, now)
		end
	end
end

return table.freeze(Director)
