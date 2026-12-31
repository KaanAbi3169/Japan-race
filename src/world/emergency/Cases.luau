--!strict
--[[
	The law side of the control room: one case per wanted car, opened by an offence somebody saw, raised by what was
	seen since, ended by a stop, by time without sight or by the longest time a case may take. Input: observations and the
	poses of the own units.

	Phases   notice        an offence is known, nobody has asked him to stop yet
	         stop_request  a unit is behind him with its lights on
	         pursuit       he was asked and did not stop
	         search        nobody sees him
	Levels   1 offence, 2 refusal, 3 dangerous driving or collision, 4 fled again and again (after level 3)

	Identity. A car is the wanted one while it stays in view under one track, and after that only by its plate. A car that
	merely looks like him puts the case in DOUBT: `wanted` keeps what is known of him, the case itself then holds what the
	car in view has done under the eyes of the units. The plate decides; without it he pays for his own doing only.
]]
local Config = require("./EmergencyConfig")
local Consequences = require("./Consequences")
local EmergencyTypes = require("./EmergencyTypes")
local Knowledge = require("./Knowledge")
local Offences = require("./Offences")
local Search = require("./Search")
local Signals = require("../traffic/Signals")
local Streets = require("./Streets")

export type Phase = "notice" | "stop_request" | "pursuit" | "search"
type Offence = EmergencyTypes.Offence
type Record = EmergencyTypes.Record
type Sighting = EmergencyTypes.Sighting
type Pose = EmergencyTypes.Pose
-- What one car has to answer for
type Account = {
	record: Record,
	level: number, -- 0 = nothing yet (only a car in doubt)
	asked: boolean, -- to stop
	fled: boolean, -- did not
	flights: number, -- times he got out of view
	chased: number, -- s of pursuit with him in view
	offences: { [Offence]: number }, -- time last seen
	tracks: { [number]: boolean }, -- under which he was in view
}
export type Case = {
	id: number,
	phase: Phase,
	track: number?, -- in view under this number; kept until he is out of view for LOST
	wanted: Account?, -- only in doubt
	record: Record,
	level: number,
	asked: boolean,
	fled: boolean,
	flights: number,
	chased: number,
	offences: { [Offence]: number },
	tracks: { [number]: boolean },
	told: number, -- highest level announced
	age: number, -- s
	request: { since: number, speed: number, seen: number }?, -- seen: s he was in view since
	waited: number, -- s in view while no unit was near
	close: number, -- s a unit has been near enough to ask him
	still: number, -- s he has stood in view with a unit beside him
	careUntil: number, -- bystanders at risk: keep distance until then
	shoved: boolean, -- somebody else's car moves him just now
	ownSpeed: number, -- m/s, his last one without being moved
	mercy: number, -- s for which that has kept him from stopping
}
export type Event = {
	kind: "opened" | "stop_request" | "level" | "lost" | "found" | "closed",
	case: number,
	level: number,
	track: number?, -- whom to tell, see Perception.owner; nil if no unit ever had him in view
	outcome: Consequences.Outcome?,
	message: string?, -- localisation key
	reason: string?, -- what it is about: an offence, or "check" if he only looks like somebody
}
-- A car nobody opens a case about: dealt with
type Settled = {
	record: Record,
	tracks: { [number]: boolean },
	till: number, -- for small offences
	graveTill: number, -- for dangerous driving and collisions
	exact: boolean, -- only this very car, not whoever looks like it: the one it was taken for is still wanted
}
type Memory = { plate: string, at: number, flights: number }
export type Cases = {
	streets: Streets.Streets,
	program: Signals.Program,
	list: { Case }, -- by age
	events: { Event }, -- of the last step
	_watches: { [number]: Offences.Watch }, -- by track
	_escaped: { Memory },
	_settled: { Settled },
	_nextId: number,
	_time: number,
}

local Cases = {}

