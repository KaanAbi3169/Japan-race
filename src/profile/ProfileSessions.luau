--!strict
--[[
	The life of a profile during one player visit: load with retries, autosave, final save with release.
	Free of Roblox APIs: `wait` yields the running thread, everything else is plain code. open, run and close yield.

	If a profile cannot be loaded the visit is "temporary": the player can drive with a fresh profile that is never
	stored, so nothing on the server is overwritten. Purchases with Robux must be refused in that state.
]]
local Profile = require("./Profile")
local ProfileStore = require("./ProfileStore")

-- "lost": another server took the profile over, this copy is outdated and must not be used any more.
export type Status = "loading" | "active" | "temporary" | "lost" | "closed"
export type Visit = {
	key: string,
	session: string,
	status: Status,
	profile: Profile.Profile?, -- nil while loading or when the player left during loading
	problem: string?, -- why the visit is temporary or lost
	isNew: boolean,
	lastSaved: number, -- `now` of the last confirmed save
	_leaving: boolean,
	_saving: boolean,
}
export type Options = {
	store: ProfileStore.ProfileStore,
	create: () -> Profile.Profile, -- for temporary visits
	newSession: () -> string, -- globally unique
	now: () -> number, -- monotonic seconds
	wait: (seconds: number) -> (),
	report: (key: string, message: string) -> (),
	onLost: (visit: Visit) -> (),
}
type Fields = { _options: Options, _open: { [Visit]: boolean } }

local ProfileSessions = {}
ProfileSessions.__index = ProfileSessions
export type ProfileSessions = typeof(setmetatable({} :: Fields, ProfileSessions))

ProfileSessions.LOAD_RETRY = 5 -- s
ProfileSessions.LOAD_ATTEMPTS = 6 -- a server the player has just left releases the profile within seconds
ProfileSessions.SAVE_RETRY = 15 -- s
ProfileSessions.RELEASE_TIME = 24 -- s; Roblox ends a closing server after 30
local RELEASE_RETRY = 3 -- s
local POLL = 0.1 -- s

function ProfileSessions.new(options: Options): ProfileSessions
	return setmetatable({ _options = options, _open = {} } :: Fields, ProfileSessions)
end

-- Registers the visit at once, so that `close` works while it is still loading. Continue with `load`.
function ProfileSessions.open(self: ProfileSessions, key: string): Visit
	local visit: Visit = {
		key = key,
		session = self._options.newSession(),
		status = "loading",
		isNew = false,
		lastSaved = self._options.now(),
		_leaving = false,
		_saving = false,
	}
	self._open[visit] = true
	return visit
end

-- Yields until the visit is active or temporary, or closed because the player left meanwhile.
function ProfileSessions.load(self: ProfileSessions, visit: Visit)
	local options = self._options
	local problem = "unavailable"
	for attempt = 1, ProfileSessions.LOAD_ATTEMPTS do
		if visit._leaving then
			break
		end
		local result = options.store:load(visit.key, visit.session)
		if result.ok then
			visit.profile, visit.isNew = result.profile, result.isNew
			visit.lastSaved = options.now()
			visit.status = "active" -- a waiting `close` releases the lock now
			return
		end
		options.report(visit.key, `load {attempt}: {result.code}, {result.message}`)
		problem = result.code
		if result.code == "unreadable" then
			break
		elseif attempt < ProfileSessions.LOAD_ATTEMPTS and not visit._leaving then
			options.wait(ProfileSessions.LOAD_RETRY)
		end
	end
	visit.problem = problem
	if visit._leaving then
		visit.status = "temporary" -- without a profile, `close` finishes the visit
		return
	end
	visit.profile = options.create()
	visit.isNew = true
	visit.status = "temporary"
end

local function save(self: ProfileSessions, visit: Visit, release: boolean): ProfileStore.SaveResult
	visit._saving = true
	local result = self._options.store:save(visit.key, visit.session, visit.profile :: Profile.Profile, release)
	visit._saving = false
	if result.ok then
		visit.lastSaved = self._options.now()
	else
		self._options.report(visit.key, `save: {result.code}, {result.message}`)
	end
	return result
end

--[[
	Saves now, for example after a purchase. Returns true when the current state is stored.
	A save that is already running took an older snapshot, so this one waits and saves again.
]]
function ProfileSessions.save(self: ProfileSessions, visit: Visit): boolean
	while visit._saving do
		self._options.wait(POLL)
	end
	if visit.status ~= "active" or visit._leaving then
		return false
	end
	local result = save(self, visit, false)
	if not result.ok and result.code == "lost" and visit.status == "active" then
		visit.status, visit.problem = "lost", "lost"
		if not visit._leaving then
			self._options.onLost(visit)
		end
	end
	return result.ok
end

-- Autosave loop, run in its own thread; ends with the visit.
function ProfileSessions.run(self: ProfileSessions, visit: Visit)
	local pause = ProfileStore.SAVE_INTERVAL
	while true do
		self._options.wait(pause)
		if visit.status ~= "active" or visit._leaving then
			return
		end
		pause = if ProfileSessions.save(self, visit) then ProfileStore.SAVE_INTERVAL else ProfileSessions.SAVE_RETRY
	end
end

--[[
	Ends the visit: from here on the profile must not change. Yields until the final save is confirmed or the
	time is up. Returns whether nothing was lost. Safe to call twice; the second call waits for the first.
]]
function ProfileSessions.close(self: ProfileSessions, visit: Visit): boolean
	local options = self._options
	local deadline = options.now() + ProfileSessions.RELEASE_TIME
	if visit._leaving then
		while self._open[visit] and options.now() < deadline do
			options.wait(POLL)
		end
		return not self._open[visit] and visit.problem == nil
	end
	visit._leaving = true
	while (visit.status == "loading" or visit._saving) and options.now() < deadline do
		options.wait(POLL)
	end
	if visit.status == "temporary" and visit.problem == "unavailable" then
		-- The load may have been written although its answer got lost.
		options.store:unlock(visit.key, visit.session)
	end
	local stored = false
	while visit.status == "active" and not stored do
		local result = save(self, visit, true)
		stored = result.ok
		if not result.ok and (result.code ~= "unavailable" or options.now() + RELEASE_RETRY >= deadline) then
			visit.problem = result.code
			break
		elseif not stored then
			options.wait(RELEASE_RETRY)
		end
	end
	visit.status = "closed"
	self._open[visit] = nil
	return stored
end

-- For a closing server: ends all visits at the same time. `spawn` starts a thread.
function ProfileSessions.closeAll(self: ProfileSessions, spawn: (() -> ()) -> ())
	for visit in table.clone(self._open) do
		spawn(function()
			ProfileSessions.close(self, visit)
		end)
	end
	local deadline = self._options.now() + ProfileSessions.RELEASE_TIME + 2
	while next(self._open) and self._options.now() < deadline do
		self._options.wait(POLL)
	end
end

return table.freeze(ProfileSessions)
