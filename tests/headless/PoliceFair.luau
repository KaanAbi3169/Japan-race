--!nonstrict
--[[
	What the police must not do to players: findings of the review of 2026-12-30, one scenario for each group. Scripted cars
	as in PoliceHostAlone where that is enough, the whole game otherwise. Stand-in, NOT RUN IN STUDIO.
]]
return function(h: any)
	local scenario, check, f = h.scenario, h.check, h.f
	local alone, police = h.alone, h.police
	local open, outcomes, told = alone.open, alone.outcomes, alone.told

	local function place(s: any, way: number, along: number): vector
		return s.load("world/emergency/Streets").place(s.streets, { way = way, along = along })
	end
	local function hitUnit(s: any, car: any, unit: any, speed: number): boolean
		local report = s.load("network/TrafficReport")
			.encode({ id = unit.id, position = unit.position, heading = unit.heading })
		return s.traffic:report(report, car, speed, s.cars, s.now)
	end

	scenario("police twice", function(world)
		-- A light bump, and 8 s later, in the rest without excuse, he is rammed and slides into a unit for more than 2 s.
		local s = open(world)
		s.unit(1, 7, 100, 0)
		s.unit(2, 7, 60, 0)
		s.run(0.2)
		s.add(-9, 7, 107, 0)
		s.run(1)
		local victim, other = s.add(51, 7, 70, 0), s.add(52, 7, 45, 0)
		other.scripted, victim.scripted = true, true
		local function pose(a: number, av: number, v: number, vv: number)
			s.set(other, place(s, 7, a), other.lane.heading, av)
			s.set(victim, place(s, 7, v), victim.lane.heading, vv)
		end
		pose(65.45, 5, 70, 0)
		s.run(0.1)
		pose(65.4, 0, 70, 2.6)
		s.run(0.1)
		pose(45, 0, 70, 0)
		s.run(7)
		local resting = next(s.police._touches.rests) ~= nil
		local ap, vp, av, vv = 45, 70, 22, 0
		local rammed, struck, accepted = nil, nil, false
		s.run(6, function()
			if struck then
				av, vv = 0, 0
			elseif av > 15 and vp - ap <= 4.55 then
				av, vv, rammed = 7, 9, s.now
			end
			ap += av * 0.1
			vp += vv * 0.1
			pose(ap, av, vp, vv)
			local unit = s.police._units[1]
			if unit and not struck and vector.magnitude(unit.shown.position - place(s, 7, vp)) < 4.9 then
				accepted, struck = hitUnit(s, victim, unit.shown, vv), s.now
			end
		end)
		s.run(25)
		local slide = if rammed and struck then struck - rammed else 0
		check("he slides into the unit long after the ram", resting and accepted and slide > 2, f(slide))
		check("rammed twice: he answers for nothing", #s.bills == 0 and #s.mail == 0, `{told(s)} {outcomes(s)}`)
	end)

	scenario("police shoved", function(world)
		-- `hard`: rammed into the unit; otherwise pushed along until he meets it. alone: he does it himself
		for _, how in { "rammed", "pushed", "alone" } do
			local s = open(world)
			s.unit(1, 7, 100, 0)
			s.unit(2, 7, 60, 0)
			s.run(0.2)
			s.add(-9, 7, 107, 0) -- keeps the unit where it is, and may call
			s.run(1)
			local hard = how == "rammed"
			local victim = s.add(51, 7, 78, 0)
			local other = s.add(52, 7, if hard then 70 elseif how == "pushed" then 73.3 else 20, if hard then 22 else 0)
			other.scripted, victim.scripted = true, true
			local ap, vp = other.lane.along, victim.lane.along
			local av, vv, done, accepted = if hard then 22 else 0, 0, false, false
			local calls = 0
			s.run(12, function()
				if done then
					av, vv = 0, 0
				elseif how == "alone" then
					vv = math.min(vv + 0.8, 11)
				elseif vp - ap <= 4.55 then
					if hard then
						if av > 15 then
							av, vv = 11, 12
						end
					else
						av = math.min(av + 0.3, 9)
						vv = av
					end
				elseif not hard then
					av += 0.3
				end
				ap += av * 0.1
				vp += vv * 0.1
				s.set(other, place(s, 7, ap), other.lane.heading, av)
				s.set(victim, place(s, 7, vp), victim.lane.heading, vv)
				local unit = s.police._units[1]
				if unit and not done and vector.magnitude(unit.shown.position - place(s, 7, vp)) < 4.9 then
					accepted = hitUnit(s, victim, unit.shown, vv)
					done = true
				end
			end)
			s.run(30, function()
				calls = math.max(calls, #s.police.perception._pending)
			end)
			check(`{how}: the unit was struck`, done and accepted, told(s))
			if how == "alone" then
				check("who does it himself answers for it", #s.bills + #s.police.world.cases.list > 0, told(s))
			else
				check(
					`{how}: he answers for nothing`,
					#s.bills == 0 and #s.mail == 0 and #s.police.world.cases.list == 0 and calls == 0,
					`{told(s)} {outcomes(s)} {calls} calls`
				)
			end
			s.finish()
		end
	end)

	scenario("police pushed on", function(world)
		-- Asked to stop, and a friend's bumper keeps him rolling: no refusal, but not for ever
		local s = open(world)
		local car, friend = s.add(81, 7, 40, 0), s.add(82, 7, 35.4, 0)
		local unit = s.add(-3, 7, 200, 0) -- the road ends there, no traffic comes
		unit.absent = true
		s.unit(1, 7, 25, 0)
		s.run(0.5)
		local case = s.stage(81, 1)
		car.scripted, friend.scripted = true, true
		local along, refused, asked = 40, nil, nil
		s.run(75, function(t)
			along += 0.15
			s.set(car, place(s, 7, along), car.lane.heading, 1.5)
			s.set(friend, place(s, 7, along - 4.55), car.lane.heading, 1.5)
			asked = asked or (if case.request then t else nil)
			refused = refused or (if case.fled then t else nil)
			return refused ~= nil
		end)
		check("he is asked", asked ~= nil, told(s))
		check(
			"being pushed is no refusal for half a minute",
			refused and asked and refused - asked > 55,
			`asked {f(asked)} s, refused {refused and f(refused)} s`
		)
		check("two friends cannot do it for ever", refused ~= nil and refused - asked < 70)
		s.finish()
	end)

	scenario("police bumped", function(world)
		-- A friend bumps him every 5 s while he races through the town
		local LaneDriver
		local function setup(speed: number): (any, any, any, (number, boolean) -> ())
			local s = open(world)
			LaneDriver = s.load("world/emergency/LaneDriver")
			local a, b = s.add(71, 7, 70, speed), s.add(72, 7, 40, speed)
			a.scripted, b.scripted = true, true
			s.unit(1, 7, 45, 5)
			s.run(0.4)
			return s,
				a,
				b,
				function(v, hit)
					a.lane.exit = if a.lane.exit == 0 then 1 else a.lane.exit
					LaneDriver.advance(a.lane, s.streets, 0.1, v, math.huge, 0)
					v = a.lane.speed
					local ahead = vector.create(-math.sin(a.lane.heading), 0, -math.cos(a.lane.heading))
					s.set(a, a.lane.position, a.lane.heading, if hit then v + 3 else v)
					s.set(
						b,
						a.lane.position - ahead * (if hit then 4.6 else 7),
						a.lane.heading,
						if hit then v + 4 else v
					)
				end
		end
		local s, _, _, move = setup(18)
		s.stage(71, 1)
		s.run(60, function(t)
			move(45, math.floor(t * 10 + 0.5) % 50 == 3)
			return false
		end)
		check(
			"bumping each other is no free pass",
			string.find(told(s), "71 level.3") ~= nil or string.find(told(s), "71 level.2") ~= nil,
			`{told(s)} {outcomes(s)}`
		)
		-- Asked to stop he drives on, gets a bump and is out of view
		local r, runner, friend, go = setup(18)
		local case = r.stage(71, 1)
		local asked
		r.run(12, function(t)
			asked = asked or (if case.request then t else nil)
			local bump = asked ~= nil and t > asked + 4
			go(18, bump)
			return bump
		end)
		r.run(0.3, function()
			go(18, false)
			return false
		end)
		check("a bump before he disappears", case.request ~= nil and not case.fled, told(r))
		r.set(runner, vector.create(5000, 0, 5000), 0, 0)
		r.set(friend, vector.create(5000, 0, 5100), 0, 0)
		r.run(7)
		check("driving out of view stays a refusal", case.shoved and case.fled, told(r))
		s.finish()
		-- Moved in plain sight and nobody told the police: first the bill, and no word that he may go
		local m = open(world)
		local car = m.add(74, 7, 70, 0)
		car.scripted = true
		m.unit(1, 7, 50, 0)
		m.run(0.5)
		m.stage(74, 3)
		m.run(0.8)
		m.set(car, place(m, 7, 135), car.lane.heading, 0)
		m.run(5)
		check(
			"a leap: the bill, not a release",
			outcomes(m) == "74 excused 3" and not string.find(told(m), "released"),
			`{outcomes(m)}: {told(m)}`
		)
		m.finish()
	end)

	scenario("police lookalike", function(world)
		local s = open(world)
		local a = s.add(71, 7, 70, 0)
		s.unit(1, 7, 45, 0)
		s.run(0.5)
		s.stage(71, 3)
		s.run(1)
		s.set(a, vector.create(5000, 0, 5000), 0, 0)
		a.scripted = true
		s.run(8)
		check("the wanted one is told that they search", string.find(told(s), "71 lost") ~= nil, told(s))
		table.clear(s.mail)
		s.weather = { daylight = 0, rain = 10, fog = 0.5 } -- no plate from far
		local car = s.police._units[1].car
		local b = s.add(72, car.way, car.along + 50, 5)
		local first, checked
		s.run(40, function()
			for _, item in s.mail do
				first = first or (if item.player == 72 then item else nil)
			end
			if first and not checked then
				checked = true
				b.speed = 0
			end
			return false
		end)
		check(
			"the innocent one is never told of a search",
			not string.find(told(s), "72 found")
				and not string.find(told(s), "72 lost")
				and not string.find(told(s), "72 level"),
			told(s)
		)
		check(
			"he is asked first, with the reason",
			first and first.key == "police.stop_request" and first.reason == "check" and first.stays,
			told(s)
		)
		check("and then he hears that he may go", string.find(told(s), "72 outcome.released") ~= nil, told(s))
		check("he pays nothing", not string.find(outcomes(s), "72"), outcomes(s))
		s.finish()
	end)

	scenario("police scrape", function(world)
		local s = open(world)
		s.unit(1, 7, 100, 0)
		s.unit(2, 7, 60, 0)
		s.run(0.2)
		local c = s.add(61, 7, 95, 14)
		local Footprint = s.load("shared/Footprint")
		c.scripted = true
		local unit
		for _ = 1, 3 do
			unit = s.police._units[1].shown
			local _, right = Footprint.axes(unit.heading)
			s.set(c, unit.position + right * 1.8, unit.heading, 14)
			s.run(0.1)
		end
		unit = s.police._units[1].shown
		local _, right = Footprint.axes(unit.heading)
		s.set(c, unit.position + right * 1.8, unit.heading, 14)
		check(
			"scraping along a unit does not remove it",
			not hitUnit(s, c, unit, 14) and table.find(s.traffic.units, unit) ~= nil
		)
		-- One threshold: what removes a unit is a collision, what is none removes nothing
		local COLLISION = s.load("world/emergency/EmergencyConfig").COLLISION
		for _, over in { -0.3, 0.3 } do
			local t = open(world)
			t.unit(1, 7, 100, 0)
			t.unit(2, 7, 60, 0)
			t.run(0.2)
			t.add(-9, 7, 107, 0)
			t.run(1.5)
			unit = t.police._units[1].shown
			local driver = t.add(62, 7, 90, 0)
			driver.scripted = true
			local ahead = Footprint.axes(unit.heading)
			local speed = unit.speed + COLLISION + over
			for i = 1, 4 do
				t.set(driver, unit.position - ahead * (4.6 + 0.4 * (4 - i)), unit.heading, speed)
				t.run(0.1)
				unit = t.police._units[1].shown
				speed = unit.speed + COLLISION + over
				t.set(driver, unit.position - ahead * 4.6, unit.heading, speed)
			end
			local gone, impact = hitUnit(t, driver, unit, speed), 0
			t.run(1, function()
				for _, seen in t.police.world._queue[#t.police.world._queue].sightings do
					impact = math.max(impact, if t.owner(seen.track) == 62 then seen.impact else 0)
				end
			end)
			check(
				`{f(COLLISION + over)} m/s: {if over > 0 then "wreck and offence" else "neither"}`,
				gone == (over > 0) and (impact >= COLLISION) == (over > 0),
				`{gone}, {f(impact)}`
			)
		end
		s.finish()
	end)

	scenario("police errors", function(world)
		local s = open(world)
		s.add(71, 7, 70, 0)
		s.unit(1, 7, 45, 0)
		s.run(0.5)
		s.stage(71, 3)
		local hit = {
			player = 71,
			unit = false,
			shape = { position = place(s, 7, 74), heading = 0, halfWidth = 1, halfLength = 2 },
			velocity = vector.zero,
		}
		table.insert(s.traffic.hits, hit)
		s.police._host.conditions = function()
			error("planted")
		end
		s.run(2)
		check("switched off after five errors", s.traffic.before == nil and #s.traffic.units == 0 and #s.errors == 2)
		check("the notice is taken back", string.find(told(s), "71 outcome.released") ~= nil, told(s))
		s.police:moved(71, false)
		check("nobody pays a service that does not exist", #s.bills == 0, outcomes(s))
		check("nothing piles up", #s.traffic.hits == 0)
		local v = open(world, true)
		local car = v.add(72, 7, 70, 0)
		v.run(3)
		v.traffic.before = nil
		local vehicle = v.traffic._world.vehicles[1]
		car.scripted = true
		local ahead = v.load("shared/Footprint").axes(vehicle.heading)
		v.set(car, vehicle.position - ahead * (vehicle.body.length / 2 + 2.3), vehicle.heading, vehicle.speed + 8)
		check("a crash with the traffic counts", hitUnit(v, car, vehicle, 20))
		check("and is not kept without police", #v.traffic.hits == 0, #v.traffic.hits)
		-- Under 100 yen
		local poor = open(world)
		poor.pays = 0
		poor.add(73, 7, 70, 0)
		poor.unit(1, 7, 50, 0)
		poor.run(0.5)
		poor.stage(73, 1)
		poor.run(20)
		check(
			"nothing to pay is said so",
			told(poor) == "73 outcome.unpaid" or string.find(told(poor), "73 outcome.unpaid"),
			told(poor)
		)
		for _, item in poor.mail do
			check("no fine of 0 yen", item.fine == nil)
		end
	end)

	scenario("police race streets", function(world)
		local s = open(world, false, true)
		local events = s.load("race/Events").list(s.load("world/World").load("district"))
		local Streets = s.load("world/emergency/Streets")
		for _, event in events do
			if not event.edges or #event.edges == 0 then
				continue
			end
			local on: any = nil
			for _, way in s.streets.list do
				if way.edge == event.edges[2] and way.length > 60 then
					on = way
				end
			end
			on = on or s.streets.list[1]
			-- A patrol inside, one chased car that stays in the closed street, spectators nowhere near
			s.traffic:close({})
			s.run(4)
			s.unit(1, on.index, 10, 5)
			local runner = s.add(200 + #s.cars, on.index, math.min(40, on.length - 5), 0)
			s.run(0.5)
			s.stage(runner.id, 4)
			s.traffic:close(event.edges)
			local late, left, targets, tried = 0, nil, 0, 0
			local closed = {}
			for _, edge in event.edges do
				closed[edge] = true
			end
			s.run(90, function(t)
				local inside = 0
				for id, unit in s.police._units do
					local spot = { way = unit.car.way, along = unit.car.along }
					inside += if closed[s.streets.ways[spot.way].edge] then 1 else 0
					tried += if unit.car.link == 0 then 1 else 0
					local node = s.streets.graph.net.nodes[s.streets.ways[spot.way].node]
					inside += if t > 6 and unit.car.link > 0 and s.streets.blocked[node.index] then 1 else 0
				end
				left = left or (if inside == 0 then t else nil)
				late += if t > 6 then inside else 0
				for _, block in s.police.world.blocks do
					targets += if Streets.isClosed(s.streets, block.spot) then 1 else 0
				end
				for _, unit in s.police.world.units do
					targets += if t > 1
							and unit.role == "post"
							and unit.target
							and Streets.isClosed(s.streets, unit.target)
						then 1
						else 0
				end
				return false
			end)
			check(`{event.id}: gone before the start`, left and left <= 5.2, left and f(left))
			check(`{event.id}: no unit comes back`, late == 0 and tried > 200, `{late} of {tried}`)
			check(`{event.id}: no post and no block there`, targets == 0, targets)
			runner.absent = true
			s.run(10)
		end
		s.finish()
	end)

	scenario("police driving", function(world)
		-- A patrol without a case waits at red lights
		local s = open(world)
		local Signals = s.load("world/traffic/Signals")
		local ran, crossed = 0, 0
		for _, way in s.streets.list do
			local control = s.streets.graph.net.nodes[way.node].control
			if control ~= "signal" or way.length < 60 or crossed > 25 then
				continue
			end
			s.unit(1, way.index, way.stop - 35, 8)
			local unit = s.police._units[1]
			local last, count = unit.car.along, 0
			s.run(35, function()
				count += 1
				if s.police._units[1] ~= unit or unit.car.way ~= way.index then
					return true
				end
				if last <= way.stop and unit.car.along > way.stop then
					crossed += 1
					local before = Signals.aspect(s.police._program, way.node, way.group, s.now - 1.5)
					local now = Signals.aspect(s.police._program, way.node, way.group, s.now)
					ran += if before == "red" and now == "red" then 1 else 0
				end
				last = unit.car.along
				return false
			end)
			s.police._units[1] = nil
			s.run(0.1)
		end
		check("no patrol runs a red light", ran == 0 and crossed > 10, `{ran} of {crossed}`)
		-- Somebody appears right before the bumper: the rules need a moment, the unit does not drive into him
		local t = open(world)
		t.unit(1, 7, 60, 9)
		t.run(0.3)
		local unit = t.police._units[1]
		local car = t.add(91, 7, unit.car.along + 6.5, 0)
		local Footprint = t.load("shared/Footprint")
		local inside, turned, lamps = 0, 0, 0
		t.run(3, function()
			local mine =
				{ position = unit.shown.position, heading = unit.shown.heading, halfWidth = 0.8, halfLength = 2.2 }
			local his = { position = car.lane.position, heading = car.lane.heading, halfWidth = 0.9, halfLength = 2.25 }
			inside += if Footprint.touching(mine, his, 0) then 1 else 0
		end)
		check("a unit never drives into somebody", inside == 0, inside)
		-- Lamps before it stands across the road
		local u = open(world)
		u.unit(1, 7, 60, 0)
		unit = u.police._units[1]
		local opposite = u.streets.ways[7].opposite
		u.police.world.units[1].target = { way = opposite, along = u.streets.ways[opposite].length - 5 }
		u.run(10, function()
			if unit.car.turning > 0 then
				turned += 1
				lamps += if unit.shown.indicator > 0 then 1 else 0
			end
		end)
		check("roof lamps while it turns round", turned > 10 and lamps == turned, `{lamps} of {turned}`)
		-- Not in front of somebody who comes: a car of the server drives past on the other side meanwhile
		local w = open(world)
		w.unit(1, 7, 100, 5) -- still rolls: it must not begin in the step in which it comes to a stand
		local way = w.streets.ways[opposite]
		w.add(-5, opposite, math.max(way.length - 100 - 80, 5), 13)
		unit = w.police._units[1]
		w.police.world.units[1].target = { way = opposite, along = way.length - 5 }
		local gap, began = math.huge, nil
		w.run(16, function(t)
			local other = w.cars[1].lane.position
			gap =
				math.min(gap, if unit.car.turning > 0 then vector.magnitude(other - unit.shown.position) else math.huge)
			local toward = vector.dot(other - unit.shown.position, Footprint.axes(w.cars[1].lane.heading)) < 0
			began = began or (if unit.car.turning > 0 then { t, toward } else nil)
		end)
		check("it lets others pass before it turns", began and began[1] > 4 and not began[2], began and f(began[1]))
		-- Somebody comes all the time: on to the next junction instead of waiting for ever
		local x = open(world)
		x.unit(1, 7, 100, 0)
		local stream = x.add(-6, opposite, way.length - 100 - 60, 13)
		stream.scripted = true
		x.set(stream, stream.lane.position, stream.lane.heading, 13)
		x.police.world.units[1].target = { way = opposite, along = way.length - 5 }
		unit = x.police._units[1]
		local left, turns = nil, 0
		x.run(70, function(t)
			x.police.world.units[1].chosenAt = x.now
			turns += if unit.car.way == 7 and unit.car.turning > 0 then 1 else 0
			left = if unit.car.way ~= 7 then t else nil
			return left ~= nil
		end)
		check(
			"it does not wait for a gap for ever",
			left ~= nil and left > 20 and turns == 0,
			`{left and f(left)}, {turns}`
		)
		s.finish()
	end)

	-- The whole game ------------------------------------------------------------------------------
	local function player(rig: any, id: number, edit: any?): (any, any)
		local client = h.phone(rig, `p{id}`, id, { edit = edit })
		h.ready(rig, client)
		h.remotesOf(client).Garage.OnClientEvent:Connect(function(update)
			client.seenMoney = update.garage.money
		end)
		h.remotesOf(client).Garage:FireServer("view")
		rig:run(0.2)
		return client, police.mail(client)
	end
	local function suspect(rig: any, id: number): any
		for _, item in rig.police._host.suspects() do
			if item.id == id then
				return item
			end
		end
		return nil
	end

	scenario("police notice", function(world)
		local rig = police.open(world)
		local client, list = player(rig, 101)
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		local case = police.wanted(rig, 101, 1, false)
		case.offences.red_light = rig.police._time
		local car = rig:car(client, rig.server).root
		local asked
		rig:run(16, function(t)
			case.still = 0
			case.mercy = 0
			asked = asked or (if police.count(list, "police.stop_request") > 0 then t else nil)
			return asked ~= nil and t > asked + 9
		end)
		local text = `{h.text(client, "police.stop_request")}\n{h.text(client, "police.reason.red_light")}`
		check("the request stays, and names the reason", asked ~= nil and h.showsText(client, text), police.keys(list))
		check("he still stands", vector.magnitude(car.AssemblyLinearVelocity) < 1)
		-- Level 4: his car is towed
		case.level, case.told, case.fled = 4, 4, true
		local before = rig:car(client, rig.server).p
		rig:run(8, function()
			return police.count(list, "police.outcome.stopped") > 0
		end)
		rig:run(1)
		local moved = vector.magnitude(rig:car(client, rig.server).p - before)
		check("stopped at level 4: towed to the station", moved > 100, `{f(moved)} m, {police.keys(list)}`)
		h.noErrors(rig)
	end)

	scenario("police copy", function(world)
		-- The screen of a player: how hard he has to hit the copy of a unit until his device reports it
		local rig = police.open(world)
		local client = player(rig, 101)
		local peer = client.peer
		local Loop = peer:require(peer.game, "@game/StarterPlayer/StarterPlayerScripts/RedlineClient/TrafficLoop")
		local Codec, Kinds =
			police.load(peer, "world/traffic/TrafficCodec"), police.load(peer, "world/traffic/VehicleKinds")
		local G = rig.place.G
		local root = peer.globals.Instance.new("Part")
		root.Parent = peer.workspace
		root.CustomPhysicalProperties = G.PhysicalProperties.new(1, 0.3, 0.1, 1, 1)
		local size = vector.create(1.8, 1.3, 4.5)
		-- speed: along the road; aside: m beside the unit
		local function strikes(kind: number, speed: number, ahead: number, aside: number): number
			local reports, push = 0, nil
			local loop = Loop.new({
				OnClientEvent = {
					Connect = function(_, callback)
						push = callback
					end,
				},
			}, {
				FireServer = function()
					reports += 1
				end,
			})
			local vehicle = {
				id = 241,
				kind = kind,
				colour = 1,
				position = vector.create(0, 0, -ahead),
				heading = 0,
				pitch = 0,
				roll = 0,
				speed = 0,
				brake = false,
				indicator = 0,
			}
			push(Codec.encode(100, { vehicle }))
			root.CFrame = G.CFrame.new(aside / 0.28, 0, 0)
			root.AssemblyLinearVelocity = G.Vector3.new(0, 0, -speed / 0.28)
			loop:update(100.21, 1 / 60, false, root, size)
			return reports
		end
		local unit = Kinds.POLICE
		check("leaning on a unit reports nothing", strikes(unit, 3.5, 4.5, 0) == 0)
		check("scraping along it neither", strikes(unit, 20, 1, 1.72) == 0)
		check("a real crash does", strikes(unit, 6, 4.5, 0) == 1)
		check("other vehicles break loose at a touch", strikes(1, 3.5, 4.2, 0) == 1)
		h.noErrors(rig)
	end)

	scenario("police beside", function(world)
		-- A reset does not take a unit off the road; whoever is put onto one waits as a ghost
		local rig = police.open(world)
		local client = player(rig, 101)
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		rig:run(0.5)
		local shown = rig.police._units[1].shown
		local traffic = rig.police._traffic
		traffic:clear(shown.position, 25)
		check("placing a car beside a unit leaves it there", table.find(traffic.units, shown) ~= nil)
		-- One stands right on him
		local streets = police.load(rig.server, "world/emergency/Streets")
		local car = rig:car(client, rig.server)
		local spot = streets.locate(rig.police._streets, car.p, math.atan2(-car.ahead.x, -car.ahead.z))
		rig.stage(2, spot.way, spot.along, 0)
		local other = rig.police._units[2]
		h.remotesOf(client).RequestReset:FireServer("upright")
		local ghost, solid, both = 0, nil, 0
		rig:run(9, function(t)
			local him = suspect(rig, 101)
			if t > 0.3 and him and not him.solid then
				ghost += 1
			elseif t > 0.3 and him and not solid then
				solid = t
			end
			if him and him.solid and t > 0.3 and traffic:onUnit({ root = him.root, size = him.size, id = 101 }) then
				both += 1
			end
			return solid ~= nil
		end)
		check(
			"he waits as a ghost until it has gone",
			ghost > 5 and solid ~= nil and both == 0,
			`{ghost}, {solid and f(solid)}, {both}`
		)
		check("the unit was not removed", rig.police._units[2] == other)
		h.noErrors(rig)
	end)

	scenario("police evasion", function(world)
		-- Parked on a grid while others start, or corrected by the server: small fine, but no way out for who fled
		local rig = police.open(world)
		local client, list = player(rig, 101)
		local racer = player(rig, 102)
		local event
		-- The very tables the server uses
		for _, item in rig.events do
			event = if item.id == "ring_circuit" then item else event
		end
		local expected = { [1] = "police.outcome.excused", [3] = "police.outcome.abandoned" }
		for level, outcome in expected do
			table.clear(list)
			h.goTo(rig, client, "bypass")
			-- The place he stands on belongs to the grid from now on
			event.grid[1] = table.clone(event.grid[1])
			event.grid[1].position = rig:car(client, rig.server).p
			rig.stage(1, 7, 24, 0)
			local case = police.wanted(rig, 101, level)
			h.remotesOf(racer).Race:FireServer("enter", "ring_circuit")
			local keep = rig.police.moved
			local called
			rig.police.moved = function(self, id, forced, avoidable)
				if id == 101 then
					called = { forced, avoidable }
				end
				return keep(self, id, forced, avoidable)
			end
			rig:run(20, function()
				case.still = 0
				return called ~= nil
			end)
			rig.police.moved = nil
			rig:run(1)
			check(
				`level {level}: {outcome}`,
				called and called[1] and called[2] == "wish" and police.count(list, outcome) == 1,
				police.keys(list)
			)
			h.remotesOf(racer).Race:FireServer("leave")
			rig:run(3)
		end
		-- Through a wall during a pursuit: the server takes him back, and that costs what a fine by mail costs
		table.clear(list)
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		police.wanted(rig, 101, 3)
		local before = client.seenMoney
		h.pose(rig, client, rig:car(client).p + vector.create(60, 0, 0))
		rig:run(2)
		check(
			"corrected while fleeing: by mail, and the text says why",
			police.count(list, "police.outcome.moved") == 1 and #list == 1 and before - client.seenMoney == 15000,
			`{before - client.seenMoney}, {police.keys(list)}`
		)
		h.noErrors(rig)
	end)

	scenario("police shutdown", function(world)
		local rig = police.open(world)
		local client = player(rig, 101)
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		local before = client.seenMoney
		police.wanted(rig, 101, 3)
		local fined = 0
		local fine = rig.police._host.fine
		rig.police._host.fine = function(...)
			fined += 1
			return fine(...)
		end
		-- The rules may come to a decision while the profiles are being saved
		local late, called = nil, false
		table.insert(rig.server.closing, function()
			called = true
			late = fine(101, "stopped", 3)
		end)
		rig:close()
		rig:leave(client)
		rig:run(1)
		check("the account is not touched while the server closes", fined == 0, fined)
		check("nobody pays because of it", h.stored(rig, 101).data.money == before, h.stored(rig, 101).data.money)
		check("nor afterwards", called and late == nil, late)
		h.noErrors(rig)
	end)
end