Cases.LOST = 4 -- s out of view until the search begins
Cases.CARE_SPEED = 18 -- m/s; faster past people puts them at risk
local CARE_BYSTANDERS, CARE_TIME = 3, 10 -- s
local SLOWING = 0.6 -- share of his speed when asked; below it he counts as complying
local HEARD = 3 -- s in view until it counts that somebody did not stop
local READ_TIME = 3 -- s near a car that only looks like his
local ROLLING = 1 -- m/s
local STOP_REACH, STOP_TIME = 18, 3 -- m, s
local WALK_TIME = 12 -- s until an officer has walked over from where the unit had to stay
local NO_STOP_TIME = 20 -- s; whoever stands on a crossing or in a tunnel that long has stopped, too
local MERCY = 30 -- s in one case for which being pushed excuses that he does not stop; longer, and two friends do it
local GRAVEST: { Offence } = { "collision", "dangerous", "red_light", "speeding" }
local STALE = 60 -- s a watch is kept after the last look
local LEVEL = { speeding = 1, red_light = 1, refusal = 2, dangerous = 3, collision = 3 }

function Cases.new(streets: Streets.Streets, program: Signals.Program): Cases
	return {
		streets = streets,
		program = program,
		list = {},
		events = {},
		_watches = {},
		_escaped = {},
		_settled = {},
		_nextId = 1,
		_time = -math.huge,
	}
end

-- What the units reckon with: in doubt it may be him
function Cases.force(case: Case): number
	return math.max(1, case.level, if case.wanted then case.wanted.level else 0)
end

local function wantedRecord(case: Case): Record
	return if case.wanted then case.wanted.record else case.record
end

local function tell(self: Cases, case: Case, kind: any, message: string?, outcome: Consequences.Outcome?)
	local track = case.track
	if not track then
		for last in case.tracks do
			track = math.max(last, track or 0)
		end
	end
	local reason: string? = nil
	for _, offence in GRAVEST do
		reason = reason or (if case.offences[offence] then offence else nil)
	end
	table.insert(self.events, {
		reason = reason or (if case.wanted then "check" else nil),
		kind = kind,
		case = case.id,
		level = if outcome then math.max(1, case.level) else Cases.force(case),
		track = track,
		outcome = outcome,
		message = message,
	})
end

local function raise(self: Cases, case: Case, level: number)
	case.level = math.max(case.level, level)
	if level > case.told then
		case.told = level
		tell(self, case, "level", `police.level.{level}`)
	end
end

local function open(self: Cases, record: Record, track: number?): Case
	local case: Case = {
		id = self._nextId,
		phase = if track then "notice" else "search",
		track = track,
		wanted = nil,
		record = record,
		level = 1,
		asked = false,
		fled = false,
		flights = 0,
		chased = 0,
		offences = {},
		tracks = if track then { [track] = true } else {},
		told = 1,
		age = 0,
		request = nil,
		waited = 0,
		close = 0,
		still = 0,
		careUntil = -math.huge,
		shoved = false,
		ownSpeed = 0,
		mercy = 0,
	}
	self._nextId += 1
	table.insert(self.list, case)
	tell(self, case, "opened")
	return case
end

local function charge(self: Cases, case: Case, offence: Offence, time: number)
	case.offences[offence] = time
	raise(self, case, LEVEL[offence])
end

local function account(case: Case): Account
	return {
		record = case.record,
		level = case.level,
		asked = case.asked,
		fled = case.fled,
		flights = case.flights,
		chased = case.chased,
		offences = case.offences,
		tracks = case.tracks,
	}
end

local function restore(case: Case, from: Account)
	case.record, case.level, case.asked, case.fled = from.record, from.level, from.asked, from.fled
	case.flights, case.chased, case.offences, case.tracks = from.flights, from.chased, from.offences, from.tracks
end

local function lose(case: Case)
	case.phase, case.track, case.request, case.still, case.waited = "search", nil, nil, 0, 0
	case.close = 0
end

-- He is asked again from the beginning, unless it is known that he flees
local function resume(case: Case)
	case.phase = if case.fled then "pursuit" else "notice"
	case.request, case.still, case.waited = nil, 0, 0
end

