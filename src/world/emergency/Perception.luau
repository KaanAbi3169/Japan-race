--!strict
--!native
--[[
	The senses of the control room. THE ONLY MODULE THAT TAKES THE TRUE STATE OF A PLAYER'S CAR (`Truth`). Everything
	else in this package gets `Observations`: cars a unit has in view at this moment, and calls that arrive after a delay.
	No other module here may require this one; the host calls `observe` and hands the result to `Dispatcher.step`.

	Two more answers for the host, not for decisions: `owner` (whose car a track was, to charge the fine) and `hidden`
	(may a unit appear or vanish here without anybody seeing it).

	Host: name every player on the server in every step. `reset` the moment one is moved; who is not named any more has left.
]]
local Config = require("./EmergencyConfig")
local EmergencyTypes = require("./EmergencyTypes")
local Offences = require("./Offences")
local Rng = require("../../core/Rng")
local Sightlines = require("./Sightlines")
local Streets = require("./Streets")

export type Truth = {
	id: number, -- of the player
	position: vector,
	velocity: vector,
	heading: number,
	body: string, -- rough type of the car
	colour: string,
	plate: string,
	lamps: boolean,
	permit: boolean?, -- drives in an organised event
	contact: Contact?, -- the hardest collision since the last step, nil = none
	pushed: number?, -- m/s: so fast somebody else's car makes him go, now or a moment ago; nil = nobody does
}
--[[
	Both cars get one, each from its own side. Velocities just BEFORE they touched (m/s, world), not after.
	Only vehicles and people count. Walls, poles and guardrails ("object") hurt nobody but him. Between two players nobody
	is made a case, otherwise braking in front of somebody would be a weapon; whoever was struck is still excused.
]]
export type Contact = {
	with: "vehicle" | "person" | "unit" | "player" | "object",
	toward: vector, -- normal of the contact, pointing from his car into the other; not from centre to centre: cars scrape
	own: vector, -- his velocity
	other: vector, -- velocity of the other
}
export type Eye = { id: number, position: vector, heading: number }
-- The part of `Weather.State` that matters to the eye
export type Conditions = { daylight: number, rain: number, fog: number }

type Acquaintance = {
	track: number,
	tracks: { number }, -- the last ones
	seenAt: number,
	position: vector,
	seenPosition: vector, -- where a unit last saw him
	callAfter: number,
}
type Pending = { at: number, report: EmergencyTypes.Report }
export type Perception = {
	streets: Streets.Streets,
	lines: Sightlines.Sightlines,
	cameras: { EmergencyTypes.Post }, -- each watches cars that drive its way
	_rng: Rng.Rng,
	_known: { [number]: Acquaintance }, -- by player
	_left: { [number]: { player: number, time: number } }, -- by track of players who are gone
	_departures: { EmergencyTypes.Departure },
	_tracks: number,
	_pending: { Pending },
}

local Perception = {}

local CONE = math.cos(math.rad(60)) -- half angle in front of the unit
local AROUND = 20 -- m, noticed in the mirrors
local DAY, NIGHT, NIGHT_LAMPS = 180, 60, 120 -- m; at night a car with its lamps on is seen from further away
local PLATE_DAY, PLATE_NIGHT = 40, 25 -- m
local PLATE_LEAST = 9 -- m, by the lamps of the unit in any weather
local EYE = 1.2 -- m above the road
local TARGET = 1
local HANDOVER = 1 -- s out of every view after which he is a stranger again
local CAMERA_DELAY, CAMERA_SIDE = 2, 9 -- s; m beside the camera
local CALL_MIN, CALL_MAX = 10, 30 -- s
local CALL_REACH, CALL_AGAIN = 50, 45 -- m; s between two calls about one car
local BYSTANDER = 30 -- m
local TRACKS = Config.LONGEST // HANDOVER + 40 -- numbers remembered of one player: all he can get during a case
local OWNER_TIME = 10 -- s a track of somebody who left can still be resolved
local STRUCK = 1.5 -- m/s
local PUSH_SPARE = 2 -- m/s above the push; whoever is faster drives himself
local LEAP = 40 -- m in one step: a reset, not a drive
local FASTEST = 120 -- m/s, on top of it after a pause between steps
local NEVER_NEAR, ALWAYS_FAR = 120, 450 -- m, see hidden

function Perception.new(
	streets: Streets.Streets,
	lines: Sightlines.Sightlines,
	cameras: { EmergencyTypes.Post },
	seed: number
): Perception
	return {
		streets = streets,
		lines = lines,
		cameras = cameras,
		_rng = Rng.new(seed):fork("perception"),
		_known = {},
		_left = {},
		_departures = {},
		_tracks = 0,
		_pending = {},
	}
end

local function dim(weather: Conditions): number
	return (1 - 0.35 * math.clamp(weather.rain / 10, 0, 1)) * (1 - 0.6 * math.clamp(weather.fog, 0, 1))
end

