--!strict
local Course = require("../src/race/Course")
local Layout = require("../src/world/ProvingGroundLayout")
local Race = require("../src/race/Race")
local Rewards = require("../src/race/Rewards")
local T = require("./support/T")
local Track = require("../src/world/Track")

local function gate(z: number): Course.Gate
	return { center = vector.create(0, 0, z), forward = vector.create(0, 0, -1), halfWidth = 5, height = 8 }
end
-- 1000 m straight, drives towards -Z
local SPRINT = Course.new("sprint", false, { gate(0), gate(-500), gate(-1000) })

local function sprint(greenAt: number): Race.Race
	return Race.new(SPRINT, { laps = 1, greenAt = greenAt, timeLimit = 200, graceAfterFirst = 20 })
end

-- Constant speed from 10 m before the line, starting at green.
local function drive(race: Race.Race, id: string, speed: number, rate: number, untilTime: number, x: number?)
	for i = 1, untilTime * rate do
		local t = i / rate
		Race.sample(race, id, vector.create(x or 0, 0, 10 - speed * t), race.greenAt + t)
	end
end

T.test("the time does not depend on the sampling rate", function()
	for _, rate in { 5, 20, 60, 240 } do
		local race = sprint(100)
		Race.join(race, "a", 80)
		Race.sample(race, "a", vector.create(0, 0, 10), 100)
		drive(race, "a", 50, rate, 25)
		local entrant = assert(Race.find(race, "a"))
		T.equal(entrant.status, "finished", `{rate} Hz`)
		T.near(entrant.finishTime :: number, 1010 / 50, 1e-6, `{rate} Hz`)
	end
end)

T.test("gates count only in order, forwards and inside their width", function()
	local function passed(points: { vector }): number
		local race = sprint(0)
		Race.join(race, "a", 1e6)
		for i, point in points do
			Race.sample(race, "a", point, i * 10)
		end
		return (assert(Race.find(race, "a"))).passed
	end
	local function at(x: number, y: number, z: number): vector
		return vector.create(x, y, z)
	end
	T.equal(passed({ at(0, 0, 5), at(0, 0, -5) }), 1)
	T.equal(passed({ at(0, 0, -5), at(0, 0, 5) }), 0, "backwards")
	T.equal(passed({ at(6, 0, 5), at(6, 0, -5) }), 0, "beside the gate")
	T.equal(passed({ at(0, 20, 5), at(0, 20, -5) }), 0, "above the gate")
	T.equal(passed({ at(9, 0, 5), at(9, 0, -490), at(0, 0, -490), at(0, 0, -510) }), 0, "start line skipped")
	T.equal(passed({ at(0, 0, 5), at(0, 0, -5), at(9, 0, -490), at(9, 0, -900), at(0, 0, -1100) }), 1, "gate 2 cut")
	T.equal(passed({ at(0, 0, 5), at(0, 0, 0), at(0, 0, -5) }), 1, "stopping on the line counts once")
	T.equal(passed({ at(0, 0, 5), at(0, 0, -1005) }), 3, "one long movement")
end)

T.test("impossible sectors disqualify, a server reset crosses nothing", function()
	local race = sprint(0)
	Race.join(race, "cheat", 80)
	Race.join(race, "reset", 80)
	for _, id in { "cheat", "reset" } do
		Race.sample(race, id, vector.create(0, 0, 5), 1)
		Race.sample(race, id, vector.create(0, 0, -5), 2)
	end
	Race.moved(race, "reset")
	Race.sample(race, "cheat", vector.create(0, 0, -505), 3)
	Race.sample(race, "reset", vector.create(0, 0, -505), 3)
	T.equal((assert(Race.find(race, "cheat"))).status, "disqualified")
	T.equal((assert(Race.find(race, "reset"))).status, "racing")
	T.equal((assert(Race.find(race, "reset"))).passed, 1)
end)

