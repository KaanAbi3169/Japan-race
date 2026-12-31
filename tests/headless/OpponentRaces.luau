--!nonstrict
--[[
	Scenarios with opponents of the server (src/server/Opponents.luau). Stand-in, NOT RUN IN STUDIO.
	A pilot holds the finger of the player: the same Driver as the opponents, but on the player's own device and only
	through steering strip and pedals.
]]
local Services = require("./Services")

local METRE = 0.28

return function(h: any)
	local scenario, check, f, start, phone = h.scenario, h.check, h.f, h.start, h.phone
	local raceLog, toGrid, press, release, point = h.raceLog, h.toGrid, h.press, h.release, h.point

	local function load(peer: any, path: string): any
		return peer:require(peer.game, `@game/ReplicatedStorage/Redline/{path}`)
	end

	local function opponents(peer: any): { any }
		local out = {}
		for _, model in peer.tagged.RedlineCar or {} do
			if model:GetAttribute("OwnerUserId") == nil and model.PrimaryPart then
				table.insert(out, model)
			end
		end
		return out
	end

	local function eventOf(peer: any, id: string): (any, any)
		local world = load(peer, "world/World").load("district")
		for _, event in load(peer, "race/Events").list(world) do
			if event.id == id then
				return event, world
			end
		end
		error(id)
	end

	-- Drives the player's car by touch; call the result once per frame. Without `sees` he takes no notice of others.
	local function pilot(rig: any, client: any, id: string, skill: number, carId: string, sees: boolean?): () -> any
		local peer = client.peer
		local Driver = load(peer, "world/racing_ai/Driver")
		local Catalog = load(peer, "vehicles/Catalog")
		local event, world = eventOf(peer, id)
		local course =
			load(peer, "world/racing_ai/Courses").prepare(world, id, event.course.circuit, event.course.gates)
		local spec = Catalog.get(carId).spec
		local driver = Driver.new({
			ribbon = course.ribbon,
			line = course.line,
			spec = spec,
			figures = load(peer, "world/racing_ai/Pace").figures(spec, Catalog.performance(carId)),
			skill = skill,
			seed = 7,
			greenAt = rig.clock.t - 1,
			laps = event.laps,
		})
		local controls = load(peer, "physics/Vehicle").neutralControls()
		local records = {}
		local function record(model: any, own: boolean): any
			local root = model.PrimaryPart
			local box = records[model]
			if not box then
				local id = model:GetAttribute("VehicleId")
				local size = Catalog.get(id).spec
				box = {
					id = if sees then model else tostring(model),
					halfWidth = size.width / 2,
					halfLength = size.length / 2,
				}
				records[model] = box
			end
			local cf = root.CFrame
			box.position = cf.Position * METRE
			box.velocity = root.AssemblyLinearVelocity * METRE
			box.back = -cf.LookVector
			return box
		end
		local fingers = {}
		local function pedal(key: string, value: number)
			local finger = fingers[key]
			if value < 0.13 then
				if finger then
					release(client, finger)
					fingers[key] = nil
				end
				return
			end
			local y = math.clamp(1.25 - value, 0.02, 0.98)
			if finger then
				local x, py = point(client, key, 0.5, y)
				Services.touch(peer, "Change", x, py, finger)
			else
				fingers[key] = press(client, key, 0.5, y)
			end
		end
		local strip = press(client, nil, 0.5, 0.5)
		return function()
			local car = rig:car(client)
			local cars, me = {}, nil
			for _, model in peer.tagged.RedlineCar or {} do
				if model.PrimaryPart then
					local box = record(model, model == car.model)
					table.insert(cars, box)
					me = if model == car.model then box else me
				end
			end
			Driver.update(driver, rig.clock.t, 1 / 60, {
				position = car.p,
				velocity = car.v,
				right = car.right,
				up = car.up,
				back = -car.ahead,
				angularVelocity = car.spin,
			}, cars, me, controls)
			local steer = controls.steer
			local x = if math.abs(steer) < 1e-3
				then 0
				else math.sign(steer) * (0.03 + 0.94 * math.abs(steer) ^ (1 / 1.4))
			local px, py = point(client, nil, 0.5 + 0.42 * math.clamp(x, -1, 1), 0.5)
			Services.touch(peer, "Change", px, py, strip)
			pedal("touch.gas", if driver._reversing then controls.brake else controls.throttle)
			pedal("touch.brake", if driver._reversing then controls.throttle else controls.brake)
			return driver
		end
	end

	-- Follows the opponents on the server from frame to frame.
	local function watch(rig: any, id: string): any
		local event, world = eventOf(rig.server, id)
		local Ribbon = load(rig.server, "world/racing_ai/Ribbon")
		local ribbon = load(rig.server, "world/racing_ai/Courses").prepare(
			world,
			id,
			event.course.circuit,
			event.course.gates
		).ribbon
		local began = rig.clock.t
		local seen = { most = 0, wrecks = 0, widest = -math.huge, outside = 0, cars = {}, names = {} }
		local hints = {}
		return function(): any
			local list = opponents(rig.server)
			seen.most = math.max(seen.most, #list)
			seen.wrecks = math.max(seen.wrecks, #rig.server.workspace:FindFirstChild("TrafficWrecks"):GetChildren())
			for _, model in list do
				local root = model.PrimaryPart
				local p = root.CFrame.Position * METRE
				seen.cars[model] = p
				seen.names[model:GetAttribute("DriverName")] = model:GetAttribute("VehicleId")
				local i, _, d = Ribbon.locate(ribbon, p.x, p.z, hints[model])
				hints[model] = i
				if rig.clock.t < began + 10 then
					continue -- the grid also uses the lanes of the other direction
				end
				if math.max(d - ribbon.right[i], -d - ribbon.left[i]) > 0 then
					seen.outside += 1 / 60
				end
				seen.widest = math.max(seen.widest, d - ribbon.right[i], -d - ribbon.left[i])
			end
			return seen
		end
	end

	h.opponents, h.pilot, h.watch, h.eventOf, h.load = opponents, pilot, watch, eventOf, load

	-- One player and his opponents until the result.
	local function race(place: any, id: string, options: any): (any, any, any, any)
		local rig = start(place, "district", options.weather)
		local client = phone(rig, "phone", 101, options.player)
		local log = toGrid(rig, client, id)
		local look = watch(rig, id)
		look()
		local step = if options.skill then pilot(rig, client, id, options.skill, options.car or h.CAR) else nil
		local seen
		rig:run(options.seconds or 500, function(t)
			seen = look()
			if step then
				step()
			end
			if options.each then
				options.each(rig, client, t, log, seen)
			end
			return log.result ~= nil
		end)
		return rig, client, log, seen
	end

	-- What has to hold in every race with opponents
	local function sound(rig: any, client: any, log: any, seen: any, id: string)
		local result = log.result
		check(
			`{id}: a result among six`,
			result ~= nil and result.status == "finished" and result.field == 6,
			result and `{result.status}, {f(result.time)} s, place {result.place} of {result.field}, ¥{result.reward}`
		)
		local names = 0
		for _ in seen.names do
			names += 1
		end
		check(
			"five opponents with names of their own",
			seen.most == 5 and names == 5,
			`{seen.most} cars, {names} names`
		)
		check(
			"they stay on the road",
			seen.outside < 2 and seen.widest < 1.5,
			`{f(seen.outside)} s beyond the edge, middle of a car up to {f(seen.widest)} m`
		)
		check("no traffic was hit", seen.wrecks == 0, seen.wrecks)
		rig:run(11)
		check("they are gone soon after", #opponents(rig.server) == 0, #opponents(rig.server))
		h.noCorrection(rig)
		h.noErrors(rig)
	end

	local function record(races: number, wins: number): any
		return function(profile: any)
			for _, owned in profile.cars do
				owned.record.races, owned.record.wins = races, wins
			end
		end
	end

	local function wins(rig: any): (number, number)
		local data = h.stored(rig, 101).data
		for _, owned in data.cars do
			return owned.record.data.races, owned.record.data.wins
		end
		return 0, 0
	end

	scenario("opponents beginner", function(place)
		-- A first race, driven a good deal slower than the reference time
		local front
		local rig, client, log, seen = race(place, "town_circuit", {
			skill = -0.1,
			player = { locale = "ja-jp" },
			each = function(rig: any, client: any, t: number)
				if not front then
					front = true
					local car, foremost = rig:car(client), true
					for _, model in opponents(rig.server) do
						local gap = model.PrimaryPart.CFrame.Position * METRE - car.p
						foremost = foremost and vector.dot(gap, car.ahead) < 1
					end
					check("the player stands in front", foremost)
					check("they come to the player's screen", #opponents(client.peer) == 5)
					local tags = 0
					for _, model in opponents(client.peer) do
						local tag = model.PrimaryPart:FindFirstChild("NameTag")
						local key = model:GetAttribute("DriverName")
						local shown = tag and tag:GetChildren()[1].Text
						tags += if shown == load(rig.server, "shared/localization/Drivers")[key].ja then 1 else 0
					end
					check("with names in his language", tags == 5, tags)
				end
			end,
		})
		check("a beginner can win", log.result and log.result.place == 1, log.result and log.result.place)
		check("the win pays", log.result and log.result.reward > 100000, log.result and log.result.reward)
		sound(rig, client, log, seen, "town_circuit")
		rig:leave(client)
		rig:run(2)
		local races, won = wins(rig)
		check("it counts in the record", races == 1 and won == 1, `{won} of {races}`)
	end)

	scenario("opponents champion", function(place)
		local rig, client, log, seen = race(place, "ring_circuit", { skill = 0, player = { edit = record(60, 55) } })
		local result = log.result
		check("good drivers beat a slow champion", result and result.place == 6, result and result.place)
		check("the last one earns something as well", result and result.reward > 0, result and result.reward)
		sound(rig, client, log, seen, "ring_circuit")
		rig:leave(client)
		rig:run(2)
		local races, won = wins(rig)
		check("a lost race is no win", races == 61 and won == 55, `{won} of {races}`)
	end)

	scenario("opponents rain", function(place)
		local rig, client, log, seen = race(place, "river_sprint", {
			skill = 0.2,
			weather = function(state: any): boolean
				return state.waterDepth > 0.4 and state.rainIn == 0
			end,
		})
		sound(rig, client, log, seen, "river_sprint")
		check("slower than in the dry", log.result and log.result.time > 95, log.result and f(log.result.time))
	end)

	scenario("opponents pass", function(place)
		local rig, client, log, seen = race(place, "pass_run", { skill = 0.3, player = { edit = record(10, 4) } })
		sound(rig, client, log, seen, "pass_run")
	end)

	scenario("opponents idle", function(place)
		local home, gone, closest, passed = nil, nil, math.huge, 0
		local rig, _, log = race(place, "town_circuit", {
			seconds = 40,
			each = function(rig: any, client: any, t: number)
				local car = rig:car(client, rig.server)
				home = home or car.p
				if vector.magnitude(car.p - home) > 5 and not gone then
					gone = t
				elseif not gone then
					passed = 0
					for _, model in opponents(rig.server) do
						local gap = model.PrimaryPart.CFrame.Position * METRE - car.p
						closest = math.min(closest, vector.magnitude(gap))
						passed += if vector.dot(gap, car.ahead) > 5 then 1 else 0
					end
				end
			end,
		})
		check("they drive round a car that never starts", passed >= 4, passed) -- until he is taken away
		check("without touching it", closest > 2.2, `{f(closest)} m between the middles`)
		check("his car is taken off the grid", gone ~= nil and gone > 7 and gone < 10, f(gone))
		check("nothing is paid", log.result and log.result.reward == 0 and log.result.status == "retired")
		rig:run(9)
		check("no race without a player", #opponents(rig.server) == 0, #opponents(rig.server))
		h.noCorrection(rig)
		h.noErrors(rig)
	end)

	-- Players who do not drive stand in the first places, one who does and the opponents behind them.
	-- leaves: the first one goes 0.2 s after green instead of standing there.
	local function blocked(place: any, id: string, idle: number, leaves: boolean?)
		local rig = start(place, "district")
		local clients = {}
		for i = 1, idle + 1 do
			clients[i] = phone(rig, `p{i}`, 100 + i)
			h.ready(rig, clients[i])
		end
		local driving = clients[idle + 1]
		local log, other = raceLog(driving), raceLog(clients[1])
		rig:run(1)
		for _, client in clients do
			h.remotesOf(client).Race:FireServer("enter", id)
			rig:run(0.3)
		end
		rig:run(20, function()
			return log.grid ~= nil
		end)
		rig:run(3.6)
		local step = pilot(rig, driving, id, 0.2, h.CAR, true)
		local from = {}
		for _, model in rig.server.tagged.RedlineCar do
			from[model] = model.PrimaryPart.CFrame.Position
		end
		rig:run(24, function(t)
			step()
			if leaves and t > 0.6 then
				leaves = false
				h.remotesOf(clients[1]).Race:FireServer("leave")
			end
			return log.result ~= nil
		end)
		local away, least = 0, math.huge
		for _, model in opponents(rig.server) do
			local way = vector.magnitude(model.PrimaryPart.CFrame.Position - from[model]) * METRE
			least = math.min(least, way)
			away += if way > 40 then 1 else 0
		end
		check(`{id}, {idle} idle: every opponent gets away`, away == 5 - idle, `{away} of {5 - idle}, {f(least)} m`)
		local car = rig:car(driving, rig.server)
		local way = vector.magnitude(car.root.CFrame.Position - from[car.model]) * METRE
		check("and the driving player", way > 40 and log.result == nil and log.refused == nil, `{f(way)} m`)
		h.remotesOf(driving).Race:FireServer("leave")
		h.remotesOf(clients[1]).Race:FireServer("leave")
		rig:run(0.5)
		local next = if id == "ring_circuit" then "town_circuit" else "ring_circuit"
		h.remotesOf(driving).Race:FireServer("enter", next)
		h.remotesOf(clients[1]).Race:FireServer("enter", next)
		rig:run(0.5)
		check(
			"the pause is for the idle one only",
			log.refused == nil and other.refused ~= nil and other.refused.code == "event_pause",
			`{log.refused and log.refused.code}, {other.refused and other.refused.code}`
		)
		h.noErrors(rig)
	end
	for _, id in { "town_circuit", "river_sprint", "ring_circuit", "pass_run" } do
		scenario(`opponents blocked {id}`, function(place)
			blocked(place, id, 1)
			blocked(place, id, 2)
		end)
	end

	scenario("opponents deserter", function(place)
		blocked(place, "river_sprint", 1, true)
	end)

	-- Keeps what `new` of a server module returns, to look inside it.
	local function spy(server: any, module: any, seen: any, name: string)
		local original: any = server:require(server.game, module)
		local copy = table.clone(original)
		local real = copy.new
		copy.new = function(...)
			seen[name] = real(...)
			table.insert(seen, seen[name])
			return seen[name]
		end
		server.modules[module] = { copy }
	end

	-- Metres between two bodies seen from above, turned as they are; negative when they overlap.
	local function between(a: any, b: any): number
		local widest = -math.huge
		local gap = a.position - b.position
		for _, body in { a, b } do
			for _, axis in { body.back, vector.create(-body.back.z, 0, body.back.x) } do
				local reach = 0
				for _, each in { a, b } do
					local sideways = vector.create(-each.back.z, 0, each.back.x)
					reach += each.halfLength * math.abs(vector.dot(axis, each.back))
					reach += each.halfWidth * math.abs(vector.dot(axis, sideways))
				end
				widest = math.max(widest, math.abs(vector.dot(gap, axis)) - reach)
			end
		end
		return widest
	end

	-- What the server tells its drivers, the referee and the other systems about them
	scenario("opponents wiring", function(place)
		local parts: any = {}
		local rig = start(place, "district", function(state: any): boolean
			return state.waterDepth > 0.4 and state.rainIn == 0
		end, function(server)
			local services, shared =
				server.game.ServerScriptService.RedlineServer, server.game.ReplicatedStorage.Redline
			spy(server, services.Opponents, parts, "opponents")
			spy(server, services.TrafficHost, parts, "traffic")
			spy(server, services.CarDamage, parts, "damage")
			spy(server, shared.race.Director, parts, "director")
		end)
		local own, traffic = parts.opponents, parts.traffic
		local client, parked = phone(rig, "phone", 101), phone(rig, "parked", 102)
		h.ready(rig, client)
		h.ready(rig, parked)
		local _, world = eventOf(rig.server, "town_circuit")

		-- 2 ms of a frame for all of them
		local other = eventOf(rig.server, "ring_circuit")
		for _, case in { { 0.0001, 5 }, { 0.0009, 2 }, { 0.01, 1 } } do
			own._cost = case[1]
			local list = own.guests.fill(other, { { id = "101", rating = "E" } }, 5, math.huge)
			check(`{case[1] * 1000} ms each: {case[2]} come`, #list == case[2] and #own._cars == case[2], #list)
		end
		own._cost = 0
		rig:run(0.1)

		-- A vehicle that stands on the line of them all, without a body: whoever does not see it drives through it
		local obstacle: any = nil
		local bodies = traffic.bodies
		traffic.bodies = function(self)
			local out = bodies(self)
			table.insert(out, obstacle)
			return out
		end
		local log = toGrid(rig, client, "town_circuit")
		check("the last ones make room", #own._cars == 5 and log.grid ~= nil, #own._cars)
		local course = own._courses.town_circuit
		local ribbon = course.ribbon
		local at = ribbon.start // ribbon.step + 181 -- 360 m behind the start line
		local right = vector.create(-ribbon.tz[at], 0, ribbon.tx[at])
		obstacle = {
			id = "traffic:test",
			position = vector.create(ribbon.xs[at], ribbon.ys[at] + 0.6, ribbon.zs[at])
				+ right * course.line.offset[at],
			velocity = vector.zero,
			back = vector.create(-ribbon.tx[at], 0, -ribbon.tz[at]),
			halfWidth = 0.9,
			halfLength = 2.2,
		}
		local step = pilot(rig, client, "town_circuit", 0.3, h.CAR, true)
		rig:run(0.3)
		local owned, planned = 0, 0
		for _, car in own._cars do
			load(rig.server, "world/racing_ai/Driver").setWater(car.driver, 0)
		end
		rig:run(1.1, function()
			step()
			return false
		end)
		for _, car in own._cars do
			local root = rig.server.physics:assembly(car.root._i).root
			owned += if root.epoch and root.owner == nil then 1 else 0
			local Driver = load(rig.server, "world/racing_ai/Driver")
			local wet, dry = 0, 0
			for _, v in car.driver._profile do
				wet += v
			end
			local water = car.driver._water
			Driver.setWater(car.driver, 0)
			for _, v in car.driver._profile do
				dry += v
			end
			Driver.setWater(car.driver, water)
			planned += if wet < dry * 0.98 then 1 else 0
		end
		check("this server owns every one of them", owned == 5, owned)
		check("they plan slower in the rain", planned == 5, planned)

		local beside, passed = math.huge, {}
		rig:run(36, function()
			step()
			for _, car in own._cars do
				local gap = car.body.position - obstacle.position
				beside = math.min(beside, between(car.body, obstacle))
				local along = gap.x * ribbon.tx[at] + gap.z * ribbon.tz[at]
				passed[car.id] = passed[car.id] or along > 10 and along < 100 or nil
			end
			return false
		end)
		local count = 0
		for _ in passed do
			count += 1
		end
		check(
			"they drive round a standing vehicle",
			beside > 0 and count >= 3,
			`{count} past it, {f(beside)} m between`
		)

		-- Put back on the road
		local heat
		for _, session in parts.director._sessions do
			heat = session.heat or heat
		end
		local lost, entrant = own._cars[1], nil
		for _, item in heat.race.entrants do
			entrant = if item.id == lost.id then item else entrant
		end
		local before = entrant.passed
		lost.driver.wantsReset = true
		rig:run(5, function()
			step()
			return not lost.driver.wantsReset
		end)
		check("the referee knows of the reset", entrant._position == nil and not lost.driver.wantsReset)
		rig:run(40, function() -- the next gate may be 150 m away, behind a tight bend
			step()
			return entrant.passed > before
		end)
		check(
			"it costs no penalty and the gates still count",
			entrant.status == "racing" and entrant.penalty == 0 and entrant.passed > before,
			`{entrant.status}, {before} to {entrant.passed} gates`
		)

		-- One of them stands on the first free place of the station
		local World = load(rig.server, "world/World")
		local station = world.stations[1]
		local spot = World.place(world, station, 0, 0)
		if vector.magnitude(rig:car(parked, rig.server).p - spot) < 5 then
			spot = World.place(world, station, 0, 7)
		end
		local standing = own._cars[2]
		local G = rig.place.G
		local turn = G.CFrame.Angles(0, station.heading, 0)
		local function frame(p: any): any
			return G.CFrame.new(p.x / METRE, (p.y + 0.6) / METRE, p.z / METRE) * turn
		end
		standing.root.AssemblyLinearVelocity = vector.zero
		standing.root.Anchored = true
		standing.driver.state = "done" -- does not ask to be put back on the road
		standing.model:PivotTo(frame(spot))
		local late = phone(rig, "late", 103)
		h.ready(rig, late)
		local gap = vector.magnitude(rig:car(late, rig.server).p - spot)
		check("nobody appears inside an opponent", gap > 5, `{f(gap)} m`)
		rig:leave(late)
		standing.removeAt = 0
		rig:run(1)

		-- and one runs into the car of a player at the station
		local victim, striker = rig:car(parked, rig.server), own._cars[2]
		local function dents(): string
			return victim.model:GetAttribute("Dents") or ""
		end
		check("the parked car is whole", dents() == "", dents())
		striker.model:PivotTo(victim.root.CFrame * G.CFrame.new(0, 0.3, 8 / METRE))
		striker.root.AssemblyLinearVelocity = victim.root.CFrame.LookVector * (18 / METRE)
		striker.adapter:reset()
		-- On this stage the opponent stops on the server before the parked device feels him; a real one may, so its
		-- report is sent by hand. How hard it can have been the server knows from the opponent only.
		rig:run(0.3)
		local half = victim.root.Size.Z * METRE / 2
		h.remotesOf(parked).Impact:FireServer(load(rig.server, "network/ImpactReport").encode({
			position = vector.create(0, 0, half),
			normal = vector.create(0, 0, -1),
			relativeVelocity = vector.create(0, 0, 16),
		}))
		rig:run(2)
		h.noCorrection(rig)
		local crush = 0
		for _, part in parts do
			for _, depth in if part.root == victim.root and part.state then part.state.zones else {} do
				crush += depth
			end
		end
		check("a parked car hit by an opponent is damaged", crush > 0.15, `{f(crush)} m of crush`)
		h.noErrors(rig)
	end)

	scenario("opponents pedal", function(place)
		local rig = start(place, "district")
		local idle, tries = phone(rig, "idle", 101), phone(rig, "tries", 102)
		h.ready(rig, idle)
		h.ready(rig, tries)
		local first, second = raceLog(idle), raceLog(tries)
		-- The last report of his device has the pedal down; what it sends later counts as older
		local remotes, protocol = h.remotesOf(idle), load(idle.peer, "network/Protocol")
		remotes[protocol.STATE]:FireServer(load(idle.peer, "network/DriverState").encode({
			sequence = 20000,
			steer = 0,
			throttle = 1,
			brake = 0,
			gear = 1,
			rpm = 900,
			engineTemperature = 80,
			handbrake = false,
			lights = false,
		}))
		h.remotesOf(idle).Race:FireServer("enter", "town_circuit")
		h.remotesOf(tries).Race:FireServer("enter", "town_circuit")
		rig:run(20, function()
			return second.grid ~= nil
		end)
		-- He taps the accelerator once and gets stuck
		rig:run(4.2)
		local gas = press(tries, "touch.gas", 0.5, 0.4)
		rig:run(0.3)
		release(tries, gas)
		local gone, out = nil, nil
		rig:run(32, function(t)
			t += 4.5
			local message = first.racing
			gone = gone or (message and message.status == "retired" and t or nil)
			out = out or (second.result and t or nil)
			return out ~= nil
		end)
		check("who shows no life goes 8 s after green", gone ~= nil and math.abs(gone - 12) < 0.6, f(gone))
		check("who tries has 15 s from then on", out ~= nil and math.abs(out - 27) < 0.6, f(out))
		h.remotesOf(tries).Race:FireServer("enter", "ring_circuit")
		rig:run(0.5)
		check("and no pause", second.refused == nil, second.refused and second.refused.code)
		h.noErrors(rig)
	end)

	scenario("opponents full grid", function(place)
		local parts: any = {}
		local rig = start(place, "district", nil, function(server)
			local events = server.game.ReplicatedStorage.Redline.race.Events
			local original: any = server:require(server.game, events)
			local copy = table.clone(original)
			local list = copy.list
			copy.list = function(...)
				parts.events = list(...)
				return parts.events
			end
			server.modules[events] = { copy }
		end)
		local first, second = phone(rig, "first", 101), phone(rig, "second", 102)
		h.ready(rig, second)
		local log = toGrid(rig, first, "town_circuit")
		rig:run(0.5)
		local gas = press(first, "touch.gas", 0.5, 0.4) -- whoever never drives has to pause afterwards
		rig:run(0.3)
		release(first, gas)
		rig:run(0.2)
		h.remotesOf(first).Race:FireServer("leave")
		rig:run(0.5)
		check("the last field still rolls out", #opponents(rig.server) == 5, #opponents(rig.server))
		for _, event in parts.events do
			event.grid = { event.grid[1], event.grid[2] } -- two players fill it
		end
		log.grid = nil
		h.remotesOf(first).Race:FireServer("enter", "town_circuit")
		h.remotesOf(second).Race:FireServer("enter", "town_circuit")
		rig:run(0.5)
		check(
			"a full grid starts at once and without them",
			log.grid ~= nil and #opponents(rig.server) == 0,
			#opponents(rig.server)
		)
		h.noErrors(rig)
	end)

	scenario("opponents left", function(place)
		local rig = start(place, "district")
		local first, second = phone(rig, "first", 101), phone(rig, "second", 102)
		h.ready(rig, second)
		local other = raceLog(second)
		h.ready(rig, first)
		local log = raceLog(first)
		rig:run(1)
		h.remotesOf(first).Race:FireServer("enter", "town_circuit")
		h.remotesOf(second).Race:FireServer("enter", "town_circuit")
		rig:run(20, function()
			return log.grid ~= nil
		end)
		rig:run(1)
		check("two players and four opponents", #opponents(rig.server) == 4, #opponents(rig.server))
		local cars = {}
		for _, model in rig.server.tagged.RedlineCar do
			table.insert(cars, model.PrimaryPart.CFrame.Position * METRE)
		end
		local least = math.huge
		for i, a in cars do
			for j = i + 1, #cars do
				least = math.min(least, vector.magnitude(a - cars[j]))
			end
		end
		check("everybody has a place of his own", #cars == 6 and least > 4, f(least))
		rig:run(4)
		local gas = press(first, "touch.gas", 0.5, 0.4) -- whoever never drives has to pause afterwards
		rig:run(0.3)
		release(first, gas)
		rig:run(1.7)
		h.remotesOf(first).Race:FireServer("leave")
		rig:run(2)
		check("one gives up, the race goes on", #opponents(rig.server) == 4 and other.result == nil)
		check("he hears no result", log.left ~= nil and log.result == nil)
		rig:leave(second)
		rig:run(1)
		h.remotesOf(first).Race:FireServer("enter", "town_circuit")
		rig:run(0.5)
		check("the race is over with the last player", log.lobby ~= nil and log.refused == nil)
		rig:run(9)
		check("the last field is gone before the next lines up", #opponents(rig.server) == 5, #opponents(rig.server))
		h.noCorrection(rig)
		h.noErrors(rig)
	end)

	scenario("opponents crash", function(place)
		-- The player drives along until his car suddenly stands across the road, right in front of the first behind him.
		local hit, speed, victim, after
		local rig, client = race(place, "ring_circuit", {
			skill = 0.3,
			seconds = 24,
			each = function(rig: any, client: any, t: number)
				if t > 14 and not hit then
					local car, nearest = rig:car(client), math.huge
					for _, model in opponents(rig.server) do
						local root = model.PrimaryPart
						local gap = vector.magnitude(root.CFrame.Position * METRE - car.p)
						if gap < nearest then
							victim, nearest = model, gap
						end
					end
					local root = victim.PrimaryPart
					speed, hit = vector.magnitude(root.AssemblyLinearVelocity * METRE), t
					h.jump(rig, client, root.CFrame.Position * METRE + root.CFrame.LookVector * 16)
					local physics = client.peer.physics
					physics:assembly(rig:car(client).root._i).motion.lin = vector.zero
				elseif hit and not after and t > hit + 0.7 then
					after = vector.magnitude(victim.PrimaryPart.AssemblyLinearVelocity * METRE)
				end
			end,
		})
		check("the crash stops the opponent", after < speed * 0.5, `{f(speed)} to {f(after)} m/s`)
		local gaveUp = h.serverLog(rig, "gives up")
		check("a wrecked opponent gives up", #gaveUp >= 1, gaveUp[1])
		check("and is taken off the road", victim.Parent == nil and #opponents(rig.server) == 5 - #gaveUp)
		local function damage(): string
			for _, owned in h.stored(rig, 101).data.cars do
				return owned.damage
			end
			return ""
		end
		local before = damage()
		rig:leave(client)
		rig:run(2)
		check("the player's car is damaged as well", damage() ~= before)
		h.noErrors(rig)
	end)
end
