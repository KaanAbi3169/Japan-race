--!nonstrict
--[[
	Scenarios with the police (src/server/PoliceHost.luau). Stand-in, NOT RUN IN STUDIO.
	"police host" drives scripted cars past the host alone; the others run the whole game with units staged beside the player.
]]
local METRE = 0.28

return function(h: any)
	local scenario, check, f, start, phone, ready = h.scenario, h.check, h.f, h.start, h.phone, h.ready

	local function load(peer: any, path: string): any
		return peer:require(peer.game, `@game/ReplicatedStorage/Redline/{path}`)
	end

	-- The game with police and, unless asked for, without traffic. rig.police: the running host
	local function open(place: any, traffic: boolean?): any
		local held = {}
		local rig = start(place, "district", nil, function(server)
			server.workspace:SetAttribute("Traffic", traffic == true)
			server.workspace:SetAttribute("Police", true)
			local module = server:require(server.game, "@game/ServerScriptService/RedlineServer/PoliceHost")
			local new = module.new
			module.new = function(...)
				held.police = new(...)
				return held.police
			end
			-- The list of events the server is going to use, for scenes on a grid
			local container = server.game.ReplicatedStorage.Redline.race.Events
			local events = table.clone(server:require(server.game, "@game/ReplicatedStorage/Redline/race/Events"))
			local list = events.list
			events.list = function(...)
				held.events = list(...)
				return held.events
			end
			server.modules[container] = { events }
		end)
		rig:run(20, function()
			return held.police ~= nil -- the world is built in pieces
		end)
		rig.police, rig.events = held.police, held.events
		rig.stage = function(id: number, way: number, along: number, speed: number)
			local unit, length = rig.police.world.units[id], rig.police._streets.ways[way].length
			unit.state, unit.target, unit.chosenAt = "duty", { way = way, along = length }, rig.police._time -- drives on
			rig.police:put(id, { way = way, along = along }, speed)
		end
		return rig
	end

	local function mail(client: any): { any }
		local list = {}
		h.remotesOf(client).Police.OnClientEvent:Connect(function(message)
			table.insert(list, message)
		end)
		return list
	end
	local function keys(list: { any }): string
		local out = {}
		for _, message in list do
			table.insert(
				out,
				`{string.gsub(message.key, "^police%.", "")}{if message.fine then ` {message.fine}` else ""}`
			)
		end
		return table.concat(out, ", ")
	end
	local function count(list: { any }, key: string): number
		local n = 0
		for _, message in list do
			n += if message.key == key then 1 else 0
		end
		return n
	end

	local function units(peer: any): { any }
		local kind = load(peer, "world/traffic/VehicleKinds").POLICE
		local out = {}
		for _, copy in peer.workspace.TrafficCopies:GetChildren() do
			if copy:GetAttribute("TrafficKind") == kind then
				table.insert(out, copy)
			end
		end
		return out
	end
	local function money(client: any): number
		return client.seenMoney
	end
	local function follow(client: any)
		h.remotesOf(client).Garage.OnClientEvent:Connect(function(update)
			client.seenMoney = update.garage.money
		end)
	end
	-- A case about a player in the view of a unit, at any level, as if it had developed
	local function wanted(rig: any, player: number, level: number, asked: boolean?): any
		local police = rig.police
		local case
		rig:run(5, function()
			for _, seen in police.world._queue[#police.world._queue].sightings do
				if load(rig.server, "world/emergency/Perception").owner(police.perception, seen.track) == player then
					case = load(rig.server, "world/emergency/Cases").stage(police.world.cases, seen, level)
					case.asked = asked ~= false
					police._told[player] = if case.asked then case.id else nil
					return true
				end
			end
			return false
		end)
		return case
	end

	scenario("police stop", function(place)
		local rig = open(place)
		local client, other = phone(rig, "phone", 101), phone(rig, "tablet", 102, { locale = "de-de" })
		ready(rig, client)
		ready(rig, other)
		follow(client)
		follow(other)
		h.remotesOf(client).Garage:FireServer("view")
		h.remotesOf(other).Garage:FireServer("view")
		h.goTo(rig, other, "summit")
		h.goTo(rig, client, "bypass")
		local before, others = money(client), money(other)
		local list, foreign = mail(client), mail(other)
		rig.stage(1, 7, 24, 0)
		-- Full throttle past the limit until he is asked, then the brake
		local gas, brake = h.press(client, "touch.gas", 0.5, 0.2), nil
		local fastest, asked, left, right, both, strange = 0, nil, 0, 0, 0, 0
		local jump, lastPlace, frames = 0, {}, 0
		rig:run(60, function(t)
			local speed = rig:car(client).speed
			fastest = math.max(fastest, speed)
			if gas and (speed > 30 or #list > 0) then
				h.release(client, gas)
				gas = nil
			end
			asked = asked or (if count(list, "police.stop_request") > 0 then t else nil)
			if not brake and #rig.police.world.cases.list > 0 then
				brake = h.press(client, "touch.brake", 0.5, 0.4) -- he sees the lamps in the mirror
			elseif brake and speed < 0.5 then
				h.release(client, brake) -- otherwise it drives backwards
				brake = false
			end
			frames += 1
			for _, copy in units(client.peer) do
				local a = copy.BeaconLeft.Material.Name == "Neon"
				local b = copy.BeaconRight.Material.Name == "Neon"
				left, right = left + (if a then 1 else 0), right + (if b then 1 else 0)
				both += if a and b then 1 else 0
				local p = copy.PrimaryPart.Position * METRE
				local last = lastPlace[copy] -- a spare model may come back as another unit
				jump = math.max(
					jump,
					if t > 1 and last and last.frame == frames - 1 then vector.magnitude(p - last.p) else 0
				)
				lastPlace[copy] = { p = p, frame = frames }
			end
			strange += #units(other.peer)
			return count(list, "police.outcome.complied") > 0
		end)
		check("a patrol notices who races past it", asked ~= nil, `{f(fastest * 3.6)} km/h, {keys(list)}`)
		check(
			"he has not been touched",
			rig:car(client).speed < 1 and #rig.server.workspace.TrafficWrecks:GetChildren() == 0
		)
		check("the unit is on his screen, lamps in turn", left > 20 and right > 20 and both == 0, `{left}, {right}`)
		check("and moves smoothly", jump > 0.05 and jump < 1.2, `{f(jump)} m in a frame at most`)
		check("nobody else is told about it", strange == 0 and #foreign == 0, `{strange} copies`)
		if brake then
			h.release(client, brake)
		end
		rig:run(1)
		check(
			"the notice says what it costs",
			h.showsText(client, `{h.text(client, "police.outcome.complied")}: ¥5,000`)
		)
		local notice, over = nil, {}
		local gui = client.peer.localPlayer.PlayerGui.RedlineHud
		for _, item in gui:GetDescendants() do
			notice = if item.Name == "PoliceNotice" then item else notice
		end
		local box = h.Services.box(notice)
		for _, item in gui:GetDescendants() do
			if item.ClassName == "TextButton" then
				local b = h.Services.box(item)
				if box.x < b.x + b.w and b.x < box.x + box.w and box.y < b.y + b.h and b.y < box.y + 2 * box.h then
					table.insert(over, item.Text)
				end
			end
		end
		check(
			"it covers no control of the phone",
			#over == 0 and box.w > 200,
			`{table.concat(over, ", ")} {f(box.w)} px`
		)
		check("he is held", rig:car(client, rig.server).root.Anchored)
		local on = h.press(client, "touch.gas", 0.5, 0.2)
		rig:run(8)
		h.release(client, on)
		check("and drives on", rig:car(client).speed > 3, `{f(rig:car(client).speed)} m/s`)
		check("one small fine", before - money(client) == 5000, before - money(client))
		check("told once", count(list, "police.outcome.complied") == 1, keys(list))
		check("the wrong one pays nothing", money(other) == others)
		h.noCorrection(rig)
		h.noErrors(rig)
	end)

	scenario("police reset", function(place)
		local rig = open(place)
		local client = phone(rig, "phone", 101)
		local poor = phone(rig, "tablet", 102, {
			edit = function(profile)
				profile.money, profile.startMoney = 30, 30
			end,
		})
		ready(rig, client)
		ready(rig, poor)
		follow(client)
		follow(poor)
		h.remotesOf(client).Garage:FireServer("view")
		h.goTo(rig, client, "bypass")
		h.goTo(rig, poor, "riverside")
		h.remotesOf(poor).Garage:FireServer("view")
		rig:run(0.3)
		local list, theirs = mail(client), mail(poor)
		-- His own wish, with a case open: the price of a stop
		rig.stage(1, 7, 24, 0)
		local before = money(client)
		check("a case is open", wanted(rig, 101, 1) ~= nil)
		h.remotesOf(client).RequestReset:FireServer("station", 1)
		rig:run(2.5)
		check(
			"a reset does not end it for free",
			before - money(client) == 10000,
			`{before - money(client)}, {keys(list)}`
		)
		check("one bill", count(list, "police.outcome.abandoned") == 1 and #list == 1, keys(list))
		-- The server moves him: small fine only
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		before = money(client)
		wanted(rig, 101, 3)
		rig.police:moved(101, true)
		rig:run(2)
		check(
			"moved by the server: the small fine",
			before - money(client) == 5000,
			`{before - money(client)}, {keys(list)}`
		)
		-- Next to nothing in the purse
		rig.stage(2, 28, 24, 0)
		wanted(rig, 102, 4)
		h.remotesOf(poor).RequestReset:FireServer("upright")
		rig:run(2)
		check("a tenth of 30 yen is 3", money(poor) == 27, `{money(poor)}, {keys(theirs)}`)
		-- He was never asked: free
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		before = money(client)
		wanted(rig, 101, 1, false)
		h.remotesOf(client).RequestReset:FireServer("station", 1)
		rig:run(2.2)
		check("nobody asked him, nobody bills him", before == money(client), before - money(client))
		-- Pulling the plug does not help, and the bill is in the saved profile
		h.goTo(rig, client, "bypass")
		rig.stage(1, 7, 24, 0)
		before = money(client)
		wanted(rig, 101, 1)
		rig:leave(client)
		rig:run(3)
		local saved = h.stored(rig, 101).data
		check("whoever leaves pays before he is saved", saved.money == before - 10000, before - saved.money)
		h.noErrors(rig)
	end)

	scenario("police race", function(place)
		local rig = open(place)
		local client = phone(rig, "phone", 101)
		ready(rig, client)
		follow(client)
		h.remotesOf(client).Garage:FireServer("view")
		h.goTo(rig, client, "bypass")
		local list = mail(client)
		rig.stage(1, 7, 24, 0)
		local before = money(client)
		wanted(rig, 101, 1)
		h.remotesOf(client).Race:FireServer("enter", "ring_circuit")
		rig:run(1)
		check("the waiting list is no way out", #rig.police.world.cases.list == 1, keys(list))
		local log = h.raceLog(client)
		rig:run(20, function()
			for _, case in rig.police.world.cases.list do
				case.still = 0 -- he stands, but the officer has not reached him
			end
			return log.grid ~= nil
		end)
		rig:run(1)
		local paid = before - money(client)
		check("the start of a race ends the case", paid == 10000, `{paid}, {keys(list)}`)
		local told, seen, free = #list, 0, 0
		-- Units in the middle of the field
		local streets = load(rig.server, "world/emergency/Streets")
		local gas
		rig:run(16, function(t)
			if t > 3.2 and not gas then
				gas = h.press(client, "touch.gas", 0.5, 0.2)
				local car = rig:car(client)
				local spot = streets.locate(rig.police._streets, car.p, math.atan2(-car.ahead.x, -car.ahead.z))
				rig.stage(2, spot.way, math.max(spot.along - 45, 0), 0)
			end
			for _, item in rig.police.world._queue do
				seen = math.max(seen, #item.sightings)
				for _, sighting in item.sightings do
					free += if sighting.permit then 0 else 1
				end
			end
			return seen > 1
		end)
		check("the unit sees one player, not his opponents", seen == 1, seen)
		check("it knows that he races", free == 0, free)
		check("racing is allowed", #list == told and #rig.police.world.cases.list == 0, keys(list))
		check("nobody pays for it", before - money(client) == paid)
		h.noErrors(rig)
	end)

	scenario("police off", function(place)
		for _, how in { "Police", "Traffic" } do
			local services = 0
			local rig = start(place, "district", nil, function(server)
				server.workspace:SetAttribute(how, false)
				local module = server:require(server.game, "@game/ServerScriptService/RedlineServer/PoliceHost")
				local new = module.new
				module.new = function(...)
					services += 1
					return new(...)
				end
			end)
			local client = phone(rig, "phone", 101)
			ready(rig, client)
			h.goTo(rig, client, "bypass")
			local seen = 0
			rig:run(6, function()
				seen += #units(client.peer)
				return false
			end)
			check(`{how} = false: no service`, services == 0, services)
			check(`{how} = false: no units`, seen == 0, seen)
			h.noErrors(rig)
		end
	end)
	h.police = { load = load, open = open, units = units, wanted = wanted, mail = mail, keys = keys, count = count }
	require("./PoliceHostAlone")(h)
	require("./PoliceFair")(h)
end