--[[
	The end. Whatever happened up to now is dealt with, also for calls still on their way; after a check or a fine he is left
	alone for a while.
]]
local function close(
	self: Cases,
	case: Case,
	outcome: Consequences.Outcome,
	time: number,
	exact: boolean?,
	pause: boolean?
)
	table.remove(self.list, table.find(self.list, case) :: number)
	tell(self, case, "closed", `police.outcome.{outcome}`, outcome)
	local away = outcome == "escaped" or outcome == "escaped_known"
	local plate = case.record.description.plate
	if away and case.fled and plate then
		table.insert(self._escaped, { plate = plate, at = time, flights = case.flights })
	end
	local rests = pause ~= false and not (away and not case.track)
	table.insert(self._settled, {
		record = case.record,
		tracks = case.tracks,
		till = if rests then time + Config.PAUSE else time,
		graveTill = if rests then time + Config.PAUSE_DANGEROUS else time,
		exact = exact == true,
	})
end

-- Is this about somebody who is dealt with? Also if he only may be the one and no plate says otherwise.
local function settled(
	self: Cases,
	description: EmergencyTypes.Description,
	track: number?,
	place: vector,
	time: number,
	offence: Offence?
): boolean
	local likely = false
	local grave = offence == "dangerous" or offence == "collision"
	for _, item in self._settled do
		if time > (if grave then item.graveTill else item.till) then
			continue
		end
		local match = if track and item.tracks[track]
			then "sure"
			else Knowledge.matches(item.record, description, place, time)
		if match == "sure" then
			if track then
				item.tracks[track] = true
			end
			return true
		end
		likely = likely or (match == "likely" and not item.exact)
	end
	return likely
end

-- The case a car in view belongs to, if it may be a wanted one. `inView`: tracks of this step.
local function caseOf(
	self: Cases,
	seen: Sighting,
	look: EmergencyTypes.Description,
	inView: { [number]: boolean }
): Case?
	for _, case in self.list do
		if case.track == seen.track then
			return case
		end
	end
	local likely: Case? = nil
	for _, case in self.list do
		local match = Knowledge.matches(wantedRecord(case), look, seen.position, seen.time)
		if match == "sure" then
			return case
		elseif match == "likely" and not likely and not (case.track and inView[case.track]) then
			likely = case
		end
	end
	if likely and (seen.permit or settled(self, look, seen.track, seen.position, seen.time)) then
		return nil
	end
	return likely
end

local function fourth(self: Cases, case: Case)
	if case.fled and case.flights >= Config.FLIGHTS and case.level >= 3 then
		raise(self, case, 4)
	end
end

-- The plate is his
local function confirm(self: Cases, case: Case)
	local wanted = case.wanted
	if wanted then
		case.wanted = nil
		case.level = math.max(case.level, wanted.level)
		case.asked, case.fled = case.asked or wanted.asked, case.fled or wanted.fled
		case.flights, case.chased = wanted.flights, case.chased + wanted.chased
		for offence, at in wanted.offences do
			case.offences[offence] = math.max(at, case.offences[offence] or at)
		end
		for track in wanted.tracks do
			case.tracks[track] = true
		end
		if wanted.fled then
			resume(case)
		end
	end
	fourth(self, case)
end

-- The car that only looked like him is gone, or was somebody else. It leaves its place, unless the plate cleared it.
local function drop(case: Case, cleared: boolean)
	local wanted = case.wanted
	if not wanted then
		return
	end
	case.wanted = nil
	local mine = case.record
	if not cleared and case.level > 0 and not wanted.record.description.plate then
		case.flights = wanted.flights -- nobody can ever tell them apart: from now on this one is wanted, for his own doing
		return
	end
	restore(case, wanted)
	if not cleared then
		case.record = table.clone(mine)
		case.record.description = wanted.record.description
		case.record.seenAt = if case.level > 0
				and mine.seenAt > wanted.record.seenAt
				and wanted.fled
			then mine.seenAt
			else wanted.record.seenAt
	end
end

local function met(self: Cases, case: Case, seen: Sighting, look: EmergencyTypes.Description)
	local known = wantedRecord(case).description.plate
	local sure = known ~= nil and known == look.plate
	drop(case, sure)
	case.track = seen.track
	if case.phase == "search" then
		tell(self, case, "found", "police.found")
	end
	if sure then
		case.tracks[seen.track] = true
		if case.phase == "search" then
			resume(case)
		end
		fourth(self, case)
	else
		case.wanted = account(case)
		case.level, case.asked, case.fled, case.flights, case.chased = 0, false, false, 0, 0
		case.offences, case.tracks = {}, { [seen.track] = true }
		resume(case)
	end
