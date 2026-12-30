--!strict
local Director = require("../src/race/Director")
local Events = require("../src/race/Events")
local Race = require("../src/race/Race")
local Rewards = require("../src/race/Rewards")
local T = require("./support/T")
local World = require("../src/world/World")
local Track = require("../src/world/Track")

local GROUND = World.load("proving_ground")
local EVENTS = Events.list(GROUND)

type Player = {
	position: vector,
	held: number,
	last: any,
	paid: number,
	standing: Race.Standing?,
	refuse: string?,
	ticket: any,
	fails: string?,
	waits: boolean?,
	heard: number,
}
local wetness = 0
local function stage(): (Director.Director, { [string]: Player }, { string })
	local reports: { string } = {}
	local players: { [string]: Player } = {}
	for _, id in { "a", "b", "c" } do
		players[id] = { position = vector.zero, held = 0, last = nil, paid = 0, heard = 0 }
	end
	local director = Director.new(EVENTS, {
		ticket = function(id)
			local refuse = players[id].refuse
			if refuse then
				return nil, refuse
			end
			if players[id].fails == "ticket" then
				error("ticket")
			elseif players[id].ticket then
				return players[id].ticket, nil
			end
			return { rating = "E" :: "E", topSpeed = 60 }, nil
		end,
		grid = function(id, _, place, greenAt)
			if players[id].fails == "grid" then
				error("grid")
			end
			players[id].position, players[id].held = place.position, greenAt
		end,
		wetness = function()
			return wetness
		end,
		position = function(id)
			return players[id].position
		end,
		waits = function(id)
			return players[id].waits == true
		end,
		send = function(id, message)
			players[id].last = message
			players[id].heard += 1
		end,
		pay = function(id, _, standing, reward)
			if players[id].fails == "pay" then
				error("pay")
			end
			players[id].paid += reward
			players[id].standing = standing
		end,
		report = function(message)
			table.insert(reports, message)
		end,
	})
	return director, players, reports
end

-- Quarter mile: cars drive straight to -Z with a constant speed from green on.
local function run(
	director: Director.Director,
	players: { [string]: Player },
	from: number,
	to: number,
	speeds: { [string]: number }
)
	for i = 1, math.floor((to - from) * 60 + 0.5) do
		local now = from + i / 60
		for id, speed in speeds do
			local player = players[id]
			if player.held > 0 and now > player.held then
				player.position -= vector.create(0, 0, speed / 60)
			end
		end
		director:step(now)
	end
end

T.test("alone: waiting list, grid, race, prize", function()
	local director, p = stage()
	T.equal(director:enter("a", "quarter_mile", 0), nil)
	T.equal(director:enter("a", "oval_lap", 0), "already_racing")
	T.equal(p.a.last.phase, "lobby")
	run(director, p, 0, 9, {})
	T.equal(p.a.last.phase, "grid")
	T.equal(director:isBusy("a"), true)
	run(director, p, 9, 40, { a = 22 })
	T.equal(p.a.last.phase, "result")
	T.equal(p.a.last.status, "finished")
	T.near(p.a.last.time, 402.336 / 22 + 1.35 / 22, 0.2)
	T.truthy(p.a.paid > 15000 and p.a.paid < 30000, `{p.a.paid}`)
	T.equal(director:isBusy("a"), false)
	T.equal(director:enter("a", "quarter_mile", 41), nil)
end)

