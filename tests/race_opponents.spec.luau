--!strict
-- Opponents of the server in a race: who comes (Lineup), how the Director treats them, what they are worth (Rewards).
local Catalog = require("../src/vehicles/Catalog")
local Director = require("../src/race/Director")
local Drivers = require("../src/shared/localization/Drivers")
local Events = require("../src/race/Events")
local Lineup = require("../src/race/Lineup")
local Performance = require("../src/vehicles/Performance")
local Race = require("../src/race/Race")
local Rewards = require("../src/race/Rewards")
local Skill = require("../src/world/racing_ai/Skill")
local T = require("./support/T")
local World = require("../src/world/World")

local GROUND = Events.list(World.load("proving_ground"))
local DISTRICT = Events.list(World.load("district"))
local RATINGS: { Performance.Rating } = { "E", "D", "C", "B", "A", "S", "X" }

T.test("a field for every event and class: few models, names of their own, weakest first", function()
	for _, event in DISTRICT do
		for _, rating in RATINGS do
			for seed = 1, 20 do
				local guests = Lineup.pick(event, { rating }, Lineup.skill(seed, seed // 3), 5, seed)
				T.equal(#guests, 5)
				local names: { [string]: boolean }, models: { [string]: boolean } = {}, {}
				local count = 0
				for i, guest in guests do
					T.truthy(Drivers[guest.name] and not names[guest.name], guest.name)
					names[guest.name] = true
					T.truthy(Catalog.get(guest.car), guest.car)
					if not models[guest.car] then
						models[guest.car], count = true, count + 1
					end
					T.between(guest.skill, Skill.LEAST, 1)
					T.between(guest.level, 0, 1)
					T.equal(guest.rating, rating)
					T.truthy(i == 1 or guest.level > guests[i - 1].level - 0.05, "order")
				end
				T.truthy(count <= 2, `{count} models`)
			end
		end
	end
	local a, b = Lineup.pick(DISTRICT[1], { "B" }, 0, 5, 9), Lineup.pick(DISTRICT[1], { "B" }, 0, 5, 9)
	for i, guest in a do
		T.equal(guest.name .. guest.car .. guest.skill, b[i].name .. b[i].car .. b[i].skill)
	end
	T.equal(#Lineup.pick(DISTRICT[1], {}, 0, 5, 1), 0)
	T.equal(#Lineup.pick(DISTRICT[1], { "B" }, 0, 0, 1), 0)
end)

T.test("a mixed field gets opponents for every class", function()
	local counts: { [string]: number } = {}
	for _, guest in Lineup.pick(DISTRICT[1], { "S", "E" }, 0, 4, 3) do
		counts[guest.rating] = (counts[guest.rating] or 0) + 1
	end
	T.equal(counts.E, 2)
	T.equal(counts.S, 2)
end)

T.test("beginners meet learners and start in front, winners meet better drivers and start behind", function()
	T.truthy(Lineup.skill(0, 0) < 0, "beginner")
	T.truthy(Lineup.skill(1, 1) < 0.1, "after the first win")
	T.truthy(Lineup.skill(60, 55) > 0.6, "champion")
	T.truthy(Lineup.skill(60, 0) <= Lineup.skill(0, 0), "never wins")
	for races = 1, 50 do
		for wins = 1, races do
			T.truthy(Lineup.skill(races, wins) > Lineup.skill(races, wins - 1))
		end
	end
	T.equal(Lineup.ahead(Lineup.skill(0, 0), 5), 0)
	T.equal(Lineup.ahead(Lineup.skill(60, 55), 5), 5)
end)

T.test("losing on purpose to get easy opponents does not pay", function()
	local function standing(place: number, time: number): Race.Standing
		return { place = place, id = "a", status = "finished", time = time, penalty = 0, passed = 9 }
	end
	for _, event in DISTRICT do
		for _, class in event.classes do
			for _, pace in { 0.85, 1, 1.15, 1.3 } do
				local time = class.referenceTime * pace
				local before = 0
				for won = 0, 10 do
					-- Wins `won` of ten races, and is last at a stroll in the others
					local level = (Lineup.skill(1000, won * 100) - Skill.LEAST) / (1 - Skill.LEAST)
					local mean = (
						won * Rewards.against(class, standing(1, time), 6, level)
						+ (10 - won) * Rewards.against(class, standing(6, time * 1.6), 6, level)
					) / 10
					T.truthy(mean >= before, `{event.id} {pace} {won}: {mean} after {before}`)
					before = mean
				end
			end
			-- Beating learners is worth about as much as a clean lap alone
			local easy = Rewards.against(class, standing(1, class.referenceTime), 6, 0.125)
			local alone = Rewards.amount(class, standing(1, class.referenceTime), 1)
			T.between(easy / alone, 0.8, 1.1)
			T.truthy(Rewards.against(class, standing(1, class.referenceTime), 6, 1) <= class.purse + 50)
		end
	end
end)

type Actor = {
	speed: number,
	position: vector,
	held: number,
	place: number,
	last: any,
	paid: number,
	scored: any,
	field: number,
}

-- Quarter mile; every car drives straight on with its own speed from green on.
local function stage(speeds: { [string]: number }, guests: { [string]: number }, options: any?): any
	local more: any = options or {}
	local cars: { [string]: Actor } = {}
	local out: any = { cars = cars, done = {}, reports = {}, idle = {}, told = 0 }
	local function add(id: string, speed: number)
		cars[id] = {
			speed = speed,
			position = vector.zero,
			held = 0,
			place = 0,
			last = nil,
			paid = 0,
			scored = nil,
			field = 0,
		}
	end
	for id, speed in speeds do
		add(id, speed)
	end
	for id, speed in guests do
		add(id, speed)
	end
	local function grid(id: string, event: Events.Event, place: Events.Place, greenAt: number)
		if id == more.broken then
			error("grid")
		end
		cars[id].position, cars[id].held = place.position, greenAt
		cars[id].place = assert(table.find(event.grid, place))
	end
	local function position(id: string): vector?
		return cars[id].position
	end
	out.director = Director.new(GROUND, {
		guests = {
			fill = function(_, players, free): ({ Director.Guest }, number)
				if more.noFill then
					error("fill")
				end
				out.players, out.free = players, free
				local list: { Director.Guest } = {}
				for id in guests do
					table.insert(
						list,
						{ id = id, rating = (more.ratings or {})[id] or "E", topSpeed = 60, level = 0.5 }
					)
				end
				table.sort(list, function(a: Director.Guest, b: Director.Guest): boolean
					return a.id < b.id
				end)
				return list, more.ahead or 0
			end,
			grid = grid,
			position = position,
			missed = function() end,
			done = function(id, isOut)
				out.done[id] = if isOut then "out" else out.done[id] or "over"
			end,
		},
		idle = function(id)
			table.insert(out.idle, id)
		end,
		ticket = function(id)
			return { rating = ((more.ratings or {})[id] or "E") :: Performance.Rating, topSpeed = 60 }, nil
		end,
		tries = if more.tries
			then function(id)
				return more.tries[id] == true
			end
			else nil,
		grid = grid,
		wetness = function()
			return 0
		end,
		position = position,
		waits = function()
			return false
		end,
		send = function(id, message)
			assert(not guests[id], "a message to an opponent")
			cars[id].last = message
		end,
		pay = function(id, _, standing, reward, field)
			assert(not guests[id], "a prize for an opponent")
			cars[id].paid += reward
			cars[id].scored, cars[id].field = standing, field
		end,
		report = function(message)
			table.insert(out.reports, message)
		end,
	})
	for id in speeds do
		assert(out.director:enter(id, "quarter_mile", 0) == nil)
	end
	function out.run(to: number)
		for i = math.floor((out.now or 0) * 60) + 1, to * 60 do
			for _, car in cars do
				if car.held > 0 and i / 60 > car.held then
					car.position -= vector.create(0, 0, car.speed / 60)
				end
			end
			out.director:step(i / 60)
		end
		out.now = to
	end
	return out
end

T.test("free places are filled; places, prize and record are those of the whole field", function()
	local s = stage({ a = 20 }, { g1 = 30, g2 = 15, g3 = 14 }, { ahead = 1 })
	s.run(9)
	T.equal(#s.players, 1)
	T.equal(s.free, 3)
	T.equal(s.cars.g1.place, 1)
	T.equal(s.cars.a.place, 2)
	T.equal(s.cars.g2.place, 3)
	T.equal(s.cars.g3.place, 4)
	s.run(60)
	local a = s.cars.a
	T.equal(a.last.phase, "result")
	T.equal(a.last.place, 2)
	T.equal(a.last.field, 4)
	T.equal(a.scored.place, 2)
	T.truthy(a.field >= 2 and a.field <= 4, `{a.field}`)
	T.truthy(a.paid > 0)
	T.truthy(s.done.g1 and s.done.g2 and s.done.g3, "everybody is told")
	T.equal(#s.reports, 0)
	T.equal(#s.director:running(), 0)
end)

T.test("the race ends with the last player, not with the last opponent", function()
	local s = stage({ a = 40 }, { g1 = 8, g2 = 3 })
	s.run(24)
	T.equal(s.cars.a.last.phase, "result")
	T.equal(s.cars.a.last.place, 1)
	-- Opponents who did not get half way are no competition.
	T.equal(s.cars.a.field, 1)
	T.equal(s.cars.a.paid, Rewards.amount(GROUND[1].classes.E, s.cars.a.scored, 1))
	T.truthy(s.done.g1 and s.done.g2)

	local gone = stage({ a = 10 }, { g1 = 9 })
	gone.run(15)
	gone.director:leave("a", 15)
	gone.run(16)
	T.truthy(gone.done.g1, "nobody races alone")
	T.equal(gone.cars.a.paid, 0)
end)

T.test("a fast opponent does not start the clock for a slow player", function()
	local s = stage({ a = 8.5 }, { g1 = 55 }) -- arrives 40 s later
	s.run(75)
	T.equal(s.cars.a.last.phase, "result")
	T.equal(s.cars.a.last.status, "finished")
	T.equal(s.cars.a.last.place, 2)
end)

T.test("opponents never pay less than the same race without them", function()
	for _, speed in { 15, 20, 25 } do
		local with, without = stage({ a = speed }, { g1 = 50, g2 = 51, g3 = 52 }), stage({ a = speed }, {})
		with.run(60)
		without.run(60)
		T.truthy(with.cars.a.paid >= without.cars.a.paid, `{with.cars.a.paid} against {without.cars.a.paid}`)
	end
end)

T.test("only opponents of the own class count for place and prize", function()
	local s = stage({ a = 20, b = 30 }, { g1 = 18, g2 = 40 }, { ratings = { a = "E", g1 = "E", b = "A", g2 = "A" } })
	s.run(60)
	T.equal(s.cars.a.last.place, 3) -- on the road
	T.equal(s.cars.a.scored.place, 2) -- behind the other player, in front of his own opponent
	T.equal(s.cars.a.field, 3)
	T.equal(s.cars.b.scored.place, 2)
	T.equal(s.cars.b.field, 3)
end)

T.test("who never drives off is reported, and the race is over", function()
	local s = stage({ a = 0 }, { g1 = 20 })
	s.run(29)
	T.equal(#s.idle, 1)
	T.equal(s.cars.a.last.phase, "result")
	T.equal(s.cars.a.paid, 0)
	T.equal(s.director:enter("a", "quarter_mile", 30), "event_pause")
	T.truthy(s.done.g1)
end)

T.test("errors with opponents do not spoil the race", function()
	local none = stage({ a = 25 }, { g1 = 20 }, { noFill = true })
	none.run(60)
	T.equal(none.cars.a.last.status, "finished")
	T.equal(none.cars.a.last.field, 1)
	T.equal(#none.reports, 1)
	local broken = stage({ a = 25 }, { g1 = 20, g2 = 20 }, { broken = "g1" })
	broken.run(60)
	T.equal(broken.cars.a.last.status, "finished")
	T.truthy(broken.done.g1 and broken.done.g2)
	T.equal(broken.cars.a.field, 3, "the server lost him, not the player")
end)

T.test("opponents the game takes out still count for the prize", function()
	local function paid(speed: number, remove: boolean, fault: boolean?): Actor
		local s = stage({ a = 25 }, { g1 = speed, g2 = 20 })
		s.run(14)
		if remove then
			s.director:leave("g1", 14, fault)
		end
		s.run(60)
		return s.cars.a
	end
	local full = paid(20, false)
	T.equal(full.field, 3)
	T.equal(paid(0, false).field, 3, "out of patience at the start")
	T.equal(paid(0, false).paid, full.paid)
	T.equal(paid(20, true, true).field, 3, "his car failed")
	T.equal(paid(20, true, true).paid, full.paid)
	T.equal(paid(20, true).field, 2, "he gave up")

	-- Stuck between two gates: the player starts late, so that he is still on his way when the time is up
	local s = stage({ a = 0 }, { g1 = 20 }, { tries = { a = true } })
	s.run(14)
	s.cars.g1.speed = 0
	s.run(24)
	s.cars.a.speed = 11
	s.run(60)
	T.equal(s.done.g1, "out")
	s.run(80)
	T.equal(s.cars.a.last.status, "finished")
	T.equal(s.cars.a.field, 2)
end)

T.test("who takes part but is blocked gets his whole time again, and no pause", function()
	-- a stands in front without a sign of life; b tries but gets away late, the opponent as well
	local s = stage({ a = 0, b = 0 }, { g1 = 0 }, { tries = { b = true } })
	s.run(19.9) -- green at 12
	T.equal(#s.idle, 0)
	s.run(20.2)
	T.equal(table.concat(s.idle), "a", "the idle one goes first")
	T.equal(s.director:enter("a", "oval_lap", 20.2), "event_pause")
	s.run(34)
	T.truthy(s.director:isBusy("b") and s.done.g1 == nil, "14 s later the others are still in")
	s.cars.g1.speed, s.cars.b.speed = 30, 30
	s.run(60)
	T.equal(s.cars.b.last.status, "finished")

	-- Both alive and neither gets on: the one in front goes, the other has his time again
	s = stage({ a = 0, b = 0 }, {}, { tries = { a = true, b = true } })
	s.run(26.9)
	T.equal(#s.idle, 0)
	s.run(27.2)
	T.equal(#s.idle, 1)
	s.run(41)
	T.equal(#s.idle, 1)
	s.run(43)
	T.equal(#s.idle, 2)
	T.equal(s.director:enter("a", "oval_lap", 43), nil, "no pause for who tried")

	-- Pushed off his place by the car behind him is no sign of life
	s = stage({ a = 0.15, b = 0 }, {}, { tries = { b = true } })
	s.run(20.2)
	T.equal(table.concat(s.idle), "a")
end)

T.test("who gives up on the grid leaves it", function()
	local s = stage({ a = 0, b = 0 }, {}, { tries = { b = true } })
	s.run(11) -- green at 12
	T.equal(s.director:quit("a", 11), true, "his car is in the way")
	T.equal(s.director:enter("a", "oval_lap", 11), nil, "before green: no pause")

	s = stage({ a = 0, b = 0 }, {}, { tries = { b = true } })
	s.run(20)
	T.equal(s.director:quit("a", 19.9), true)
	T.equal(s.director:enter("a", "oval_lap", 20), "event_pause", "after green without a touch of the pedal")
	s.run(34)
	T.truthy(s.director:isBusy("b"), "fresh time for the one behind")
	T.equal(s.director:quit("b", 34), true)
	T.equal(s.director:enter("b", "oval_lap", 34), nil, "he tried")

	s = stage({ a = 20, b = 20 }, {})
	s.run(20)
	T.equal(s.director:quit("a", 20), false, "on the course the car stays with him")
	s.director:leave("b", 20)
	T.equal(s.director:enter("a", "oval_lap", 20), nil)
	T.equal(s.director:quit("a", 20), false, "the waiting list has no car on the grid")

	s = stage({ a = 0 }, {})
	s.run(14)
	s.director:leave("a", 14)
	T.equal(s.director:enter("a", "oval_lap", 14), nil, "who left the server is not judged")
end)

T.test("a host without pedals: who left his place is alive", function()
	local s = stage({ a = 0 }, { g1 = 20 })
	s.run(12.1)
	s.cars.a.position -= vector.create(0, 0, 1.5)
	s.run(26.9)
	T.equal(#s.idle, 0)
	s.run(27.2)
	T.equal(#s.idle, 1)
	T.equal(s.director:enter("a", "oval_lap", 28), nil)
end)

T.test("a full grid also asks for opponents, so that the last ones are taken away", function()
	local s = stage({ a = 20, b = 20, c = 20, d = 20 }, {})
	s.run(1)
	T.equal(s.free, 0)
	T.equal(#s.players, 4)
end)

T.finish()