end

local function remembered(self: Cases, plate: string?): Memory?
	for i, item in self._escaped do
		if plate and item.plate == plate then
			return table.remove(self._escaped, i)
		end
	end
	return nil
end

-- The car in view is somebody else: its own account becomes a case of its own, the wanted one is searched on.
local function split(self: Cases, case: Case): Case
	local own, track = account(case), case.track
	local phase, request = case.phase, case.request
	drop(case, true)
	lose(case)
	local other = open(self, own.record, track)
	restore(other, own)
	other.phase, other.request, other.told = phase, request, math.max(1, own.level)
	return other
end

--[[
	He is out of it: moved away, or in an organised event. Not a way to get off cheaper than by stopping. `tracks`: all
	numbers the one who left is known under; the host tells, so here no plate is needed.
]]
local function leave(
	self: Cases,
	case: Case,
	tracks: { number },
	forced: boolean,
	time: number,
	evasion: EmergencyTypes.Evasion?
)
	local wanted = case.wanted
	if wanted then
		local isWanted, isSeen = false, false
		for _, track in tracks do
			isWanted = isWanted or wanted.tracks[track] == true
			isSeen = isSeen or case.tracks[track] == true
		end
		if isWanted and isSeen then
			confirm(self, case)
		elseif case.level == 0 then
			drop(case, true)
			lose(case)
			if not isWanted then
				return
			end
		else
			local other = split(self, case)
			case = if isWanted then case else other
		end
	end
	local due = case.asked or case.fled or case.level >= 3
	local outcome: Consequences.Outcome = if not due
		then "released"
		elseif not forced or (case.fled and evasion == "wish") then "abandoned"
		elseif case.fled and evasion == "mail" then "recorded"
		else "excused"
	close(self, case, outcome, time, false, due)
end

local function view(self: Cases, seen: Sighting, inView: { [number]: boolean })
	local watch = self._watches[seen.track] or Offences.new()
	self._watches[seen.track] = watch
	local offence = Offences.watch(watch, self.streets, self.program, seen)
	local look = table.clone(seen.description)
	look.plate = watch.plate
	local case = caseOf(self, seen, look, inView)
	if seen.permit then
		if case then
			local wanted = case.wanted
			if wanted and look.plate and look.plate == wanted.record.description.plate then
				if case.track == seen.track then
					confirm(self, case)
				else
					-- Beside the car in doubt: that one answers for itself, the racer for what is his
					if case.level > 0 then
						split(self, case)
					else
						drop(case, true)
					end
					case.track = seen.track
					case.tracks[seen.track] = true
				end
			end
			leave(self, case, { seen.track }, false, seen.time)
		end
		return
	end
	if case and case.track ~= seen.track then
		met(self, case, seen, look)
	end
	local wanted = if case then case.wanted else nil
	if case and wanted and look.plate and wanted.record.description.plate then
		if look.plate == wanted.record.description.plate then
			confirm(self, case)
		else
			-- Somebody else. What he did himself becomes a case of his own.
			if case.level > 0 then
				case = split(self, case)
			else
				drop(case, true)
				lose(case)
				case = nil
			end
		end
	end
	if not case then
		if not offence or settled(self, look, seen.track, seen.position, seen.time, offence) then
			return
		end
		local fresh = open(self, Knowledge.fromSighting(self.streets, seen, nil, look.plate), seen.track)
		case = fresh
	end
	assert(case, "a case")
	case.record = Knowledge.fromSighting(self.streets, seen, case.record, look.plate)
	if offence then
		charge(self, case, offence, seen.time)
		if not case.wanted then
			local known = remembered(self, look.plate)
			if known then
				case.flights = math.max(case.flights, known.flights)
				raise(self, case, 2) -- known to flee
			end
		end
	end
	case.shoved = seen.pushed == true or seen.time < watch.excusedUntil
	case.ownSpeed = if case.shoved then case.ownSpeed else seen.speed
	if seen.bystanders >= CARE_BYSTANDERS and seen.speed > Cases.CARE_SPEED then
		case.careUntil = seen.time + CARE_TIME
	end
