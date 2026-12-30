--!nonstrict
--[[
	The host of the police alone, with scripted cars instead of players: whole pursuits without the time a client costs.
	Stand-in, NOT RUN IN STUDIO.
]]
local STUDS = 1 / 0.28

return function(h: any)
	local scenario, check, f = h.scenario, h.check, h.f

	-- cars: scripted by way of the road graph. A car without `player` is an opponent of the server.
	local function open(place: any, traffic: boolean?, town: boolean?): any
		local rig = h.start(place)
		local server, G = rig.server, place.G
		local function load(path: string): any
			return server:require(server.game, `@game/ReplicatedStorage/Redline/{path}`)
		end
		local function own(name: string): any
			return server:require(server.game, `@game/ServerScriptService/RedlineServer/{name}`)
		end
		local net = load("world/World").load("district").network
		local LaneDriver, Streets = load("world/emergency/LaneDriver"), load("world/emergency/Streets")
		local sent = {}
		local host = own("TrafficHost").new(net, 3, {
			FireClient = function(_, player, payload)
				sent[player] = load("world/traffic/TrafficCodec").decode(payload)
			end,
		}, server.workspace, not traffic)
		local s = { rig = rig, cars = {}, bills = {}, mail = {}, now = 5000, sent = sent, traffic = host, load = load }
		s.weather = { daylight = 1, rain = 0, fog = 0 }
		s.errors = {}
		local houses, height = {}, nil
		if town then
			local Ground = load("world/ground/Ground")
			local ground = Ground.build(net, load("world/ground/FirstDistrictGround"))
			height = function(x: number, z: number): number
				return Ground.height(ground, x, z)
			end
			houses = load("world/buildings/Town").generate(net, height).primitives
		end
		s.police = own("PoliceHost").new(net, houses, height, 5, host, {
			suspects = function()
				local out = {}
				for _, car in s.cars do
					if car.player and not car.absent then
						table.insert(out, car)
					end
				end
				return out
			end,
			others = function()
				local out = {}
				for _, car in s.cars do
					if not car.player then
						table.insert(out, car)
					end
				end
				return out
			end,
			conditions = function()
				return s.weather
			end,
			fine = function(player, outcome, level)
				table.insert(s.bills, { player = player, outcome = outcome, level = level })
				return s.pays or 1
			end,
			tell = function(player, message)
				table.insert(s.mail, {
					player = player,
					key = message.key,
					fine = message.fine,
					stays = message.stays,
					reason = message.reason,
				})
			end,
			report = function(problem)
				table.insert(s.errors, problem)
			end,
		})
		s.streets = s.police._streets
		local function set(car: any, position: vector, heading: number, speed: number)
			local ahead = vector.create(-math.sin(heading), 0, -math.cos(heading))
			local p, v = (position + vector.create(0, 0.5, 0)) * STUDS, ahead * speed * STUDS
			car.root.CFrame = G.CFrame.new(p.x, p.y, p.z) * G.CFrame.Angles(0, heading, 0)
			car.root.AssemblyLinearVelocity = G.Vector3.new(v.x, v.y, v.z)
		end
		s.set = set
		-- speed: number, or a function of the car and the time
		function s.add(id: number, way: number, along: number, speed: any, more: any?): any
			local root = server.globals.Instance.new("Part")
			root.CustomPhysicalProperties = G.PhysicalProperties.new(1, 0.3, 0.1, 1, 1)
			root.Parent = server.workspace
			local car = {
				id = id,
				root = root,
				size = vector.create(1.8, 1.3, 4.5),
				body = "coupe",
				colour = "white",
				plate = `P{id}`,
				lamps = true,
				permit = false,
				solid = true,
				player = nil,
				speed = speed,
				lane = LaneDriver.new(
					s.streets,
					{ way = way, along = along },
					if type(speed) == "number" then speed else more and more.from or 0
				),
			}
			if id > 0 then
				car.player = server:create("Player")
				car.player._i.props.UserId = id
			end
			for key, value in more or {} do
				car[key] = value
			end
			set(car, car.lane.position, car.lane.heading, car.lane.speed)
			table.insert(s.cars, car)
			return car
		end
		function s.unit(id: number, way: number, along: number, speed: number)
			local unit = s.police.world.units[id]
			unit.state, unit.target, unit.chosenAt = "duty", { way = way, along = s.streets.ways[way].length }, s.now
			s.police:put(id, { way = way, along = along }, speed)
		end
		function s.owner(track: number): number?
			return load("world/emergency/Perception").owner(s.police.perception, track)
		end
		function s.stage(player: number, level: number): any
			for _, seen in s.police.world._queue[#s.police.world._queue].sightings do
				if s.owner(seen.track) == player then
					local case = load("world/emergency/Cases").stage(s.police.world.cases, seen, level)
					case.asked = true
					s.police._told[player] = case.id
					return case
				end
			end
			error(`{player} is not in view`)
		end
		-- Nothing of the engine runs meanwhile. each: true = enough
		function s.run(seconds: number, each: ((number) -> boolean?)?): number
			for i = 1, math.floor(seconds * 10 + 0.5) do
				s.now += 0.1
				rig.clock.t += 0.1
				for _, car in s.cars do
					if not car.scripted then
						local lane = car.lane
						lane.exit = if #s.streets.ways[lane.way].exits > 0 and lane.exit == 0 then 1 else lane.exit
						local speed = if type(car.speed) == "function" then car.speed(car, s.now) else car.speed
						LaneDriver.advance(lane, s.streets, 0.1, speed, math.huge, 0)
						set(car, lane.position, lane.heading, lane.speed)
					end
				end
				local drivers = {}
				for _, car in s.cars do
					if not car.absent then
						table.insert(drivers, car)
					end
				end
				host:step(s.now, s.now, 0.1, drivers)
				if each and each(i / 10) then
					return i / 10
				end
			end
			return seconds
		end
		function s.struck(unit: any): boolean
			return host:isWreck(unit.id)
		end
		function s.finish()
			check("no errors in the host", #s.errors == 0, s.errors[1])
			h.noErrors(rig)
		end
		return s
	end
	local function outcomes(s: any): string
		local out = {}
		for _, bill in s.bills do
			table.insert(out, `{bill.player} {bill.outcome} {bill.level}`)
		end
		return table.concat(out, ", ")
	end
	local function told(s: any): string
		local out = {}
		for _, item in s.mail do
			table.insert(out, `{item.player} {string.gsub(item.key, "^police%.", "")}`)
		end
		return table.concat(out, ", ")
	end

	h.alone = { open = open, outcomes = outcomes, told = told }

	scenario("police escape", function(place)
		-- By night in fog nobody reads his plate, and he is faster than they are
		local s = open(place)
		s.weather = { daylight = 0, rain = 0, fog = 0.6 }
		local car = s.add(1, 7, 70, 30)
		s.unit(1, 7, 40, 28)
		s.run(0.3)
		local case = s.stage(1, 1)
		case.record.description.plate = nil
		car.plate = "UNREADABLE"
		car.speed = 60
		local lost, nearest = nil, math.huge
		local took = s.run(200, function(t)
			lost = lost or (if string.find(told(s), "lost") then t else nil)
			for _, unit in s.police._units do
				if lost and t > lost + 20 then
					nearest = math.min(nearest, vector.magnitude(unit.shown.position - car.lane.position))
				end
			end
			return #s.police.world.cases.list == 0 and t > 5
		end)
		check("they lose him", lost ~= nil, told(s))
		check("the search ends", took < 200 and #s.police.world.cases.list == 0, `{f(took)} s, {told(s)}`)
		check("nobody knows him, nobody pays", #s.bills == 0, outcomes(s))
		check("he hears that it is over", string.find(told(s), "1 outcome.escaped") ~= nil, told(s))
		check("nobody followed him unseen", nearest > 40, `{f(nearest)} m`)
		s.finish()
	end)

	scenario("police two players", function(place)
		-- Two cars of one kind. The one who speeds is asked, stops and pays; the other drives past and pays nothing
		local s = open(place)
		local asked = false
		local fast = s.add(11, 7, 70, function(_, now)
			for _, item in s.mail do
				asked = asked or (item.player == 11 and item.key == "police.stop_request")
			end
			return if asked then 0 else 28
		end, { from = 28 })
		s.add(12, 7, 20, 12)
		s.unit(1, 7, 45, 15)
		s.run(60, function()
			return #s.bills > 0
		end)
		s.run(20)
		check("one bill for the one who sped", outcomes(s) == "11 complied 1", outcomes(s))
		check("the other one hears nothing", not string.find(told(s), "12 "), told(s))
		check("he stopped before anybody touched him", fast.lane.speed == 0)
		-- Now that one leaves with a case open, before the profile is closed
		local calm = s.cars[2]
		table.clear(s.bills)
		calm.speed = 0
		s.unit(2, calm.lane.way, math.max(calm.lane.along - 25, 0), 0)
		s.run(0.5)
		s.stage(12, 2)
		s.police:moved(12, false)
		check("leaving is settled at once", outcomes(s) == "12 abandoned 2", outcomes(s))
		calm.absent = true
		s.run(15)
		check("and only once", outcomes(s) == "12 abandoned 2", outcomes(s))
		s.finish()
	end)

	scenario("police contacts", function(place)
		local s = open(place)
		local codec = s.load("network/TrafficReport")
		local TrafficHost = s.traffic
		-- What Perception tells the dispatcher about the contacts
		local impact, struck = {}, {}
		local function listen()
			for _, seen in s.police.world._queue[#s.police.world._queue].sightings do
				local player = s.owner(seen.track)
				impact[player] = math.max(impact[player] or 0, seen.impact)
				struck[player] = struck[player] or seen.struck
			end
		end
		-- 21 rams the unit; the report comes when his car already stands
		local unit
		s.unit(1, 7, 100, 0)
		local rammer = s.add(21, 7, 75, 14)
		local before
		s.run(4, function()
			listen()
			unit = s.police._units[1].shown
			before = rammer.lane.position
			return vector.magnitude(unit.position - rammer.lane.position) < 6
		end)
		rammer.speed, rammer.lane.speed = 0, 0
		local pushed = unit.speed
		s.set(rammer, rammer.lane.position, rammer.lane.heading, 0)
		local drivers = s.cars
		local report = codec.encode({ id = unit.id, position = unit.position, heading = unit.heading })
		local other = s.add(22, 7, 20, 0)
		check("somebody far away cannot report it", not TrafficHost:report(report, other, 0, drivers, s.now))
		check("a real crash counts", TrafficHost:report(report, rammer, 14, drivers, s.now), `{before}`)
		check("the unit is a wreck now", not table.find(TrafficHost.units, unit) and #TrafficHost._wrecks == 1)
		-- Somebody else looks on from behind
		s.unit(2, 7, 45, 0)
		s.run(0.3, listen)
		local brought = 14 - pushed
		check(
			"with the speed from before the touch",
			brought > 5 and math.abs((impact[21] or 0) - brought) < 0.7,
			`{f(impact[21])} of {f(brought)} m/s`
		)
		s.run(12, listen)
		check("it stays out of service", s.police._units[1] == nil)
		check(
			"a case at level 3",
			string.find(told(s), "21 level.3") ~= nil or string.find(told(s), "21 stop_request") ~= nil,
			told(s)
		)

		-- Touching a unit at walking pace does not take it off the road
		local calm = open(place)
		calm.unit(1, 7, 100, 0)
		local creeper = calm.add(31, 7, 94.8, 2.4)
		calm.run(0.3)
		unit = calm.police._units[1].shown
		report = calm.load("network/TrafficReport")
			.encode({ id = unit.id, position = unit.position, heading = unit.heading })
		check("leaning on it is no way to remove it", not calm.traffic:report(report, creeper, 1, calm.cars, calm.now))

		-- Two players, one runs into the other from behind; a third brakes hard alone
		local duel = open(place)
		local first, second = duel.add(41, 7, 140, 10), duel.add(42, 7, 120, 22)
		local alone = duel.add(43, 7, 60, 20)
		duel.unit(1, 7, 40, 0)
		s = duel
		table.clear(impact)
		table.clear(struck)
		local done = false
		duel.run(4, function(t)
			listen()
			if not done and first.lane.along - second.lane.along < 5.4 then
				done = true
				first.lane.speed, first.speed, second.lane.speed, second.speed = 16, 16, 15, 0
				duel.set(first, first.lane.position, first.lane.heading, 16)
				duel.set(second, second.lane.position, second.lane.heading, 15)
			end
			alone.speed = if t > 1 then 0 else 20
			return false
		end)
		check("the struck one is excused", struck[41] == true and not struck[42])
		check("between players nobody is accused", (impact[42] or 0) == 0, f(impact[42]))
		check("braking is no contact", not struck[43] and (impact[43] or 0) == 0)

		-- An opponent of the server is a car, never somebody to look at
		local race = open(place)
		race.add(-3, 7, 100, 30)
		race.unit(1, 7, 60, 15)
		local seen = 0
		race.run(5, function()
			seen += #race.police.world._queue[#race.police.world._queue].sightings
			return false
		end)
		check("an opponent is not observed", seen == 0 and #race.police.world.cases.list == 0, seen)
		-- One that stands in the lane of a unit: it brakes in time and keeps its distance
		local queue = open(place)
		local parked = queue.add(-4, 7, 150, 0)
		queue.unit(1, 7, 60, 15)
		local hardest, speed = 0, 15
		queue.run(14, function()
			local now = queue.police._units[1].shown.speed
			hardest, speed = math.max(hardest, (speed - now) / 0.1), now
			return false
		end)
		local gap = parked.lane.along - queue.police._units[1].car.along - 4.6
		check(
			"a unit stops behind others like a car",
			hardest < 7.5 and gap > 3 and gap < 9,
			`{f(hardest)} m/s2, {f(gap)} m`
		)
		s.finish()
	end)

	scenario("police many", function(place)
		-- Twelve players, everybody in the streets with traffic, some of them wanted
		local s = open(place, true, true)
		local list = s.streets.list
		for i = 1, 12 do
			local way = list[(i * 7) % #list + 1]
			s.add(100 + i, way.index, way.length / 2, function(car)
				local limit = s.streets.ways[car.lane.way].limit
				return if i % 4 == 0 then 0 else limit * (if i % 3 == 0 then 1.6 else 1)
			end)
		end
		local chased = s.cars[1].lane
		s.unit(1, chased.way, math.max(chased.along - 25, 0), 5)
		s.run(1)
		s.stage(101, 4)
		local slow = 0
		local worst, sum, steps, most, inside, hidden = 0, 0, 0, 0, 0, 0
		local step = s.traffic.before
		s.traffic.before = function(...)
			local clock = os.clock()
			step(...)
			local took = os.clock() - clock
			worst, sum, steps = math.max(worst, took), sum + took, steps + 1
			slow += if took > 0.002 then 1 else 0
		end
		local Footprint = s.load("shared/Footprint")
		local Sightlines, lines = s.load("world/emergency/Sightlines"), s.police.perception.lines
		local perceived, withheld = {}, 0
		local before, came, went, popped = {}, 0, 0, 0
		for _, unit in s.traffic.units do
			before[unit] = unit.position
		end
		local function plain(position)
			for _, car in s.cars do
				local eye = car.lane.position + vector.create(0, 2, 0)
				local d = vector.magnitude(position - eye)
				if d < 100 or (d < 420 and Sightlines.clear(lines, eye, position + vector.create(0, 1.5, 0))) then
					return true
				end
			end
			return false
		end
		local moved, last = 0, {}
		s.run(150, function()
			local shapes = {}
			most = math.max(most, #s.traffic.units)
			local now = {}
			for _, unit in s.traffic.units do
				now[unit] = unit.position
				if not before[unit] then
					came += 1
					popped += if plain(unit.position) then 1 else 0
				end
			end
			for unit, position in before do
				if not now[unit] and not s.struck(unit) then
					went += 1
					popped += if plain(position) then 1 else 0
				end
			end
			before = now
			for _, unit in s.traffic.units do
				local mine = { position = unit.position, heading = unit.heading, halfWidth = 0.85, halfLength = 2.25 }
				for _, other in s.traffic._world.vehicles do
					local theirs = {
						position = other.position,
						heading = other.heading,
						halfWidth = other.body.width / 2,
						halfLength = other.body.length / 2,
					}
					if math.abs(other.position.y - unit.position.y) < 2 and Footprint.touching(mine, theirs, -0.15) then
						inside += 1
					end
				end
				table.insert(shapes, mine)
				moved = math.max(moved, if last[unit.id] then vector.magnitude(unit.position - last[unit.id]) else 0)
				last[unit.id] = unit.position
			end
			-- Those who stand still: no word about a unit behind the houses, but for the moment after they lost sight of it
			for _, car in s.cars do
				local snapshot = s.sent[car.player]
				if car.lane.speed > 0 or not snapshot then
					continue
				end
				local eye = car.lane.position + vector.create(0, 3.5, 0)
				for _, unit in s.traffic.units do
					local key = `{car.id}/{unit.id}`
					local distance = vector.magnitude(unit.position - car.lane.position)
					local up = vector.create(0, 1.2, 0)
					if distance < 62 or (distance < 422 and Sightlines.clear(lines, eye, unit.position + up)) then
						perceived[key] = s.now
					end
					local named = false
					for _, item in snapshot.vehicles do
						named = named or item.id == unit.id
					end
					local late = s.now - (perceived[key] or -1) > 1.15
					hidden += if named and late then 1 else 0
					withheld += if late and distance < 420 then 1 else 0
				end
			end
			return false
		end)
		check("never more units than the rules allow", most >= 4 and most <= 6, most)
		check("nobody sees one appear or vanish", popped == 0 and came > 0, `{came} came, {went} went, {popped} seen`)
		check("they move like cars", moved < 6.5, `{f(moved)} m in a step`)
		local samples = steps * most
		check(
			"they keep off the traffic",
			inside < samples * 0.005,
			`{inside} overlaps in {steps} steps, {#s.traffic._wrecks} wrecks`
		)
		print(
			`  time per step: mean {f(sum / steps * 1000, 3)} ms, worst {f(worst * 1000, 2)} ms, {slow} of {steps} steps above 2 ms, {most} units`
		)
		check("a fixed small cost", sum / steps < 0.002 and worst < 0.02)
		check(
			"nobody is told about units he cannot perceive",
			hidden == 0 and withheld > 100,
			`{hidden} told, {withheld} withheld`
		)
		s.finish()
	end)
end
