--!strict
local Profile = require("../src/profile/Profile")
local ProfileStore = require("../src/profile/ProfileStore")
local SaveSchema = require("../src/core/SaveSchema")
local T = require("./support/T")

type Fake = {
	backend: ProfileStore.Backend,
	documents: { [string]: any },
	fail: "no" | "before" | "after",
	writes: number,
}

-- Behaves like UpdateAsync: copies both ways, calls the transform twice, can fail before or after the write.
local function fake(): Fake
	local self = { documents = {}, fail = "no", writes = 0 } :: any
	self.backend = {
		update = function(key: string, transform: (any) -> any): (boolean, string?)
			if self.fail == "before" then
				return false, "outage"
			end
			local function run(): any
				local old = self.documents[key]
				return transform(if old == nil then nil else (SaveSchema.copy(old)))
			end
			run()
			local new = run()
			if new ~= nil then
				local copy, problem = SaveSchema.copy(new)
				assert(not problem, problem)
				self.documents[key] = copy
				self.writes += 1
			end
			if self.fail == "after" then
				return false, "answer lost"
			end
			return true, nil
		end,
	}
	return self
end

local now = 1_000_000
local function clock(): number
	return now
end
local function create(t: number): Profile.Profile
	return Profile.new(t, 1000, 2)
end

local function must(result: ProfileStore.LoadResult): Profile.Profile
	if not result.ok then
		error(`load failed: {result.code} {result.message}`, 2)
	end
	return result.profile
end

local function code(result: any): string
	return if result.ok then "ok" else result.code
end

T.test("new player, save, leave, return", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	local first = store:load("p", "s1")
	T.truthy(first.ok and first.isNew)
	local p = must(first)
	Profile.credit(p, 50, "race", now)
	T.equal(code(store:save("p", "s1", p, true)), "ok")
	local second = store:load("p", "s2")
	T.truthy(second.ok and not second.isNew)
	T.equal(must(second).money, 1050)
end)

T.test("a second server waits until the first releases the profile", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	local p = must(store:load("p", "s1"))
	T.equal(code(store:load("p", "s2")), "locked")
	T.equal(code(store:save("p", "s1", p, true)), "ok")
	T.equal(code(store:load("p", "s2")), "ok")
end)

T.test("a crashed server blocks only until the timeout and can never write again", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	local old = must(store:load("p", "s1"))
	now += ProfileStore.LOCK_TIMEOUT - 1
	T.equal(code(store:load("p", "s2")), "locked")
	now += 1
	local new = must(store:load("p", "s2"))
	Profile.credit(old, 999, "ghost", now)
	T.equal(code(store:save("p", "s1", old)), "lost")
	T.equal(code(store:save("p", "s1", old, true)), "lost")
	T.equal(code(store:save("p", "s2", new, true)), "ok")
	T.equal(must(store:load("p", "s3")).money, 1000)
end)

T.test("saving renews the lock", function()
	local store = ProfileStore.new(fake().backend, clock, create)
	local p = must(store:load("p", "s1"))
	for _ = 1, 4 do
		now += ProfileStore.LOCK_TIMEOUT * 0.6
		T.equal(code(store:load("p", "s2")), "locked")
		T.equal(code(store:save("p", "s1", p)), "ok")
	end
end)

T.test("a lock from the far future does not block a profile for good", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	must(store:load("p", "s1"))
	db.documents.p.lock.time = now + 1e6
	T.equal(code(store:load("p", "s2")), "ok")
end)

T.test("unreadable data is reported and never overwritten", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	for _, stored in { { version = 99, data = { a = 1 } }, { junk = true }, "text" } :: { any } do
		db.documents.p = stored
		T.equal(code(store:load("p", "s1")), "unreadable")
		T.equal(db.documents.p, stored)
	end
	T.equal(db.writes, 0)
end)

T.test("lost answers: repeating load, save and release is safe", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	db.fail = "after"
	T.equal(code(store:load("p", "s1")), "unavailable")
	db.fail = "no"
	local p = must(store:load("p", "s1"))
	Profile.credit(p, 7, "race", now)
	db.fail = "after"
	T.equal(code(store:save("p", "s1", p, true)), "unavailable")
	db.fail = "no"
	T.equal(code(store:save("p", "s1", p, true)), "ok")
	local q = must(store:load("p", "s2"))
	T.equal(q.money, 1007)
	T.equal(code(store:save("p", "s1", p, true)), "lost", "but not once somebody else has it")
end)

T.test("an invalid profile is not written", function()
	local db = fake()
	local store = ProfileStore.new(db.backend, clock, create)
	local p = must(store:load("p", "s1"))
	local writes = db.writes
	p.money += 1 -- bypasses the ledger
	T.equal(code(store:save("p", "s1", p)), "invalid")
	T.equal(db.writes, writes)
end)

-- Random servers that crash, fail and come back. Confirmed progress must never be lost or duplicated.
T.test("chaos: confirmed money is never lost, unconfirmed money never appears twice", function()
	math.randomseed(7)
	local confirmedLoads, takeovers = 0, 0
	for _ = 1, 40 do
		local db = fake()
		local store = ProfileStore.new(db.backend, clock, create)
		local live: { [string]: { profile: Profile.Profile, attempted: number } } = {}
		local confirmed, attempted, visits = 0, 0, 0 -- money earned: surely stored, at most stored
		for _ = 1, 150 do
			now += if math.random() < 0.1 then 700 else math.random(1, 120) -- sometimes a server hangs
			local dice = math.random()
			db.fail = if dice < 0.1 then "before" elseif dice < 0.2 then "after" else "no"
			local session, entry = next(live)
			local action = math.random()
			if not session or action < 0.25 then
				visits += 1
				local id = `v{visits}`
				local result = store:load("p", id)
				if result.ok then
					local earned = result.profile.earned
					T.between(earned, confirmed, attempted, "loaded state")
					confirmed, attempted = earned, earned
					confirmedLoads += 1
					if session then
						takeovers += 1
					end
					live[id] = { profile = result.profile, attempted = earned }
				end
			elseif action < 0.35 then
				live[session] = nil -- crash
			else
				assert(entry)
				Profile.credit(entry.profile, math.random(1, 9), "race", now)
				local release = action > 0.85
				local result = store:save("p", session, entry.profile, release)
				if result.ok then
					confirmed, attempted = entry.profile.earned, entry.profile.earned
				elseif result.code == "unavailable" then
					local owner = db.documents.p and db.documents.p.lock
					if owner and owner.session == session or db.fail == "after" then
						attempted = math.max(attempted, entry.profile.earned)
					end
				end
				if release or (not result.ok and result.code == "lost") then
					live[session] = nil
				end
			end
		end
	end
	T.truthy(confirmedLoads > 100, `only {confirmedLoads} loads`)
	T.truthy(takeovers > 0, "no takeover happened")
end)

T.finish()