end

local function hear(self: Cases, report: EmergencyTypes.Report, time: number)
	local best: Case?, sure = nil, false
	for _, case in self.list do
		local match = Knowledge.matches(wantedRecord(case), report.description, report.position, report.observedAt)
		if match == "sure" or (match == "likely" and not best) then
			best, sure = case, match == "sure"
			if sure then
				break
			end
		end
	end
	if best then
		if not best.wanted then
			best.record = Knowledge.fromReport(self.streets, report, best.record)
		end
		if sure then
			best.offences[report.offence] = report.observedAt
		end
		return
	end
	if
		time - report.observedAt < Search.TIME[1]
		and not settled(self, report.description, nil, report.position, report.observedAt, report.offence)
	then
		-- A call alone makes nobody dangerous; that takes an officer who sees it.
		local case = open(self, Knowledge.fromReport(self.streets, report), nil)
		case.offences[report.offence] = report.observedAt
	end
end

local function nearest(poses: { [number]: Pose }, position: vector): number
	local best = math.huge
	for _, pose in poses do
		best = math.min(best, vector.magnitude(pose.position - position))
	end
	return best
end

-- The end for the car in view. In doubt for its own account only.
local function closeSeen(self: Cases, case: Case, outcome: Consequences.Outcome, time: number)
	if case.wanted then
		close(self, split(self, case), outcome, time, true)
	else
		close(self, case, outcome, time)
	end
end

-- Nobody can end it. Whose plate is known gets mail, if he had been asked or drove dangerously.
local function breakOff(self: Cases, case: Case, time: number)
	local known = case.record.description.plate ~= nil
	local due = case.fled or case.level >= 3
	closeSeen(self, case, if known and due then "recorded" elseif due then "escaped" else "released", time)
end

local function getAway(self: Cases, case: Case, time: number)
	local known = case.record.description.plate ~= nil and not case.wanted
	close(self, case, if known and (case.fled or case.level >= 3) then "escaped_known" else "escaped", time)
end

local function depart(self: Cases, departure: EmergencyTypes.Departure, time: number)
	for _, case in table.clone(self.list) do
		for _, track in departure.tracks do
			if case.tracks[track] or (case.wanted and case.wanted.tracks[track]) then
				leave(self, case, departure.tracks, departure.forced, time, departure.evasion)
				break
			end
		end
	end
end

local function deepClone(value: any, done: { [any]: any }): any
	if type(value) ~= "table" then
		return value
	elseif done[value] then
		return done[value]
	end
	local copy = {}
	done[value] = copy
	for key, item in value do
		copy[key] = deepClone(item, done)
	end
	return copy
end

--[[
	For the host: how a departure is going to end, before the next step decides it. Whoever leaves the server pays before
	his profile is closed. Changes nothing here.
]]
function Cases.preview(self: Cases, departure: EmergencyTypes.Departure, time: number): { Event }
	local copy: any = table.clone(self)
	copy.events = {}
	local done = {}
	for _, key in { "list", "_escaped", "_settled", "_watches" } do
		copy[key] = deepClone((self :: any)[key], done)
	end
	depart(copy, departure, time)
	return copy.events
end

