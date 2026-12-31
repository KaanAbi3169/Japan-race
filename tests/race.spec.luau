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
			Race.sample(race, "a", point, i * 0.1)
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

T.test("a missed gate is shown until the car returns to it", function()
	local race = sprint(0)
	Race.join(race, "a", 1e6)
	local entrant = assert(Race.find(race, "a"))
	local time = 0
	local function go(x: number, z: number)
		time += 0.1
		Race.sample(race, "a", vector.create(x, 0, z), time)
	end
	go(0, 5)
	go(0, -5)
	go(9, -490)
	go(9, -900)
	T.equal(entrant.missed, false, "still before the gate after next")
	go(0, -1001)
	T.equal(entrant.missed, true)
	T.equal(entrant.status, "racing")
	go(0, -490)
	go(0, -501)
	T.equal(entrant.missed, false)
	T.equal(entrant.passed, 2)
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

T.test("no jump start is faster than an honest start", function()
	-- 6 m/s^2 up to 60 m/s, from 10 m before the line
	local function position(t: number): vector
		t = math.max(t, 0)
		return vector.create(0, 0, 10 - (if t < 10 then 3 * t * t else 300 + 60 * (t - 10)))
	end
	local function run(early: number): (number?, Race.Entrant)
		local race = sprint(20)
		Race.join(race, "a", 80)
		for i = 0, 20 * 80 do
			local t = i / 20
			Race.sample(race, "a", position(t - 20 + early), t)
		end
		return Race.standings(race)[1].time, assert(Race.find(race, "a"))
	end
	local honest = run(0) :: number
	for early = 0.3, 12, 0.3 do
		local time, entrant = run(early)
		T.truthy(not time or time > honest, `{early} s early: {time} against {honest}`)
		if early > 2 then
			T.equal(entrant.missed, true, "crossed the line before green")
			T.equal(entrant.passed, 0)
		end
	end
end)

T.test("a car placed on the grid after its first position gets no penalty", function()
	local race = sprint(10)
	Race.join(race, "a", 80)
	Race.sample(race, "a", vector.create(50, 0, 80), 1)
	Race.moved(race, "a")
	Race.sample(race, "a", vector.create(0, 0, 10), 2)
	Race.sample(race, "a", vector.create(0, 0, 10), 3)
	T.equal((assert(Race.find(race, "a"))).penalty, 0)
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
	T.equal(Race.competitors(race), 1, "a retired before half of the distance, d never left the grid")
	T.equal(pcall(Race.join, race, "late", 80, nil, false), false)
end)

T.test("equal times share the place, an empty race does not end, nobody joins a running one", function()
	local race = sprint(0)
	T.equal(Race.step(race, 1), false)
	for _, id in { "zoe", "adam", "carl" } do
		Race.join(race, id, 80)
		Race.sample(race, id, vector.create(0, 0, 10), 0.001)
	end
	drive(race, "zoe", 50, 20, 25)
	T.equal(pcall(Race.join, race, "late", 80, nil, false), false)
	drive(race, "adam", 50, 20, 25)
	drive(race, "carl", 45, 20, 25)
	local result = Race.standings(race)
	T.equal(result[1].place, 1)
	T.equal(result[2].place, 1)
	T.equal(result[3].place, 3)
	T.equal(Race.competitors(race), 3)
end)

T.test("the time limit holds, also when somebody finishes shortly before it", function()
	local race = Race.new(SPRINT, { laps = 1, greenAt = 0, timeLimit = 21, graceAfterFirst = 20 })
	for _, id in { "a", "b" } do
		Race.join(race, id, 80)
		Race.sample(race, id, vector.create(0, 0, 10), 0.001)
	end
	drive(race, "a", 50, 20, 21)
	T.equal(Race.step(race, 20.9), false)
	T.equal(Race.step(race, 21), true)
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

T.test("silence does not give gates away", function()
	local oval = Track.oval(Layout.OVAL)
	local course = Course.fromTrack(oval, 8)
	local function start(): (Race.Race, Race.Entrant, (s: number, t: number, aside: number?) -> ())
		local race = Race.new(course, { laps = 1, greenAt = 0, timeLimit = 1000 })
		Race.join(race, "a", 90)
		local function at(s: number, t: number, aside: number?)
			Race.sample(race, "a", Track.point(oval, s % oval.length, 6 + (aside or 0)), t)
		end
		at(-3, 0.1)
		at(3, 0.3)
		return race, assert(Race.find(race, "a")), at
	end
	-- Reversing over the start line and waiting is no lap.
	local _, parked, at = start()
	at(-3, 1)
	at(-2.9, 40)
	at(3, 40.3)
	T.equal(parked.passed, 1)
	-- Beside gate 2 and past it, then silence.
	for _, silence in { 1, 3, 4.9 } do
		local _, beside, move = start()
		local gateAt = oval.length / 8
		move(gateAt - 20, 6, 30)
		move(gateAt + 10, 6.3, 30)
		move(gateAt + 12, 6.3 + silence, 0)
		T.equal(beside.passed, 1, `{silence} s`)
	end
	-- Across the infield to the last gate
	local _, cutter, jump = start()
	jump(oval.length * 0.9, 5.2)
	T.equal(cutter.passed, 1)
end)

T.test("a stop before the finish line gives no time away", function()
	local race = sprint(0)
	Race.join(race, "a", 80)
	drive(race, "a", 50, 20, 20) -- 10 m before the finish
	for i = 1, 200 do
		Race.sample(race, "a", vector.create(0, 0, -990), 20 + i / 20)
	end
	Race.sample(race, "a", vector.create(0, 0, -1001), 30.5)
	T.between(assert(Race.find(race, "a")).finishTime :: number, 30, 30.5)
end)

T.test("a run-up from behind the grid is disqualified", function()
	local race = sprint(20)
	Race.join(race, "a", 80)
	for i = 0, 30 * 20 do
		local t = i / 20
		local z = if t < 12 then 10 + 10 * t else 130 - 1.5 * (t - 12) ^ 2
		Race.sample(race, "a", vector.create(0, 0, z), t)
	end
	T.equal(assert(Race.find(race, "a")).status, "disqualified")
end)

T.test("a run-up timed over the own grid place is disqualified at any sampling rate", function()
	-- Full speed exactly on the grid place at green; positions arrive 20 times a second.
	for _, rate in { 20, 60 } do
		for _, speed in { 12, 30, 60 } do
			local race = sprint(20)
			Race.join(race, "a", 80)
			Race.sample(race, "a", vector.create(0, 0, 10), 1)
			for i = 10 * rate, 25 * rate do
				local t = i / rate
				local known = math.floor(t * 20 + 1e-6) / 20
				Race.sample(race, "a", vector.create(0, 0, 10 + speed * math.min(5, 20 - known)), t)
			end
			T.equal(assert(Race.find(race, "a")).status, "disqualified", `{rate} Hz, {speed} m/s`)
		end
	end
end)

T.test("a slow roll over the line at green is a jump start, however often it is sampled", function()
	for _, rate in { 20, 60 } do
		local race = sprint(20)
		Race.join(race, "a", 80)
		for i = 19 * rate, 21 * rate do
			local known = math.floor(i / rate * 20 + 1e-6) / 20
			Race.sample(race, "a", vector.create(0, 0, 10 - 2 * math.max(0, known - 19.7)), i / rate)
		end
		local entrant = assert(Race.find(race, "a"))
		T.equal(entrant.status, "racing")
		T.equal(entrant.penalty, Race.JUMP_START_PENALTY, `{rate} Hz`)
	end
end)

T.test("lag neither disqualifies nor loses gates", function()
	local oval = Track.oval(Layout.OVAL)
	for _, case in { { 8, 72, 3 }, { 8, 81, 2 }, { 16, 72, 2 }, { 32, 72, 1 }, { 32, 81, 0.8 }, { 8, 72, 4 } } do
		local count, speed, freeze = case[1], case[2], case[3]
		local course = Course.fromTrack(oval, count)
		local lap = oval.length / speed
		-- During a freeze the server either gets nothing or keeps reading the old position.
		for _, repeated in { false, true } do
			for start = 0.5, lap, 0.5 do
				local race = Race.new(course, { laps = 1, greenAt = 0, timeLimit = 1000 })
				Race.join(race, "a", 90)
				local last = vector.zero
				for i = 0, math.ceil((lap + 5) * 20) do
					local t = i / 20
					local frozen = t > start and t < start + freeze
					if not frozen then
						last = Track.point(oval, (-20 + speed * t) % oval.length, 6)
					end
					if not frozen or repeated then
						Race.sample(race, "a", last, t + 0.001)
					end
				end
				local entrant = assert(Race.find(race, "a"))
				local name = `{count} gates, {speed} m/s, {freeze} s at {start}, repeated {repeated}`
				T.equal(entrant.status, "finished", name)
				T.near(entrant.finishTime :: number, (oval.length + 20) / speed, freeze, name)
			end
		end
	end
end)

T.test("jumping from gate to gate is not faster than the speed bound", function()
	local oval = Track.oval(Layout.OVAL)
	for _, count in { 8, 64 } do
		for _, pause in { 0.05, 0.5 } do
			for _, factor in { 1.3, 2 } do -- times the bound of 90 m/s
				local course = Course.fromTrack(oval, count)
				local race = Race.new(course, { laps = 3, greenAt = 0, timeLimit = 1000 })
				Race.join(race, "bot", 90)
				local time = 0.001
				Race.sample(race, "bot", Track.point(oval, oval.length - 5, 6), time)
				local travel = oval.length / count
				for i = 0, 3 * count do
					time += math.max(pause * 2, travel / (90 * factor))
					local s = i * travel
					Race.moved(race, "bot")
					Race.sample(race, "bot", Track.point(oval, (s - 2) % oval.length, 6), time - 0.01)
					Race.sample(race, "bot", Track.point(oval, (s + 2) % oval.length, 6), time)
				end
				local entrant = assert(Race.find(race, "bot"))
				local limit = 3 * oval.length * 0.9 / (90 * 1.1) - 1
				T.truthy(
					entrant.status == "disqualified" or time > limit,
					`{count} gates, pause {pause}, factor {factor}: {entrant.status} after {time} s`
				)
			end
		end
	end
end)

T.test("a race faster than the car's own quarter mile allows is disqualified", function()
	for speed, expected in { [40] = "disqualified", [24] = "finished" } do
		local race = sprint(100)
		Race.join(race, "a", 80, 18) -- 1000 m from standstill: at least 15.3 s + 598 m at 88 m/s = 22.1 s
		drive(race, "a", speed * 1.2, 20, 45)
		T.equal(assert(Race.find(race, "a")).status, expected, `{speed * 1.2} m/s`)
	end
end)

T.test("a finished car can be paid early, once", function()
	local race = sprint(100)
	Race.join(race, "a", 80)
	Race.join(race, "b", 80)
	T.equal(Race.takeReward(race, "a", true), false)
	drive(race, "a", 50, 20, 25)
	T.equal(Race.takeReward(race, "a"), false)
	T.equal(Race.takeReward(race, "a", true), true)
	T.equal(Race.takeReward(race, "a", true), false)
	T.equal(Race.takeReward(race, "b", true), false)
end)

T.test("late, early and out-of-order positions", function()
	-- 500 m at the assumed 88 m/s take 5.68 s; 0.5 s of that may be jitter.
	for _, case in { { 5.3, "racing" }, { 5, "disqualified" } } :: { { any } } do
		local race = sprint(0)
		Race.join(race, "a", 80)
		Race.sample(race, "a", vector.create(0, 0, 0.001), 0.001)
		Race.sample(race, "a", vector.create(0, 0, -0.001), 0.002)
		Race.moved(race, "a")
		Race.sample(race, "a", vector.create(0, 0, -499.999), case[1] - 0.01)
		Race.sample(race, "a", vector.create(0, 0, -500.001), case[1])
		T.equal((assert(Race.find(race, "a"))).status, case[2], `{case[1]} s`)
	end

	local race = sprint(10)
	Race.join(race, "a", 80)
	local entrant = assert(Race.find(race, "a"))
	Race.sample(race, "a", vector.create(0, 0, 1), 9)
	Race.sample(race, "a", vector.create(0, 0, -9), 11)
	T.equal(entrant.passed, 1)
	T.equal(entrant.lapStart, 10, "no time before green")
	Race.sample(race, "a", vector.create(0, 0, -499), 20)
	Race.sample(race, "a", vector.create(0, 0, -501), 19)
	T.equal(entrant.passed, 1, "an older position is ignored")
	Race.sample(race, "a", vector.create(0, 0, -501), 20.1)
	T.equal(entrant.passed, 2)
end)

T.test("gates crossed in the wrong order within one movement do not count", function()
	local race = Race.new(Course.new("reversed", false, { gate(0), gate(-20), gate(-10) }), {
		laps = 1,
		greenAt = 0,
		timeLimit = 100,
	})
	Race.join(race, "a", 80)
	Race.sample(race, "a", vector.create(0, 0, 5), 1)
	Race.sample(race, "a", vector.create(0, 0, -30), 1.3)
	T.equal((assert(Race.find(race, "a"))).passed, 2)
end)

T.test("best lap and lap counter", function()
	local oval = Track.oval(Layout.OVAL)
	local race = Race.new(Course.fromTrack(oval, 8), { laps = 3, greenAt = 0, timeLimit = 1000 })
	Race.join(race, "a", 90)
	local entrant = assert(Race.find(race, "a"))
	local s, t, laps = -20, 0.001, {}
	while entrant.status == "racing" and t < 600 do
		Race.sample(race, "a", Track.point(oval, s % oval.length, 6), t)
		laps[entrant.lap] = true
		t += 0.05
		s += (if s > oval.length and s < 2 * oval.length then 60 else 40) * 0.05
	end
	T.equal(entrant.status, "finished")
	T.equal(#laps, 3)
	T.near(entrant.bestLap :: number, oval.length / 60, 0.1)
end)

T.test("rewards: better results pay more, finishing always pays, nothing for quitting", function()
	local event: Rewards.Event = { purse = 100000, referenceTime = 100 }
	local function amount(place: number, starters: number, time: number?, status: Race.Status?): number
		return Rewards.amount(
			event,
			{ place = place, id = "x", status = status or "finished", time = time or 100, penalty = 0, passed = 9 },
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
	T.equal(amount(1, 6, 108), 100000)
	T.truthy(amount(1, 6, 125) < 80000, "a slow win pays less")
	T.equal(amount(1, 6, 400), 40000)
	T.equal(amount(1, 1, 1000), 20000)
	T.equal(amount(1, 1, 1), 80000)
	-- A soaked road that costs 10 % of the time: the same drive is worth the same prize.
	local wet: Rewards.Event = { purse = 100000, referenceTime = 100, wetLoss = 0.1 }
	local standing: Race.Standing = { place = 1, id = "x", status = "finished", time = 110, penalty = 0, passed = 9 }
	T.equal(Rewards.amount(wet, standing, 1, 1), 60000)
	T.equal(Rewards.amount(wet, standing, 1, 7), 60000, "wetness has a limit")
	T.truthy(Rewards.amount(wet, standing, 1, 0) < 60000)
	T.equal(amount(1, 6, 100, "retired"), 0)
	T.equal(amount(1, 6, 100, "disqualified"), 0)
end)

T.finish()