T.test("coming and going does not keep the streets closed", function()
	local director = stage()
	local closed, total = 0, 0
	for i = 0, 600 do
		if i % 7 == 0 then
			director:leave("a", i)
			T.equal(director:enter("a", "quarter_mile", i), nil)
		end
		director:step(i)
		closed += #director:running()
		total += 1
	end
	T.truthy(closed < total * 0.3, `{closed} of {total}`)
	-- Who stays gets the race, with closed streets from the grid on
	for i = 1, 10 do
		director:step(600 + i)
	end
	T.equal(#director:running(), 1)
end)

T.test("who never drives off cannot keep the streets closed", function()
	local director = stage()
	local closed, total, refused = 0, 0, 0
	for i = 0, 6000 do
		local now = i / 10
		if not director:isBusy("a") and director:enter("a", "quarter_mile", now) == "event_pause" then
			refused += 1
		end
		director:step(now)
		closed += #director:running()
		total += 1
	end
	T.truthy(refused > 0 and closed < total * 0.35, `{closed} of {total}`)
end)

T.test("rain: the reference time follows the water on the road during the race", function()
	local world = World.load("district")
	for _, event in Events.list(world) do
		local class = event.classes.C
		local dry, soaked = Rewards.reference(class, 0), Rewards.reference(class, 1)
		T.truthy(soaked > dry * 1.05 and soaked < dry * 1.15, event.id)
	end
	local event = EVENTS[1]
	local class = event.classes.E
	local function prize(level: number): number
		wetness = level
		class.wetLoss = 0.1
		local director, p = stage()
		director:enter("a", event.id, 0)
		run(director, p, 0, 9, {})
		run(director, p, 9, 40, { a = 21 })
		wetness, class.wetLoss = 0, nil
		T.equal(p.a.last.status, "finished")
		return p.a.paid
	end
	local dry, half, soaked = prize(0), prize(0.5), prize(1)
	T.truthy(dry > 0 and half > dry and soaked > half, `{dry} {half} {soaked}`)
end)

T.test("a field: places, latecomers and different lanes", function()
	local director, p = stage()
	director:enter("a", "quarter_mile", 0)
	director:enter("b", "quarter_mile", 5)
	T.equal(p.a.last.entrants, 2)
	run(director, p, 5, 9, {})
	T.equal(director:enter("c", "quarter_mile", 9), "event_running")
	T.truthy(vector.magnitude(p.a.position - p.b.position) > 3)
	run(director, p, 9, 60, { a = 20, b = 23 })
	T.equal(p.b.last.place, 1)
	T.equal(p.a.last.place, 2)
	T.truthy(p.b.paid > p.a.paid and p.a.paid > 0)
end)

T.test("who cannot start or leaves is told and paid nothing", function()
	local director, p = stage()
	p.a.refuse = "no_car"
	director:enter("a", "quarter_mile", 0)
	run(director, p, 0, 9, {})
	T.equal(p.a.last.code, "no_car")
	T.equal(director:isBusy("a"), false)

	director:enter("b", "quarter_mile", 10)
	director:leave("b", 11)
	T.equal(p.b.last.phase, "left")
	run(director, p, 11, 30, {})
	T.equal(p.b.last.phase, "left")

	director:enter("b", "quarter_mile", 30)
	run(director, p, 30, 45, { b = 20 })
	director:leave("b", 45)
	run(director, p, 45, 46, { b = 20 })
	T.equal(p.b.last.phase, "left")
	T.equal(p.b.standing and p.b.standing.status, "retired")
	T.equal(p.b.paid, 0)
	T.equal(director:isBusy("b"), false)
	T.equal(director:enter("b", "nonsense", 50), "unknown_event")
	T.equal(director:enter("b", nil, 50), "unknown_event")
end)

T.test("who leaves after finishing takes the prize along, exactly once", function()
	local director, p = stage()
	director:enter("a", "quarter_mile", 0)
	director:enter("b", "quarter_mile", 0)
	run(director, p, 0, 34, { a = 30, b = 10 })
	T.equal(p.a.last.status, "finished")
	T.equal(p.a.paid, 0)
	director:settle("a")
	director:settle("b") -- still drives: nothing to pay
	local paid, heard = p.a.paid, p.a.heard
	T.truthy(paid > 0)
	T.equal(p.a.standing and p.a.standing.place, 1)
	T.equal(p.b.paid, 0)
	director:settle("a")
	run(director, p, 34, 100, { b = 10 })
	T.equal(p.a.paid, paid)
	T.equal(p.a.heard, heard, "no message after leaving")
	T.truthy(p.b.paid > 0)
end)

T.test("the start counts from the moment the ground is there, without a pause for him", function()
	local director, p = stage()
	T.equal(director:enter("a", "quarter_mile", 0), nil)
	T.equal(director:enter("b", "quarter_mile", 0), nil)
	p.a.waits = true
	run(director, p, 0, 20, { b = 30 }) -- green at 12
	T.equal(director:isBusy("a"), true)
	p.a.waits = nil -- 8 s after green
	run(director, p, 20, 27, { b = 30 })
	T.equal(director:isBusy("a"), true, "7 s after his release")
	run(director, p, 27, 29, {})
	T.equal(director:isBusy("a"), false, "8 s after his release")
	T.equal(director:enter("a", "oval_lap", 50), nil, "he could not help it")
end)

T.test("a car whose ground never comes holds the event for 18 s after green", function()
	local director, p = stage()
	T.equal(director:enter("a", "quarter_mile", 0), nil)
	p.a.waits = true
	run(director, p, 0, 29.5, {})
	T.equal(director:isBusy("a"), true, "17.5 s after green")
	run(director, p, 29.5, 31, {})
	T.equal(director:isBusy("a"), false)
	T.equal(#director:running(), 0)
	-- Without waiting it is 8 s and a pause.
	p.a.waits = nil
	T.equal(director:enter("a", "quarter_mile", 40), nil)
	run(director, p, 40, 61, {})
	T.equal(director:isBusy("a"), false)
	T.equal(director:enter("a", "quarter_mile", 69), "event_pause")
end)

T.test("waiting for ground excuses once in a row, and again after a race he drove", function()
	local director, p = stage()
	local now = 0
	local function race(waits: boolean, speed: number): string?
		p.a.waits = waits
		local refused = director:enter("a", "quarter_mile", now)
		run(director, p, now, now + 45, { a = speed })
		now += 45
		T.equal(director:isBusy("a"), false)
		return refused
	end
	T.equal(race(true, 0), nil)
	T.equal(race(false, 30), nil)
	T.equal(p.a.last.status, "finished")
	T.equal(race(true, 0), nil)
	T.equal(race(true, 0), nil, "the first time was excused")
	T.equal(race(true, 0), "event_pause", "the second was not")
end)

T.test("who tries and does not get away twice in a row pauses, a race he drove forgives", function()
	local director, p = stage()
	local now = 0
	local function race(speed: number): string?
		local refused = director:enter("a", "quarter_mile", now)
		run(director, p, now, now + 12.1, {})
		p.a.position -= vector.create(0, 0, 1.5) -- off his place, so he is there
		run(director, p, now + 12.1, now + 45, { a = speed })
		now += 45
		T.equal(director:isBusy("a"), false)
		return refused
	end
	T.equal(race(0), nil)
	T.equal(race(30), nil)
	T.equal(p.a.last.status, "finished")
	T.equal(race(0), nil)
	T.equal(race(0), nil, "the first time was forgiven")
	T.equal(race(0), "event_pause", "the second was not")
end)

T.test("a car that never moves does not block the event for ever", function()
	local director, p = stage()
	director:enter("a", "quarter_mile", 0)
	run(director, p, 0, 19, {}) -- 12 s until green, 8 s of patience
	T.equal(director:isBusy("a"), true)
	run(director, p, 19, 28, {})
	T.equal(p.a.last.status, "retired")
	T.equal(director:enter("b", "quarter_mile", 28), nil)
	run(director, p, 28, 41, { b = 20 })
	run(director, p, 41, 90, {}) -- stops on the way
	T.equal(p.b.last.status, "retired")
end)

T.test("one broken player does not cost the others the race or the prize", function()
	for _, kind in { "ticket", "grid", "pay" } do
		local director, p, reports = stage()
		p.a.fails = kind
		for _, id in { "a", "b", "c" } do
			director:enter(id, "quarter_mile", 0)
		end
		run(director, p, 0, 45, { a = 24, b = 22, c = 20 })
		T.truthy(p.b.paid > 0 and p.c.paid > 0, kind)
		T.equal(p.c.last.phase, "result", kind)
		T.equal(#reports, 1, kind)
		T.equal(director:isBusy("a"), false, kind)
	end
	for _, ticket in
		{ { rating = "Q", topSpeed = 60 }, { rating = "E", topSpeed = 0 / 0 }, { rating = "E" }, 5 } :: { any }
	do
		local director, p = stage()
		p.a.ticket = ticket
		director:enter("a", "quarter_mile", 0)
		director:enter("b", "quarter_mile", 0)
		run(director, p, 0, 45, { b = 22 })
		T.equal(p.a.last.code, "no_car")
		T.truthy(p.b.paid > 0)
	end
end)

T.test("a full grid starts at once and takes nobody else", function()
	local director, p = stage()
	for _, id in { "d", "e" } do
		p[id] = { position = vector.zero, held = 0, last = nil, paid = 0, heard = 0 } :: any
	end
	for _, id in { "a", "b", "c", "d" } do
		T.equal(director:enter(id, "quarter_mile", 0), nil)
	end
	T.equal(director:enter("e", "quarter_mile", 0), "event_full")
	director:step(0.1)
	T.equal(p.a.last.phase, "grid")
end)

T.test("prizes follow the rating of the own car", function()
	local director, p = stage()
	p.a.ticket = { rating = "X", topSpeed = 60 }
	director:enter("a", "quarter_mile", 0)
	director:enter("b", "quarter_mile", 0)
	run(director, p, 0, 45, { a = 20.4, b = 20.5 })
	-- b wins against the clock of its class, a is slow for an X car but its purse is larger
	T.near(p.b.paid / 30000, 0.7 + 0.3 / 7, 0.4)
	T.truthy(p.a.paid > p.b.paid)
end)

T.test("rolling over the line does not make a field", function()
	local function prize(others: { [string]: number }): number
		local director, p = stage()
		director:enter("a", "quarter_mile", 0)
		for id in others do
			director:enter(id, "quarter_mile", 0)
		end
		others.a = 21
		run(director, p, 0, 20, others)
		others.b, others.c = nil :: any, nil :: any
		run(director, p, 20, 90, others)
		return p.a.paid
	end
	T.equal(prize({ b = 5, c = 5 }), prize({}))
end)

T.test("the oval can be driven from every grid place", function()
	local event = EVENTS[2]
	local track = assert(GROUND.provingGround).track
	for _, place in event.grid do
		local s, u = Track.locate(track, place.position)
		T.between(u, 2, track.width - 2)
		local race = Race.new(event.course, { laps = 1, greenAt = 0, timeLimit = event.timeLimit })
		Race.join(race, "a", 60)
		Race.sample(race, "a", place.position, 0)
		for i = 1, 100 * 20 do
			Race.sample(race, "a", Track.point(track, (s + 40 * i / 20) % track.length, u), i / 20)
		end
		local entrant = assert(Race.find(race, "a"))
		T.equal(entrant.status, "finished")
		T.equal(entrant.penalty, 0)
		T.near(entrant.finishTime :: number, (track.length + 220 - s) / 40, 0.6)
	end
end)

T.test("an event is running from the first entry until nobody waits or drives", function()
	local director = stage()
	T.equal(#director:running(), 0)
	T.equal(director:enter("a", "oval_lap", 0), nil)
	T.equal(table.concat(director:running(), ","), "oval_lap")
	director:step(Director.LOBBY_TIME + 0.1)
	T.equal(table.concat(director:running(), ","), "oval_lap", "on the grid")
	director:leave("a", Director.LOBBY_TIME + 1)
	director:step(Director.LOBBY_TIME + 2)
	T.equal(#director:running(), 0)
end)

T.test("races on public roads name the streets they need", function()
	for _, event in Events.list(World.load("district")) do
		local edges = assert(event.edges, event.id)
		T.truthy(#edges > 0, event.id)
		for i, edge in edges do
			T.equal(table.find(edges, edge), i, "each once")
		end
	end
end)

T.test("after a finish the streets stay closed while the cars roll out, after giving up they do not", function()
	local director, p = stage()
	director:enter("a", "quarter_mile", 0)
	run(director, p, 0, 9, {})
	local now = 9
	while director:isBusy("a") do
		run(director, p, now, now + 0.5, { a = 40 })
		now += 0.5
	end
	T.equal(p.a.last.status, "finished")
	run(director, p, now, now + 9, { a = 40 })
	T.equal(#director:running(), 1)
	run(director, p, now + 9, now + 11, {})
	T.equal(#director:running(), 0)

	director:enter("b", "quarter_mile", now + 11)
	run(director, p, now + 11, now + 20, {})
	T.equal(#director:running(), 1)
	director:leave("b", now + 20)
	run(director, p, now + 20, now + 20.1, {})
	T.equal(#director:running(), 0)
end)

T.test("a sprint also keeps the streets behind the finish free, where the cars roll out", function()
	local world = World.load("district")
	local net = assert(world.network)
	for _, event in Events.list(world) do
		local streets, edges = assert(event.streets), assert(event.edges)
		for _, edge in streets do
			T.truthy(table.find(edges, edge), event.id)
		end
		if event.course.circuit then
			T.equal(#edges, #streets, event.id)
			continue
		end
		-- Every street that leaves the junction behind the finish
		local gates = event.course.gates
		local finish = gates[#gates].center
		local last = net.edges[streets[#streets]]
		local from, to = net.nodes[last.from], net.nodes[last.to]
		local near = vector.magnitude(from.position - finish) < vector.magnitude(to.position - finish)
		local node = if near then from else to
		for _, arm in node.arms do
			T.truthy(table.find(edges, arm.edge), `{event.id}: street {arm.edge} open at the finish`)
		end
		T.truthy(#edges > #streets, event.id)
	end
end)

T.test("grid places do not overlap and stand behind the line", function()
	for _, event in EVENTS do
		local first = event.course.gates[1]
		for i, a in event.grid do
			T.truthy(vector.dot(a.position - first.center, first.forward) < -2.4, `{event.id} {i}`)
			for j = i + 1, #event.grid do
				T.truthy(vector.magnitude(a.position - event.grid[j].position) > 3.5, `{event.id} {i} {j}`)
			end
		end
	end
end)

T.finish()