-- m at which a unit can make out a car ahead of it
function Perception.range(weather: Conditions, lamps: boolean): number
	local night = if lamps then NIGHT_LAMPS else NIGHT
	return (night + (DAY - night) * math.clamp(weather.daylight, 0, 1)) * dim(weather)
end

local function sees(self: Perception, eye: Eye, position: vector, range: number): number?
	local d = position - eye.position
	local distance = vector.magnitude(d)
	if distance > range then
		return nil
	end
	if distance > AROUND then
		local ahead = d.x * -math.sin(eye.heading) + d.z * -math.cos(eye.heading)
		if ahead < CONE * math.sqrt(d.x * d.x + d.z * d.z) then
			return nil
		end
	end
	local up = vector.create(0, EYE, 0)
	return if Sightlines.clear(self.lines, eye.position + up, position + vector.create(0, TARGET, 0))
		then distance
		else nil
end

-- Who drove into whom, by what each brought along the line between them: m/s of his doing, or struck
local function blame(contact: Contact?): (number, boolean)
	if not contact then
		return 0, false
	end
	local flat = contact.toward * vector.create(1, 0, 1)
	local length = vector.magnitude(flat)
	if not (length > 1e-3 and length < 100) then
		return 0, false
	end
	local line = flat / length
	local own, other = vector.dot(contact.own, line), -vector.dot(contact.other, line)
	local closing = own + other
	if not (closing > 0 and closing < 300) then
		return 0, false
	end
	if other >= own then
		return 0, contact.with ~= "object" and closing >= STRUCK
	end
	local counts = contact.with == "vehicle" or contact.with == "person" or contact.with == "unit"
	return if counts then closing else 0, false
end

-- Drives so that people reach for the phone
local function alarming(self: Perception, truth: Truth, speed: number): boolean
	if speed < 14 then
		return false
	end
	local spot = Streets.locate(self.streets, truth.position, truth.heading)
	return spot ~= nil and Offences.reckless(self.streets.ways[spot.way].limit, speed)
end

local function photograph(self: Perception, truth: Truth, before: vector, speed: number, time: number)
	local step = truth.position - before
	if vector.magnitude(step) > LEAP then
		return
	end
	for _, camera in self.cameras do
		local fx, fz = -math.sin(camera.heading), -math.cos(camera.heading)
		local a, b = before - camera.position, truth.position - camera.position
		local s0, s1 = a.x * fx + a.z * fz, b.x * fx + b.z * fz
		if s0 < 0 and s1 >= 0 and math.abs(b.x * fz - b.z * fx) < CAMERA_SIDE and math.abs(b.y) < 6 then
			local spot = Streets.locate(self.streets, truth.position, camera.heading)
			if spot and Offences.tooFast(self.streets.ways[spot.way].limit, speed) then
				table.insert(self._pending, {
					at = time + CAMERA_DELAY,
					report = {
						source = "camera" :: EmergencyTypes.Source,
						observedAt = time,
						position = truth.position,
						heading = camera.heading,
						speed = speed,
						description = { body = truth.body, colour = truth.colour, plate = truth.plate },
						offence = "speeding" :: EmergencyTypes.Offence,
					},
				})
			end
		end
	end
end

-- The host has moved this player (respawn, station, garage, grid, waiting for streaming). forced: not of his own will.
function Perception.reset(self: Perception, player: number, forced: boolean, evasion: EmergencyTypes.Evasion?)
	local known = self._known[player]
	if known then
		table.insert(self._departures, { tracks = known.tracks, forced = forced, evasion = evasion })
		for _, track in known.tracks do
			self._left[track] = { player = player, time = math.huge } -- until the next step names it
		end
		self._known[player] = nil
	end
end

