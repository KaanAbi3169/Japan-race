--!strict
local Profile = require("../src/profile/Profile")
local ProfileSessions = require("../src/profile/ProfileSessions")
local ProfileStore = require("../src/profile/ProfileStore")
local SaveSchema = require("../src/core/SaveSchema")
local T = require("./support/T")

local EPOCH = 1_798_000_000

-- Virtual time: threads sleep in a list, the data store answers after `latency`.
local time = 0
local sleeping: { { at: number, thread: thread } } = {}
local function wait(seconds: number)
	table.insert(sleeping, { at = time + seconds, thread = coroutine.running() })
	coroutine.yield()
end
local function spawn(fn: () -> ())
	local thread = coroutine.create(fn)
	local ok, message = coroutine.resume(thread)
	assert(ok, message)
end
local function advance(seconds: number)
	local stop = time + seconds
	while true do
		local first: number? = nil
		for i, item in sleeping do
			if item.at <= stop and (not first or item.at < sleeping[first].at) then
				first = i
			end
		end
		if not first then
			break
		end
		local item = table.remove(sleeping, first) :: any
		time = math.max(time, item.at)
		local ok, message = coroutine.resume(item.thread)
		assert(ok, message)
	end
	time = stop
end

local documents: { [string]: any } = {}
local failure = "no"
local latency = 0.2
local backend: ProfileStore.Backend = {
	update = function(key, transform)
		local mode = failure
		wait(latency)
		if mode == "before" then
			return false, "outage"
		end
		local old = documents[key]
		local new = transform(if old == nil then nil else (SaveSchema.copy(old)))
		if new ~= nil then
			documents[key] = (SaveSchema.copy(new))
		end
		wait(latency)
		if mode == "after" then
			return false, "answer lost"
		end
		return true, nil
	end,
}

local serial = 0
local lost: { ProfileSessions.Visit } = {}
local function server(): ProfileSessions.ProfileSessions
	return ProfileSessions.new({
		store = ProfileStore.new(backend, function()
			return EPOCH + time
		end, function(now)
			return Profile.new(now, 1000, 2)
		end),
		create = function()
			return Profile.new(EPOCH, 1000, 2)
		end,
		newSession = function()
			serial += 1
			return `s{serial}`
		end,
		now = function()
			return time
		end,
		wait = wait,
		report = function() end,
		onLost = function(visit)
			table.insert(lost, visit)
		end,
	})
end

local function reset()
	documents, failure, latency, sleeping, lost = {}, "no", 0.2, {}, {}
end
local function join(host: ProfileSessions.ProfileSessions, key: string): ProfileSessions.Visit
	local visit = host:open(key)
	spawn(function()
		host:load(visit)
		host:run(visit)
	end)
	return visit
end
local function earn(visit: ProfileSessions.Visit, amount: number)
	assert(Profile.credit(visit.profile :: Profile.Profile, amount, "race", EPOCH) == nil)
end
local function leave(host: ProfileSessions.ProfileSessions, visit: ProfileSessions.Visit): { stored: boolean? }
	local answer: { stored: boolean? } = {}
	spawn(function()
		answer.stored = host:close(visit)
	end)
	return answer
end
local function moneyOf(visit: ProfileSessions.Visit): number
	return (visit.profile :: Profile.Profile).money
end

T.test("money survives leaving and joining another server at once", function()
	reset()
	local a, b = server(), server()
	local first = join(a, "p")
	advance(1)
	T.equal(first.status, "active")
	T.truthy(first.isNew)
	earn(first, 500)
	local answer = leave(a, first)
	local second = join(b, "p")
	advance(20)
	T.equal(answer.stored, true)
	T.equal(second.status, "active")
	T.equal(second.isNew, false)
	T.equal(moneyOf(second), 1500)
end)

T.test("autosave limits the loss of a crashed server", function()
	reset()
	local first = join(server(), "p")
	advance(1)
	earn(first, 500)
	advance(ProfileStore.SAVE_INTERVAL + 1)
	earn(first, 7)
	sleeping = {} -- the server is gone
	local early = join(server(), "p")
	advance(60)
	T.equal(early.status, "temporary", "the lock of the crashed server still counts")
	T.equal(early.problem, "locked")
	advance(ProfileStore.LOCK_TIMEOUT)
	local later = join(server(), "p")
	advance(5)
	T.equal(later.status, "active")
	T.equal(moneyOf(later), 1500)
end)

