--!nonstrict
--[[
	Headless smoke test of the real server and client code. Stand-in for the Roblox API, NOT RUN IN STUDIO, not a
	device test. Expected numbers come from docs/STUDIO_TEST_PLAN.md (offline simulation) and from geometry.
	Arguments: names of scenarios; none = all.
]]
local Peer = require("./Peer")
local Rig = require("./Rig")
local Services = require("./Services")
local TestMesh = require("./TestMesh")

local CAR = "tsurugane_yoiyami_rs"
local PHONE = { 844, 390 }
local INSETS = { 47, 36, 47, 21 } -- notch, top bar, notch, home bar (assumed values)

local failures, passed = 0, 0
local failed: { string } = {}
local current = ""
local function check(name: string, ok: any, detail: any?)
	if ok then
		passed += 1
	else
		failures += 1
		table.insert(failed, `{current}: {name}{if detail ~= nil then ` - {detail}` else ""}`)
	end
	print(`  {if ok then "ok  " else "FAIL"} {name}{if detail ~= nil then ` - {detail}` else ""}`)
end
local function near(value: number?, expected: number, tolerance: number): boolean
	return value ~= nil and math.abs(value - expected) <= tolerance
end
local function f(value: number?, digits: number?): string
	return if value then string.format(`%.{digits or 2}f`, value) else "nil"
end

-- Session helpers ---------------------------------------------------------------------------------

-- Puts a profile with one car and some money into the data store, as an earlier visit would have left it.
local function seed(rig: any, userId: number, catalogId: string, money: number, edit: ((any) -> ())?)
	local server = rig.server
	local function load(path: string): any
		return server:require(server.game, `@game/ReplicatedStorage/Redline/{path}`)
	end
	local Profile = load("profile/Profile")
	local profile = Profile.new(1_600_000_000, money, 6)
	assert(Profile.buyCar(profile, catalogId, 1, 1_600_000_000, 0))
	if edit then
		edit(profile)
	end
	local document, problem = Profile.pack(profile)
	assert(document, problem)
	server.stores = server.stores or {}
	server.stores.PlayerProfiles = server.stores.PlayerProfiles or {}
	server.stores.PlayerProfiles[`user_{userId}`] = { value = document, users = { userId } }
end

local function stored(rig: any, userId: number): any
	local entry = rig.server.stores.PlayerProfiles[`user_{userId}`]
	return if entry then entry.value else nil
end

-- more.fresh: a player who has never been here. Otherwise the player owns the car the expected numbers are for.
local function phone(rig: any, name: string, id: number, more: any?): any
	local config = { locale = "en-us", input = "Touch", viewport = PHONE, insets = INSETS }
	for key, v in more or {} do
		(config :: any)[key] = v
	end
	if not config.fresh then
		seed(rig, id, config.car or CAR, 1_000_000, config.edit)
	end
	return rig:join(name, id, config)
end

local function hudGui(client: any): any
	return client.peer.localPlayer.PlayerGui:FindFirstChild("RedlineHud")
end

local function text(client: any, key: string): string
	local peer = client.peer
	local localization = peer:require(peer.game, "@game/ReplicatedStorage/Redline/roblox/Localization")
	return localization.text(key, localization.language(client.config.locale))
end

local function labels(client: any): { any }
	local out = {}
	for _, item in hudGui(client):GetDescendants() do
		if item:IsA("TextLabel") then
			table.insert(out, item)
		end
	end
	return out
end

local function showsText(client: any, wanted: string): boolean
	for _, item in labels(client) do
		if item.Text == wanted and Services.visible(item) then
			return true
		end
	end
	return false
end

-- Value next to a caption in the same row
local function row(client: any, key: string): string?
	local caption
	for _, item in labels(client) do
		if item.Text == text(client, key) then
			caption = item
		end
	end
	for _, item in labels(client) do
		if caption and item ~= caption and item.Parent == caption.Parent and item.Position.Y == caption.Position.Y then
			return item.Text
		end
	end
	return nil
end

-- Length of the bar below a caption of the vehicle panel, 0..1
local function bar(client: any, key: string): number?
	for _, caption in labels(client) do
		if caption.Text == text(client, key) then
			for _, item in caption.Parent:GetChildren() do
				if
					item:IsA("Frame")
					and item.Position.Y.Offset == caption.Position.Y.Offset + 20
					and item.Position.X == caption.Position.X
				then
					return item:GetChildren()[1].Size.X.Scale
				end
			end
		end
	end
	return nil
end

local function big(client: any, alignment: string): string
	for _, item in labels(client) do
		if item.TextSize == 58 and item.TextXAlignment.Name == alignment then
			return item.Text
		end
	end
	error("speed label not found")
end

local function button(client: any, key: string?): any
	for _, item in hudGui(client):GetDescendants() do
		if item:IsA("TextButton") and item.Text == (if key then text(client, key) else "") then
			return item
		end
	end
	error(`button {key or "steering strip"} not found`)
end

-- Finger at a fraction of a button
local function point(client: any, key: string?, x: number, y: number): (number, number)
	local box = Services.box(button(client, key))
	return box.x + box.w * x, box.y + box.h * y
end
local function press(client: any, key: string?, x: number?, y: number?): any
	local px, py = point(client, key, x or 0.5, y or 0.5)
	return Services.touch(client.peer, "Begin", px, py)
end
local function release(client: any, finger: any)
	Services.touch(client.peer, "End", finger.Position.x, finger.Position.y, finger)
end
local function tap(rig: any, client: any, key: string)
	local finger = press(client, key)
	rig:run(0.05)
	release(client, finger)
	rig:run(0.05)
end

-- The menu ---------------------------------------------------------------------------------------

local function menuGui(client: any): any
	return client.peer.localPlayer.PlayerGui:FindFirstChild("RedlineMenu")
end

local function tapItem(rig: any, client: any, item: any)
	local box = Services.box(item)
	local x, y = box.x + box.w / 2, box.y + box.h / 2
	local finger = Services.touch(client.peer, "Begin", x, y)
	rig:run(0.05)
	Services.touch(client.peer, "End", x, y, finger)
	rig:run(0.05)
end

local function openTab(rig: any, client: any, tab: string)
	if not menuGui(client).Enabled then
		tap(rig, client, "touch.menu")
	end
	tapItem(rig, client, menuGui(client):FindFirstChild(`Tab_{tab}`, true))
end

local function closeMenu(rig: any, client: any)
	tapItem(rig, client, menuGui(client):FindFirstChild("Close", true))
	rig:run(0.2) -- the display is updated a few times per second
end

