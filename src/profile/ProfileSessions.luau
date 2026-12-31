--!strict
--[[
	The life of a profile during one player visit: load with retries, autosave, final save with release.
	Free of Roblox APIs: `wait` yields the running thread, `spawn` starts one. load, run, save and close yield.

	While the profile cannot be loaded the visit is "temporary": the player can drive with a fresh profile that is
	never stored, so nothing on the server is overwritten. Purchases with Robux must be refused in that state.
	`run` keeps trying; when the real profile arrives it REPLACES visit.profile and onLoaded is called. Always read
	visit.profile anew instead of keeping a reference.

	A request may take arbitrarily long or never answer. It counts as failed after REQUEST_TIMEOUT; whatever it does
	later is harmless, because the store ignores overtaken saves and a late load gives its lock back.
	A profile without cars belongs to a new player; there is no other reliable sign of a first visit.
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
	lastSaved: number, -- `now` of the last confirmed save
	_leaving: boolean,
	_stored: boolean, -- result of `close`
}
export type Options = {
	store: ProfileStore.ProfileStore,
	create: () -> Profile.Profile, -- for temporary visits
	newSession: () -> string, -- globally unique
	now: () -> number, -- monotonic seconds
	wait: (seconds: number) -> (),
	spawn: (() -> ()) -> (),
	report: (key: string, message: string) -> (),
	onLoaded: (visit: Visit) -> (), -- a temporary visit became active
	onLost: (visit: Visit) -> (),
}
type Fields = { _options: Options, _open: { [Visit]: boolean }, _closing: boolean }

local ProfileSessions = {}
ProfileSessions.__index = ProfileSessions
export type ProfileSessions = typeof(setmetatable({} :: Fields, ProfileSessions))

ProfileSessions.LOAD_RETRY = 5 -- s
ProfileSessions.LOAD_ATTEMPTS = 6 -- a server the player has just left releases the profile within seconds
ProfileSessions.TEMPORARY_RETRY = 30 -- s
ProfileSessions.SAVE_RETRY = 15 -- s
ProfileSessions.REQUEST_TIMEOUT = 30 -- s
ProfileSessions.RELEASE_TIME = 24 -- s; Roblox ends a closing server after 30
local RELEASE_RETRY = 3 -- s after a failed release
local RELEASE_PATIENCE = 7 -- s until a second release starts next to one that does not answer
local POLL = 0.1 -- s

function ProfileSessions.new(options: Options): ProfileSessions
	return setmetatable({ _options = options, _open = {}, _closing = false } :: Fields, ProfileSessions)
end

-- Runs a store request in its own thread. nil = no answer in time.
local function request<T>(self: ProfileSessions, timeout: number, call: () -> T): T?
	local options = self._options
	local done, answer = false, nil :: T?
	options.spawn(function()
		answer = call()
		done = true
	end)
	local deadline = options.now() + timeout
	while not done and options.now() < deadline do
		options.wait(POLL)
	end
	return answer
end

-- Registers the visit at once, so that `close` works while it is still loading. Continue with `load`.
-- On a closing server the visit is closed from the beginning and nothing is loaded.
function ProfileSessions.open(self: ProfileSessions, key: string): Visit
	local visit: Visit = {
		key = key,
		session = self._options.newSession(),
		status = if self._closing then "closed" else "loading",
		lastSaved = self._options.now(),
		_leaving = self._closing,
		_stored = false,
	}
	if not self._closing then
		self._open[visit] = true
	end
	return visit
end

-- One attempt. Returns nil on success, otherwise the reason.
local function tryLoad(self: ProfileSessions, visit: Visit): string?
	local options = self._options
	local result = request(self, ProfileSessions.REQUEST_TIMEOUT, function(): ProfileStore.LoadResult
		local answer = options.store:load(visit.key, visit.session)
		-- `close` waits for the first load only. In an active visit the running release still needs the lock.
		if answer.ok and visit._leaving and visit.status ~= "loading" and visit.status ~= "active" then
			options.store:unlock(visit.key, visit.session)
		end
		return answer
	end)
	if visit._leaving and visit.status ~= "loading" then
		return "closed"
	elseif not result then
		options.report(visit.key, "load: no answer")
		return "timeout"
	elseif not result.ok then
		options.report(visit.key, `load: {result.code}, {result.message}`)
		return result.code
	end
	visit.profile, visit.problem = result.profile, nil
	visit.lastSaved = options.now()
	visit.status = "active" -- a waiting `close` releases the lock now
	return nil
end

-- Yields until the visit is active or temporary, or closed because the player left meanwhile.
function ProfileSessions.load(self: ProfileSessions, visit: Visit)
	local problem: string? = "unavailable"
	for attempt = 1, ProfileSessions.LOAD_ATTEMPTS do
		if visit._leaving then
			break
		end
		problem = tryLoad(self, visit)
		if not problem then
			return
		elseif problem == "unreadable" or problem == "timeout" then
			break -- do not keep the player waiting; `run` tries again
		elseif attempt < ProfileSessions.LOAD_ATTEMPTS and not visit._leaving then
			self._options.wait(ProfileSessions.LOAD_RETRY)
		end
	end
	if visit.status == "closed" then
		return
	end
	visit.problem = problem
	if not visit._leaving then
		visit.profile = self._options.create()
	end
	visit.status = "temporary" -- if the player is leaving, `close` finishes the visit
end

local function save(
	self: ProfileSessions,
	visit: Visit,
	release: boolean,
	timeout: number
): "ok" | ProfileStore.SaveCode
	local options = self._options
	local result = request(self, timeout, function(): ProfileStore.SaveResult
		return options.store:save(visit.key, visit.session, visit.profile :: Profile.Profile, release)
	end)
	if not result then
		options.report(visit.key, "save: no answer")
		return "unavailable"
	elseif not result.ok then
		options.report(visit.key, `save: {result.code}, {result.message}`)
		return result.code
	end
	visit.lastSaved = options.now()
	return "ok"
end

-- Saves now, for example after a purchase. Returns true when the current state, or a newer one, is stored.
function ProfileSessions.save(self: ProfileSessions, visit: Visit): boolean
	if visit.status ~= "active" or visit._leaving then
		return false
	end
	local code = save(self, visit, false, ProfileSessions.REQUEST_TIMEOUT)
	-- While leaving, "lost" only means that the release was faster.
	if code == "lost" and visit.status == "active" and not visit._leaving then
		visit.status, visit.problem = "lost", "lost"
		self._options.onLost(visit)
	end
	return code == "ok"
end

-- Autosave loop, and further load attempts of a temporary visit. Run in its own thread; ends with the visit.
function ProfileSessions.run(self: ProfileSessions, visit: Visit)
	local pause = ProfileStore.SAVE_INTERVAL
	while true do
		local temporary = visit.status == "temporary" and visit.problem ~= "unreadable"
		self._options.wait(if temporary then ProfileSessions.TEMPORARY_RETRY else pause)
		if visit._leaving or not (temporary or visit.status == "active") then
			return
		elseif temporary then
			local problem = tryLoad(self, visit)
			if not problem and not visit._leaving then
				self._options.onLoaded(visit)
			elseif problem and visit.status == "temporary" then
				visit.problem = problem
			end
		else
			local stored = ProfileSessions.save(self, visit)
			pause = if stored then ProfileStore.SAVE_INTERVAL else ProfileSessions.SAVE_RETRY
		end
	end
end

--[[
	Ends the visit: from here on the profile must not change. Yields until the final save is confirmed or the
	time is up. Returns whether everything was stored. Safe to call twice; the second call waits for the first.
	It does not wait for a running autosave: once the release is written, an older save is refused.
]]
function ProfileSessions.close(self: ProfileSessions, visit: Visit): boolean
	local options = self._options
	local deadline = options.now() + ProfileSessions.RELEASE_TIME
	if visit._leaving then
		while self._open[visit] and options.now() < deadline do
			options.wait(POLL)
		end
		return visit._stored
	end
	visit._leaving = true
	while visit.status == "loading" and options.now() < deadline do
		options.wait(POLL)
	end
	-- A temporary visit may still own a lock, if a load was written but its answer got lost.
	local unlockOnly = visit.status == "temporary"
	local finished = not (unlockOnly or visit.status == "active")
	local nextAttempt = options.now()
	while not finished and options.now() < deadline do
		if options.now() >= nextAttempt then
			nextAttempt = options.now() + RELEASE_PATIENCE
			options.spawn(function()
				local rest = deadline - options.now()
				if unlockOnly then
					local done = request(self, rest, function()
						return options.store:unlock(visit.key, visit.session)
					end)
					finished = finished or done == true
				else
					local code = save(self, visit, true, rest)
					if finished then
						return
					elseif code == "invalid" then
						unlockOnly = true -- nothing can be stored, but the next server should not have to wait
					else
						finished = code ~= "unavailable"
						visit._stored = code == "ok"
					end
					visit.problem = if visit._stored then nil else code
				end
				nextAttempt = math.min(nextAttempt, options.now() + RELEASE_RETRY)
			end)
		end
		options.wait(POLL)
	end
	visit.status = "closed"
	self._open[visit] = nil
	return visit._stored
end

-- For a closing server: refuses new visits and ends all others at the same time.
function ProfileSessions.closeAll(self: ProfileSessions)
	self._closing = true
	for visit in table.clone(self._open) do
		self._options.spawn(function()
			ProfileSessions.close(self, visit)
		end)
	end
	local deadline = self._options.now() + ProfileSessions.RELEASE_TIME + 2
	while next(self._open) and self._options.now() < deadline do
		self._options.wait(POLL)
	end
end

return table.freeze(ProfileSessions)