T.test("without a data store the visit is temporary and writes nothing", function()
	reset()
	failure = "before"
	local host = server()
	local visit = join(host, "p")
	advance(60)
	T.equal(visit.status, "temporary")
	T.equal(moneyOf(visit), 1000)
	failure = "no"
	earn(visit, 99)
	advance(500)
	local answer = leave(host, visit)
	advance(30)
	T.equal(answer.stored, false)
	T.equal(documents.p, nil)
end)

T.test("a load with a lost answer leaves no lock behind", function()
	reset()
	failure = "after"
	local host = server()
	local visit = join(host, "p")
	advance(60)
	T.equal(visit.status, "temporary")
	T.truthy(documents.p.lock)
	failure = "no"
	leave(host, visit)
	advance(5)
	T.equal(documents.p.lock, nil)
	local again = join(server(), "p")
	advance(2)
	T.equal(again.status, "active")
end)

T.test("an unreadable profile is never overwritten", function()
	reset()
	documents.p = { version = 999, data = {} }
	local host = server()
	local visit = join(host, "p")
	advance(300)
	T.equal(visit.status, "temporary")
	T.equal(visit.problem, "unreadable")
	leave(host, visit)
	advance(30)
	T.equal(documents.p.version, 999)
	T.equal(documents.p.lock, nil)
end)

T.test("leaving while the profile loads releases it", function()
	reset()
	latency = 3
	local host = server()
	local visit = join(host, "p")
	advance(1)
	leave(host, visit)
	advance(30)
	T.equal(visit.status, "closed")
	T.truthy(documents.p)
	T.equal(documents.p.lock, nil)
end)

T.test("leaving during an autosave stores the latest state", function()
	reset()
	local host = server()
	local visit = join(host, "p")
	advance(1)
	latency = 4
	spawn(function()
		host:save(visit)
	end)
	advance(1)
	earn(visit, 500)
	local answer = leave(host, visit)
	advance(30)
	T.equal(answer.stored, true)
	T.equal(documents.p.data.money, 1500)
	T.equal(documents.p.lock, nil)
end)

T.test("the final save survives a short outage and an unanswered release", function()
	for _, mode in { "before", "after" } do
		reset()
		local host = server()
		local visit = join(host, "p")
		advance(1)
		earn(visit, 500)
		failure = mode
		local answer = leave(host, visit)
		advance(8)
		failure = "no"
		advance(20)
		T.equal(answer.stored, true, mode)
		T.equal(documents.p.data.money, 1500, mode)
		T.equal(documents.p.lock, nil, mode)
	end
end)

T.test("a takeover is reported once and the outdated copy is not saved", function()
	reset()
	local host = server()
	local visit = join(host, "p")
	advance(1)
	earn(visit, 500)
	documents.p.lock = { session = "other", time = EPOCH + time }
	advance(1000)
	T.equal(visit.status, "lost")
	T.equal(#lost, 1)
	local answer = leave(host, visit)
	advance(30)
	T.equal(answer.stored, false)
	T.equal(documents.p.data.money, 1000)
	T.equal(documents.p.lock.session, "other")
end)

T.test("a closing server stores everybody within 30 s, even in an outage it returns in time", function()
	for _, mode in { "no", "before" } do
		reset()
		local host = server()
		local visits = {}
		for i = 1, 20 do
			visits[i] = join(host, `p{i}`)
		end
		advance(2)
		for i, visit in visits do
			earn(visit, i)
		end
		failure = mode
		-- PlayerRemoving fires for some players as well
		leave(host, visits[1])
		local started, finished = time, nil :: number?
		spawn(function()
			host:closeAll(spawn)
			finished = time
		end)
		advance(60)
		T.truthy(finished and finished - started < 30, `{mode}: {finished}`)
		for i, visit in visits do
			T.equal(visit.status, "closed")
			if mode == "no" then
				T.equal(documents[`p{i}`].data.money, 1000 + i)
				T.equal(documents[`p{i}`].lock, nil)
			end
		end
	end
end)

T.finish()