--[[
	eyes = the units on the road, witnesses = whoever else could see and call (traffic, residents). Once per step of
	the dispatcher.
]]
function Perception.observe(
	self: Perception,
	time: number,
	truths: { Truth },
	eyes: { Eye },
	witnesses: { vector },
	weather: Conditions
): EmergencyTypes.Observations
	local sightings: { EmergencyTypes.Sighting }, reports: { EmergencyTypes.Report } = {}, {}
	local named: { [number]: boolean } = {}
	for _, truth in truths do
		named[truth.id] = true
	end
	for player in self._known do
		if not named[player] then
			Perception.reset(self, player, false)
		end
	end
	local departures = self._departures
	self._departures = {}
	for track, gone in self._left do
		gone.time = if gone.time == math.huge then time else gone.time
		if time - gone.time > OWNER_TIME then
			self._left[track] = nil
		end
	end
	for _, truth in truths do
		local position = truth.position
		if not (vector.magnitude(position) < 1e5 and vector.magnitude(truth.velocity) < 300) then
			continue -- from a client: NaN or far out
		end
		local contact = self._known[truth.id]
			or {
				track = 0,
				tracks = {},
				seenAt = -math.huge,
				position = position,
				seenPosition = position,
				callAfter = -math.huge,
			}
		self._known[truth.id] = contact
		local impact, struck = blame(truth.contact)
		local speed = vector.magnitude(truth.velocity)
		local push = if truth.pushed then truth.pushed + PUSH_SPARE else 0
		if truth.contact and vector.magnitude(truth.contact.own) <= push then
			impact = 0 -- pushed into it: neither the officer nor a caller blames him
		end

		local range, nearest, best = Perception.range(weather, truth.lamps), math.huge, 0
		for _, eye in eyes do
			local distance = sees(self, eye, position, range)
			if distance and distance < nearest then
				nearest, best = distance, eye.id
			end
		end
		local bystanders, caller = 0, nil :: vector?
		for _, witness in witnesses do
			local distance = vector.magnitude(witness - position)
			bystanders += if distance < BYSTANDER then 1 else 0
			caller = caller or (if distance < CALL_REACH then witness else nil)
		end
		if best ~= 0 then
			-- Seen here and at once elsewhere: moved without a word from the host. The same as a reset, in doubt not of
			-- his own will. By sightings alone, so nobody learns of a leap out of view.
			local gap = time - contact.seenAt
			local leap = vector.magnitude(position - contact.seenPosition)
			if contact.track ~= 0 and gap <= HANDOVER and leap > LEAP + FASTEST * math.max(gap, 0) then
				table.insert(departures, { tracks = contact.tracks, forced = true })
				for _, track in contact.tracks do
					self._left[track] = { player = truth.id, time = time }
				end
				contact.tracks, contact.seenAt = {}, -math.huge
			end
			contact.seenPosition = position
			if time - contact.seenAt > HANDOVER then
				self._tracks += 1
				contact.track = self._tracks
				contact.tracks = table.clone(contact.tracks) -- an older list may be on its way to the dispatcher
				table.insert(contact.tracks, self._tracks)
				if #contact.tracks > TRACKS then
					table.remove(contact.tracks, 1)
				end
			end
			contact.seenAt = time
			local clear = PLATE_NIGHT + (PLATE_DAY - PLATE_NIGHT) * math.clamp(weather.daylight, 0, 1)
			local legible = math.max(clear * dim(weather), PLATE_LEAST)
			table.insert(sightings, {
				track = contact.track,
				unit = best,
				time = time,
				position = position,
				heading = truth.heading,
				speed = speed,
				description = {
					body = truth.body,
					colour = truth.colour,
					plate = if nearest < legible then truth.plate else nil,
				},
				permit = truth.permit == true,
				impact = impact,
				struck = struck,
				pushed = truth.pushed ~= nil and speed <= push,
				bystanders = bystanders,
			})
		end
		if not truth.permit then
			photograph(self, truth, contact.position, speed, time)
			if
				caller
				and time >= contact.callAfter
				and (impact >= Config.COLLISION or alarming(self, truth, speed))
			then
				local eye = caller + vector.create(0, EYE, 0)
				if Sightlines.clear(self.lines, eye, position + vector.create(0, TARGET, 0)) then
					contact.callAfter = time + CALL_AGAIN
					table.insert(self._pending, {
						at = time + self._rng:range(CALL_MIN, CALL_MAX),
						report = {
							source = "witness" :: EmergencyTypes.Source,
							observedAt = time,
							position = caller, -- where the caller stands
							heading = truth.heading,
							speed = 0,
							description = { body = truth.body, colour = truth.colour },
							offence = (
									if impact >= Config.COLLISION then "collision" else "dangerous"
								) :: EmergencyTypes.Offence,
						},
					})
				end
			end
		end
		contact.position = position
	end
	for i = #self._pending, 1, -1 do
		if self._pending[i].at <= time then
			table.insert(reports, (table.remove(self._pending, i) :: Pending).report)
		end
	end
	return { time = time, sightings = sightings, reports = reports, departures = departures }
end

-- For the host alone: the numbers this player had, to settle his account before he is moved or gone.
function Perception.tracks(self: Perception, player: number): { number }
	local known = self._known[player]
	return if known then table.clone(known.tracks) else {}
end

-- For the host alone: the player behind a track, to charge him or to tell him that he is meant.
function Perception.owner(self: Perception, track: number): number?
	for player, known in self._known do
		if known.track == track or table.find(known.tracks, track) then
			return player
		end
	end
	local gone = self._left[track]
	return if gone then gone.player else nil
end

--[[
	For the host alone: nobody would see a unit appear or vanish here. It can only delay a unit the dispatcher has
	already placed; the answer must not go back to the dispatcher in any other way.
]]
function Perception.hidden(self: Perception, place: vector, viewers: { vector }): boolean
	local up = vector.create(0, 1.5, 0)
	for _, viewer in viewers do
		local distance = vector.magnitude(viewer - place)
		if
			distance < NEVER_NEAR
			or (distance < ALWAYS_FAR and Sightlines.clear(self.lines, viewer + up, place + up))
		then
			return false
		end
	end
	return true
end

return table.freeze(Perception)