local function progress(self: Cases, case: Case, mine: { [number]: Pose }, time: number, dt: number)
	case.age += dt
	local unseen = time - case.record.seenAt
	local request = case.request
	if unseen >= Cases.LOST and case.phase ~= "search" then
		-- Pushed out of view: what counts is how he drove before
		local speed = if case.shoved and case.mercy < MERCY then case.ownSpeed else case.record.speed
		local fast = request and request.seen >= HEARD and speed > math.max(request.speed * SLOWING, 6)
		if case.phase == "stop_request" and fast then
			case.fled = true -- drove off instead
			charge(self, case, "refusal", time)
		end
		case.flights += if case.fled then 1 else 0
		tell(self, case, "lost", "police.lost")
		drop(case, false)
		lose(case)
		unseen = time - case.record.seenAt
	end
	if unseen >= Search.TIME[Cases.force(case)] then
		getAway(self, case, time)
		return
	elseif case.age > Config.LONGEST then
		local doubt = case.wanted ~= nil
		if unseen <= 0 and not (doubt and case.level == 0) then
			breakOff(self, case, time)
		end
		if doubt then
			drop(case, true)
			lose(case) -- the car in view is not the one to charge
		end
		if doubt or unseen > 0 then
			getAway(self, case, time)
		end
		return
	end
	if unseen > 0 then
		return -- decisions about him need him in view
	end
	local record = case.record
	local distance = nearest(mine, record.position)
	local mayStop = Streets.mayStop(self.streets, record.spot)
	if case.phase == "pursuit" then
		case.chased += dt
		if case.chased > Config.CHASE[Cases.force(case)] then
			breakOff(self, case, time)
			return
		end
	elseif case.phase == "notice" then
		case.close = if distance < Config.REQUEST_REACH then case.close + dt else 0
		-- Is it him? First the officer tries to read the plate.
		if case.close > (if case.wanted then READ_TIME else 0) and mayStop then
			case.phase, case.asked = "stop_request", true
			case.request = { since = time, speed = record.speed, seen = 0 }
			tell(self, case, "stop_request", "police.stop_request")
		else
			case.waited += dt
			if case.waited > Config.NOTICE then
				breakOff(self, case, time)
				return
			end
		end
	elseif request and case.shoved and case.mercy < MERCY then
		case.mercy += dt
	elseif request and mayStop then
		request.seen += dt
		local slowing = record.speed < math.max(request.speed * SLOWING, 6)
		local patience = if slowing then Config.PATIENCE_SLOW else Config.PATIENCE
		if request.seen > patience and record.speed > ROLLING then
			case.fled, case.phase = true, "pursuit"
			charge(self, case, "refusal", time)
		end
	end
	if record.speed < ROLLING and case.phase ~= "notice" and distance < Config.REQUEST_REACH + 10 then
		case.still += dt
		local unread = case.wanted ~= nil and not record.description.plate -- the unit comes nearer first
		local quick = distance < STOP_REACH and not unread
		local enough = if not mayStop then NO_STOP_TIME elseif quick then STOP_TIME else WALK_TIME
		if case.still >= enough then
			local nothing = case.wanted ~= nil and case.level == 0
			closeSeen(self, case, if nothing then "released" elseif case.fled then "stopped" else "complied", time)
		end
	else
		case.still = 0
	end
end

-- `teams`: poses of the units on each case, by case id.
function Cases.step(
	self: Cases,
	time: number,
	dt: number,
	observations: EmergencyTypes.Observations,
	teams: { [number]: { [number]: Pose } }
)
	table.clear(self.events)
	if time < self._time then -- the clock was set back
		table.clear(self._settled)
		table.clear(self._escaped)
		table.clear(self._watches)
	end
	self._time = time
	for _, departure in observations.departures or {} do
		depart(self, departure, time)
	end
	local inView: { [number]: boolean } = {}
	for _, seen in observations.sightings do
		inView[seen.track] = true
	end
	for _, seen in observations.sightings do
		view(self, seen, inView)
	end
	for _, report in observations.reports do
		hear(self, report, time)
	end
	for _, case in table.clone(self.list) do
		progress(self, case, teams[case.id] or {}, time, dt)
	end
	for i = #self._escaped, 1, -1 do
		if time - self._escaped[i].at > Config.MEMORY then
			table.remove(self._escaped, i)
		end
	end
	for i = #self._settled, 1, -1 do
		-- Calls arrive up to half a minute after what they are about
		if time - self._settled[i].till > STALE then
			table.remove(self._settled, i)
		end
	end
	for track, watch in self._watches do
		if time - watch.time > STALE then
			self._watches[track] = nil
		end
	end
end

-- For staged scenes and tests: a case about a car in view, at any level.
function Cases.stage(self: Cases, seen: Sighting, level: number): Case
	local case = open(self, Knowledge.fromSighting(self.streets, seen), seen.track)
	case.level, case.told, case.fled, case.asked = level, level, level >= 2, level >= 2
	case.phase = if case.fled then "pursuit" else "notice"
	return case
end

return table.freeze(Cases)