-- Row of the open tab whose title begins with the text; and its button with that caption
local function menuRow(client: any, title: string): any
	for _, item in menuGui(client):GetDescendants() do
		if
			item:IsA("TextLabel")
			and string.sub(item.Text, 1, #title) == title
			and string.find(item.Parent.Name, "Row_")
		then
			return item.Parent
		end
	end
	return nil
end
local function rowButton(client: any, title: string, caption: string): any
	local found = menuRow(client, title)
	for _, item in if found then found:GetChildren() else {} do
		if item:IsA("TextButton") and string.sub(item.Text, 1, #caption) == caption then
			return item
		end
	end
	error(`no button "{caption}" in the row "{title}"`)
end

-- A finger has to be able to scroll to the row; the stand-in has no gesture, so the canvas is moved (in pixels).
local function tapRow(rig: any, client: any, title: string, caption: string)
	local item = rowButton(client, title, caption)
	local list = item.Parent.Parent
	list.CanvasPosition = rig.place.G.Vector2.new(0, item.Parent.Position.Y.Offset * Services.box(list).scale)
	tapItem(rig, client, item)
end

local function menuShows(client: any, wanted: string): boolean
	for _, item in menuGui(client):GetDescendants() do
		if item:IsA("TextLabel") and item.Text == wanted and Services.visible(item) then
			return true
		end
	end
	return false
end

local function serverLog(rig: any, pattern: string): { string }
	local out = {}
	for _, entry in rig.server.log do
		if string.find(entry.text, pattern, 1, true) then
			table.insert(out, entry.text)
		end
	end
	return out
end

local function noErrors(rig: any)
	local count = 0
	for _, peer in rig.peers do
		count += #peer.errors
		for _, entry in peer.log do
			if
				entry.kind == "warn"
				and not string.find(entry.text, "PLACEHOLDER")
				and not string.find(entry.text, "[movement]", 1, true)
			then
				check(`no warning on {peer.name}`, false, entry.text)
			end
		end
	end
	check("no script errors on any machine", count == 0, `{count} different errors`)
end

local latest: any
-- Most scenarios measure on the proving ground; the game itself starts in the district.
local WEATHER_SEED = 5

local function dryDay(state: any): boolean
	return state.daylight > 0.9 and not state.carLamps and state.waterDepth == 0 and state.rainIn > 600
end

-- The district has weather: `wanted` picks a moment, by default a dry day, so that times and distances compare.
local function start(place: any, world: string?, wanted: ((any) -> boolean)?, prepare: ((any) -> ())?): any
	local rig = Rig.new(place)
	rig.server.workspace:SetAttribute("World", world or "proving_ground")
	if world == "district" then
		local weather = rig.server:require(rig.server.game, "@game/ReplicatedStorage/Redline/world/Weather")
		local climate, shift = weather.new(WEATHER_SEED), 0
		local now = rig.server.workspace:GetServerTimeNow()
		while not (wanted or dryDay)(weather.at(climate, now + shift)) do
			shift += 10
		end
		rig.server.workspace:SetAttribute("WeatherSeed", WEATHER_SEED)
		rig.server.workspace:SetAttribute("WeatherShift", shift)
	end
	latest = rig
	rig.peers = { rig.server }
	local join = rig.join
	rig.join = function(self, ...)
		local client = join(self, ...)
		table.insert(self.peers, client.peer)
		return client
	end
	if prepare then
		prepare(rig.server)
	end
	rig:startServer()
	return rig
end

local function ready(rig: any, client: any): boolean
	rig:run(15, function()
		local car = rig:car(client)
		return hudGui(client) ~= nil and car ~= nil and not car.root.Anchored and car.root.ReceiveAge == 0
	end)
	local car = rig:car(client)
	return car ~= nil and hudGui(client) ~= nil and car.root.ReceiveAge == 0
end

-- The world the client drives in
local function worldOf(client: any): any
	local peer = client.peer
	local id = peer.game.ReplicatedStorage.RedlineRemotes:GetAttribute("World")
	return peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/World").load(id)
end

local function stationIndex(client: any, id: string): number
	for i, station in worldOf(client).stations do
		if station.id == id then
			return i
		end
	end
	error(id)
end

-- Sends the request of the TEST button for one particular station (the limiter allows one every 2 s).
local function goTo(rig: any, client: any, id: string)
	client.peer.game.ReplicatedStorage.RedlineRemotes.RequestReset:FireServer("station", stationIndex(client, id))
	rig:run(2.2)
end

-- Scenarios ---------------------------------------------------------------------------------------

local scenarios: { { any } } = {}
local function scenario(name: string, run: (any) -> ())
	table.insert(scenarios, { name, run })
end

scenario("boot", function(place)
	local rig = start(place)
	-- The client joins while the server still builds the world.
	local client = phone(rig, "phone", 101)
	rig:run(0.05)
	check("loading screen first", client.peer.localPlayer.PlayerGui:FindFirstChild("RedlineLoading") ~= nil)
	check("car spawned, owned and simulated by the client", ready(rig, client), `after {f(rig.clock.t)} s`)
	rig:run(3)
	local car, seen = rig:car(client), rig:car(client, rig.server)
	check(
		"rests on its wheels",
		vector.magnitude(car.v) < 0.02 and car.up.y > 0.999,
		`{f(vector.magnitude(car.v), 4)} m/s`
	)
	check("ride height", near(car.p.y, 0.47, 0.03), `centre of mass at {f(car.p.y, 3)} m`)
	check("at the first station", near(car.p.x, -15, 0.05) and near(car.p.z, 360, 0.05), tostring(car.p))
	check("server sees the same place", vector.magnitude(car.p - seen.p) < 0.01)
	check("mass properties verified", #serverLog(rig, "match the spec") == 1)
	check("loading screen removed", client.peer.localPlayer.PlayerGui:FindFirstChild("RedlineLoading") == nil)
	check("no walking characters", rig.server:service("Players").CharacterAutoLoads == false)
	check("touch controls visible", Services.visible(button(client, "touch.gas")))
	noErrors(rig)
end)

scenario("start failure", function(place)
	-- A phone has no console, so a failed start has to be readable on the loading screen.
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	rig:run(5, function()
		local car = rig:car(client, rig.server)
		if car then
			car.model:SetAttribute("VehicleId", "no_such_car")
		end
		return car ~= nil
	end)
	rig:run(6)
	local loading = client.peer.localPlayer.PlayerGui:FindFirstChild("RedlineLoading")
	local shown = ""
	for _, item in if loading then loading:GetDescendants() else {} do
		if item:IsA("TextLabel") then
			shown ..= item.Text
		end
	end
	check(
		"the loading screen shows the reason",
		string.find(shown, text(client, "state.error"), 1, true) and string.find(shown, "no_such_car", 1, true),
		string.gsub(shown, "%s+", " ")
	)
	check("the server is not affected", #rig.server.errors == 0)
end)

scenario("drive", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(1)
	tap(rig, client, "touch.station")
	rig:run(0.3)
	check("toast names the station", showsText(client, text(client, "station.dragstrip")))
	rig:run(2)
	local home = rig:car(client).p
	check("dragstrip", near(home.x, -220, 0.1), tostring(home))

	local gas = press(client, "touch.gas", 0.5, 0.1)
	local begun, moved, to100 = rig.clock.t, nil, nil
	rig:run(12, function()
		local car = rig:car(client)
		if not moved and car.speed > 0.3 then
			moved = rig.clock.t
		end
		if car.speed * 3.6 >= 100 then
			to100 = rig.clock.t
		end
		return to100 ~= nil
	end)
	local own = to100 and to100 - begun
	check("0-100 km/h, plan says 6.2 s", near(own, 6.2, 0.4), `{f(own)} s after touching GAS`)
	rig:run(0.3)
	local car = rig:car(client)
	check(
		"HUD speed",
		near(tonumber(big(client, "Right")), car.speed * 3.6, 2),
		`{big(client, "Right")} at {f(car.speed * 3.6)} km/h`
	)
	local measured = row(client, "timer.to100")
	check(
		"HUD shows the measured time",
		measured and near(tonumber(string.match(measured, "%d+%.%d+")), own or 0, 0.3),
		measured
	)
	check("goes straight without steering", near(car.p.x, home.x, 0.3), `{f(car.p.x - home.x)} m sideways`)
	local seen = rig:car(client, rig.server)
	check("server follows", near(seen.speed, car.speed, 2) and vector.magnitude(seen.p - car.p) < 5)

	release(client, gas)
	rig:run(0.02)
	local brake = press(client, "touch.brake", 0.5, 0.05)
	local from, line = car.speed, nil
	local stopped = rig:run(10, function()
		local now = rig:car(client)
		if not line and now.speed * 3.6 <= 100 then
			line = now.p
		end
		return now.speed < 0.05
	end)
	local rest = rig:car(client).p
	local length = line and vector.magnitude(rest - line)
	check("100-0, plan says 39 m", near(length, 39, 3), `{f(length)} m, {f(stopped)} s from {f(from * 3.6)} km/h`)
	rig:run(2)
	check(
		"holding BRAKE reverses",
		rig:car(client).speed < -1 and big(client, "Left") == "R",
		`{f(rig:car(client).speed)} m/s, gear {big(client, "Left")}`
	)
	release(client, brake)
	check(
		"no correction by the server",
		#serverLog(rig, "[movement]") == 0,
		table.concat(serverLog(rig, "[movement]"), "; ")
	)
	noErrors(rig)
end)

scenario("steer", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	for _, side in { 1, -1 } do
		goTo(rig, client, "apron")
		local car = rig:car(client)
		local origin, right = car.p, car.right
		local gas = press(client, "touch.gas", 0.5, 0.85)
		rig:run(2.5)
		local strip = press(client, nil, 0.5 + side * 0.15, 0.5)
		rig:run(1.2)
		car = rig:car(client)
		local sideways = vector.dot(car.p - origin, right)
		local name = if side > 0 then "right" else "left"
		check(`finger {name}: car goes {name}`, sideways * side > 0.5, `{f(sideways)} m along +right`)
		check(`finger {name}: turns {name}`, car.spin.y * side < -0.05, `yaw rate {f(car.spin.y)} rad/s`)
		check("server sees the wheels turned", rig:car(client, rig.server).model:GetAttribute("Steer") * side > 0.1)
		-- The finger leaves the strip upwards and keeps control.
		local x, y = point(client, nil, 0.5 + side * 0.4, -0.6)
		Services.touch(client.peer, "Change", x, y, strip)
		rig:run(0.3)
		check(
			"steering follows a finger that slid off",
			rig:car(client, rig.server).model:GetAttribute("Steer") * side > 0.2
		)
		release(client, strip)
		release(client, gas)
		rig:run(1)
		check("steering centres", near(rig:car(client, rig.server).model:GetAttribute("Steer"), 0, 0.051))
	end
	-- An app switch swallows the end of the touch.
	press(client, "touch.gas", 0.5, 0.1)
	rig:run(0.2)
	Peer.notify(client.peer:service("UserInputService"), "WindowFocusReleased")
	rig:run(0.1)
	local speed = rig:car(client).speed
	rig:run(1)
	check("losing focus releases GAS", rig:car(client).speed <= speed + 0.05)
	noErrors(rig)
end)

scenario("underside", function(place)
	-- A kerb is 0.15 m high. What hangs lower than that has to stay between the wheels, or the car stops at a joint of the kerb.
	local rig = start(place)
	local server = rig.server
	local redline = "@game/ReplicatedStorage/Redline/"
	local catalog = server:require(server.game, redline .. "vehicles/Catalog")
	local builder = server:require(server.game, redline .. "roblox/ChassisBuilder")
	local count, bad, bare = 0, {}, {}
	for _, entry in catalog.list() do
		local spec = entry.spec
		local lowest = math.huge
		count += 1
		for _, box in builder.shell(spec) do
			local height = box.center.y - box.size.y / 2 + spec.cgHeight
			lowest = math.min(lowest, height)
			if height < 0.18 and box.size.x > math.min(spec.trackFront, spec.trackRear) - 0.1 then
				table.insert(bad, `{spec.id} {box.name}`)
			end
		end
		if math.abs(lowest - math.clamp(spec.aero.referenceHeight, 0.08, 0.35)) > 0.01 then
			table.insert(bare, `{spec.id} {lowest}`)
		end
	end
	check("every car has an underside at its clearance", count == 7 and #bare == 0, table.concat(bare, ", "))
	check("a kerb reaches the wheels first", count == 7 and #bad == 0, `{count} cars, {table.concat(bad, ", ")}`)
end)

scenario("same physics", function(place)
	-- The assembly must move like the pure simulation under the same pedals; wrong units or signs show here first.
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	goTo(rig, client, "dragstrip")
	local peer = client.peer
	local redline = "@game/ReplicatedStorage/Redline/"
	local pure = peer:require(peer.game, redline .. "vehicles/ProvingGround")
	local logic = peer:require(peer.game, redline .. "roblox/InputLogic")
	local bindings = peer:require(peer.localPlayer.PlayerScripts.RedlineClient.ClientMain, "./Bindings")
	local world = pure.new(peer:require(peer.game, redline .. `vehicles/catalog/{CAR}`))
	pure.run(world, 2)
	local gas = press(client, "touch.gas", 0.5, 0.45)
	world.controls.throttle = 0.8
	local strip
	local worst: { [string]: number } = { pitch = 0, yaw = 0, roll = 0, speed = 0 }
	local peak: { [string]: number } = { pitch = 0, yaw = 0, roll = 0, speed = 0 }
	rig:run(4, function(t)
		pure.step(world)
		if t > 2.5 and not strip then
			strip = press(client, nil, 0.7, 0.5)
			world.controls.steer = logic.axis(0.2 / 0.42, 0.03, bindings.TOUCH_STEER_EXPONENT)
		end
		local car, body = rig:car(client), world.body
		local compared: { [string]: { any } } = {
			pitch = { car.ahead.y, -body.back.y },
			roll = { car.right.y, body.right.y },
			yaw = { car.spin.y, body.angularVelocity.y },
			speed = { car.speed, pure.speed(world) },
		}
		for key, pair in compared do
			worst[key] = math.max(worst[key], math.abs(pair[1] - pair[2]))
			peak[key] = math.max(peak[key], math.abs(pair[2]))
		end
		return false
	end)
	for key, limit in { pitch = 0.1, roll = 0.1, yaw = 0.1, speed = 0.02 } do
		check(
			`{key} like the pure simulation`,
			worst[key] < limit * peak[key] + 1e-4,
			`deviates by up to {f(worst[key] / peak[key] * 100, 1)} % of the peak {f(peak[key], 3)}`
		)
	end
	release(client, gas)
	noErrors(rig)
end)

scenario("stations", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	local peer = client.peer
	local stations = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/ProvingGroundLayout")
		.generate().stations
	local bad = {}
	for i = 1, #stations do
		local station = stations[i % #stations + 1]
		tap(rig, client, "touch.station")
		rig:run(2.2)
		local car = rig:car(client)
		local off = vector.magnitude((car.p - station.position) * vector.create(1, 0, 1))
		if off > 0.5 or car.up.y < 0.85 or vector.magnitude(car.v) > 0.1 then
			table.insert(bad, `{station.id}: {f(off)} m off, up {f(car.up.y)}, {f(vector.magnitude(car.v))} m/s`)
		end
	end
	check(`TEST visits all {#stations} stations and the car rests there`, #bad == 0, table.concat(bad, "; "))
	check(
		"no correction by the server",
		#serverLog(rig, "[movement]") == 0,
		table.concat(serverLog(rig, "[movement]"), "; ")
	)
	noErrors(rig)
end)

scenario("crash", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	goTo(rig, client, "crash_lane")
	tap(rig, client, "touch.panel")
	rig:run(0.2)
	local bars = { "hud.engine", "hud.radiator", "hud.gearbox", "hud.steering" }
	local function health(): number
		local sum = 0
		for _, key in bars do
			sum += assert(bar(client, key), key)
		end
		return sum
	end
	check("condition bars full before", near(health(), 4, 1e-3))
	local wall
	for _, part in client.peer.workspace.ProvingGround.Solid:GetDescendants() do
		if part.Name == "crash_wall" then
			wall = part
		end
	end
	local face = (wall.Position.z + wall.Size.z / 2) * 0.28
	local gas = press(client, "touch.gas", 0.5, 0.1)
	local fastest, hit = 0, nil
	rig:run(25, function()
		local car = rig:car(client)
		if car.speed * 3.6 > 50 and gas then
			release(client, gas)
			gas = nil
		end
		fastest = math.max(fastest, car.speed)
		hit = car.speed < fastest - 5
		return hit
	end)
	check("reaches the wall", hit, `at up to {f(fastest * 3.6)} km/h`)
	rig:run(2)
	local car = rig:car(client)
	local nose = car.p.z - face
	check(
		"stops in front of the wall",
		nose > 1.5 and nose < 6 and vector.magnitude(car.v) < 1,
		`centre of mass {f(nose)} m before it, {f(vector.magnitude(car.v))} m/s`
	)
	check("still on its wheels", car.up.y > 0.95, f(car.up.y, 3))
	local damaged = health()
	check("server damage arrives in the HUD", damaged < 3.95 and damaged > 0, `sum of four bars {f(damaged)}`)
	local rebound = health()
	rig:run(1)
	check("damage does not grow while standing", near(health(), rebound, 0.02), f(health()))
	tap(rig, client, "touch.reset")
	rig:run(1.5)
	car = rig:car(client)
	check("RESET: upright, damage kept", car.up.y > 0.999 and near(health(), damaged, 0.05), f(health()))
	local backwards = press(client, "touch.brake", 0.5, 0.05)
	rig:run(3)
	check("drives away from the wall", rig:car(client).speed < -0.5, `{f(rig:car(client).speed)} m/s`)
	release(client, backwards)
	rig:run(2.2)
	tap(rig, client, "touch.station")
	rig:run(2)
	check("TEST keeps the damage", near(health(), damaged, 0.05), f(health()))
	openTab(rig, client, "workshop")
	tapRow(rig, client, text(client, "menu.repair"), text(client, "menu.order"))
	rig:run(0.5)
	check("the workshop repairs for money", menuShows(client, text(client, "answer.repair")))
	check("no more money than before", not menuShows(client, "¥1,000,000"))
	closeMenu(rig, client)
	rig:run(0.3)
	check("repaired", near(health(), 4, 1e-3), f(health()))
	check(
		"no correction by the server",
		#serverLog(rig, "[movement]") == 0,
		table.concat(serverLog(rig, "[movement]"), "; ")
	)
	noErrors(rig)
end)

local function insideScreen(client: any): { string }
	local bad = {}
	local w, h = PHONE[1] - INSETS[1] - INSETS[3], PHONE[2] - INSETS[2] - INSETS[4]
	for _, item in hudGui(client):GetDescendants() do
		if
			item:IsA("GuiObject")
			and Services.visible(item)
			and (item:IsA("TextButton") or (item:IsA("TextLabel") and item.Text ~= ""))
		then
			local b = Services.box(item)
			if b.x < -0.5 or b.y < -0.5 or b.x + b.w > w + 0.5 or b.y + b.h > h + 0.5 then
				table.insert(bad, `"{item.Text}" {f(b.x, 0)},{f(b.y, 0)} {f(b.w, 0)}x{f(b.h, 0)}`)
			end
		end
	end
	return bad
end

-- Rough text widths: Latin 0.55 em, wide capitals of Michroma 0.8 em, CJK 1 em. An estimate, not a font.
local function tooLong(client: any): { string }
	local bad = {}
	for _, item in hudGui(client):GetDescendants() do
		if (item:IsA("TextLabel") or item:IsA("TextButton")) and Services.visible(item) then
			local width = 0
			for _, code in utf8.codes(item.Text) do
				width += if code > 0x2E80 then 1 else 0.55
			end
			local b = Services.box(item)
			width *= item.TextSize * b.scale
			local rows = if item.TextWrapped then math.max(1, b.h // (item.TextSize * b.scale)) else 1
			if width > b.w * rows + 1 then
				table.insert(bad, `"{item.Text}" about {f(width, 0)} of {f(b.w * rows, 0)} px`)
			end
		end
	end
	return bad
end

local function overlaps(client: any): { string }
	local bad, list = {}, {}
	for _, item in hudGui(client):GetDescendants() do
		if Services.visible(item) and (item:IsA("TextButton") or (item:IsA("TextLabel") and item.Text ~= "")) then
			table.insert(list, item)
		end
	end
	for i, a in list do
		for k = i + 1, #list do
			local b = list[k]
			if a:IsA("TextButton") or b:IsA("TextButton") then
				local p, q = Services.box(a), Services.box(b)
				local dx = math.min(p.x + p.w, q.x + q.w) - math.max(p.x, q.x)
				local dy = math.min(p.y + p.h, q.y + q.h) - math.max(p.y, q.y)
				if dx > 1 and dy > 1 then
					table.insert(bad, `"{a.Text}" and "{b.Text}" by {f(dx, 0)}x{f(dy, 0)} px`)
				end
			end
		end
	end
	return bad
end

scenario("hud", function(place)
	local rig = start(place)
	for i, locale in { "en-us", "de-de", "ja-jp" } do
		local client = phone(rig, locale, 100 + i, { locale = locale })
		check(`{locale}: ready`, ready(rig, client))
		rig:run(0.5)
		for panel, keys in
			{
				{
					"timer.title",
					"timer.to100",
					"timer.brake",
					"hud.speed_unit",
					"hud.boost",
					"hud.automatic",
					"touch.gas",
				},
				{ "hud.temp", "hud.damage", "hud.steering" },
				{ "hud.speed_unit" },
			}
		do
			local missing = {}
			for _, key in keys do
				if not showsText(client, text(client, key)) and string.sub(key, 1, 5) ~= "touch" then
					table.insert(missing, key)
				end
			end
			check(`{locale}: panel {panel} in this language`, #missing == 0, table.concat(missing, ", "))
			check(
				`{locale}: panel {panel} inside the safe area`,
				#insideScreen(client) == 0,
				table.concat(insideScreen(client), "; ")
			)
			check(
				`{locale}: panel {panel} no control covers text`,
				#overlaps(client) == 0,
				table.concat(overlaps(client), "; ")
			)
			for _, problem in tooLong(client) do
				print(`  note {locale}: text may be too long: {problem}`)
			end
			tap(rig, client, "touch.panel")
			rig:run(0.2)
		end
		-- Signs in the world
		local wrong = 0
		for _, item in client.peer.tagged.RedlineLocalized or {} do
			if item.Text ~= text(client, item:GetAttribute("TextKey")) then
				wrong += 1
			end
		end
		check(
			`{locale}: signs translated`,
			wrong == 0 and #(client.peer.tagged.RedlineLocalized or {}) > 20,
			`{wrong} wrong of {#(client.peer.tagged.RedlineLocalized or {})}`
		)
		rig:leave(client)
		rig:run(0.3)
	end
	noErrors(rig)
end)

scenario("camera", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(1)
	local camera = client.peer.workspace.CurrentCamera
	local names = { "chase", "hood", "bumper", "cockpit" }
	for i, name in names do
		local car = rig:car(client)
		local view = camera.CFrame
		local offset = view.Position * 0.28 - car.p
		local ahead, high = vector.dot(offset, car.ahead), vector.dot(offset, car.up)
		local detail = `{f(ahead)} m ahead, {f(high)} m above the centre of mass`
		if name == "chase" then
			check(
				"chase: behind and above, looks at the car",
				ahead < -3 and high > 0.5 and vector.dot(view.LookVector, car.ahead) > 0.9,
				detail
			)
		else
			check(
				`{name}: at the car, looks ahead`,
				ahead > -1
					and ahead < 3
					and high > -0.3
					and high < 1.2
					and vector.dot(view.LookVector, car.ahead) > 0.99,
				detail
			)
		end
		check(
			`{name}: field of view`,
			camera.FieldOfView > 50 and camera.FieldOfView < 90 and camera.CameraType.Name == "Scriptable"
		)
		tap(rig, client, "touch.camera")
		rig:run(0.1)
		check(
			"toast",
			showsText(client, `{text(client, "toast.camera")}: {text(client, "camera." .. names[i % 4 + 1])}`)
		)
	end
	client.peer.config.reducedMotion = true
	rig:run(2)
	check("reduced motion: constant field of view", near(camera.FieldOfView, 68, 0.2), f(camera.FieldOfView))
	client.peer.config.reducedMotion = false
	-- A wall 3 m behind the car: the chase camera must stay on the near side.
	local car = rig:car(client)
	local wall = rig.server:create("Part")
	wall.Anchored = true
	wall.Size = vector.create(40, 20, 1)
	wall.CFrame = car.root.CFrame + car.ahead * (-3 / 0.28)
	wall.Parent = rig.server.workspace
	rig:run(0.5)
	local behind = vector.dot(camera.CFrame.Position * 0.28 - car.p, car.ahead)
	check("chase: stays in front of a wall behind the car", behind > -3 and behind < -1, `{f(behind)} m, wall at -3 m`)
	noErrors(rig)
end)

scenario("surfaces", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	local peer = client.peer
	local layout = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/ProvingGroundLayout").generate()
	local bad, travelled = {}, {}
	for _, station in layout.stations do
		goTo(rig, client, station.id)
		local from = rig:car(client).p
		local gas = press(client, "touch.gas", 0.5, 0.5)
		local lowest, tilt = math.huge, 1
		rig:run(7, function()
			local car = rig:car(client)
			lowest, tilt = math.min(lowest, car.p.y), math.min(tilt, car.up.y)
			return false
		end)
		release(client, gas)
		local way = vector.magnitude(rig:car(client).p - from)
		table.insert(travelled, `{station.id} {f(way, 0)} m`)
		if lowest < 0.2 or way < 3 or (tilt < 0.9 and station.id ~= "rollover") then
			table.insert(bad, `{station.id}: lowest {f(lowest)} m, tilt {f(tilt)}, {f(way)} m`)
		end
	end
	check(
		"75 % throttle for 7 s from every station",
		#bad == 0,
		if #bad > 0 then table.concat(bad, "; ") else table.concat(travelled, ", ")
	)
	check(
		"honest driving is not corrected",
		#serverLog(rig, "[movement]") == 0,
		table.concat(serverLog(rig, "[movement]"), "; ")
	)
	noErrors(rig)
end)

scenario("slow network", function(place)
	-- 0.3 s each way and 30 frames per second: a bad mobile connection, but an honest player.
	local rig = start(place)
	rig.network.latency, rig.dt = 0.3, 1 / 30
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client), `after {f(rig.clock.t)} s`)
	rig:run(2)
	goTo(rig, client, "skidpad")
	local gas = press(client, "touch.gas", 0.5, 0.05)
	local strip
	for i = 1, 8 do
		strip = press(client, nil, if i % 2 == 0 then 0.1 else 0.9, 0.5)
		rig:run(1.5)
		release(client, strip)
	end
	release(client, gas)
	tap(rig, client, "touch.reset")
	rig:run(2)
	local car = rig:car(client)
	check(
		"RESET works",
		car.up.y > 0.99 and car.root.ReceiveAge == 0 and math.abs(car.speed) < 0.5,
		`{f(car.speed)} m/s`
	)
	goTo(rig, client, "crash_lane")
	gas = press(client, "touch.gas", 0.5, 0.05)
	rig:run(8)
	release(client, gas)
	rig:run(2)
	tap(rig, client, "touch.panel")
	rig:run(0.5)
	check("a crash damages the car", bar(client, "hud.radiator") < 0.95, f(bar(client, "hud.radiator")))
	check(
		"honest driving is not corrected",
		#serverLog(rig, "[movement]") == 0,
		table.concat(serverLog(rig, "[movement]"), "; ")
	)
	noErrors(rig)
end)

scenario("frame rate", function(place)
	local times = {}
	for i, rate in { 30, 60, 144 } do
		local rig = start(place)
		rig.dt = 1 / rate
		local client = phone(rig, `{rate} fps`, 101)
		ready(rig, client)
		goTo(rig, client, "dragstrip")
		local gas = press(client, "touch.gas", 0.5, 0.1)
		times[i] = rig:run(10, function()
			return rig:car(client).speed * 3.6 >= 100
		end)
		release(client, gas)
		noErrors(rig)
	end
	local spread = math.max(table.unpack(times)) / math.min(table.unpack(times)) - 1
	check("0-100 at 30, 60 and 144 fps within 2 %", spread < 0.02, `{f(times[1])}, {f(times[2])}, {f(times[3])} s`)
end)

scenario("meshes", function(place)
	local rig = start(place)
	local function visual(client: any): any
		return client.peer.workspace:FindFirstChild(`Visual_{CAR}`)
	end
	local function count(client: any, class: string): number
		local n = 0
		for _, part in visual(client):GetChildren() do
			n += if part:IsA(class) then 1 else 0
		end
		return n
	end
	local function warned(client: any): string
		for _, entry in client.peer.log do
			local reason = string.match(entry.text, "PLACEHOLDER body: (.*)")
			if reason then
				return reason
			end
		end
		return ""
	end
	local good = phone(rig, "mesh", 201, { meshes = TestMesh.install(CAR) })
	ready(rig, good)
	rig:run(1)
	check(
		"valid mesh replaces the placeholder",
		count(good, "MeshPart") == 5 and count(good, "Part") == 0,
		`{count(good, "MeshPart")} mesh parts, {warned(good)}`
	)
	check("editable meshes are freed", good.peer.meshes == 0, tostring(good.peer.meshes))
	local gas = press(good, "touch.gas", 0.5, 0.1)
	rig:run(1)
	local car = rig:car(good)
	local highest, body = 0, nil
	for _, part in visual(good):GetChildren() do
		if part.Name == "body" then
			body = part
		end
		highest = math.max(highest, vector.magnitude(part.Position * 0.28 - car.p))
	end
	check("meshes move with the car", highest < 3 and body ~= nil, `farthest part {f(highest)} m`)
	check(
		"mesh height as designed",
		near(body.Position.y * 0.28 - car.p.y, 0.7 - 0.45, 0.06),
		f(body.Position.y * 0.28)
	)
	release(good, gas)
	rig:leave(good)

	for i, case in
		{
			{ "characters", "invalid base64", nil },
			{ "short", "bytes, expected", nil },
			{ "missing chunk", 'mesh chunk "body_2" is missing', nil },
			{ "version", "unsupported mesh version", nil },
			{ nil, "refused", "refused" },
			{ nil, "memory budget", "budget" },
		} :: { { any } }
	do
		local name = case[1] or case[3]
		local client = phone(rig, name, 201 + i, { meshes = TestMesh.install(CAR, case[1]), mesh = case[3] })
		ready(rig, client)
		rig:run(1)
		check(
			`{name}: placeholder with the reason`,
			count(client, "Part") > 20
				and count(client, "MeshPart") == 0
				and string.find(warned(client), case[2], 1, true),
			warned(client)
		)
		check(`{name}: toast`, showsText(client, text(client, "state.placeholder")))
		check(`{name}: drivable`, rig:car(client).root.ReceiveAge == 0)
		rig:leave(client)
		rig:run(0.2)
	end
	local live = phone(rig, "live", 210, { meshes = TestMesh.install(CAR), mesh = "live" })
	ready(rig, live)
	rig:run(1)
	check(
		"no opaque content: the editable mesh is used",
		count(live, "MeshPart") == 5 and live.peer.meshes == 2,
		`{live.peer.meshes} live meshes`
	)
	noErrors(rig)
end)

local FOUR_DOORS = { kobune_hiyori_1600 = true, kaltenrode_markgraf_v8 = true }
local OPEN = { shiranami_isoshigi = true } -- no doors, wings that turn with the front wheels

-- The generated body of a car: found by its id, complete, of the right size and colour, wheels at their hubs.
local function realMeshes(place: any, id: string)
	local rig = start(place)
	local client = phone(rig, "phone", 101, { car = id })
	ready(rig, client)
	rig:run(2)
	local meshes = client.peer.game.ReplicatedStorage.Redline.roblox:FindFirstChild("meshes")
	local module = meshes and meshes:FindFirstChild(id)
	if not module then
		print("  skip no generated meshes in src/roblox/meshes")
		return
	end
	local manifest = client.peer:require(client.peer.game, module)
	local shown, car = {}, rig:car(client)
	local spec = client.peer:require(client.peer.game, `@game/ReplicatedStorage/Redline/vehicles/catalog/{id}`)
	local paint
	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, part in client.peer.workspace:FindFirstChild(`Visual_{id}`):GetChildren() do
		if part:IsA("MeshPart") then
			local offset = (part.Position * 0.28) - car.p
			local at = vector.create(vector.dot(offset, car.right), offset.y, vector.dot(offset, car.ahead))
			shown[part.Name] = shown[part.Name] or {}
			table.insert(shown[part.Name], at)
			paint = if part.Name == "body" then part.Color else paint
			local half = part.Size * 0.14
			half = vector.create(half.x, half.y, half.z)
			low, high = vector.min(low, at - half), vector.max(high, at + half)
		end
	end
	local missing, triangles = {}, 0
	for _, entry in manifest.parts do
		triangles += entry.triangles
		if not shown[entry.name] then
			table.insert(missing, entry.name)
		end
	end
	check(
		`every one of the {#manifest.parts} parts is built`,
		#missing == 0,
		`{triangles} triangles; missing: {table.concat(missing, ", ")}`
	)
	check("editable meshes are freed", client.peer.meshes == 0, tostring(client.peer.meshes))
	local size = high - low
	check(
		"size of a car",
		-- the mirrors stand beside the body, the exhaust a little behind it
		size.x > spec.width
			and size.x < spec.width + 0.4
			and near(size.y, spec.height, 0.08)
			and near(size.z, spec.length, 0.08),
		`{f(size.x)} x {f(size.y)} x {f(size.z)} m`
	)
	check("stands on the road", near(low.y + car.p.y, 0, 0.05), `lowest point at {f(low.y + car.p.y, 3)} m`)
	local tires = shown.wheel_tire or {}
	if shown.wheel_front_tire then -- other tires at the rear: one shared wheel per axle
		check("two wheels per axle", #shown.wheel_front_tire == 2 and #shown.wheel_rear_tire == 2 and #tires == 0)
		tires =
			{ shown.wheel_front_tire[1], shown.wheel_front_tire[2], shown.wheel_rear_tire[1], shown.wheel_rear_tire[2] }
	end
	check("four wheels from shared wheels", #tires == 4, #tires)
	local worst = 0
	for _, at in tires do
		local track = if at.z > 0 then spec.trackFront else spec.trackRear
		worst = math.max(worst, math.abs(math.abs(at.x) - track / 2))
	end
	check("wheels stand on their track", worst < 0.02, `{f(worst * 1000, 1)} mm off`)
	local wanted = manifest.colors and manifest.colors.paint
	local color = wanted and place.G.Color3.fromRGB(wanted[1], wanted[2], wanted[3])
	check("paint of the design", if id == CAR then not color else color and paint == color, tostring(paint))
	local doors = 0
	for name in shown do
		doors += if string.find(name, "^door_") then 1 else 0
	end
	check("doors", doors == (if OPEN[id] then 0 elseif FOUR_DOORS[id] then 4 else 2), doors)
	local front, left = shown.bumper_front, if OPEN[id] then shown.side_L else shown.door_L
	check("front bumper is in front", front and front[1].z > 1, front and f(front[1].z))
	check(
		"left door or side skin is on the left",
		left and left[1].x < (if OPEN[id] then -0.3 else -0.5),
		left and f(left[1].x)
	)

	-- Bump stops reach farther than the wheel openings: the picture of the wheel stops at the opening.
	local peer = client.peer
	local CarModel = peer:require(peer.game, "@game/ReplicatedStorage/Redline/roblox/CarModel")
	local root, visual = peer:create("Part"), nil
	root.Anchored = true
	root.Parent = peer.workspace
	peer:resume(coroutine.create(function()
		visual = CarModel.new(root, spec, id)
	end))
	peer:flush()
	rig:run(1)
	local function rise(corner: number, lift: number, steer: number): number
		local function height(up: number): number
			visual.wheels[corner].compression = visual.staticCompression[corner] + up
			visual.wheels[corner].steer = steer
			peer:resume(coroutine.create(function()
				visual:update()
			end))
			for _, piece in visual._pieces do
				if piece.corner == corner and string.find(piece.part.Name, "_tire$") then
					return piece.part.Position.y * 0.28
				end
			end
			return 0 / 0
		end
		return height(lift) - height(0)
	end
	if OPEN[id] then
		-- A wing steers and rises with its wheel, but does not roll with it.
		local function wing(corner: number, lift: number, steer: number, spin: number): any
			local wheel = visual.wheels[corner]
			wheel.compression, wheel.steer, wheel.spin = visual.staticCompression[corner] + lift, steer, spin
			peer:resume(coroutine.create(function()
				visual:update()
			end))
			for _, piece in visual._pieces do
				if piece.corner == corner and string.find(piece.part.Name, "_wing$") then
					return piece.part.CFrame
				end
			end
			return nil
		end
		for corner = 1, 2 do
			local rest = wing(corner, 0, 0, 0)
			check(`wing {corner} is there`, rest ~= nil)
			local rolled = wing(corner, 0, 0, 1.3)
			check("rolling leaves it alone", vector.magnitude(rolled.Position - rest.Position) < 1e-4)
			check("upright too", near(rolled.UpVector.y, 1, 1e-6), rolled.UpVector.y)
			local risen = wing(corner, 0.06, 0, 1.3)
			check("rises with the wheel", near((risen.Position.y - rest.Position.y) * 0.28, 0.06, 1e-4))
			local turned = wing(corner, 0, 0.5, 1.3)
			local angle = math.acos(math.clamp(vector.dot(turned.LookVector, rest.LookVector), -1, 1))
			check("turns with the wheel", near(angle, 0.5, 1e-3), f(angle, 3))
			check("stays level", near(turned.UpVector.y, 1, 1e-6), turned.UpVector.y)
			wing(corner, 0, 0, 0)
		end
		local all = rise(2, 0.2, 0)
		check("no opening above the front wheels", near(all, 0.2, 1e-4), `{f(all * 1000, 0)} mm`)
		local back = manifest.wheelRoom.rear[1][2]
		check("rear wheel stops at the opening", near(rise(4, 0.2, 0), back, 1e-4), `{f(back * 1000, 0)} mm`)
		noErrors(rig)
		return
	end
	local rows = manifest.wheelRoom.front
	local straight, turned = rows[1][2], rows[#rows]
	check("small bump is drawn as it is", near(rise(2, 0.02, 0), 0.02, 1e-4))
	check("full bump stops at the opening", near(rise(2, 0.2, 0), straight, 1e-4), `{f(straight * 1000, 0)} mm`)
	check("full lock too", near(rise(1, 0.2, turned[1]), turned[2], 1e-4), `{f(turned[2] * 1000, 0)} mm`)
	check("a hanging wheel is not touched", near(rise(3, -0.05, 0), -0.05, 1e-4))
	for _ = 1, 3 do -- to the cockpit camera
		tap(rig, client, "touch.camera")
		rig:run(0.1)
	end
	car = rig:car(client)
	local view = client.peer.workspace.CurrentCamera.CFrame
	local seat = view.Position * 0.28 - car.p
	local eye, seats = manifest.eye, nil
	for _, entry in manifest.parts do
		seats = if entry.name == "seats" then shown[entry.name][1] else seats
	end
	local middle = spec.wheelbase * spec.frontWeight - spec.wheelbase / 2 -- of the axles, behind the centre of mass
	check(
		"cockpit camera at the eye of the driver, tilted down",
		near(vector.dot(seat, car.right), eye[1], 0.03)
			and near(vector.dot(seat, car.up), eye[2] - spec.cgHeight, 0.05)
			and near(vector.dot(seat, car.ahead), -eye[3] - middle, 0.05)
			and near(math.deg(math.asin(vector.dot(view.LookVector, car.up))), -6, 0.7),
		`{f(vector.dot(seat, car.right), 3)} right, {f(vector.dot(seat, car.up), 3)} above, {f(
			vector.dot(seat, car.ahead),
			3
		)} ahead of the centre of mass`
	)
	check("eye above the seats", eye[2] - spec.cgHeight > seats.y, f(seats.y, 3))
	local rigCar = client.peer.workspace:FindFirstChild(`Visual_{id}`)
	-- how far a part has turned against the body, by its own up vector: + = its top went right, + = its top went forward
	local function tilted(name: string): (number, number)
		local up = rigCar:FindFirstChild(name).CFrame.UpVector
		local body = rigCar:FindFirstChild("seats").CFrame
		return vector.dot(up, body.RightVector), vector.dot(up, body.LookVector)
	end
	local rest = tilted("steering_wheel")
	local gas = press(client, "touch.gas", 0.5, 0.1)
	rig:run(0.5)
	local _, pedal = tilted("cockpit_throttle")
	release(client, gas)
	local finger = press(client, nil, 0.6)
	rig:run(0.3)
	local toRight = tilted("steering_wheel")
	release(client, finger)
	finger = press(client, nil, 0.4)
	rig:run(0.3)
	local toLeft = tilted("steering_wheel")
	release(client, finger)
	check(
		"steering wheel follows the finger, pedal the foot",
		math.abs(rest) < 0.05 and toRight > 0.1 and toLeft < -0.1 and math.abs(pedal) > 0.1,
		`straight {f(rest, 3)}, right {f(toRight, 3)}, left {f(toLeft, 3)}, throttle {f(pedal, 3)}`
	)
	-- Brake while rolling: its pedal goes forward like the throttle, the clutch stays where it is.
	gas = press(client, "touch.gas", 0.5, 0.1)
	rig:run(2)
	release(client, gas)
	local brake = press(client, "touch.brake", 0.5, 0.05)
	rig:run(0.3)
	local _, braking = tilted("cockpit_brake")
	local _, clutch = tilted("cockpit_clutch")
	release(client, brake)
	check(
		"each pedal shows its own foot and goes forward",
		pedal < -0.1 and braking < -0.1 and math.abs(clutch) < 0.02,
		`throttle {f(pedal, 3)}, brake {f(braking, 3)}, clutch {f(clutch, 3)}`
	)
	-- A respawn: the speedometer drops at once, it does not sweep down.
	local needle = rigCar:FindFirstChild("cockpit_speed")
	if needle then
		rig:run(2)
		local body = rigCar:FindFirstChild("seats")
		local function swung(from: any): number
			local now = (body.CFrame:Inverse() * needle.CFrame).UpVector
			return math.deg(math.acos(math.clamp(vector.dot(now, from), -1, 1)))
		end
		local standing = (body.CFrame:Inverse() * needle.CFrame).UpVector
		gas = press(client, "touch.gas", 0.5, 0.1)
		rig:run(4)
		release(client, gas)
		local fast = rig:car(client).speed
		local moved = swung(standing)
		tap(rig, client, "touch.camera") -- to the chase view and back: the needles start from rest
		for _ = 1, 3 do
			tap(rig, client, "touch.camera")
		end
		rig:run(0.5)
		local before = (body.CFrame:Inverse() * needle.CFrame).UpVector
		local quick = rig:car(client).speed
		local reset = press(client, "touch.reset")
		rig:run(0.05)
		release(client, reset)
		-- Frame by frame: with the call the needle is down in one step, a damped one needs many.
		local step, last = 0, before
		rig:run(2, function()
			local now = (body.CFrame:Inverse() * needle.CFrame).UpVector
			step = math.max(step, math.deg(math.acos(math.clamp(vector.dot(now, last), -1, 1))))
			last = now
			return nil
		end)
		check(
			"after a respawn the speedometer does not sweep",
			math.abs(quick) > 5 and swung(before) > 10 and step > 0.7 * swung(before),
			`{f(fast, 1)} and {f(quick, 1)} m/s, {f(moved, 0)} deg, one step {f(step, 1)} of {f(swung(before), 1)} deg`
		)
	end
	-- Look back: from the tail, level, straight back.
	Services.key(client.peer, "V", true)
	rig:run(0.3)
	local behind = client.peer.workspace.CurrentCamera.CFrame
	local at = rig:car(client)
	local from = behind.Position * 0.28 - at.p
	Services.key(client.peer, "V", false)
	check(
		"look back: from the centre line behind the tail, straight back",
		math.abs(vector.dot(from, at.right)) < 0.05
			and -vector.dot(from, at.ahead) > spec.length / 2 + middle
			and near(vector.dot(behind.LookVector, at.ahead), -1, 1e-3)
			and near(vector.dot(from, at.up), spec.height * 0.75 - spec.cgHeight, 0.05),
		`{f(vector.dot(from, at.right), 3)} right, {f(-vector.dot(from, at.ahead), 3)} behind, {f(
			vector.dot(from, at.up),
			3
		)} above`
	)
	tap(rig, client, "touch.camera")
	rig:run(0.1)
	check("outside everything rests", math.abs((tilted("steering_wheel"))) < 0.01)
	noErrors(rig)
end

scenario("real meshes", function(place)
	realMeshes(place, CAR)
end)

-- Every other car with a generated body. A new one is added here.
for _, entry in
	{
		{ "starter saloon", "kobune_hiyori_1600" },
		{ "harbour hatchback", "kobune_tomari" },
		{ "express saloon", "kaltenrode_markgraf_v8" },
		{ "salt lake coupe", "ridgemark_saltpan_70" },
		{ "mid-engined coupe", "veltrani_falcetta" },
		{ "open track car", "shiranami_isoshigi" },
	}
do
	scenario(entry[1], function(place)
		realMeshes(place, entry[2])
	end)
end

-- Dents ------------------------------------------------------------------------------------------

type Look = { points: { any }?, normals: { any }?, size: any, color: any, frame: any }

-- What `viewer` sees of the car of `client`: body parts by name, boxes numbered
local function look(rig: any, client: any, viewer: any): { [string]: Look }
	local car = rig:car(client, viewer.peer)
	local result: { [string]: Look }, best, nearest = {}, nil, math.huge
	for _, folder in viewer.peer.workspace:GetChildren() do
		if string.sub(folder.Name, 1, 7) == "Visual_" then
			local anchor = folder:FindFirstChild("body") or folder:FindFirstChild("Belly")
			local distance = if anchor then vector.magnitude(anchor.Position - car.root.Position) else math.huge
			if distance < nearest then
				best, nearest = folder, distance
			end
		end
	end
	-- The seats never bend: their place is a reference even while the car rolls.
	local seats = best:FindFirstChild("seats")
	local reference = (if seats then seats.CFrame else car.root.CFrame):Inverse()
	for _, part in best:GetChildren() do
		local name, count = part.Name, 1
		while result[name] do
			count += 1
			name = `{part.Name}{count}`
		end
		result[name] = {
			points = part._i.points,
			normals = part._i.normals,
			size = part.Size,
			color = part.Color,
			frame = reference * part.CFrame,
		}
	end
	return result
end

local function sameList(a: { any }?, b: { any }?): boolean
	if not a or not b then
		return a == b
	elseif #a ~= #b then
		return false
	end
	for i, value in a do
		if value ~= b[i] then
			return false
		end
	end
	return true
end

-- Names of the parts that differ in shape, or in place by more than 0.1 mm. Wheels turn, so they are left out.
local function differences(a: { [string]: Look }, b: { [string]: Look }): { string }
	local result = {}
	for name, x in a do
		local y = b[name]
		local moves = string.find(name, "^wheel_") or string.find(name, "^caliper") or string.find(name, "^Wheel")
		if moves or string.find(name, "^Spoke") then
			continue
		elseif
			not y
			or not sameList(x.points, y.points)
			or not sameList(x.normals, y.normals)
			or x.size ~= y.size
			or x.color ~= y.color
			or vector.magnitude(x.frame.Position - y.frame.Position) * 0.28 > 1e-4
		then
			table.insert(result, name)
		end
	end
	table.sort(result)
	return result
end

local function noseOf(parts: { [string]: Look }): number
	local part, front = parts.bumper_front, math.huge
	for _, p in part.points :: { any } do
		front = math.min(front, (part.frame.Position.z + p.z) * 0.28)
	end
	return front
end

local function crashInto(rig: any, client: any, kmh: number)
	local gas, fastest = press(client, "touch.gas", 0.5, 0.1), 0
	rig:run(25, function()
		local speed = rig:car(client).speed
		if speed * 3.6 > kmh and gas then
			release(client, gas)
			gas = nil
		end
		fastest = math.max(fastest, speed)
		return speed < fastest - 5
	end)
end

-- Drives ahead for so many metres and stops.
local function driveOn(rig: any, client: any, metres: number)
	local from = rig:car(client).p
	local gas = press(client, "touch.gas", 0.5, 0.3)
	rig:run(20, function()
		return vector.magnitude(rig:car(client).p - from) > metres
	end)
	release(client, gas)
	local brake = press(client, "touch.brake", 0.5, 0.05)
	rig:run(10, function()
		return rig:car(client).speed < 0.3
	end)
	release(client, brake)
	rig:run(0.5)
end

local function chassisOf(rig: any, client: any): string
	local car, out = rig:car(client, rig.server), {}
	for _, part in car.model:GetChildren() do
		if part:IsA("BasePart") then
			local at = (car.root.CFrame:Inverse() * part.CFrame).Position
			local numbers = {}
			for _, v in { part.Size.x, part.Size.y, part.Size.z, at.x, at.y, at.z } do
				table.insert(numbers, math.round(v * 100) + 0)
			end
			table.insert(out, `{part.Name} {table.concat(numbers, " ")} {part.CanCollide} {part.Massless}`)
		end
	end
	return table.concat(out, "\n")
end

scenario("dents", function(place)
	local rig = start(place)
	local a, b = phone(rig, "driver", 101), phone(rig, "watcher", 102)
	ready(rig, a)
	ready(rig, b)
	goTo(rig, b, "crash_lane")
	rig:run(2)
	driveOn(rig, b, 100)
	goTo(rig, a, "crash_lane")
	rig:run(2)
	local new, chassis = look(rig, a, a), chassisOf(rig, a)
	check("both see the new car alike", #differences(new, look(rig, a, b)) == 0)
	check("no dents, no list", rig:car(a, rig.server).model:GetAttribute("Dents") == "")
	crashInto(rig, a, 50)
	rig:run(4)
	local mine, theirs = look(rig, a, a), look(rig, a, b)
	local list = rig:car(a, b.peer).model:GetAttribute("Dents")
	check("the other client receives the dents", #list > 0 and #list % 22 == 0, list)
	local changed = differences(new, mine)
	check(
		"front parts are bent, those behind are not",
		table.find(changed, "bumper_front")
			and table.find(changed, "hood")
			and table.find(changed, "body")
			and not table.find(changed, "trunk")
			and not table.find(changed, "bumper_rear")
			and not table.find(changed, "seats"),
		table.concat(changed, " ")
	)
	local pushed = noseOf(mine) - noseOf(new)
	check("the nose is pushed in", pushed > 0.1 and pushed < 0.6, `{f(pushed)} m`)
	local differ = differences(mine, theirs)
	check("both clients see exactly the same shape", #differ == 0, table.concat(differ, " "))
	differ = differences(look(rig, b, a), look(rig, b, b))
	check("the other car, too", #differ == 0, table.concat(differ, " "))
	check(
		"editable meshes are freed",
		a.peer.meshes == 0 and b.peer.meshes == 0,
		`{tostring(a.peer.meshes)}, {tostring(b.peer.meshes)}`
	)
	check("the chassis keeps its shape", chassisOf(rig, a) == chassis)
	local solid = 0
	for _, client in { a, b } do
		for _, folder in client.peer.workspace:GetChildren() do
			for _, part in if string.sub(folder.Name, 1, 7) == "Visual_" then folder:GetChildren() else {} do
				solid += if part.CanCollide or part.CanQuery or part.CanTouch or not part.Anchored then 1 else 0
			end
		end
	end
	check("nothing of the picture can be touched", solid == 0, solid)

	local late = phone(rig, "late", 103)
	ready(rig, late)
	goTo(rig, late, "crash_lane")
	rig:run(1)
	driveOn(rig, late, 80)
	rig:run(3)
	differ = differences(mine, look(rig, a, late))
	check("somebody who joins later sees the same", #differ == 0, table.concat(differ, " "))

	goTo(rig, late, "oval")
	rig:run(3)
	local away = vector.magnitude(rig:car(late).p - rig:car(a).p)
	differ = differences(new, look(rig, a, late))
	check("from far away it costs nothing: original meshes", away > 90 and #differ == 0, `{f(away)} m`)
	rig:leave(late)

	local brake = press(a, "touch.handbrake")
	rig:run(4)
	release(a, brake)
	openTab(rig, a, "workshop")
	tapRow(rig, a, text(a, "menu.repair"), text(a, "menu.order"))
	rig:run(3)
	closeMenu(rig, a)
	check("after the repair the list is empty", rig:car(a, b.peer).model:GetAttribute("Dents") == "")
	differ = differences(new, look(rig, a, a))
	check("repaired: exactly the original for the driver", #differ == 0, table.concat(differ, " "))
	differ = differences(new, look(rig, a, b))
	check("repaired: exactly the original for the other", #differ == 0, table.concat(differ, " "))
	noErrors(rig)
end)

-- One dent in the front left, as the server would write it
local function dentText(client: any, depth: number): string
	local codec = client.peer:require(client.peer.game, "@game/ReplicatedStorage/Redline/damage/Codec")
	return codec.dentsToText({ { x = -0.6, y = 0, z = -2.1, dx = 0, dy = 0, dz = 1, depth = depth, radius = 0.8 } })
end

scenario("dents without memory", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(3)
	local new = look(rig, client, client)
	check("the car has its meshes", new.bumper_front ~= nil)
	client.peer.config.mesh = "budget"
	local model = rig:car(client, rig.server).model
	model:SetAttribute("Dents", dentText(client, 0.4))
	rig:run(2)
	local poor = look(rig, client, client)
	local shift = vector.magnitude(poor.bumper_front.frame.Position - new.bumper_front.frame.Position) * 0.28
	check("no memory: the panel is pushed in a little", shift > 0.005 and shift <= 0.0501, `{f(shift, 3)} m`)
	check("no memory: and looks dirty", poor.bumper_front.color.R < new.bumper_front.color.R - 0.05)
	check("no memory: same meshes", sameList(poor.bumper_front.points, new.bumper_front.points))
	check("no memory: the boot is untouched", poor.trunk.color == new.trunk.color)
	model:SetAttribute("Dents", "")
	rig:run(1)
	local differ = differences(new, look(rig, client, client))
	check("no memory: repaired exactly", #differ == 0, table.concat(differ, " "))

	-- Runs out in the middle of a car: no mixture of dented meshes and whole panels
	client.peer.config.mesh = "ok"
	rig:run(31)
	local parts = 0
	client.peer.config.meshFailure = function()
		parts += 1
		return parts > 3
	end
	model:SetAttribute("Dents", dentText(client, 0.3))
	rig:run(3)
	poor = look(rig, client, client)
	local mixed = {}
	for name, item in poor do
		if not sameList(item.points, new[name].points) then
			table.insert(mixed, name)
		end
	end
	check("memory ends halfway: no part is left dented", parts > 3 and #mixed == 0, table.concat(mixed, " "))
	client.peer.config.meshFailure = nil
	rig:run(31)
	local rich = look(rig, client, client)
	check("memory is back: real dents", not sameList(rich.bumper_front.points, new.bumper_front.points))
	check("memory is back: no dark panels left", rich.bumper_front.color == new.bumper_front.color)
	check("editable meshes are freed", client.peer.meshes == 0, tostring(client.peer.meshes))

	-- A quick series: only the last list counts.
	for i = 1, 6 do
		model:SetAttribute("Dents", dentText(client, 0.05 * i))
		rig:run(0.15)
	end
	rig:run(3)
	differ = differences(rich, look(rig, client, client))
	check("after a quick series the last list is shown", #differ == 0, table.concat(differ, " "))
	model:SetAttribute("Dents", "rubbish")
	rig:run(3)
	differ = differences(new, look(rig, client, client))
	check("a list nobody can read shows no dents", #differ == 0, table.concat(differ, " "))
	-- The car goes while its parts are being built.
	model:SetAttribute("Dents", dentText(client, 0.4))
	rig:run(0.15)
	rig:leave(client)
	rig:run(1)
	noErrors(rig)
end)

-- The view itself on a slow phone: many cars, and things that happen while parts are being built
scenario("dents in a pile-up", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(3)
	local peer = client.peer
	local function module(name: string): any
		return peer:require(peer.game, `@game/ReplicatedStorage/Redline/{name}`)
	end
	local CarModel, codec = module("roblox/CarModel"), module("damage/Codec")
	local spec = module("vehicles/catalog/tsurugane_yoiyami_rs")
	local script = peer.localPlayer:FindFirstChild("DeformationView", true)
	local view = peer:require(peer.game, script).new()
	local cars, made = {}, {}
	local create = peer.create
	function peer.create(self, class: string)
		local new = create(self, class)
		if class == "MeshPart" then
			table.insert(made, new)
		end
		return new
	end
	local function act(action: () -> ())
		peer:resume(coroutine.create(action))
		peer:flush()
	end
	local function go(seconds: number)
		rig:run(seconds, function()
			act(function()
				for _, car in cars do
					car.visual:setLights(true, false)
					car.visual:update()
				end
				view:update(vector.zero, 1 / 60)
			end)
		end)
	end
	local function put(car: any, metres: number)
		car.root.CFrame = peer.globals.CFrame.new(metres / 0.28, 0, 0)
	end
	local function add(metres: number): any
		local model, root = create(peer, "Model"), create(peer, "Part")
		root.Anchored = true
		root.Parent = model
		model.PrimaryPart = root
		model.Parent = peer.workspace
		local car = { model = model, root = root }
		put(car, metres)
		act(function()
			car.visual = CarModel.new(root, spec, CAR)
			view:track(car.visual, model, spec)
		end)
		table.insert(cars, car)
		return car
	end
	local function dents(car: any, count: number, depth: number)
		local list = {}
		for i = 1, count do
			list[i] = { x = 0.12 * i - 0.6, y = 0, z = -2.1, dx = 0, dy = 0, dz = 1, depth = depth, radius = 0.8 }
		end
		car.model:SetAttribute("Dents", codec.dentsToText(list))
	end
	local function shaped(car: any): number
		local count = 0
		for _, piece in car.visual._pieces do
			local template = piece.template
			count += if template and piece.part._i.points ~= template.part._i.points then 1 else 0
		end
		return count
	end
	local function alive(): number
		local count = 0
		for _, part in made do
			count += if part._i.destroyed then 0 else 1
		end
		return count
	end

	for i = 1, 10 do
		add(5 * i)
	end
	go(3)
	check("the cars have meshes", not cars[10].visual.placeholder)
	local front
	for _, piece in cars[1].visual._pieces do
		front = if piece.material == "light_front" then piece else front
	end
	local lit = front.part.Material
	for _, car in cars do
		dents(car, 2, 0.4)
	end
	go(12)
	local counts = {}
	for i, car in cars do
		counts[i] = shaped(car)
	end
	check(
		"the 8 nearest cars are shaped, no more",
		counts[1] > 3 and counts[8] == counts[1] and counts[9] == 0 and counts[10] == 0,
		table.concat(counts, " ")
	)
	check("lamps stay switched on in a new mesh", front.part.Material == lit and lit == peer.globals.Enum.Material.Neon)
	local creases = 0
	for _, piece in cars[1].visual._pieces do
		creases += piece.part._i.creases or 0
	end
	check("creases have their own shading", creases > 50, creases)
	local before = #made
	for k = 1, 10 do
		put(cars[8], if k % 2 == 0 then 40 else 41)
		put(cars[9], 40.5)
		go(0.3)
	end
	check("two cars side by side do not take turns", #made == before, #made - before)
	put(cars[9], 20)
	go(5)
	check("a car that is clearly nearer does get its turn", shaped(cars[9]) > 0 and shaped(cars[8]) == 0)

	-- 1 ms per look at the clock: the budget of a frame is 3 ms.
	for i = 3, 10 do
		cars[i].model:SetAttribute("Dents", "")
	end
	cars[1].model:SetAttribute("Dents", "")
	cars[2].model:SetAttribute("Dents", "")
	go(4)
	local base = alive()
	peer.config.slow, peer.longest = 0.001, 0
	dents(cars[1], 6, 0.5)
	go(6)
	check("a slow phone builds in slices", peer.longest < 0.03, `{f(peer.longest * 1000)} ms`)
	check("and gets there", shaped(cars[1]) > 3)

	cars[1].model:SetAttribute("Dents", "")
	go(1)
	peer.config.slow = 0.004
	local late = 0
	for k = 1, 12 do
		dents(cars[1], 4, 0.4)
		go(0.1 + 0.07 * k)
		cars[1].model:SetAttribute("Dents", "")
		go(0.12) -- the view looks every 0.1 s
		for _ = 1, 15 do
			late = math.max(late, shaped(cars[1]))
			go(1 / 60)
		end
	end
	check("a repair while parts are built: at once as new", late == 0, late)

	-- A hit at the back while the front is still being built: no front part is built twice.
	local times = 0
	for k = 1, 6 do
		go(2)
		local start = #made
		local list = { { x = 0, y = 0, z = -2.1, dx = 0, dy = 0, dz = 1, depth = 0.4, radius = 0.6 } }
		cars[1].model:SetAttribute("Dents", codec.dentsToText(list))
		go(0.1 * k)
		table.insert(list, { x = 0, y = 0.1, z = 2.2, dx = 0, dy = 0, dz = -1, depth = 0.4, radius = 0.6 })
		cars[1].model:SetAttribute("Dents", codec.dentsToText(list))
		go(8)
		for i = start + 1, #made do
			local name = made[i].Name
			times += if name == "metal" or name == "light_front" or name == "bumper_front" then 1 else 0
		end
		cars[1].model:SetAttribute("Dents", "")
	end
	check("a second hit does not waste the part in work", times == 18, `{times} front parts built for 18`)
	go(1)

	-- Another player's car leaves at any moment of the work.
	for k = 1, 10 do
		local guest = add(6)
		go(0.5)
		dents(guest, 5, 0.5)
		go(0.05 + 0.08 * k)
		table.remove(cars)
		act(function()
			view:forget(guest.visual)
			guest.visual:destroy()
		end)
		go(0.3)
	end
	go(2)
	check("cars that leave take all their parts along", alive() == base, `{alive()}, was {base}`)
	check("editable meshes are freed", peer.meshes == 0, tostring(peer.meshes))

	peer.config.slow = nil
	peer.config.mesh = "live"
	dents(cars[2], 2, 0.4)
	go(1)
	check("no room for the content: the editable mesh is freed", peer.meshes == 0, tostring(peer.meshes))
	check("and the panels are dressed", shaped(cars[2]) == 0 and cars[2].visual._pieces[1].part.Parent ~= nil)
	peer.config.mesh = "ok"
	go(31)
	check("30 s later the real dents", shaped(cars[2]) > 3)

	-- A defect in one part
	local broken = front.template
	local data, warnings = broken.data, #peer.log
	broken.data = buffer.create(1)
	dents(cars[1], 3, 0.4)
	go(35)
	local told = 0
	for i = warnings + 1, #peer.log do
		told += if string.find(peer.log[i].text, "[client] dents:", 1, true) then 1 else 0
	end
	while #peer.log > warnings do
		table.remove(peer.log) -- wanted here
	end
	check("an error is reported once", told == 1, told)
	check("and the car still looks hit", cars[1].visual._pieces[1].part ~= nil and view._cars[cars[1].visual].dressed)
	broken.data = data
	go(31)
	check("the dents come back after an error", shaped(cars[1]) > 3)
	noErrors(rig)
end)

scenario("dents on boxes", function(place)
	local rig = start(place)
	local a = phone(rig, "driver", 101, { mesh = "refused" })
	local b = phone(rig, "watcher", 102, { mesh = "refused" })
	ready(rig, a)
	ready(rig, b)
	rig:run(1)
	local new = look(rig, a, a)
	local model = rig:car(a, rig.server).model
	model:SetAttribute("Dents", dentText(a, 0.4))
	rig:run(0.5)
	local mine, theirs = look(rig, a, a), look(rig, a, b)
	local left, right = mine.Nose.size.z / new.Nose.size.z, mine.Nose3.size.z / new.Nose3.size.z
	check("a box body", new.Nose ~= nil and new.body == nil)
	check("the box is shorter where it was hit", left < 0.9 and right > left + 0.05, `{f(left)} left, {f(right)} right`)
	check("and has another colour", mine.Nose.color ~= new.Nose.color)
	check("the tail is as new", mine.Tail.size == new.Tail.size and mine.Tail2.color == new.Tail2.color)
	local differ = differences(mine, theirs)
	check("both see the same boxes", #differ == 0, table.concat(differ, " "))
	model:SetAttribute("Dents", "")
	rig:run(0.5)
	differ = differences(new, look(rig, a, a))
	check("repaired exactly", #differ == 0, table.concat(differ, " "))
	noErrors(rig)
end)

scenario("multiplayer", function(place)
	local rig = start(place)
	local a = phone(rig, "phone", 101)
	ready(rig, a)
	rig:run(1)
	local serverConnections, clientConnections = rig.server.connections, a.peer.connections
	local children = #a.peer.workspace:GetChildren()
	seed(rig, 202, CAR, 1_000_000)
	local b = rig:join(
		"desktop",
		102,
		{ locale = "de-de", input = "KeyboardAndMouse", viewport = { 1920, 1080 }, insets = { 0, 36, 0, 0 } }
	)
	check("second player ready", ready(rig, b))
	rig:run(1)
	local first, second = rig:car(a), rig:car(b)
	check(
		"cars do not spawn inside each other",
		vector.magnitude(first.p - second.p) > 5,
		`{f(vector.magnitude(first.p - second.p))} m apart`
	)
	check("desktop: no touch controls", not Services.visible(button(b, "touch.gas")))
	Services.key(b.peer, "L", true)
	Services.key(b.peer, "W", true)
	Services.key(b.peer, "D", true)
	rig:run(1.5)
	Services.key(b.peer, "L", false)
	local own, remote = rig:car(b), rig:car(b, a.peer)
	check(
		"W and D drive to the right",
		own.speed > 2 and own.spin.y < -0.02,
		`{f(own.speed)} m/s, yaw rate {f(own.spin.y)}`
	)
	check(
		"the other player sees it move",
		remote ~= nil and vector.magnitude(remote.p - own.p) < 3 and remote.speed > 1.5
	)
	check(
		"lights and steering replicate",
		remote.model:GetAttribute("Lights") == true and remote.model:GetAttribute("Steer") > 0.1
	)
	-- Visuals of the remote car: folder whose parts are near it
	local folders = 0
	for _, item in a.peer.workspace:GetChildren() do
		if string.sub(item.Name, 1, 7) == "Visual_" then
			folders += 1
		end
	end
	check("one visual per car", folders == 2, folders)
	Services.key(b.peer, "W", false)
	Services.key(b.peer, "D", false)
	Services.key(b.peer, "Space", true)
	rig:run(3)
	check("handbrake holds", math.abs(rig:car(b).speed) < 0.3, f(rig:car(b).speed))
	Services.key(b.peer, "Space", false)
	Services.key(b.peer, "M", true)
	Services.key(b.peer, "M", false)
	rig:run(0.3)
	check("M switches to manual", showsText(b, text(b, "hud.manual")))
	Services.key(b.peer, "T", true)
	Services.key(b.peer, "T", false)
	rig:run(0.2)
	check("T changes the assists", showsText(b, `{text(b, "toast.assists")}: {text(b, "toast.assists_sport")}`))
	rig:leave(b)
	rig:run(1)
	check(
		"leaving removes the car",
		rig:car(b, rig.server) == nil
			and rig:car(b, a.peer) == nil
			and #rig.server.workspace.Vehicles:GetChildren() == 1
	)
	check(
		"leaving removes its visuals",
		#a.peer.workspace:GetChildren() == children,
		`{#a.peer.workspace:GetChildren()} of {children}`
	)
	check(
		"no connection left on the server",
		rig.server.connections == serverConnections,
		`{rig.server.connections} of {serverConnections}`
	)
	check(
		"no connection left on the other client",
		a.peer.connections == clientConnections,
		`{a.peer.connections} of {clientConnections}`
	)
	rig:run(1)
	check("the first player still drives", rig:car(a).root.ReceiveAge == 0)
	noErrors(rig)
end)

scenario("server rules", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(2.5)
	local peer = client.peer
	local connections = peer.connections
	local home = rig:car(client).p
	-- A cheat: the owner moves the car 300 m.
	local car = rig:car(client)
	peer.physics:pose(peer.physics:assembly(car.root._i), car.root.CFrame + vector.create(0, 0, -300 / 0.28))
	rig:run(1.5)
	check(
		"teleport is corrected",
		#serverLog(rig, "correct") >= 1 and vector.magnitude(rig:car(client).p - home) < 5,
		`{f(vector.magnitude(rig:car(client).p - home))} m from home; {serverLog(rig, "[movement]")[1]}`
	)
	check("the driver owns the car again", rig:car(client).root.ReceiveAge == 0)
	-- Upside down: RESET puts it back on its wheels in the same place.
	rig:run(2)
	car = rig:car(client)
	peer.physics:pose(
		peer.physics:assembly(car.root._i),
		car.root.CFrame * rig.place.G.CFrame.Angles(0, 0, math.pi) + vector.create(0, 3, 0)
	)
	rig:run(2)
	check("rolled over", rig:car(client).up.y < 0, f(rig:car(client).up.y))
	local before = rig:car(client).p
	tap(rig, client, "touch.reset")
	rig:run(1.5)
	car = rig:car(client)
	check(
		"RESET turns it upright in place",
		car.up.y > 0.999 and vector.magnitude((car.p - before) * vector.create(1, 0, 1)) < 3,
		`{f(vector.magnitude(car.p - before))} m`
	)
	-- Repeated teleports: the server holds the car for 3 s, then gives it back.
	local held = false
	for _ = 1, 8 do
		car = rig:car(client)
		peer.physics:pose(peer.physics:assembly(car.root._i), car.root.CFrame + vector.create(0, 0, -300 / 0.28))
		rig:run(1.6)
		held = held or rig:car(client, rig.server).root.Anchored
		if held then
			break
		end
	end
	check("repeated teleports: the server holds the car", held and #serverLog(rig, "hold") > 0)
	rig:run(4)
	check("released after the hold", rig:car(client).root.ReceiveAge == 0 and not rig:car(client).root.Anchored)
	rig:run(2)
	-- The car falls out of the world.
	local old = rig:car(client).model
	rig.server:destroy(rig:car(client, rig.server).root)
	rig:run(3)
	car = rig:car(client)
	check("lost car is replaced", car ~= nil and car.model ~= old and car.root.ReceiveAge == 0)
	local gas = press(client, "touch.gas", 0.5, 0.1)
	rig:run(2)
	check("the new car drives", rig:car(client).speed > 3, `{f(rig:car(client).speed)} m/s`)
	release(client, gas)
	check("no connection leaks with a new car", peer.connections <= connections, `{peer.connections} of {connections}`)
	-- Garbage from a modified client
	local remotes = peer.game.ReplicatedStorage.RedlineRemotes
	for _, junk in
		{ 0 / 1, "x", true, { 1, 2 }, buffer.create(3), buffer.create(18), buffer.create(10), vector.one } :: { any }
	do
		remotes.Impact:FireServer(junk)
		remotes.DriverState:FireServer(junk)
		remotes.RequestReset:FireServer(junk, junk)
		remotes.RequestReset:FireServer("station", junk)
		remotes.Ready:FireServer(junk)
	end
	remotes.RequestReset:FireServer()
	rig:run(1)
	check("junk remotes are ignored", rig:car(client) ~= nil)
	for _ = 1, 10 do
		remotes.RequestReset:FireServer("station", 2)
	end
	rig:run(1)
	rig:leave(client)
	rig:run(1)
	check("server is empty after leaving", #rig.server.workspace.Vehicles:GetChildren() == 0)
	noErrors(rig)
end)

-- Garage, saving and races ------------------------------------------------------------------------

-- Every tab has rows, buttons inside the screen and big enough for a finger, and no untranslated text
local function badTabs(rig: any, client: any, tabs: { string }): { string }
	local bad = {}
	for _, tab in tabs do
		openTab(rig, client, tab)
		local list = menuGui(client):FindFirstChild("List", true)
		if #list:GetChildren() == 0 then
			table.insert(bad, `{tab} is empty`)
		end
		for _, item in menuGui(client):GetDescendants() do
			if item:IsA("TextButton") and item.Name ~= "Back" and Services.visible(item) then
				local box = Services.box(item)
				if box.x < 0 or box.x + box.w > PHONE[1] - INSETS[1] - INSETS[3] or box.h < 34 or box.w < 34 then
					table.insert(bad, `{tab}/{item.Name} {f(box.x)} {f(box.w)}x{f(box.h)}`)
				end
			end
			if item:IsA("TextLabel") and string.find(item.Text, "^%l+%.[%l_%.]+$") then
				table.insert(bad, `{tab} shows the key {item.Text}`)
			end
		end
	end
	return bad
end

scenario("garage", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101, { fresh = true })
	check("a new player gets a car", ready(rig, client))
	rig:run(1)
	local car = rig:car(client)
	check(
		"the first car",
		car.model:GetAttribute("VehicleId") == "kobune_hiyori_1600",
		car.model:GetAttribute("VehicleId")
	)
	check("menu closed at first", not menuGui(client).Enabled)
	-- The menu takes the fingers away from the controls below.
	openTab(rig, client, "dealer")
	check("controls hidden while the menu is open", not Services.visible(button(client, "touch.gas")))
	check("seven cars for sale", #menuGui(client):FindFirstChild("List", true):GetChildren() == 7)
	local bad = badTabs(rig, client, { "races", "cars", "dealer", "parts", "workshop" })
	check("every tab: content, inside the screen, big enough for a finger", #bad == 0, table.concat(bad, "; "))

	-- Money for the test
	local remotes = client.peer.game.ReplicatedStorage.RedlineRemotes
	rig:leave(client)
	rig:run(2)
	check("saved on leaving", stored(rig, 101) ~= nil)
	seed(rig, 101, "kobune_hiyori_1600", 6_000_000)
	client = phone(rig, "phone", 101, { fresh = true })
	check("second visit", ready(rig, client))
	rig:run(1)
	openTab(rig, client, "parts")
	local before = rig:car(client).model
	local part = text(client, "part.weight_interior")
	if part == "part.weight_interior" then
		part = text(client, "part.weight_interior.name")
	end
	tapRow(rig, client, part, text(client, "menu.install"))
	rig:run(3)
	check("part installed: the car is built again", ready(rig, client) and rig:car(client).model ~= before)
	check(
		"and the driver has the same data",
		string.find(rig:car(client).model:GetAttribute("Setup"), "weight_interior", 1, true) ~= nil
	)
	openTab(rig, client, "dealer")
	tapRow(rig, client, "Tsurugane Yoiyami", text(client, "menu.buy"))
	check("buying asks first", rowButton(client, "Tsurugane Yoiyami", text(client, "menu.confirm")) ~= nil)
	tapRow(rig, client, "Tsurugane Yoiyami", text(client, "menu.confirm"))
	rig:run(0.5)
	check("bought", menuShows(client, text(client, "answer.buy")))
	openTab(rig, client, "cars")
	tapRow(rig, client, "Tsurugane Yoiyami", text(client, "menu.drive"))
	rig:run(3)
	check(
		"changed the car",
		ready(rig, client) and rig:car(client).model:GetAttribute("VehicleId") == CAR,
		rig:car(client).model:GetAttribute("VehicleId")
	)
	check("one car per player", #rig.server.workspace.Vehicles:GetChildren() == 1)
	closeMenu(rig, client)
	local gas = press(client, "touch.gas", 0.5, 0.05)
	rig:run(4)
	check("the other car drives", rig:car(client).speed > 8, f(rig:car(client).speed))
	openTab(rig, client, "cars")
	tapRow(rig, client, "Kobune Hiyori", text(client, "menu.drive"))
	rig:run(0.5)
	check("not while driving", menuShows(client, text(client, "refusal.stop_first")))
	release(client, gas)
	closeMenu(rig, client)
	-- Junk from a manipulated client
	remotes = client.peer.game.ReplicatedStorage.RedlineRemotes
	for _, junk in { -1, 1e300, "", "sell", {}, true } do
		remotes.Garage:FireServer(junk, junk, junk)
		remotes.Race:FireServer(junk, junk)
		rig:run(0.4)
	end
	rig:run(1)
	rig:leave(client)
	rig:run(2)
	local document = stored(rig, 101)
	local count = 0
	for _, owned in document.data.cars do
		count += 1
	end
	check("both cars are stored, the lock is released", count == 2 and document.lock == nil)
	noErrors(rig)
end)

scenario("race", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(8) -- the server measures the car
	openTab(rig, client, "races")
	tapRow(rig, client, text(client, "event.quarter_mile"), text(client, "menu.enter"))
	rig:run(0.5)
	check(
		"waiting list",
		menuRow(client, text(client, "event.quarter_mile")) ~= nil
			and rowButton(client, text(client, "event.quarter_mile"), text(client, "menu.leave")) ~= nil
	)
	rig:run(8.3)
	check("the menu closes for the start", not menuGui(client).Enabled)
	rig:run(0.5)
	check("held on the grid", rig:car(client, rig.server).root.Anchored)
	local gate = client.peer.workspace:FindFirstChild("RaceGate")
	check("the next gate is marked", gate ~= nil and gate:GetChildren()[1].Transparency < 1)
	local gas = press(client, "touch.gas", 0.5, 0.05)
	rig:run(3.6)
	check("green", not rig:car(client, rig.server).root.Anchored)
	local result = nil
	rig:run(30, function()
		for _, item in labels(client) do
			if string.find(item.Text, "¥", 1, true) and Services.visible(item) then
				result = item.Text
			end
		end
		return result ~= nil
	end)
	check("result with time and prize", result ~= nil, result)
	release(client, gas)
	rig:run(1)
	check("no correction by the server", #serverLog(rig, "[movement]") == 0, serverLog(rig, "[movement]")[1])
	rig:leave(client)
	rig:run(2)
	local data = stored(rig, 101).data
	check("the prize is saved", data.money > 1_000_000, data.money)
	noErrors(rig)
end)

scenario("saving", function(place)
	-- No access to the data store: everybody can still drive, and is told about it.
	local rig = start(place)
	rig.server.config.store = "refused"
	local client = phone(rig, "phone", 101, { fresh = true })
	rig:run(60, function()
		return hudGui(client) ~= nil
	end)
	check("drives without the data store", ready(rig, client), `after {f(rig.clock.t)} s`)
	rig:run(1)
	check("says that nothing is saved", showsText(client, text(client, "state.temporary")))
	-- The stored profile takes over as soon as it can be read.
	seed(rig, 101, CAR, 777)
	rig.server.config.store = "ok"
	rig:run(150, function()
		local car = rig:car(client)
		return car ~= nil and car.model:GetAttribute("VehicleId") == CAR
	end)
	rig:run(3)
	check(
		"the stored car replaces the temporary one",
		ready(rig, client) and rig:car(client).model:GetAttribute("VehicleId") == CAR
	)
	-- Another server takes the profile: this one must not go on.
	local entry = rig.server.stores.PlayerProfiles.user_101
	entry.value.lock = { session = "other", time = 1_700_000_000 + math.floor(rig.clock.t) }
	rig:run(150, function()
		return rig.server.kicked ~= nil
	end)
	check(
		"another server owns the profile: the player leaves",
		rig.server.kicked ~= nil,
		(rig.server.kicked or {})[101]
	)
	check("without writing", entry.value.lock.session == "other")
end)

scenario("shutdown", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(1)
	local took = rig:close()
	check("saved before the server closes", took < 5 and stored(rig, 101).lock == nil, `{f(took)} s`)
	noErrors(rig)
end)

-- Attacks and unlucky moments, found by the security review ------------------------------------------

local function remotesOf(client: any): any
	return client.peer.game.ReplicatedStorage.RedlineRemotes
end
-- What a manipulated client can do: put its own car anywhere.
local function jump(rig: any, client: any, p: any)
	local car = rig:car(client)
	local frame = rig.place.G.CFrame.new(p.x / 0.28, p.y / 0.28, p.z / 0.28) * car.root.CFrame.Rotation
	client.peer.physics:pose(client.peer.physics:assembly(car.root._i), frame)
end
local function raceLog(client: any): any
	local log = {}
	remotesOf(client).Race.OnClientEvent:Connect(function(message)
		log[message.phase] = message
	end)
	return log
end
local function eventGates(client: any, id: string): any
	local peer = client.peer
	local world = worldOf(client)
	for _, event in peer:require(peer.game, "@game/ReplicatedStorage/Redline/race/Events").list(world) do
		if event.id == id then
			return event.course.gates
		end
	end
	error(id)
end
local function toGrid(rig: any, client: any, id: string): any
	ready(rig, client)
	rig:run(1)
	local log = raceLog(client)
	remotesOf(client).Race:FireServer("enter", id)
	rig:run(20, function()
		return log.grid ~= nil
	end)
	rig:run(4.1)
	return log
end

scenario("forged races", function(place)
	-- Jumps through the gates in the second after a reset
	for _, id in { "quarter_mile", "oval_lap" } do
		local rig = start(place)
		local client = phone(rig, "phone", 101)
		local log = toGrid(rig, client, id)
		local home, gates = rig:car(client).p, eventGates(client, id)
		local function through(list: any)
			remotesOf(client).RequestReset:FireServer("upright")
			rig:run(0.2)
			for _, gate in list do
				for _, side in { -1, 1 } do
					jump(rig, client, gate.center + gate.forward * side + vector.create(0, 0.5, 0))
					rig:run(1 / 30)
				end
			end
			jump(rig, client, home)
			rig:run(0.1)
		end
		through({ gates[1] })
		if id == "oval_lap" then
			rig:run(22)
			through({ table.unpack(gates, 2, 9) })
			rig:run(22)
			local rest = { table.unpack(gates, 10, 16) }
			table.insert(rest, gates[1])
			through(rest)
		else
			rig:run(12)
			through({ table.unpack(gates, 2) })
		end
		rig:run(3)
		check(
			`{id}: jumps after a reset pass no gate`,
			not (log.racing and log.racing.time) and (log.result == nil or log.result.reward == 0),
			log.result and log.result.status
		)
	end
	-- One jump over all gates and back within two frames, at different moments between two checks of the server
	local wins = 0
	for phase = 0, 5 do
		local rig = start(place)
		local client = phone(rig, "phone", 101)
		local log = toGrid(rig, client, "quarter_mile")
		local home = rig:car(client).p
		rig:run(14 + phase / 60)
		jump(rig, client, home - vector.create(0, 0, 408))
		rig:run(2 / 60)
		jump(rig, client, home - vector.create(0, 0, 6))
		rig:run(2)
		if log.result and log.result.reward > 0 then
			wins += 1
		end
	end
	check("a jump there and back wins nothing", wins == 0, `{wins} of 6`)
	-- Top speed from the first moment on
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	local log = toGrid(rig, client, "quarter_mile")
	local home, t, d = rig:car(client).p, 0, 0
	rig:run(8, function()
		t += 1 / 60
		d += (if t < 1 then 13 else 80) / 60
		jump(rig, client, home - vector.create(0, 0, d))
		client.peer.physics:assembly(rig:car(client).root._i).motion.lin = vector.create(0, 0, -80 / 0.28)
		return d > 412
	end)
	rig:run(2)
	check(
		"no top speed from the start",
		not (log.result and log.result.reward > 0) and #serverLog(rig, "[movement]") > 0
	)
end)

scenario("reset before a gate", function(place)
	for _, before in { 0.3, 2 } do
		local rig = start(place)
		seed(rig, 101, "veltrani_falcetta", 1_000_000)
		local client = rig:join("phone", 101, { locale = "en-us", input = "Touch", viewport = PHONE, insets = INSETS })
		local log = toGrid(rig, client, "quarter_mile")
		-- creeps from the grid, 3.5 m before the line, and stops
		local home, driven = rig:car(client).p, 0
		rig:run(4, function()
			driven = math.min(3.5 - before, driven + 1 / 60)
			jump(rig, client, home - vector.create(0, 0, driven))
			client.peer.physics:assembly(rig:car(client).root._i).motion.lin = vector.zero
			return false
		end)
		press(client, "touch.gas", 0.5, 0.05)
		remotesOf(client).RequestReset:FireServer("upright")
		rig:run(40, function()
			return log.result ~= nil
		end)
		check(
			`reset {before} m before the line: the line counts`,
			log.result ~= nil and log.result.reward > 0,
			log.result and log.result.status
		)
		noErrors(rig)
	end
end)

-- A whole lap at a speed the car cannot reach, but below what drag alone would allow
scenario("too fast on the oval", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	local log = toGrid(rig, client, "oval_lap")
	local peer = client.peer
	local Track = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/Track")
	local track = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/ProvingGroundLayout").generate().track
	local s, u = Track.locate(track, rig:car(client).p)
	local v = 0
	rig:run(100, function(t)
		v = math.min(86, v + (if t < 14 then 5 else 12) / 60)
		s += v / 60
		local up = Track.normal(track, s, u)
		local right = vector.normalize(vector.cross(Track.forward((Track.state(track, s))), up))
		local body = peer.physics:assembly(rig:car(client).root._i)
		local p = Track.point(track, s, u) + up * 0.47
		peer.physics:pose(body, rig.place.G.CFrame.fromMatrix(p / 0.28, right, up))
		body.motion.lin, body.motion.ang = vector.cross(up, right) * v / 0.28, vector.zero
		return log.result ~= nil
	end)
	check("no prize", log.result ~= nil and log.result.reward == 0, log.result and log.result.status)
end)

scenario("prize when leaving", function(place)
	for _, how in { "leave", "shutdown" } do
		local rig = start(place)
		local a, b = phone(rig, "a", 101), phone(rig, "b", 102)
		ready(rig, b)
		remotesOf(b).Race:FireServer("enter", "quarter_mile")
		local log = toGrid(rig, a, "quarter_mile")
		press(a, "touch.gas", 0.5, 0.05)
		-- The other one gets over the start line and dawdles, otherwise the race ends with the first
		local gas: any = press(b, "touch.gas", 0.5, 0.5)
		rig:run(30, function(t)
			if gas and t > 3 then
				release(b, gas)
				gas = nil
			end
			return log.racing ~= nil and log.racing.status == "finished"
		end)
		check(
			`{how}: finished before the race is over`,
			log.racing ~= nil and log.racing.status == "finished" and log.result == nil
		)
		if how == "leave" then
			rig:leave(a)
			rig:run(2)
		else
			rig:close()
		end
		local data = stored(rig, 101).data
		local _, owned = next(data.cars)
		check(
			`{how}: prize and race are stored`,
			data.money > 1_000_000 and owned.record.data.races == 1,
			`{data.money}, {owned.record.data.races} races`
		)
		noErrors(rig)
	end
end)

scenario("crash and run", function(place)
	for _, how in { "stay", "leave", "select" } do
		local rig = start(place)
		local client = phone(rig, "phone", 101)
		local function load(path: string): any
			return rig.server:require(rig.server.game, `@game/ReplicatedStorage/Redline/profile/{path}`)
		end
		seed(rig, 101, CAR, 1_000_000, function(profile)
			assert(load("Profile").buyCar(profile, "kobune_hiyori_1600", 2, 1_600_000_000, 0))
		end)
		ready(rig, client)
		goTo(rig, client, "crash_lane")
		local gas, fastest = press(client, "touch.gas", 0.5, 0.1), 0
		rig:run(25, function()
			local speed = rig:car(client).speed
			if speed * 3.6 > 50 and gas then
				release(client, gas)
				gas = nil
			end
			fastest = math.max(fastest, speed)
			return speed < fastest - 5
		end)
		if how == "select" then
			rig:run(1.5, function()
				remotesOf(client).Garage:FireServer("select", "car2")
				rig:run(0.06)
				local car = rig:car(client, rig.server)
				return car == nil or car.model:GetAttribute("VehicleId") ~= CAR
			end)
		elseif how == "leave" then
			rig:run(0.05)
		end
		if how ~= "leave" then
			rig:run(2)
		end
		rig:leave(client)
		rig:run(2)
		local profile = assert(load("Profile").unpack(stored(rig, 101)))
		local bill = load("Workshop").repairQuote(profile.cars.car1).total
		check(`{how}: the crash has to be paid`, bill > 600_000, bill)
	end
end)

scenario("rating queue", function(place)
	local rig = start(place)
	local a = phone(rig, "a", 101)
	ready(rig, a)
	seed(rig, 102, CAR, 1_000_000, function(profile)
		local workshop = rig.server:require(rig.server.game, "@game/ReplicatedStorage/Redline/profile/Workshop")
		assert(workshop.installPart(profile, "car1", "weight_interior", 1_600_000_000) == nil)
	end)
	local parts = { "brake_pads_sport", "window_tint", "underglow_led", "livery_team" }
	for _, action in { "install", "remove", "install" } do
		for _, part in parts do
			remotesOf(a).Garage:FireServer(action, "car1", part)
			rig:run(0.5)
		end
	end
	local b = rig:join("b", 102, { locale = "en-us", input = "Touch", viewport = PHONE, insets = INSETS })
	ready(rig, b)
	local rated = nil
	remotesOf(b).Garage.OnClientEvent:Connect(function(update)
		rated = rated or update.rating
	end)
	remotesOf(b).Garage:FireServer("view")
	local waited = rig:run(60, function()
		return rated ~= nil
	end)
	check("somebody else's tuning does not hold up the queue", waited < 8, `{f(waited)} s`)
	noErrors(rig)
end)

-- The first district --------------------------------------------------------------------------------

local function noCorrection(rig: any)
	local lines = serverLog(rig, "[movement]")
	check("no correction by the server", #lines == 0, table.concat(lines, "; "))
end

scenario("district", function(place)
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	check("the car is ready", ready(rig, client))
	local world = worldOf(client)
	check("the client knows the world", world.id == "district")
	rig:run(1)
	local bad = {}
	for i = 1, #world.stations do
		local station = world.stations[i % #world.stations + 1]
		tap(rig, client, "touch.station")
		rig:run(2.2)
		local car = rig:car(client)
		local off = vector.magnitude((car.p - station.position) * vector.create(1, 0, 1))
		local height = car.p.y - station.position.y
		if off > 0.5 or math.abs(height - 0.47) > 0.15 or vector.magnitude(car.v) > 0.1 then
			table.insert(bad, `{station.id}: {f(off)} m off, {f(height)} m high, {f(vector.magnitude(car.v))} m/s`)
		end
	end
	check(`TEST visits all {#world.stations} places and the car rests there`, #bad == 0, table.concat(bad, "; "))
	rig:run(60, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	local written = serverLog(rig, "terrain:")
	check("the terrain is complete", #written == 1, written[1])
	noCorrection(rig)
	noErrors(rig)
end)

scenario("district plants", function(place)
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	-- A telephone with a gamepad is still a telephone.
	local other = phone(rig, "refused", 102, { mesh = "refused", input = "Gamepad", touch = true })
	check("the car is ready", ready(rig, client) and ready(rig, other))
	-- Everything of the folder, by kind
	local function plants(who: any): (number, { [string]: number }, { any })
		local folder = who.peer.workspace:FindFirstChild("Plants")
		local kinds, trunks, total = {}, {}, 0
		for _, part in if folder then folder:GetChildren() else {} do
			total += 1
			kinds[part.Name] = (kinds[part.Name] or 0) + 1
			if part.CanCollide then
				table.insert(trunks, part)
			end
		end
		return total, kinds, trunks
	end
	-- Until nothing is added any more
	local function settle(who: any): number
		local last, calm = -1, 0
		rig:run(60, function()
			local now = plants(who)
			calm = if now == last then calm + 1 else 0
			last = now
			return calm > 40 and now > 0
		end)
		return last
	end
	goTo(rig, client, "summit")
	goTo(rig, other, "summit")
	rig:run(3)
	local total = settle(client)
	local _, kinds, trunks = plants(client)
	local names, foreign = {}, {}
	for name, n in kinds do
		table.insert(names, `{name} {n}`)
	end
	table.sort(names)
	check("plants stand around the car", total > 500 and total < 4000, `{total}: {table.concat(names, ", ")}`)
	local bad = {}
	for _, part in trunks do
		if part:GetAttribute("DamageMaterial") ~= "tree" or not part.Anchored then
			table.insert(bad, part.Name)
		end
	end
	for _, part in client.peer.workspace.Plants:GetChildren() do
		if
			not part.CanCollide
			and (part.CanQuery or part.CanTouch or not part.Anchored or part.ClassName ~= "MeshPart")
		then
			table.insert(foreign, part.Name)
		end
	end
	check("only trunks are solid, all of them are trees for the damage model", #trunks > 20 and #bad == 0, #trunks)
	check("leaves let everything through", #foreign == 0, foreign[1])
	check("meshes are freed", client.peer.meshes == 0, client.peer.meshes)

	-- The data as this device got them
	local function load(path: string): any
		return client.peer:require(client.peer.game, `@game/ReplicatedStorage/Redline/{path}`)
	end
	local Vegetation, Species = load("world/vegetation/Vegetation"), load("world/vegetation/Species")
	local Convert, MeshCodec, Shapes = load("roblox/Convert"), load("roblox/MeshCodec"), load("world/vegetation/Shapes")
	local pieces, sent = {}, client.peer.game.ReplicatedStorage.Vegetation
	for i = 1, sent:GetAttribute("Count") do
		pieces[i] = sent:FindFirstChild(tostring(i)).Value
	end
	local planting = Vegetation.read(MeshCodec.base64(table.concat(pieces)))
	local range = Vegetation.TIERS.low
	-- What this device has to build, worked out from the camera
	local function expected(who: any): { { at: vector, must: boolean, found: number } }
		local camera = Convert.meters(who.peer.camera.CFrame.Position)
		local all: { { at: vector, must: boolean, found: number } } = {}
		for index in planting.cells do
			local x = planting.x0 + (index % planting.columns + 0.5) * Vegetation.CELL
			local z = planting.z0 + (index // planting.columns + 0.5) * Vegetation.CELL
			local dx = math.max(math.abs(x - camera.x) - Vegetation.CELL / 2, 0)
			local dz = math.max(math.abs(z - camera.z) - Vegetation.CELL / 2, 0)
			local away = math.sqrt(dx * dx + dz * dz)
			if away < range.forest + 20 then
				for _, plant in Vegetation.decode(planting, index).forest do
					local limit = if plant.edge then range.forest else range.ground
					if not plant.served and away < limit + 10 then
						for _, trunk in Vegetation.trunks(plant) do
							table.insert(all, { at = trunk.position, must = away < limit, found = 0 })
						end
					end
				end
			end
		end
		return all
	end
	local wanted = expected(client)
	local strange, twice, missing, needed = 0, 0, 0, 0
	for _, part in trunks do
		local at = Convert.meters(part.Position)
		local known = false
		for _, want in wanted do
			if vector.magnitude(want.at - at) < 0.05 then
				want.found += 1
				known = true
			end
		end
		strange += if known then 0 else 1
	end
	for _, want in wanted do
		needed += if want.must then 1 else 0
		missing += if want.must and want.found == 0 then 1 else 0
		twice += if want.found > 1 then 1 else 0
	end
	check(
		"trunks of the device: each at its place, none twice, none missing, none of the server's",
		strange == 0 and twice == 0 and missing == 0 and needed > 20,
		`{needed} wanted; {strange} strange, {twice} twice, {missing} missing`
	)
	local function squareDistance(at: vector, camera: vector): number
		local cell = Vegetation.CELL
		local dx = math.abs(((at.x - planting.x0) // cell + 0.5) * cell + planting.x0 - camera.x) - cell / 2
		local dz = math.abs(((at.z - planting.z0) // cell + 0.5) * cell + planting.z0 - camera.z) - cell / 2
		return math.sqrt(math.max(dx, 0) ^ 2 + math.max(dz, 0) ^ 2)
	end
	-- Trunks of the server that are solid but invisible although crowns belong there at this distance
	local served = {}
	for _, part in client.peer.workspace:FindFirstChild(load("network/Protocol").WORLD_FOLDER).Detail:GetChildren() do
		if part:GetAttribute("DamageMaterial") == "tree" then
			local limit = if part.Name == "bark_lone" then range.lone else range.forest
			table.insert(served, { part = part, at = Convert.meters(part.Position), limit = limit })
		end
	end
	local function traps(): (number, number)
		local camera, count, near = Convert.meters(client.peer.camera.CFrame.Position), 0, 0
		for _, item in served do
			local d = item.at - camera
			if d.x * d.x + d.z * d.z < 350 * 350 and squareDistance(item.at, camera) < item.limit then
				near += 1
				count += if item.part.CanCollide and item.part.Transparency > 0 then 1 else 0
			end
		end
		return count, near
	end
	-- A trunk of the server is solid at any distance, but beyond one more square than the crowns it is not seen.
	local function barks(who: any): (number, number, number)
		local crowns: { [string]: { vector } } = {}
		local function bin(p: vector, i: number, j: number): string
			return `{p.x // 8 + i} {p.z // 8 + j}`
		end
		for _, part in who.peer.workspace.Plants:GetChildren() do
			if not part.CanCollide and string.sub(part.Name, 1, 4) ~= "far_" then
				local p = Convert.meters(part.Position)
				crowns[bin(p, 0, 0)] = crowns[bin(p, 0, 0)] or {}
				table.insert(crowns[bin(p, 0, 0)], p)
			end
		end
		local shown, hidden, bald = 0, 0, 0
		local world = who.peer.workspace:FindFirstChild(load("network/Protocol").WORLD_FOLDER)
		for _, part in world.Detail:GetChildren() do
			if part:GetAttribute("DamageMaterial") ~= "tree" then
				continue
			end
			if part.Transparency >= 1 then
				hidden += if part.CanCollide then 1 else -1e6
				continue
			end
			shown += 1
			local p, near = Convert.meters(part.Position), false
			for i = -1, 1 do
				for j = -1, 1 do
					for _, q in crowns[bin(p, i, j)] or {} do
						near = near or (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 < 9
					end
				end
			end
			local limit = if part.Name == "bark_lone" then range.lone else range.forest
			local away = squareDistance(p, Convert.meters(who.peer.camera.CFrame.Position))
			bald += if near or (away >= limit and away < limit + Vegetation.CELL + 16) then 0 else 1
		end
		return shown, hidden, bald
	end
	local shown, hidden, bald = barks(client)
	check(
		"no trunk without a crown but at the limit, the hidden ones stay solid",
		shown > 20 and hidden > 20 and bald == 0,
		`{shown} seen, {hidden} hidden, {bald} bald`
	)
	-- Touch means the small tier: no tree farther than that of a square
	local function farthest(who: any): number
		local camera, most = Convert.meters(who.peer.camera.CFrame.Position), 0
		for _, part in who.peer.workspace.Plants:GetChildren() do
			if string.sub(part.Name, 1, 5) == "cedar" then
				local d = Convert.meters(part.Position) - camera
				most = math.max(most, math.sqrt(d.x * d.x + d.z * d.z))
			end
		end
		return most
	end
	local View = load("roblox/VegetationView")
	local reach = range.forest + 10 + Vegetation.CELL * 1.5

	settle(other)
	local touchMost, padMost = farthest(client), farthest(other)
	check(
		"telephones get the small tier, also with a gamepad; a mouse gets the large one",
		touchMost > 60 and touchMost < reach and padMost > 60 and padMost < reach and View.tier(true, true) == "high",
		`{touchMost // 1} m, {padMost // 1} m`
	)
	local warned = 0
	for _, entry in other.peer.log do
		warned += if string.find(entry.text, "PLACEHOLDER crowns", 1, true) then 1 else 0
	end
	local rest, balls, solid = plants(other)
	check(
		"without meshes: balls for crowns, one warning",
		warned == 1 and rest > 300,
		`{rest} parts, {warned} warnings`
	)
	check("without meshes: no small plants", not balls.grass and not balls.sasa and (balls.cedar or balls.broad) ~= nil)
	-- The other car stands a few metres away.
	check("without meshes: trunks as before", #solid > #trunks / 2, `{#solid} and {#trunks}`)

	-- Somewhere else and back: the same picture, nothing left behind
	goTo(rig, client, "garage")
	rig:run(3)
	local town = settle(client)
	check("fewer plants in the valley", town < total, town)
	-- The clock of the device moves 0.1 ms with every look: at most 15 looks fit into 1.5 ms, 30 while something close
	-- is missing.
	client.peer.config.slow = 1e-4
	local before, most, higher, normal = plants(client), 0, 0, 0
	client.peer.game.ReplicatedStorage.RedlineRemotes.RequestReset:FireServer("station", stationIndex(client, "summit"))
	rig:run(4, function()
		local now = plants(client)
		most = math.max(most, now - before)
		higher += if now - before > 17 then 1 else 0
		normal += if now - before > 10 and now - before <= 17 then 1 else 0
		before = now
		return false
	end)
	client.peer.config.slow = nil
	check(
		"building keeps to its time per frame",
		most > 17 and most <= 32 and higher < 30 and normal >= 15,
		`{most} parts in one frame, {higher} frames with more than 17, {normal} with 11 to 17`
	)
	rig:run(1)
	local again = settle(client)
	check("the same plants after coming back", math.abs(again - total) <= total * 0.06, `{total}, then {again}`)

	-- A mistake in the middle of a square: nothing half built stays
	goTo(rig, client, "garage")
	settle(client)
	local cedar = Shapes.MESHES.cedar
	Shapes.MESHES.cedar = nil
	goTo(rig, client, "summit")
	rig:run(3)
	settle(client)
	local _, broken = plants(client)
	-- Squares with a cedar of the first mesh cannot be built: nothing of the forest may stand in them.
	local halves = 0
	for _, part in client.peer.workspace.Plants:GetChildren() do
		if part.Name == "cedar_b" then
			local at = Convert.meters(part.Position)
			local u, w = (at.x - planting.x0) / Vegetation.CELL, (at.z - planting.z0) / Vegetation.CELL
			local inside = math.min(u % 1, 1 - u % 1, w % 1, 1 - w % 1) * Vegetation.CELL > 0.6
			local cell = Vegetation.decode(planting, w // 1 * planting.columns + u // 1)
			for _, plant in if inside then cell.forest else {} do
				if Species.meshOf(Species.KINDS[plant.species], plant.byte) == "cedar" then
					halves += 1
					break
				end
			end
		end
	end
	local invisible, around = traps()
	check("after an error no solid trunk is invisible", around > 20 and invisible == 0, `{invisible} of {around}`)
	local complaints = 0
	for _, entry in client.peer.log do
		complaints += if string.find(entry.text, "[plants]", 1, true) then entry.count or 1 else 0
	end
	check(
		"an error while building leaves no parts and is not repeated every frame",
		halves == 0 and (broken.far_cedar or 0) > 100 and complaints > 0 and complaints < 60,
		`{halves} trees in broken squares, {complaints} complaints`
	)
	for i = #client.peer.log, 1, -1 do -- expected, everything else is still an error below
		if string.find(client.peer.log[i].text, "index nil with 'low'", 1, true) then
			table.remove(client.peer.log, i)
		end
	end
	Shapes.MESHES.cedar = cedar
	goTo(rig, client, "garage")
	settle(client)
	goTo(rig, client, "summit")
	rig:run(3)
	local healed = settle(client)
	check("the forest is complete after the next visit", math.abs(healed - total) <= total * 0.06, healed)

	-- A trunk that arrives beside the camera is seen at once.
	local arriving = nil
	for _, item in served do
		if squareDistance(item.at, Convert.meters(client.peer.camera.CFrame.Position)) < 30 then
			arriving = item.part
		end
	end
	local home = arriving.Parent
	arriving.Parent = nil
	arriving.Transparency = 0.5
	arriving.Parent = home
	rig:run(0.1)
	check("a trunk that streams in beside the car is visible", arriving.Transparency == 0, arriving.Transparency)

	-- Down the pass at 60 m/s on a device that needs 0.2 ms for every part. The car is carried there, the server objects.
	noCorrection(rig)
	local peer, G = client.peer, rig.place.G
	local pass = worldOf(client).network.roadById.pass
	local roadAt = load("world/roads/RoadSurface").at
	local car = rig:car(client)
	for _, part in car.model:GetChildren() do
		if part:IsA("BasePart") then
			part.CanCollide = false
		end
	end
	local assembly = peer.physics:assembly(car.root._i)
	peer.config.slow = 2e-4
	local worst, looks, passed = 0, 0, {}
	for frame = 1, 1200 do
		local s = 600 + frame
		local p, q = roadAt(pass.surface, s, 0), roadAt(pass.surface, s + 1, 0)
		local here = (p + vector.create(0, 0.5, 0)) / 0.28
		local ahead = vector.normalize(q - p)
		peer.physics:pose(assembly, G.CFrame.lookAt(here, here + ahead))
		assembly.motion.lin, assembly.motion.ang = ahead * 60 / 0.28, vector.zero
		rig:run(1 / 60)
		if frame % 6 == 0 then
			local count, near = traps()
			worst = math.max(worst, count)
			looks += near
			local camera = Convert.meters(peer.camera.CFrame.Position)
			passed[camera.x // 100 * 1000 + camera.z // 100] = true
		end
	end
	peer.config.slow = nil
	local places = 0
	for _ in passed do
		places += 1
	end
	check(
		"60 m/s on a slow device: no solid trunk is invisible",
		worst == 0 and looks > 5000 and places > 5,
		`{worst} at worst, {looks} looks, {places} places`
	)

	-- The server's trunks
	local ofServer, persistent = 0, 0
	for _, part in rig.server.workspace:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute("DamageMaterial") == "tree" then
			ofServer += 1
			persistent += if part.Parent.ClassName == "Model" then 1 else 0
		end
	end
	check(
		"trunks beside the roads are parts of the server and stream",
		ofServer > 3000 and persistent == 0,
		`{ofServer}, {persistent} persistent`
	)
	noErrors(rig)
end)

scenario("district drive", function(place)
	-- A thumb on the steering strip follows the town circuit, no assistance beyond that of the game. It does not look out for
	-- traffic, so the streets are empty but for the opponents.
	local rig = start(place, "district", nil, function(server)
		server.workspace:SetAttribute("Traffic", false)
	end)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	local peer, world = client.peer, worldOf(client)
	local Routes = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/roads/Routes")
	local plans = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/roads/FirstDistrict").routes
	local route
	for _, plan in plans do
		if plan.id == "town_circuit" then
			route = Routes.build(world.network, plan)
		end
	end
	local path = Routes.path(world.network, route, 1)
	local log = toGrid(rig, client, "town_circuit")
	check("the race is on", log.grid ~= nil)
	local flat = vector.create(1, 0, 1)
	local at, nearest = 1, math.huge
	for i, p in path do
		local d = vector.magnitude((p - rig:car(client).p) * flat)
		if d < nearest then
			at, nearest = i, d
		end
	end
	check("the grid is on the route", nearest < 6, `{f(nearest)} m from it`)
	local strip = press(client, nil, 0.5, 0.5)
	local pedal, pressed = nil, nil
	local widest, lowest, highest = 0, math.huge, -math.huge
	-- An opponent in his way can stop him with a blow, which lifts the car for a moment
	local before, struck, hop = 0, 0, 0
	local took = rig:run(260, function()
		local car = rig:car(client)
		struck = if before - car.speed > 1 then 120 else math.max(struck - 1, 0)
		before = car.speed
		while true do
			local after = path[at % #path + 1]
			if vector.magnitude((after - car.p) * flat) > vector.magnitude((path[at] - car.p) * flat) then
				break
			end
			at = at % #path + 1
		end
		widest = math.max(widest, vector.magnitude((path[at] - car.p) * flat))
		lowest = math.min(lowest, car.p.y - path[at].y)
		if struck > 0 then
			hop = math.max(hop, car.p.y - path[at].y)
		else
			highest = math.max(highest, car.p.y - path[at].y)
		end
		local function ahead(distance: number): vector
			return path[(at + math.round(distance) - 1) % #path + 1]
		end
		local aim = (ahead(5 + car.speed * 0.6) - car.p) * flat
		local side = vector.dot(aim, car.right) / math.max(vector.dot(aim, aim), 1)
		-- What the strip makes of the thumb, backwards: dead zone 0.03, exponent 1.4
		local steer = math.clamp(side * 2 * 2.6 / 0.55, -1, 1)
		local thumb = math.sign(steer) * (0.03 + 0.94 * math.abs(steer) ^ (1 / 1.4))
		local x, y = point(client, nil, 0.5 + 0.42 * thumb, 0.5)
		Services.touch(peer, "Change", x, y, strip)
		-- Slows down for the sharpest bend within braking distance
		local limit = 16
		for d = 4, 44, 4 do
			local a, b = (ahead(d) - ahead(d - 4)) * flat, (ahead(d + 4) - ahead(d)) * flat
			local turn = vector.angle(a, b) / 4
			limit = math.min(limit, math.sqrt(3.5 / math.max(turn, 1e-3) + 2 * 3 * math.max(d - 6, 0)))
		end
		local wanted = if car.speed > limit then "touch.brake" else "touch.gas"
		if wanted ~= pressed then
			if pedal then
				release(client, pedal)
			end
			pedal, pressed = press(client, wanted, 0.5, 0.5), wanted
		end
		return log.result ~= nil
	end)
	check(
		"finishes the town circuit",
		log.result ~= nil and log.result.status == "finished",
		log.result and `{f(log.result.time or 0)} s, place {log.result.place}, ¥{log.result.reward}`
			or `after {f(took)} s at {tostring(rig:car(client).p)}, gate {log.racing and log.racing.gate}`
	)
	check("stays on the road", widest < 8, `up to {f(widest)} m from the lane`)
	check(
		"stays on the ground",
		lowest > 0.2 and highest < 0.9 and hop < 1.1,
		`{f(lowest)} to {f(highest)} m above the road, {f(math.max(hop, 0))} m after a blow`
	)
	noCorrection(rig)
	noErrors(rig)
end)

scenario("district garage", function(place)
	-- The first thing every player does: out of the garage lot and down the street
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	local world, peer = worldOf(client), client.peer
	local net = world.network
	local network = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/roads/RoadNetwork")
	local node
	for _, lot in net.plan.lots do
		if lot.id == net.plan.spawn.lot then
			node = net.nodeById[lot.node]
		end
	end
	local way = { node.position }
	for _, lane in net.lanes do
		local edge = net.edges[lane.edge]
		if (if lane.direction > 0 then edge.from else edge.to) == node.index and #way == 1 then
			local length = network.laneLength(net, lane)
			for _, distance in { 5, 15, 30, 45 } do
				table.insert(way, (network.lanePoint(net, lane, math.min(distance, length - 2))))
			end
		end
	end
	check("a lane leaves the lot", #way == 5, #way)
	local strip, flat = press(client, nil, 0.5, 0.5), vector.create(1, 0, 1)
	local gas = press(client, "touch.gas", 0.5, 0.6)
	local pressed, at = true, 1
	local took = rig:run(60, function()
		local car = rig:car(client)
		local aim = (way[at] - car.p) * flat
		if vector.magnitude(aim) < 5 then
			at += 1
			if at > #way then
				return true
			end
			aim = (way[at] - car.p) * flat
		end
		local side = vector.dot(aim, car.right) / math.max(vector.magnitude(aim), 1)
		if vector.dot(aim, car.ahead) < 0 then
			side = if side < 0 then -1 else 1
		end
		local x, y = point(client, nil, 0.5 + 0.42 * math.clamp(side * 2.5, -1, 1), 0.5)
		Services.touch(peer, "Change", x, y, strip)
		if (car.speed < 5) ~= pressed then
			pressed = not pressed
			if pressed then
				gas = press(client, "touch.gas", 0.5, 0.6)
			else
				release(client, gas)
			end
		end
		return false
	end)
	check("the car gets from the garage to the street", at > #way, `point {at} of {#way} after {f(took)} s`)
	noCorrection(rig)
	noErrors(rig)
end)

scenario("district kerb", function(place)
	-- From the lane of a town street over the kerb onto the sidewalk
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	goTo(rig, client, "station_square")
	local from = rig:car(client)
	local gas = press(client, "touch.gas", 0.5, 0.5)
	rig:run(20, function()
		return rig:car(client).speed > 8
	end)
	release(client, gas)
	local strip = press(client, nil, 0.5 - 0.42 * 0.5, 0.5) -- traffic keeps left, the kerb is on the left
	local highest = 0
	local world = worldOf(client)
	local surface = client.peer:require(client.peer.game, "@game/ReplicatedStorage/Redline/world/roads/RoadSurface")
	local hint = surface.newHint()
	local off = false
	rig:run(3, function()
		local p = rig:car(client).p
		highest = math.max(highest, p.y - from.p.y)
		off = off or not surface.sample(world.network.field, p.x, p.y + 1, p.z, hint)
		return off
	end)
	release(client, strip)
	rig:run(1)
	check("the car reaches the sidewalk", off, `{f(vector.magnitude(rig:car(client).p - from.p))} m from the start`)
	check("the kerb does not launch it", highest < 1, `{f(highest)} m`)
	check("it stands on its wheels", rig:car(client).up.y > 0.9)
	noCorrection(rig)
	noErrors(rig)
end)

-- Installs a listener before the scripts of a client start: what the game itself hands to the physics of its car.
local function weatherSpy(): (any, (any) -> ())
	local seen: any = {}
	return seen,
		function(peer)
			local module = peer.game.ReplicatedStorage.Redline.world.Weather
			local real = peer:require(peer.game, module)
			local copy = table.clone(real)
			copy.apply = function(state, exposure, standing, env)
				real.apply(state, exposure, standing, env)
				seen.state, seen.exposure, seen.env = state, exposure, env
			end
			peer.modules[module] = { copy }
		end
end

-- Rain on the road: the look of the ground under the car against the film that its tires feel.
local function wetRoad(place: any)
	local rig = start(place, "district", function(state)
		return state.rain > 8 and state.waterDepth > 0.3 and state.waterDepth < 0.5 and state.rainEnds > 200
	end)
	local seen, install = weatherSpy()
	local client = phone(rig, "phone", 101, { meshes = install })
	check("wet road: ready", ready(rig, client))
	goTo(rig, client, "bypass")
	local peer = client.peer
	local source = peer.localPlayer.PlayerScripts.RedlineClient.weather.Look
	local look = peer:require(source, source)

	local params = rig.place.G.RaycastParams.new()
	params.FilterType = rig.place.G.Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { peer.workspace.ProvingGround }
	local function below(): any
		local hit = peer.workspace:Raycast(rig:car(client).root.Position, vector.create(0, -10, 0), params)
		return if hit then hit.Instance else nil
	end
	-- The server never paints: its copy is the road as built.
	local function built(part: any): any
		for _, item in rig.server.workspace.ProvingGround:GetDescendants() do
			if item:IsA("BasePart") and item.Name == part.Name and item.Position == part.Position then
				return item
			end
		end
		error("the server has no such part")
	end
	local function shows(part: any, film: number): (boolean, string)
		local dry = built(part)
		local dark, shine = look.road(look.filmLevel(film))
		local shown, wanted = part.Color.G / dry.Color.G, part.Reflectance - dry.Reflectance
		return near(shown, dark, 1e-6) and near(wanted, shine, 1e-6),
			`{part.Name}, film {f(film)} mm: colour x{f(shown, 3)} of x{f(dark, 3)}, shine {f(wanted, 3)} of {f(
				shine,
				3
			)}`
	end
	local function level(): number
		return look.filmLevel(seen.state.waterDepth)
	end
	-- Right after a change of the look, so that the wave is on its way
	local function nextLevel()
		local before = level()
		rig:run(60, function()
			return level() ~= before
		end)
	end

	nextLevel()
	rig:run(0.1)
	local first = seen.env.waterDepth
	check(
		"open road: looks as wet as the tires feel",
		first > 0.25 and shows(below(), first),
		select(2, shows(below(), first))
	)
	rig:run(60, function()
		return math.abs(seen.env.waterDepth - first) > 0.12
	end)
	rig:run(0.1)
	local second = seen.env.waterDepth
	check(
		"open road: follows the film",
		math.abs(second - first) > 0.1 and shows(below(), second),
		select(2, shows(below(), second))
	)

	-- Parts that leave and come back are not darkened twice, whether a wave missed them or not.
	local own, other = below(), nil
	for _, item in peer.workspace.ProvingGround:GetDescendants() do
		if item:IsA("BasePart") and item.Name == own.Name and item ~= own then
			local away = vector.magnitude(item.Position - own.Position) * 0.28
			if away > 25 and away < 150 then
				other = item
				break
			end
		end
	end
	local home = other.Parent
	other.Parent = nil
	nextLevel()
	rig:run(3)
	other.Parent = home
	rig:run(3)
	check("streamed out and back: the right look", shows(other, seen.state.waterDepth))
	local dry = built(other)
	other.Parent = nil
	other.Color, other.Reflectance = dry.Color, dry.Reflectance
	rig:run(0.05)
	other.Parent = home
	rig:run(3)
	check("back as built: painted again", shows(other, seen.state.waterDepth))

	-- The gallery on the pass
	local gallery, road
	for _, candidate in worldOf(client).network.roads do
		for _, structure in candidate.structures do
			if structure.kind == "tunnel" then
				gallery, road = structure, candidate
			end
		end
	end
	local surface = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/roads/RoadSurface")
	-- The server brings the car back after a moment; the look has to be right before that.
	local function visit(s: number): (any, number)
		nextLevel()
		rig:frame()
		rig:frame() -- a wave is running around the old place
		jump(rig, client, surface.at(road.surface, s, 1.5) + vector.create(0, 0.5, 0))
		for _ = 1, 4 do
			rig:frame()
		end
		local part, film = below(), seen.env.waterDepth
		local p = rig:car(client).p
		local off = vector.magnitude(p - surface.at(road.surface, s, 1.5))
		assert(off < 3, `the car is {off} m from the place it was put to`)
		return part, film
	end
	local middle = (gallery.from + gallery.to) / 2
	local open = nil
	for _, s in { gallery.from - 6, gallery.to + 6 } do
		local part, film = visit(s)
		check(
			"in front of the gallery, right after a jump",
			film > 0.3 and shows(part, film),
			select(2, shows(part, film))
		)
		open = film
		rig:run(2.5)
	end
	local part, film = visit(middle)
	check("inside the gallery: dry for tires and eye", film == 0 and shows(part, 0), select(2, shows(part, film)))
	rig:run(2.5)
	for _, s in { gallery.from + 0.5, gallery.from + 4, gallery.to - 4, gallery.to - 0.5 } do
		part, film = visit(s)
		local least = look.road(look.filmLevel(film))
		local shown = part.Color.G / built(part).Color.G
		check(
			`{f(math.min(s - gallery.from, gallery.to - s), 1)} m behind a portal: never drier than it feels`,
			film > 0 and film <= seen.state.waterDepth and shown <= least + 1e-6,
			`{f(film)} mm felt, colour x{f(shown, 3)}, at most x{f(least, 3)}`
		)
		rig:run(2.5)
	end
	check("the film was there all the time", open > 0.3, open)

	-- A player who joins now
	local late, installLate = weatherSpy()
	local guest = phone(rig, "late", 102, { meshes = installLate })
	check("wet road: a second player is ready", ready(rig, guest))
	rig:run(0.5)
	local different, fields = {}, 0
	for field, value in seen.state do
		fields += 1
		if late.state[field] ~= value then
			table.insert(different, `{field}: {tostring(value)} and {tostring(late.state[field])}`)
		end
	end
	check("both players have the same weather", fields > 10 and #different == 0, table.concat(different, ", "))
	check("and it still rains or is wet", seen.state.waterDepth > 0.1, f(seen.state.waterDepth))
	noErrors(rig)
end

scenario("district weather", function(place)
	local stops = {}
	for _, wet in { false, true } do
		local rig = start(
			place,
			"district",
			if wet
				then function(state)
					return state.rain > 12 and state.waterDepth > 0.6 and state.daylight < 0.1
				end
				else nil
		)
		local client = phone(rig, "phone", 101)
		local name = if wet then "rain at night" else "dry day"
		check(`{name}: ready`, ready(rig, client))
		goTo(rig, client, "bypass")
		local gas = press(client, "touch.gas", 0.5, 0.05)
		rig:run(30, function()
			return rig:car(client).speed > 22
		end)
		release(client, gas)
		local from = rig:car(client)
		local brake = press(client, "touch.brake", 0.5, 0.05)
		rig:run(15, function()
			return rig:car(client).speed < 0.5
		end)
		release(client, brake)
		stops[name] = vector.magnitude(rig:car(client).p - from.p) * (22 / from.speed) ^ 2

		local world = client.peer.workspace.ProvingGround
		local lit, lamps, shining, wetParts = 0, 0, 0, 0
		for _, item in world:GetDescendants() do
			if item:IsA("SpotLight") then
				lamps += 1
				lit += if item.Enabled then 1 else 0
			elseif item:IsA("BasePart") and item.Name == "asphalt" then
				wetParts += if item.Reflectance > 0 then 1 else 0
			end
		end
		for _, item in client.peer.workspace:GetDescendants() do
			if item:IsA("ParticleEmitter") and item.Enabled then
				shining += 1
			end
		end
		check(`{name}: street lamps`, lamps > 0 and (lit > lamps * 0.9) == wet, `{lit} of {lamps}`)
		check(`{name}: the road looks wet or not`, (wetParts > 100) == wet, wetParts)
		check(`{name}: falling rain`, (shining > 0) == wet, shining)

		-- Head lamps by themselves, until the driver decides
		local function beams(): number
			local on = 0
			for _, item in rig:car(client).model:GetDescendants() do
				if item:IsA("SpotLight") and item.Enabled then
					on += 1
				end
			end
			return on
		end
		check(`{name}: head lamps by themselves`, (beams() > 0) == wet, beams())
		tap(rig, client, "touch.lights")
		rig:run(0.3)
		check(`{name}: the button turns them over`, (beams() > 0) ~= wet, beams())

		local glowing = 0
		for _, item in client.peer.workspace:GetDescendants() do
			if
				item.Name == "Lens"
				and item.Material == rig.place.G.Enum.Material.Neon
				and item:IsDescendantOf(client.peer.workspace)
			then
				glowing += 1
			end
		end
		if not wet then
			goTo(rig, client, "station_square")
			rig:run(1)
			for _, item in client.peer.workspace:GetDescendants() do
				if item.Name == "Lens" and item.Material == rig.place.G.Enum.Material.Neon then
					glowing += 1
				end
			end
			check("a signal is lit near the station", glowing > 0, glowing)
		end
		noErrors(rig)
	end
	local dry, wet = stops["dry day"], stops["rain at night"]
	check("the wet road is longer to brake on", wet > dry * 1.1, `{f(dry)} m dry, {f(wet)} m wet from 22 m/s`)
	wetRoad(place)
end)

scenario("district forecast", function(place)
	local rig = start(place, "district", function(state)
		return state.rainIn > 85 and state.rainIn <= 95
	end)
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	local wanted, seen = text(client, "weather.rain_near"), false
	rig:run(35, function()
		for _, item in labels(client) do
			seen = seen or (item.Text == wanted and Services.visible(item))
		end
		return seen
	end)
	check("the driver hears of the rain a minute before", seen)
	noErrors(rig)
end)

scenario("district race wiring", function(place)
	-- What the server hands to the traffic and to the race rules
	local seen: any = {}
	local function spy(server: any, module: any, name: string)
		local original: any = server:require(server.game, module)
		local copy = table.clone(original)
		local real = copy.new
		copy.new = function(...)
			seen[name] = { result = real(...), arguments = { ... } }
			return seen[name].result
		end
		server.modules[module] = { copy }
	end
	local rig = start(place, "district", function(state)
		return state.waterDepth > 0.2 and state.waterDepth < 0.4
	end, function(server)
		spy(server, server.game.ServerScriptService.RedlineServer.TrafficHost, "traffic")
		spy(server, server.game.ReplicatedStorage.Redline.race.Director, "race")
	end)
	local host, rules = seen.traffic.result, seen.race.arguments[2]
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	local function closed(): number
		local count = 0
		for _, item in host._world.closed do
			count += if item then 1 else 0
		end
		return count
	end
	check("no race: all streets are open", closed() == 0, closed())
	local wet = rules.wetness()
	check("the race rules know the water on the road", wet > 0.3 and wet < 0.95, wet)
	rig:run(1.1)
	local traffic = host._world
	check(
		"so does the traffic",
		math.abs(traffic.wetness - rules.wetness()) < 0.05 and traffic.grip < 0.95,
		traffic.wetness
	)

	local Events = client.peer:require(client.peer.game, "@game/ReplicatedStorage/Redline/race/Events")
	local edges
	for _, event in Events.list(worldOf(client)) do
		edges = if event.id == "town_circuit" then event.edges else edges
	end
	toGrid(rig, client, "town_circuit")
	local missing = 0
	for _, edge in edges do
		missing += if host._world.closed[edge] then 0 else 1
	end
	check(
		"the streets of the race are closed, no others",
		missing == 0 and closed() == #edges,
		`{closed()} of {#edges}`
	)
	remotesOf(client).Race:FireServer("leave")
	rig:run(3)
	check("and open again when nobody races", closed() == 0, closed())
	noErrors(rig)
end)

scenario("district route", function(place)
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(1)
	local world = worldOf(client)
	local map = hudGui(client):FindFirstChild("Map", true)
	local blue = rig.place.G.Color3.fromRGB(80, 190, 255)
	local function marked(): number
		local count = 0
		for _, item in map:GetChildren() do
			if item:IsA("Frame") and item.Visible and item.ZIndex == 3 and item.BackgroundColor3 == blue then
				count += 1
			end
		end
		return count
	end
	local function line(name: string): string?
		for _, item in labels(client) do
			if string.sub(item.Text, 1, #name) == name and string.find(item.Text, " · ", 1, true) then
				return item.Text
			end
		end
		return nil
	end
	local shrine = text(client, "station.shrine")
	openTab(rig, client, "map")
	local rows = 0
	for _, station in world.stations do
		rows += if menuRow(client, text(client, `station.{station.id}`)) then 1 else 0
	end
	check("all places are on the list", rows == #world.stations, rows)
	local last, sorted = -1, true
	for i = 1, rows do
		for _, item in menuGui(client):FindFirstChild(`Row_{i}`, true):GetChildren() do
			local number, unit = string.match(if item:IsA("TextLabel") then item.Text else "", "^([%d%.]+) (k?m)$")
			if number then
				local metres = tonumber(number) * (if unit == "km" then 1000 else 1)
				sorted, last = sorted and metres >= last, metres
			end
		end
	end
	check("nearest first", sorted and last > 1000, last)
	local bad = badTabs(rig, client, { "races", "map", "cars", "dealer", "parts", "workshop" })
	check("six tabs: content, inside the screen, big enough for a finger", #bad == 0, table.concat(bad, "; "))
	openTab(rig, client, "map")
	tapRow(rig, client, shrine, text(client, "menu.route"))
	rig:run(1)
	check("the menu closes", not menuGui(client).Enabled)
	check("the way is on the map", marked() >= 1, marked())
	local source = client.peer.localPlayer.PlayerScripts.RedlineClient.RouteGuide
	local guide = client.peer:require(source, source)
	local function told(turn: string?, turnIn: number): string
		return guide.describe("P", { edges = {}, remaining = 1234, turn = turn, turnIn = turnIn }, function(key)
			return key
		end)
	end
	check(
		"wording",
		told(nil, 0) == "P · 1.2 km"
			and told("left", 96) == "P · 1.2 km · 100 m: route.left"
			and told("turnaround", 0) == "P · 1.2 km · route.turnaround"
			and told("turnaround", 400) == "P · 1.2 km · 400 m: route.turnaround"
	)
	-- The same question asked with the place of the car
	local function expected(id: string): string
		local peer = client.peer
		local Navigator = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/Navigator")
		local source = peer.localPlayer.PlayerScripts.RedlineClient.RouteGuide
		local car, goal = rig:car(client), nil
		for _, station in world.stations do
			goal = if station.id == id then station else goal
		end
		local look = car.root.CFrame.LookVector
		local advice = Navigator.new(world.network, goal.position):advise(car.p, math.atan2(-look.X, -look.Z))
		return peer:require(source, source).describe(text(client, `station.{id}`), advice, function(key)
			return text(client, key)
		end)
	end
	check("name, distance and turn in one line", line(shrine) == expected("shrine"), line(shrine))
	local first = line(shrine)

	local distances = {}
	for _ = 1, 2 do
		tap(rig, client, "touch.station")
		rig:run(2)
		distances[line(shrine) or ""] = true
		check("told for the place and heading of the car", line(shrine) == expected("shrine"), line(shrine))
	end
	distances[first or ""] = true
	local count = 0
	for item in distances do
		count += if item == "" then 0 else 1
	end
	check("the distance follows the car", count == 3, count)
	tap(rig, client, "touch.station")
	rig:run(1.5)
	check("arrival is told", showsText(client, text(client, "route.arrived")))
	rig:run(0.5)
	check("and ends the guidance", line(shrine) == nil and marked() == 0, line(shrine))

	openTab(rig, client, "map")
	tapRow(rig, client, text(client, "station.garage"), text(client, "menu.route"))
	rig:run(1)
	check("the next way", marked() >= 1)
	openTab(rig, client, "map")
	tapRow(rig, client, text(client, "station.garage"), text(client, "menu.end_route"))
	rig:run(1)
	check("ended by hand", marked() == 0 and line(text(client, "station.garage")) == nil)
	noErrors(rig)
end)

scenario("district map", function(place)
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(1)
	local map = hudGui(client):FindFirstChild("Map", true)
	local function shown(wanted: (any) -> boolean): number
		local count = 0
		for _, item in map:GetChildren() do
			if item:IsA("Frame") and item.Visible and wanted(item) then
				count += 1
			end
		end
		return count
	end
	local function amber(item: any): boolean
		return item.BackgroundColor3 == rig.place.G.Color3.fromRGB(240, 172, 44)
	end
	check("the map is on the screen", map ~= nil and Services.visible(map))
	check("streets are drawn", shown(function(item)
		return item.ZIndex == 2
	end) >= 3)
	check("no measured results in town", not showsText(client, text(client, "timer.title")))
	local b = Services.box(map)
	check(
		"it leaves the buttons alone",
		b.x + b.w < 0.34 * PHONE[1] and b.y + b.h < 0.6 * PHONE[2],
		`{f(b.x + b.w)}, {f(b.y + b.h)}`
	)
	check("no race, no amber streets", shown(function(item)
		return item.ZIndex == 3
	end) == 0)
	toGrid(rig, client, "town_circuit")
	rig:run(0.5)
	check("the race is marked", shown(function(item)
		return item.ZIndex == 3 and amber(item)
	end) >= 1)
	check("one dot for the next gate", shown(function(item)
		return item.ZIndex == 4 and amber(item)
	end) == 1)
	tap(rig, client, "touch.panel")
	rig:run(0.3)
	check("the next panel hides it", not Services.visible(map))
	noErrors(rig)
end)

scenario("district traffic", function(place)
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	local other = phone(rig, "tablet", 102)
	ready(rig, client)
	ready(rig, other)
	local peer = client.peer
	local surface = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/roads/RoadSurface")
	local net = worldOf(client).network
	local function copies(of: any): { any }
		return of.peer.workspace.TrafficCopies:GetChildren()
	end
	rig:run(20, function()
		return #copies(client) >= 6
	end)
	check("others are on the road", #copies(client) >= 6, #copies(client))
	check("the second player sees them too", #copies(other) >= 4, #copies(other))
	local before: { [any]: vector } = {}
	local hint = surface.newHint()
	local offRoad = 0
	for _, copy in copies(client) do
		local p = copy.PrimaryPart.Position * 0.28
		before[copy] = p
		if not surface.sample(net.field, p.x, p.y + 1, p.z, hint) then
			offRoad += 1
		end
	end
	check("they drive on roads", offRoad == 0, offRoad)
	rig:run(4)
	local moved = 0
	for copy, p in before do
		if copy.Parent and vector.magnitude(copy.PrimaryPart.Position * 0.28 - p) > 5 then
			moved += 1
		end
	end
	check("they move", moved >= 2, moved)
	noCorrection(rig)

	local damaged = false
	remotesOf(client).Damage.OnClientEvent:Connect(function()
		damaged = true
	end)
	-- Into the next one on the street
	local wrecks = rig.server.workspace.TrafficWrecks
	local flat = vector.create(1, 0, 1)
	-- Who is placed on a street gets room
	local square = worldOf(client).stations[stationIndex(client, "station_square")].position
	local function nearest(): number
		local d = math.huge
		for _, copy in copies(client) do
			d = math.min(d, vector.magnitude(copy.PrimaryPart.Position * 0.28 - square))
		end
		return d
	end
	goTo(rig, client, "station_square")
	rig:run(90, function()
		return nearest() < 14 -- it waits behind him
	end)
	local close = nearest()
	goTo(rig, client, "station_square")
	rig:run(0.2)
	check("traffic makes room for a placed car", close < 14 and nearest() > 18, `{f(close)} m, then {f(nearest())} m`)

	-- The screen of the driver decides, and the wreck takes over what he saw
	local reported, answered = 0, 0
	remotesOf({ peer = rig.server }).TrafficHit.OnServerEvent:Connect(function()
		reported += 1
		answered += #wrecks:GetChildren()
	end)
	rig.network.lateParts = 0.1
	local struck, jump = nil, nil
	local strip = press(client, nil, 0.5, 0.5)
	local gas = press(client, "touch.gas", 0.5, 0.2)
	local hold = false
	check("a car placed on a street causes no crash", #wrecks:GetChildren() == 0)
	local target, fastest, stuck = nil, 0, 0
	-- Whom he meets is chance: another street whenever nobody was hit for a while
	local streets = { "station_square" }
	for _, station in worldOf(client).stations do
		if
			station.id ~= "station_square"
			and surface.sample(net.field, station.position.x, 1e6, station.position.z, hint)
			and hint.area == 0
		then
			table.insert(streets, station.id)
		end
	end
	local turn, since = 1, 0
	local took = rig:run(240, function()
		local car = rig:car(client)
		local best = 70
		target = nil
		for _, copy in copies(client) do
			local gap = (copy.PrimaryPart.Position * 0.28 - car.p) * flat
			local d = vector.magnitude(gap)
			if d < best and vector.dot(gap, car.ahead) > 0.9 * d then
				target, best = copy, d
			end
		end
		-- Straight on along the street until somebody comes into reach, then at him
		local aim = if target then (target.PrimaryPart.Position * 0.28 - car.p) * flat else car.ahead
		local side = vector.dot(aim, car.right) / math.max(vector.magnitude(aim), 1)
		local x, y = point(client, nil, 0.5 + 0.42 * math.clamp(side * 2, -1, 1), 0.5)
		Services.touch(client.peer, "Change", x, y, strip)
		local want = car.speed < (if target then 16 else 7)
		if want == hold then
			hold = not want
			if want then
				gas = press(client, "touch.gas", 0.5, 0.2)
			else
				release(client, gas)
			end
		end
		fastest = math.max(fastest, car.speed)
		stuck = if car.speed < 1 then stuck + 1 / 60 else 0
		since += 1 / 60
		if stuck > 4 or since > 25 then
			turn = turn % #streets + 1
			goTo(rig, client, streets[turn])
			stuck, since = 0, 0
		end
		return #wrecks:GetChildren() > 0
	end)
	check("a crash in traffic", took < 240 and fastest > 8, `after {f(took)} s, up to {f(fastest)} m/s`)
	check("a hit vehicle becomes a wreck on the server", #wrecks:GetChildren() == 1, #wrecks:GetChildren())
	check("the report of the driver made it", reported == 1 and answered == 1, `{reported} reports`)
	rig:run(1, function()
		local arrived = client.peer.workspace.TrafficWrecks:GetChildren()[1]
		if arrived and arrived.PrimaryPart and struck then
			jump = vector.magnitude((arrived.PrimaryPart.Position - struck) * 0.28)
			return true
		end
		struck = nil
		for _, copy in copies(client) do
			if not copy.PrimaryPart.Anchored then
				struck = copy.PrimaryPart.Position
			end
		end
		return false
	end)
	check(
		"the wreck appears where the driver sees it",
		jump ~= nil and jump < 0.6,
		if jump then `{f(jump)} m` else "never"
	)
	rig.network.lateParts = nil
	-- A manipulated client carries it through the town
	local prey = client.peer.workspace.TrafficWrecks:GetChildren()[1]
	if prey then
		local from, k = wrecks:GetChildren()[1].PrimaryPart.Position, 0
		local farthest = 0
		local vector3, cframe = rig.place.G.Vector3.new, rig.place.G.CFrame.new
		rig:run(1.5, function()
			k += 1
			local physics = client.peer.physics
			local start = from + vector3(0, 2 + k * 60 / 60 / 0.28, 0)
			physics:pose(physics:assembly(prey.PrimaryPart._i), cframe(start.X, start.Y, start.Z))
			local at = wrecks:GetChildren()[1]
			if at then
				farthest = math.max(farthest, vector.magnitude((at.PrimaryPart.Position - from) * 0.28))
			end
			return false
		end)
		local at = wrecks:GetChildren()[1]
		local back = if at then vector.magnitude((at.PrimaryPart.Position - from) * 0.28) else 99
		check("a carried wreck is taken back", farthest < 45 and back < 45, `up to {f(farthest)} m, then {f(back)} m`)
	end
	rig:run(1)
	local wreck = wrecks:GetChildren()[1]
	if wreck then
		local id = wreck:GetAttribute("TrafficId")
		check("the wreck is loose", not wreck.PrimaryPart.Anchored)
		local mass, known = wreck.PrimaryPart.AssemblyMass * 21.952, false
		for _, kind in peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/traffic/VehicleKinds").KINDS do
			known = known or near(mass, kind.mass, kind.mass * 0.02)
		end
		check("its mass is that of a car, van or bus", known, `{f(mass, 0)} kg`)
		for _, viewer in { client, other } do
			local seen = viewer.peer.workspace.TrafficWrecks:GetChildren()
			check(`{viewer.name}: sees one wreck`, #seen == 1 and seen[1]:GetAttribute("TrafficId") == id)
		end
		for _, viewer in { client, other } do
			local seen, closest = viewer.peer.workspace.TrafficWrecks:GetChildren()[1], math.huge
			for _, copy in copies(viewer) do
				local gap = (copy.PrimaryPart.Position - seen.PrimaryPart.Position) * 0.28
				closest = math.min(closest, vector.magnitude(gap))
			end
			check(`{viewer.name}: no copy is left in the wreck`, closest > 1, `{f(closest)} m`)
		end
	end
	rig:run(2)
	check("the crash damages the car", damaged)
	noErrors(rig)

	-- Nobody can wreck what is far away from him.
	local count = #wrecks:GetChildren()
	local report = peer:require(peer.game, "@game/ReplicatedStorage/Redline/network/TrafficReport")
	for id = 1, 40 do
		remotesOf(client).TrafficHit:FireServer(
			report.encode({ id = id, position = vector.create(0, 0, 0), heading = 0 })
		)
		rig:run(0.3)
	end
	check("invented hits are ignored", #wrecks:GetChildren() <= count, #wrecks:GetChildren())
end)

-- The host alone, with cars that are only boxes
scenario("traffic host", function(place)
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	local server, G = rig.server, place.G
	local function load(path: string): any
		return server:require(server.game, `@game/ReplicatedStorage/Redline/{path}`)
	end
	local host = server:require(server.game, "@game/ServerScriptService/RedlineServer/TrafficHost")
	local codec = load("network/TrafficReport")
	local net = load("world/World").load("district").network
	local traffic = host.new(net, 3, { FireClient = function() end }, server.workspace)
	local world = traffic._world
	local function studs(p: vector): any
		return G.Vector3.new(p.x / 0.28, p.y / 0.28, p.z / 0.28)
	end
	local player = server.game:GetService("Players"):GetPlayers()[1]
	local function car(id: number, position: vector, heading: number, speed: number): any
		local root = server.globals.Instance.new("Part")
		root.CFrame = G.CFrame.new(position.x / 0.28, position.y / 0.28, position.z / 0.28)
			* G.CFrame.Angles(0, heading, 0)
		root.CustomPhysicalProperties = G.PhysicalProperties.new(1, 0.3, 0.1, 1, 1)
		root.Parent = server.workspace
		root.AssemblyLinearVelocity = studs(vector.create(-math.sin(heading), 0, -math.cos(heading)) * speed)
		return { player = if id == 1 then player else {}, root = root, size = vector.create(1.8, 1.3, 4.5), id = id }
	end
	local now = 0
	-- Nothing of the engine runs meanwhile
	local function run(seconds: number, drivers: { any })
		for _ = 1, math.floor(seconds * 10 + 0.5) do
			now += 0.1
			traffic:step(1000 + now, now, 0.1, drivers)
		end
	end
	local far = car(9, net.nodes[1].position + vector.create(0, 90, 0), 0, 0) -- above: he meets nobody
	run(30, { far })
	check("there is traffic", #world.vehicles >= 6, #world.vehicles)

	local v = world.vehicles[1]
	local spot = v.position
	traffic:clear(spot, 25)
	local left = 0
	for _, other in world.vehicles do
		left += if vector.magnitude(other.position - spot) < 25 then 1 else 0
	end
	check("room is made", left == 0, left)

	traffic:close({ 1, 2 })
	check("streets are closed", world.anyClosed and world.closed[1] and world.closed[2])
	traffic:close({})
	check("and opened", not world.anyClosed)

	-- An honest crash from behind, then the same machine tries what an honest one cannot do
	local function crash(): (any, any, vector)
		local hit = world.vehicles[1]
		local ahead = vector.create(-math.sin(hit.heading), 0, -math.cos(hit.heading))
		local mine = car(
			1,
			hit.position - ahead * (hit.body.length / 2 + 4) + vector.create(0, 0.5, 0),
			hit.heading,
			hit.speed + 9
		)
		local report = codec.encode({ id = hit.id, position = hit.position, heading = hit.heading })
		check("an honest report counts", traffic:report(report, mine, hit.speed + 9, { mine, far }, now))
		return traffic._wrecks[#traffic._wrecks], mine, ahead
	end
	local item, mine, ahead = crash()
	check("the driver moves his wreck", item.owner == player)
	local from = item.root.Position
	for _ = 1, 10 do
		item.model:PivotTo(item.model:GetPivot() + studs(vector.create(0, 0, 6)))
		run(0.1, { mine, far })
	end
	local away = vector.magnitude(item.root.Position - from) * 0.28
	check("a carried wreck is taken back", item.owner == nil and away < 30, `{f(away)} m`)
	local again = item.root.Position
	run(1, { mine, far })
	check("and stays with the server", vector.magnitude(item.root.Position - again) < 0.1)

	item, mine, ahead = crash()
	local victim = car(2, item.guard.position + ahead * 9, 0, 0)
	run(0.1, { mine, far, victim })
	check("close to somebody else the server moves it", item.owner == nil)
	victim.root:Destroy()

	run(46, { far })
	check("wrecks go when nobody is near", #traffic._wrecks == 0, #traffic._wrecks)
	mine.root:Destroy()

	-- Standing beside a passing vehicle is no crash
	local passing = nil
	for _, other in world.vehicles do
		passing = if other.speed > 5 then other else passing
	end
	if check("somebody drives", passing ~= nil) ~= false and passing then
		local right = vector.create(math.cos(passing.heading), 0, -math.sin(passing.heading))
		local idle = car(1, passing.position + right * 4, passing.heading, 0)
		local report = codec.encode({ id = passing.id, position = passing.position, heading = passing.heading })
		check("standing beside it is no crash", not traffic:report(report, idle, 0, { idle, far }, now))
	end
	noErrors(rig)
end)

scenario("district ground", function(place)
	-- Off the road the car lands on the terrain, and beyond the map it is brought back.
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	rig:run(60, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	local world = worldOf(client)
	local params = rig.place.G.RaycastParams.new()
	local from = vector.create(-556, 100, 420) / 0.28
	local hit = client.peer.workspace:Raycast(from, vector.create(0, -200, 0) / 0.28, params)
	check("there is ground beside the roads", hit ~= nil and hit.Instance == client.peer.workspace.Terrain)
	check("the map has an end", world.low.x < -1000 and world.high.x > 1000)
	jump(rig, client, vector.create(world.high.x + 50, 30, 0))
	rig:run(4)
	local seen = rig:car(client, rig.server).p
	check("a car outside of the map is brought back", seen.x < world.high.x, tostring(seen))
	noErrors(rig)
end)

-- Terrain and parts that arrive late (Streaming.luau) ---------------------------------------------

-- { floor, terrain } around a place as one machine sees it, counted with the game's own rule
local function groundAt(rig: any, peer: any, client: any): any
	local release = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/streaming/Release")
	local specs = peer:require(peer.game, "@game/ReplicatedStorage/Redline/roblox/VehicleSpecs")
	local world, car = worldOf(client), rig:car(client, rig.server)
	local params = rig.place.G.RaycastParams.new()
	params.FilterType = rig.place.G.Enum.RaycastFilterType.Include
	return release.count(
		function(origin, direction, terrain)
			params.FilterDescendantsInstances = if terrain
				then { peer.workspace.Terrain }
				else { peer.workspace.ProvingGround, peer.workspace.Terrain }
			return peer.workspace:Raycast(origin / 0.28, direction / 0.28, params) ~= nil
		end,
		specs.get(car.model:GetAttribute("VehicleId"), ""),
		{ position = car.p, right = car.right, up = car.up, back = -car.ahead },
		world.low,
		world.high,
		world.id == "district"
	)
end

local function anchored(rig: any, client: any): boolean
	return rig:car(client, rig.server).root.Anchored
end

-- Runs until the server lets the car go; seconds, or nil if it does not within `limit`
local function untilReleased(rig: any, client: any, limit: number, each: (() -> ())?): number?
	local seconds = rig:run(limit, function()
		if each then
			each()
		end
		return not anchored(rig, client)
	end)
	return if anchored(rig, client) then nil else seconds
end

local function loadingText(client: any): string?
	local screen = client.peer.localPlayer.PlayerGui:FindFirstChild("RedlineLoading")
	local label = screen and screen:FindFirstChildOfClass("TextLabel")
	return if label then label.Text else nil
end

scenario("streaming join", function(place)
	-- The road model of the garage comes 5 s late, terrain at 3 regions per second.
	local rig = start(place, "district")
	rig:run(1)
	rig.network.streaming = { rate = 3 }
	rig.network.lateArea = { name = "Area_-2_0", delay = 5 }
	local client = phone(rig, "phone", 101)
	local seen: { [string]: boolean } = {}
	local released = rig:run(30, function()
		local shown = loadingText(client) or ""
		for _, key in { "state.wait_track", "state.wait_ground" } do
			seen[key] = seen[key] or string.find(shown, text(client, key), 1, true) ~= nil
		end
		return rig:car(client, rig.server) ~= nil and not anchored(rig, client)
	end)
	check("the car waits for the late road", released > 5, `released after {f(released)} s`)
	check("the screen says so", seen["state.wait_track"])
	local count = groundAt(rig, client.peer, client)
	check("road below all wheels on the device", count.floor == 4, count.floor)
	check("terrain all around on the device", count.terrain == 9, count.terrain)
	rig:run(2)
	check("it rests there", near(rig:car(client).p.y, 7.87, 0.1), f(rig:car(client).p.y))
	local persistent = true
	for _, area in rig.server.workspace.ProvingGround.Solid:GetChildren() do
		persistent = persistent and area.ModelStreamingMode.Name == "Persistent"
	end
	check("whatever can be hit is persistent", persistent)
	noErrors(rig)
end)

scenario("streaming placement", function(place)
	-- Right after the start of the server the mountain has no terrain yet, neither there nor on the device.
	local rig = start(place, "district")
	rig.server.writeTime = 0.01 -- one piece per frame, all of them in 20 s
	rig.network.streaming = { rate = 4 }
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	local function visit(id: string, name: string)
		remotesOf(client).RequestReset:FireServer("station", stationIndex(client, id))
		rig:run(0.2)
		local home, told, sank = rig:car(client, rig.server).p, false, 0
		check(`{name}: the car stands`, anchored(rig, client))
		local complete = #serverLog(rig, "terrain:") > 0
		local seconds = untilReleased(rig, client, 9.5, function()
			told = told or showsText(client, text(client, "state.wait_ground"))
			sank = math.max(sank, home.y - rig:car(client).p.y)
		end)
		check(`{name}: released before the limit`, seconds ~= nil, f(seconds))
		local own, server = groundAt(rig, client.peer, client), groundAt(rig, rig.server, client)
		check(
			`{name}: with road and terrain on both sides`,
			own.floor == 4 and own.terrain == 9 and server.terrain == 9,
			`device {own.floor}/{own.terrain}, server {server.floor}/{server.terrain}`
		)
		if not seconds or seconds > 1 then
			check(`{name}: the driver is told why he waits`, told)
		end
		rig:run(1)
		check(`{name}: the car did not sink`, sank < 0.05 and near(rig:car(client).p.y, home.y, 0.2), f(sank))
		check(`{name}: the text is gone`, not showsText(client, text(client, "state.wait_ground")))
		return complete
	end
	check("the server still writes the ground", not visit("summit", "summit"))
	rig:run(2)
	visit("riverside", "riverside")
	rig:run(60, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	visit("shrine", "shrine")
	noCorrection(rig)
	noErrors(rig)
end)

scenario("streaming limit", function(place)
	-- No terrain arrives any more. The road is there, so after 10 s the car may go, and the log says so.
	local rig = start(place, "district")
	rig.network.streaming = { rate = 60 }
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	rig.network.streaming.rate = 0
	remotesOf(client).RequestReset:FireServer("station", stationIndex(client, "summit"))
	rig:run(0.2)
	local seconds = untilReleased(rig, client, 20)
	check("released at the limit", near(seconds, 9.9, 0.4), f(seconds))
	local lines = serverLog(rig, "released without all terrain")
	check(
		"with an honest line in the log",
		#lines == 1 and string.find(lines[1], "device 4 wheels 0 terrain", 1, true),
		lines[1]
	)
	rig:run(3)
	-- The engine pauses a car in a region that has not arrived.
	local summit = worldOf(client).stations[stationIndex(client, "summit")].position
	check("it did not fall", near(rig:car(client).p.y, summit.y + 0.47, 0.2), f(rig:car(client).p.y))
	check("the driver is told", showsText(client, text(client, "state.wait_ground")))
	rig.network.streaming.rate = 60
	rig:run(1)
	check("and goes on when the ground is there", not client.peer.localPlayer.GameplayPaused)

	-- A device that never reports keeps its car standing.
	local ready = remotesOf(client).Ready
	for _, junk in { "x", -1, 0 / 0 > 0, 1e9 } :: { any } do
		ready:FireServer(junk, 4, 9)
	end
	check("no error on the server", #rig.server.errors == 0)
	client.peer.renderSteps = {}
	remotesOf(client).RequestReset:FireServer("station", stationIndex(client, "shrine"))
	rig:run(0.2)
	check("a silent device waits", untilReleased(rig, client, 25) == nil)
	check("the log names it once", #serverLog(rig, "still waits for the ground") == 1)
end)

-- Points every `step` m along lanes, straight on through junctions
local function lanePath(client: any, from: any, heading: number, length: number, step: number): { any }
	local peer, net = client.peer, worldOf(client).network
	local roads = peer:require(peer.game, "@game/ReplicatedStorage/Redline/world/roads/RoadNetwork")
	local lane, along = roads.nearestLane(net, from, heading, 20)
	local path = {}
	while #path * step < length do
		while along <= roads.laneLength(net, lane) do
			table.insert(path, (roads.lanePoint(net, lane, along)))
			along += step
		end
		along -= roads.laneLength(net, lane)
		local on = nil
		for _, index in lane.links do
			local link = net.links[index]
			if link.movement == "straight" or (not on and link.movement ~= "turnaround") then
				on = link
			end
		end
		if not on then
			break
		end
		for d = along, on.length, step do
			table.insert(path, on.p0 + (on.p3 - on.p0) * (d / on.length))
		end
		along = 0
		lane = net.lanes[on.to]
	end
	return path
end

scenario("streaming at speed", function(place)
	-- 90 m/s along the roads: how long before the car does the ground arrive? The server's own requests are at work.
	-- The device carries its car along the lanes and speeds up as fast as the server believes; nothing drives here.
	local rig = start(place, "district")
	rig:run(60, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	rig.network.streaming = { rate = 10 }
	seed(rig, 101, "veltrani_falcetta", 1_000_000)
	local client = rig:join("phone", 101, { locale = "en-us", input = "Touch", viewport = PHONE, insets = INSETS })
	check("ready", ready(rig, client))
	local peer = client.peer
	local bypass = worldOf(client).stations[stationIndex(client, "bypass")]
	goTo(rig, client, "bypass")
	rig:run(10)
	local function regions(): number
		local n = 0
		for _ in client.regions do
			n += 1
		end
		return n
	end
	local baseline = regions()
	local path = lanePath(client, bypass.position, bypass.heading, 2400, 1.5)
	local G = rig.place.G
	local params = G.RaycastParams.new()
	params.FilterType = G.Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { peer.workspace.ProvingGround }
	local car = rig:car(client)
	-- Not solid on this machine: traffic would stop it.
	for _, part in car.model:GetChildren() do
		if part:IsA("BasePart") then
			part.CanCollide = false
		end
	end
	table.clear(rig.network.requested)
	local assembly = peer.physics:assembly(car.root._i)
	local margin, holes, paused, most, speed, gone, fast = math.huge, 0, 0, 0, 0, 0, 0
	while gone + 3 * speed + 5 < #path * 1.5 do
		speed = math.min(speed + 10 / 60, 90)
		gone += speed / 60
		local at = gone // 1.5 + 1
		local p, q = path[at], path[at + 1]
		local away = vector.normalize(q - p)
		local here = (p + (q - p) * (gone / 1.5 % 1) + vector.create(0, 0.5, 0)) / 0.28
		peer.physics:pose(assembly, G.CFrame.lookAt(here, here + away))
		assembly.motion.lin, assembly.motion.ang = away * speed / 0.28, vector.zero
		rig:run(1 / 60)
		fast += if speed >= 90 then 1 / 60 else 0
		paused += if peer.localPlayer.GameplayPaused then 1 else 0
		if rig.clock.frame % 6 == 0 then
			most = math.max(most, regions())
			for tenth = 0, 30 do
				local there = path[math.min((gone + speed * tenth / 10) // 1.5 + 1, #path)] / 0.28
				if not peer.workspace:Raycast(there + vector.create(0, 5, 0), vector.create(0, -10, 0), params) then
					holes += 1
				end
				if not client.regions[(there.x // 256) * 65536 + there.z // 256] then
					margin = math.min(margin, tenth / 10)
				end
			end
		end
	end
	local furthest = 0
	for _, request in rig.network.requested do
		furthest = math.max(furthest, vector.magnitude(request.p - request.focus) * 0.28)
	end
	check("a long way at 90 m/s", fast > 10 and #serverLog(rig, "[movement]") == 0, `{f(gone)} m, {f(fast)} s of it`)
	check(
		"the server asks for the ground ahead",
		furthest > 300 and #rig.network.requested > 20,
		`{#rig.network.requested} requests, up to {f(furthest)} m ahead`
	)
	check("the road is there three seconds ahead, all the way", holes == 0, `{holes} holes`)
	check(
		"the terrain as well (model: 10 regions per s)",
		margin >= 3,
		if margin == math.huge then "3 s or more" else `{f(margin)} s`
	)
	check("no pause", paused == 0, `{paused} frames`)
	remotesOf(client).RequestReset:FireServer("station", stationIndex(client, "bypass"))
	rig:run(15)
	check(
		"regions held return to the baseline",
		regions() <= baseline * 1.25 and most > 0,
		`{baseline} before, at most {most}, {regions()} after`
	)
	noErrors(rig)
end)

local function shellSolid(car: any): boolean
	for _, part in car.model:GetChildren() do
		if part:IsA("BasePart") and part ~= car.root and part.CanCollide then
			return true
		end
	end
	return false
end

scenario("streaming impossible places", function(place)
	-- A manipulated client puts its car where no number works any more. The server goes on and still writes the ground.
	local rig = start(place, "district")
	rig.server.writeTime = 0.01
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	for _, value in { 1e18, 1e30, math.huge, 0 / 0 } do
		rig:run(8, function()
			return not anchored(rig, client)
		end)
		client.forged = { cf = rig.place.G.CFrame.new(value, 100, 0), lin = vector.create(50, 0, 0) / 0.28 }
		local arrived = false
		rig:run(1, function()
			local x = rig:car(client, rig.server).p.x
			arrived = arrived or not (math.abs(x) < 1e6)
			return arrived
		end)
		rig:run(0.5)
		client.forged = nil
		check(`{value}: arrives and the server lives on`, arrived and #rig.server.errors == 0)
	end
	check("the server was still writing the ground", #serverLog(rig, "terrain:") == 0)
	rig:run(40, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	check("all of it gets written", #serverLog(rig, "terrain:") == 1 and #serverLog(rig, "in any order") == 0)
end)

-- The device carries its car in a straight line to a place, no faster than the server believes.
local function carry(rig: any, client: any, target: any)
	local assembly = client.peer.physics:assembly(rig:car(client).root._i)
	local speed = 0
	rig:run(30, function()
		local car = rig:car(client)
		local rest = target - car.p
		local far = vector.magnitude(rest)
		speed = math.min(speed + 8 / 60, 20, math.sqrt(12 * far))
		local step = if far < 0.05 then rest else rest / far * speed / 60
		client.peer.physics:pose(assembly, car.root.CFrame + step / 0.28)
		assembly.motion.lin, assembly.motion.ang = step * 60 / 0.28, vector.zero
		return far < 0.05
	end)
	assembly.motion.lin = vector.zero
end

scenario("streaming silent device", function(place)
	-- Presses RESET at speed on the dragstrip and switches the app: no frames, no reports.
	local rig = start(place)
	local a, b = phone(rig, "a", 101), phone(rig, "b", 102)
	ready(rig, a)
	ready(rig, b)
	goTo(rig, a, "dragstrip")
	local gas = press(a, "touch.gas", 0.5, 0.1)
	rig:run(6)
	release(a, gas)
	local steps = a.peer.renderSteps
	a.peer.renderSteps = {}
	remotesOf(a).RequestReset:FireServer("upright")
	rig:run(5)
	local spot = rig:car(a, rig.server).p
	check("solid while it waits normally", anchored(rig, a) and shellSolid(rig:car(a, rig.server)))
	rig:run(6)
	check("after the limit the road is free", anchored(rig, a) and not shellSolid(rig:car(a, rig.server)))
	goTo(rig, b, "dragstrip")
	gas = press(b, "touch.gas", 0.5, 0.1)
	local top, slowed = 0, false
	rig:run(20, function()
		local car = rig:car(b)
		top = math.max(top, car.speed)
		slowed = slowed or car.speed < top - 3
		return car.p.z < spot.z - 30
	end)
	release(b, gas)
	check("another car drives through", not slowed and rig:car(b).p.z < spot.z - 25, `{f(top)} m/s`)
	-- b parks inside, a comes back
	carry(rig, b, spot + vector.create(0, 0, 1))
	press(b, "touch.brake", 0.5, 0.5)
	a.peer.renderSteps = steps
	rig:run(3)
	local inside = vector.magnitude(rig:car(b, rig.server).p - spot) < 4
	check(
		"not solid again while somebody is inside",
		inside and anchored(rig, a) and not shellSolid(rig:car(a, rig.server))
	)
	goTo(rig, b, "skidpad")
	rig:run(0.5)
	check("free place: solid and released", not anchored(rig, a) and shellSolid(rig:car(a, rig.server)))
	check("where it stood", vector.magnitude(rig:car(a, rig.server).p - spot) < 0.5)
	check("no error on the server", #rig.server.errors == 0)

	-- Somebody parks inside for good: the car goes to the first station.
	a.peer.renderSteps = {}
	remotesOf(a).RequestReset:FireServer("upright")
	rig:run(11)
	spot = rig:car(a, rig.server).p
	goTo(rig, b, "dragstrip")
	carry(rig, b, spot + vector.create(0, 0, 1))
	a.peer.renderSteps = steps
	rig:run(14)
	check(
		"a ghost does not wait for ever",
		vector.magnitude(rig:car(a, rig.server).p - spot) > 10 and not anchored(rig, a)
	)
	check("and is solid there", shellSolid(rig:car(a, rig.server)))
end)

scenario("streaming ghost and traffic", function(place)
	local rig = start(place, "district")
	local client = phone(rig, "phone", 101)
	ready(rig, client)
	goTo(rig, client, "bypass")
	local steps = client.peer.renderSteps
	local got = 0
	remotesOf(client).Traffic.OnClientEvent:Connect(function()
		got += 1
	end)
	rig:run(1)
	check("traffic sees the car", got > 5, got)
	client.peer.renderSteps = {}
	remotesOf(client).RequestReset:FireServer("upright")
	rig:run(11)
	got = 0
	rig:run(2)
	check("traffic does not see the ghost", got == 0 and anchored(rig, client), got)
	local answer
	local listening = remotesOf(client).Race.OnClientEvent:Connect(function(message)
		answer = message
	end)
	remotesOf(client).Race:FireServer("enter", "town_circuit")
	rig:run(9)
	listening:Disconnect()
	check("a ghost starts in no race", answer and answer.code == "no_car", answer and answer.phase)
	client.peer.renderSteps = steps
	rig:run(1)
	check("and sees it again", got > 3 and not anchored(rig, client), got)
	noCorrection(rig)
end)

scenario("streaming race", function(place)
	-- The ground of the grid never reaches one of two drivers.
	local rig = start(place, "district")
	rig:run(70, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	rig.network.streaming = { rate = 60 }
	local a, b = phone(rig, "a", 101), phone(rig, "b", 102)
	ready(rig, a)
	ready(rig, b)
	rig:run(6)
	local logA = raceLog(a)
	table.clear(rig.network.requested)
	for _, client in { a, b } do
		remotesOf(client).Race:FireServer("enter", "pass_run")
	end
	rig:run(7)
	local grid = eventGates(a, "pass_run")[1].center
	local near = 0
	for _, request in rig.network.requested do
		near += if vector.magnitude(request.p * 0.28 - grid) < 60 then 1 else 0
	end
	check("the ground of the grid is asked for in the lobby", logA.grid == nil and near >= 4, `{near} requests`)
	local function dry()
		a.credit = -1e9
		table.clear(a.regions)
		table.clear(a.peer.physics.terrain.chunks)
	end
	local begun, freeA, freeB, over = nil, nil, nil, nil
	rig:run(45, function()
		dry()
		local t = rig.clock.t
		if logA.grid and not begun then
			begun = t
		elseif begun and t > begun + 0.5 then
			freeA = freeA or (not anchored(rig, a) and t - begun or nil)
			freeB = freeB or (not anchored(rig, b) and t - begun or nil)
			over = over or (logA.result and t - begun or nil)
		end
		return over ~= nil
	end)
	check("who has the ground starts at green", near ~= 0 and freeB ~= nil and math.abs(freeB - 4) < 0.3, f(freeB))
	check("the other one still waits after green", freeA ~= nil and freeA > 9 and freeA < 11, f(freeA))
	-- Nobody drives: b is taken away 8 s after green, and from then on the other one has his 8 s again.
	check("and gets his time to start from then on", over ~= nil and math.abs(over - 4 - 8 - 8) < 0.5, f(over))
	a.credit = 0
	remotesOf(a).Race:FireServer("leave")
	rig:run(1)
	logA.refused = nil
	remotesOf(a).Race:FireServer("enter", "town_circuit")
	rig:run(1)
	check("no pause for him", logA.refused == nil, logA.refused and logA.refused.code)
	check("no error on the server", #rig.server.errors == 0)
end)

scenario("streaming rules", function(place)
	local rig = start(place, "district")
	rig:run(70, function()
		return #serverLog(rig, "terrain:") > 0
	end)
	rig.network.streaming = { rate = 60 }
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	check("the engine's own notice is off", client.peer.pauseNotice == false)
	rig:run(4)
	local remotes = remotesOf(client)

	-- A placement asks for its ground even if a look-ahead request is still running.
	rig.network.streaming.rate = 0
	client.credit = -1e9
	local position = rig:car(client).p
	remotes.RequestReset:FireServer("station", stationIndex(client, "summit"))
	rig:run(0.2)
	remotes.RequestReset:FireServer("station", stationIndex(client, "shrine")) -- the first request runs for 2 s
	rig:run(2.5)
	local world = worldOf(client)
	for _, id in { "summit", "shrine" } do
		local asked = false
		for _, request in rig.network.requested do
			local wanted = world.stations[stationIndex(client, id)].position
			asked = asked or vector.magnitude(request.p * 0.28 - wanted) < 5
		end
		check(`the ground of {id} is asked for`, asked)
	end
	check("he waits elsewhere", vector.magnitude(rig:car(client).p - position) > 100 and anchored(rig, client))

	-- The workshop does not touch a car that waits.
	local answer = nil
	remotes.Garage.OnClientEvent:Connect(function(update)
		answer = if update.answer then update.answer.code or "done" else answer
	end)
	remotes.Garage:FireServer("repair")
	rig:run(0.5)
	check("no workshop while waiting", answer == "no_car", answer)

	-- RESET in the same place does not start the wait again.
	rig:run(2)
	remotes.RequestReset:FireServer("upright")
	rig:run(2.5)
	remotes.RequestReset:FireServer("upright")
	local rest = untilReleased(rig, client, 12)
	check("resets do not prolong the wait", rest ~= nil and rest < 4, f(rest))

	-- Reports about another placement do not count.
	client.credit, rig.network.streaming.rate = 0, 60
	rig:run(3)
	local steps = client.peer.renderSteps
	client.peer.renderSteps = {}
	remotes.RequestReset:FireServer("upright")
	rig:run(0.3)
	for number = 1, 3 do
		remotes.Ready:FireServer(number, 4, 9)
	end
	rig:run(2)
	check("old reports do not count", anchored(rig, client))
	client.peer.renderSteps = steps
	local seconds = untilReleased(rig, client, 2)
	check("a report counts at once", seconds ~= nil and seconds < 0.15, f(seconds))

	-- The engine says that the region has not arrived although rays hit something.
	rig.network.streaming = nil
	client.peer.localPlayer._i.props.GameplayPaused = true
	rig:run(2)
	remotes.RequestReset:FireServer("upright")
	rig:run(3)
	check("a paused device has no ground", anchored(rig, client))
	client.peer.localPlayer._i.props.GameplayPaused = false
	check("afterwards it has", untilReleased(rig, client, 1) ~= nil)

	-- A hold that is over does not refuse RESET while the car still waits.
	client.peer.renderSteps = {}
	rig:run(2)
	for _ = 1, 8 do
		jump(rig, client, rig:car(client).p + vector.create(0, 0, -300))
		rig:run(1.6)
		if #serverLog(rig, "hold (") > 0 then
			break
		end
		client.peer.renderSteps = steps
		rig:run(0.4)
		client.peer.renderSteps = {}
	end
	check("held", #serverLog(rig, "hold (") > 0)
	rig:run(4)
	local before = rig:car(client, rig.server).p
	remotes.RequestReset:FireServer("station", stationIndex(client, "summit"))
	rig:run(0.5)
	check("TEST works after the hold", vector.magnitude(rig:car(client, rig.server).p - before) > 100)

	-- A new car is released by the plain message only.
	rig.server:destroy(rig:car(client, rig.server).model)
	local solid = false
	rig:run(8, function()
		remotes.Ready:FireServer(99, 4, 9)
		local car = rig:car(client, rig.server)
		solid = solid or (car ~= nil and shellSolid(car))
		return false
	end)
	check("a number does not release a new car", rig:car(client, rig.server) ~= nil and not solid)
	check("no error on the server", #rig.server.errors == 0)
end)

scenario("reset beside a wall", function(place)
	-- The trusted place is under a steep plate: RESET must find the ground below, not stand on the plate.
	local rig = start(place)
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	goTo(rig, client, "skidpad")
	rig:run(1)
	local home = rig:car(client, rig.server).p
	local G = rig.place.G
	local plate = rig.server:create("Part")
	plate.Anchored = true
	plate.Size = G.Vector3.new(20, 0.5, 20)
	plate.CFrame = G.CFrame.new((home + vector.create(0, 1.6, 0)) / 0.28) * G.CFrame.Angles(0, 0, math.rad(70))
	plate.Parent = rig.server.workspace
	remotesOf(client).RequestReset:FireServer("upright")
	rig:run(0.3)
	local car = rig:car(client, rig.server)
	check("upright on the ground", car.up.y > 0.99 and near(car.p.y, home.y, 0.1), `{f(car.up.y)}, {f(car.p.y)} m`)
end)

scenario("reset on a joint", function(place)
	-- Places where a vertical ray meets the end of a road part instead of its top, some millimetres wide
	local validator
	local rig = start(place, "district", nil, function(server)
		local module = server.game.ReplicatedStorage.Redline.network.MovementValidator
		local copy = table.clone(server:require(server.game, module) :: any)
		local real = copy.new
		copy.new = function(...)
			validator = real(...)
			return validator
		end
		server.modules[module] = { copy }
	end)
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	local G, server = rig.place.G, rig.server
	local params = G.RaycastParams.new()
	params.FilterType = G.Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { server.workspace:FindFirstChild("ProvingGround") }
	local function joint(around: vector): vector?
		for i = -12, 12 do
			for j = -12, 12 do
				local p = around + vector.create(i, 0, j) * 0.0005
				local hit = server.workspace:Raycast(
					(p + vector.create(0, 3, 0)) / 0.28,
					vector.create(0, -30, 0) / 0.28,
					params
				)
				if hit and hit.Normal.Y < 0.5 then
					return p
				end
			end
		end
		return nil
	end
	local bad, joints = {}, 0
	for _, about in
		{
			vector.create(-794.74, 19.00, -290.58),
			vector.create(331.09, 7.00, 339.24),
			vector.create(-478.95, 237.50, -1297.60),
		}
	do
		local spot = joint(about)
		if not spot then
			continue
		end
		joints += 1
		validator.trusted = spot + vector.create(0, 0.49, 0)
		remotesOf(client).RequestReset:FireServer("upright")
		rig:run(0.1)
		local p = rig:car(client, rig.server).p
		if not near(p.y, spot.y + 0.49, 0.1) or vector.magnitude(p - spot) > 1 then
			table.insert(bad, `{f(p.x)} {f(p.y - spot.y)} {f(p.z)}`)
		end
		rig:run(4)
	end
	check("joints found", joints > 0, joints)
	check("on the road, not inside it", #bad == 0, table.concat(bad, "; "))
end)

scenario("streaming pause", function(place)
	-- The terrain is far too slow for the car: the engine pauses it, it must stand still and go on, not fall.
	local rig = start(place, "district")
	rig.network.streaming = { rate = 60 }
	local client = phone(rig, "phone", 101)
	check("ready", ready(rig, client))
	goTo(rig, client, "bypass")
	rig:run(2)
	rig.network.streaming.rate, rig.network.streaming.target = 0, 10
	rig:run(0.6) -- everything far away is gone
	table.clear(rig.network.requested)
	local gas = press(client, "touch.gas", 0.5, 0.05)
	local seconds = rig:run(60, function()
		return client.peer.localPlayer.GameplayPaused
	end)
	check("the car reaches the end of the loaded ground", client.peer.localPlayer.GameplayPaused, `{f(seconds)} s`)
	local asked = rig.network.requested
	local furthest = 0
	for _, request in asked do
		furthest = math.max(furthest, vector.magnitude(request.p - request.focus) * 0.28)
	end
	check("the server asked for the ground ahead", furthest > 100, `{#asked} requests, up to {f(furthest)} m ahead`)
	local halt = rig:car(client).p
	rig:run(5)
	local car = rig:car(client)
	check("it stands there", vector.magnitude(car.p - halt) < 0.1, `{f(vector.magnitude(car.p - halt))} m`)
	check("the driver is told", showsText(client, text(client, "state.wait_ground")))
	rig.network.streaming.rate, rig.network.streaming.target = 60, nil
	rig:run(2)
	check("then it goes on", vector.magnitude(rig:car(client).p - halt) > 5 and rig:car(client).p.y > halt.y - 3)
	release(client, gas)
	noCorrection(rig)
	noErrors(rig)
end)

local kit = {
	scenario = scenario,
	check = check,
	f = f,
	CAR = CAR,
	seed = seed,
	start = start,
	phone = phone,
	ready = ready,
	toGrid = toGrid,
	raceLog = raceLog,
	remotesOf = remotesOf,
	press = press,
	release = release,
	point = point,
	tap = tap,
	jump = jump,
	stored = stored,
	serverLog = serverLog,
	noCorrection = noCorrection,
	noErrors = noErrors,
	eventGates = eventGates,
	dryDay = dryDay,
	goTo = goTo,
	text = text,
	showsText = showsText,
	worldOf = worldOf,
	Services = Services,
}
kit.pose = function(rig: any, client: any, p: any)
	jump(rig, client, p)
end
require("./OpponentRaces")(kit)
require("./Police")(kit)

return function(place: any, ...: string)
	local wanted = { ... }
	print("HEADLESS STAND-IN FOR THE ROBLOX API - NOT RUN IN STUDIO, NOT A DEVICE TEST")
	local started = os.clock()
	local ran = 0
	-- "2/3" = the second of three shares of all scenarios, for parallel runs
	local share, shares = string.match(wanted[1] or "", "^(%d+)/(%d+)$")
	for i, entry in scenarios do
		local mine: any
		if share then
			mine = i % tonumber(shares) == tonumber(share) % tonumber(shares)
		else
			mine = #wanted == 0 or table.find(wanted, entry[1])
		end
		if mine then
			ran += 1
			current = entry[1]
			math.randomseed(1) -- the traffic is random; a failure has to come back
			print(current)
			latest = nil
			local begun = os.clock()
			local ok, problem = xpcall(entry[2], function(e)
				return `{e}\n{debug.traceback()}`
			end, place)
			if not ok then
				local lines = string.split(string.gsub(problem, "%.[%w_%-/%.]*/src/", "src/"), "\n")
				check("scenario runs to its end", false, lines[1])
				-- noErrors was not reached: what the game itself reported is usually the cause.
				for _, peer in if latest then latest.peers else {} do
					for _, item in peer.log do
						if item.kind == "warn" then
							print(`    [{peer.name}] WARNING {string.gsub(item.text, "%.[%w_%-/%.]*/src/", "src/")}`)
						end
					end
				end
			end
			print(`  ({f(os.clock() - begun, 1)} s)`)
		end
	end
	for _, line in failed do
		print(`FAILED {line}`)
	end
	local bad = failures > 0 or ran == 0
	print(
		`RESULT headless {if bad then "FAIL" else "PASS"}: {passed} checks passed, {failures} failed, {f(
			os.clock() - started,
			1
		)} s (stand-in, NOT RUN IN STUDIO)`
	)
	if bad then
		error("headless smoke test failed", 0)
	end
end
