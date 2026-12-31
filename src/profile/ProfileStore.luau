--!strict
--[[
	Loads and saves profiles so that exactly one server owns a profile at a time (session lock).
	Stored document: { version, data, lock = { session, time }?, releasedBy = session? }.

	Backend contract (Roblox: GlobalDataStore:UpdateAsync inside pcall):
	  update(key, transform) -> (true) | (false, message)
	  `transform(old)` returns the new document or nil to write nothing. It may be called several times and must
	  not yield, so every call sets the result again.
	Saves of one session are numbered. Requests may overtake each other; an older snapshot never replaces a newer one.
	A failed update may still have been written. That is safe: a save always writes the complete state, and a
	repeated load by the same session gets its own lock again.
]]
local Profile = require("./Profile")
local Workshop = require("./Workshop")

export type Backend = { update: (key: string, transform: (old: any) -> any) -> (boolean, string?) }
export type LoadCode = "locked" | "unavailable" | "unreadable"
export type LoadResult = { ok: true, profile: Profile.Profile } | { ok: false, code: LoadCode, message: string }
-- "lost": another server owns the profile now. Stop saving and end the player's session.
export type SaveCode = "lost" | "unavailable" | "invalid"
export type SaveResult = { ok: true } | { ok: false, code: SaveCode, message: string }

type Fields = {
	_backend: Backend,
	_clock: () -> number,
	_create: (now: number) -> Profile.Profile,
	lockTimeout: number,
	_sequence: number,
}

local ProfileStore = {}
ProfileStore.__index = ProfileStore
export type ProfileStore = typeof(setmetatable({} :: Fields, ProfileStore))

ProfileStore.LOCK_TIMEOUT = 600 -- s without a save after which a lock counts as left over from a crash
ProfileStore.SAVE_INTERVAL = 120 -- s, several attempts fit into the timeout

-- clock: unix seconds shared by all servers. create: a new player's profile.
function ProfileStore.new(
	backend: Backend,
	clock: () -> number,
	create: (now: number) -> Profile.Profile,
	lockTimeout: number?
): ProfileStore
	return setmetatable(
		{
			_backend = backend,
			_clock = function()
				return math.floor(clock()) -- stored dates are whole seconds
			end,
			_create = create,
			_sequence = 0,
			lockTimeout = lockTimeout or ProfileStore.LOCK_TIMEOUT,
		} :: Fields,
		ProfileStore
	)
end

local function ownerOf(document: any): (string?, number)
	local lock = if type(document) == "table" then document.lock else nil
	if type(lock) == "table" and type(lock.session) == "string" and type(lock.time) == "number" then
		return lock.session, lock.time
	end
	return nil, 0
end

-- session: unique per player visit, not per server.
function ProfileStore.load(self: ProfileStore, key: string, session: string): LoadResult
	local result: LoadResult?
	local ok, message = self._backend.update(key, function(old)
		local now = self._clock()
		local owner, since = ownerOf(old)
		-- abs: a lock from the far future (broken clock) must not block forever
		if owner and owner ~= session and math.abs(now - since) < self.lockTimeout then
			result = { ok = false :: false, code = "locked" :: LoadCode, message = "in use by another server" }
			return nil
		end
		local profile: Profile.Profile?, problem: string?
		if old == nil then
			profile = self._create(now)
		else
			profile, problem = Profile.unpack(old)
			if profile then
				Workshop.mend(profile, now)
			end
		end
		local document: any
		if profile then
			document, problem = Profile.pack(profile)
		end
		if not profile or not document then
			-- Never overwrite what this build cannot read.
			result = { ok = false :: false, code = "unreadable" :: LoadCode, message = tostring(problem) }
			return nil
		end
		-- A repeated load of the same visit must not make an older save acceptable again.
		local sequence = if owner == session then old.lock.sequence else nil
		document.lock = { session = session, time = now, sequence = sequence }
		result = { ok = true :: true, profile = profile }
		return document
	end)
	if not ok then
		return { ok = false :: false, code = "unavailable" :: LoadCode, message = tostring(message) }
	end
	return result or { ok = false :: false, code = "unavailable" :: LoadCode, message = "no answer" }
end

-- release: last save of this visit, frees the profile for the next server.
function ProfileStore.save(
	self: ProfileStore,
	key: string,
	session: string,
	profile: Profile.Profile,
	release: boolean?
): SaveResult
	-- Snapshot first: the backend may call back later, when the profile has already changed again.
	local packed, problem = Profile.pack(profile)
	if not packed then
		return { ok = false :: false, code = "invalid" :: SaveCode, message = tostring(problem) }
	end
	self._sequence += 1
	local sequence = self._sequence
	local lost = false
	local ok, message = self._backend.update(key, function(old)
		lost = ownerOf(old) ~= session
		if lost then
			-- Repeated release after an answer that got lost: the first attempt was written.
			lost = not (release and type(old) == "table" and old.lock == nil and old.releasedBy == session)
			return nil
		elseif not release and type(old.lock.sequence) == "number" and old.lock.sequence > sequence then
			return nil -- a newer state is stored already
		end
		local document = table.clone(packed) :: any
		if release then
			document.releasedBy = session
		else
			document.lock = { session = session, time = self._clock(), sequence = sequence }
		end
		return document
	end)
	if not ok then
		return { ok = false :: false, code = "unavailable" :: SaveCode, message = tostring(message) }
	elseif lost then
		return { ok = false :: false, code = "lost" :: SaveCode, message = "another server owns the profile" }
	end
	return { ok = true :: true }
end

-- Gives a lock back without touching the data: for a load whose answer got lost but that was written after all.
function ProfileStore.unlock(self: ProfileStore, key: string, session: string): boolean
	return (
		self._backend.update(key, function(old)
			if ownerOf(old) ~= session then
				return nil
			end
			local document = table.clone(old)
			document.lock = nil
			return document
		end)
	)
end

return table.freeze(ProfileStore)