T.test("a jump start costs time but waiting on the grid does not", function()
	local race = sprint(10)
	Race.join(race, "early", 80)
	Race.join(race, "calm", 80)
	for i = 0, 100 do
		local t = i / 10
		Race.sample(race, "early", vector.create(0, 0, 10 - math.max(0, t - 9) * 5), t)
		Race.sample(race, "calm", vector.create(0.1 * (i % 2), 0, 10), t)
	end
	T.equal((assert(Race.find(race, "early"))).penalty, Race.JUMP_START_PENALTY)
	T.equal((assert(Race.find(race, "calm"))).penalty, 0)
	drive(race, "early", 50, 20, 25)
	drive(race, "calm", 45, 20, 25)
	Race.step(race, 60)
	local standings = Race.standings(race)
	T.equal(standings[1].id, "calm", "the penalty decides the order")
	T.near(standings[2].time :: number, 1010 / 50 + 5, 0.1)
end)

T.test("order while racing, end after the grace time, reward once", function()
	local race = sprint(0)
	for _, id in { "a", "b", "c", "d" } do
		Race.join(race, id, 80)
		Race.sample(race, id, vector.create(0, 0, 10), 0.001)
	end
	drive(race, "a", 30, 20, 10)
	drive(race, "b", 40, 20, 10)
	drive(race, "c", 20, 20, 10)
	T.equal(Race.standings(race)[1].id, "b")
	T.equal(Race.standings(race)[4].id, "d")
	T.equal(Race.takeReward(race, "b"), false, "not before the end")
	for i = 1, 400 do
		local t = 10 + i / 20
		Race.sample(race, "b", vector.create(0, 0, 10 - 40 * t), t)
	end
	T.equal(Race.step(race, 40), false)
	T.equal(Race.step(race, 1010 / 40 + 20.1), true)
	T.equal(Race.step(race, 50), false, "the end is reported once")
	local result = Race.standings(race)
	T.equal(result[1].id, "b")
	T.equal(result[2].id, "a")
	T.equal(result[2].status, "retired")
	T.equal(result[2].time, nil)
	T.equal(Race.takeReward(race, "b"), true)
	T.equal(Race.takeReward(race, "b"), false)
	T.equal(Race.takeReward(race, "nobody"), false)
end)

T.test("laps on the real oval: a clean drive counts, the infield and reversing do not", function()
	local oval = Track.oval(Layout.OVAL)
	local course = Course.fromTrack(oval, 8)
	local speed = 50
	local function run(id: string, place: (s: number) -> vector, seconds: number): Race.Entrant
		local race = Race.new(course, { laps = 2, greenAt = 0, timeLimit = 1000 })
		Race.join(race, id, 90)
		for i = 0, seconds * 30 do
			Race.sample(race, id, place(-20 + speed * i / 30), i / 30 + 0.001)
		end
		return assert(Race.find(race, id))
	end
	local seconds = math.ceil((2 * oval.length + 100) / speed)
	local clean = run("clean", function(s)
		return Track.point(oval, s % oval.length, 6)
	end, seconds)
	T.equal(clean.status, "finished")
	T.near(clean.finishTime :: number, (2 * oval.length + 20) / speed, 0.05)
	T.near(clean.bestLap :: number, oval.length / speed, 0.05)
	local reverse = run("reverse", function(s)
		return Track.point(oval, (oval.length - s) % oval.length, 6)
	end, seconds)
	T.equal(reverse.passed, 0)
	local circling = run("circling", function(s)
		local start = Track.point(oval, 0, 6)
		return start + vector.create(math.cos(s / 20) * 20, 0, math.sin(s / 20) * 20)
	end, seconds)
	T.truthy(circling.passed <= 1, "driving circles over the line is no lap")
end)

T.test("rewards: better results pay more, finishing always pays, nothing for quitting", function()
	local event = { purse = 100000, referenceTime = 100 }
	local function amount(place: number, starters: number, time: number?, status: Race.Status?): number
		return Rewards.amount(
			event,
			{ place = place, id = "x", status = status or "finished", time = time or 100, penalty = 0 },
			starters
		)
	end
	T.equal(amount(1, 6), 100000)
	for place = 2, 12 do
		T.truthy(amount(place, 12) <= amount(place - 1, 12))
		T.truthy(amount(place, 12) >= 20000)
	end
	T.truthy(amount(1, 2) < amount(1, 6))
	T.equal(amount(1, 1), 60000)
	T.equal(amount(1, 1, 1000), 20000)
	T.equal(amount(1, 1, 1), 80000)
	T.equal(amount(1, 6, 100, "retired"), 0)
	T.equal(amount(1, 6, 100, "disqualified"), 0)
end)

T.finish()
