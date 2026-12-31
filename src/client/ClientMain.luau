--!strict
--[[
	Client composition root: waits for the track and the car, connects input -> simulation ->
	visuals -> camera -> HUD, reports impacts and presentation state to the server.

	Frame order: render step (visuals, camera, HUD) -> PreSimulation (input, forces) -> physics
	-> PostSimulation (collisions, timers).
]]
local CameraRig = require("./CameraRig")
local CarModel = require("@game/ReplicatedStorage/Redline/roblox/CarModel")
local Cockpit = require("@game/ReplicatedStorage/Redline/roblox/Cockpit")
local ChassisAdapter = require("@game/ReplicatedStorage/Redline/roblox/ChassisAdapter")
local ChassisBuilder = require("@game/ReplicatedStorage/Redline/roblox/ChassisBuilder")
local Codec = require("@game/ReplicatedStorage/Redline/damage/Codec")
local CollectionService = game:GetService("CollectionService")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local DamageSettings = require("@game/ReplicatedStorage/Redline/damage/Settings")
local DamageState = require("@game/ReplicatedStorage/Redline/damage/State")
local DamageTypes = require("@game/ReplicatedStorage/Redline/damage/Types")
local DeformationView = require("./vehicle/DeformationView")
local Director = require("@game/ReplicatedStorage/Redline/race/Director")
local DriverState = require("@game/ReplicatedStorage/Redline/network/DriverState")
local Events = require("@game/ReplicatedStorage/Redline/race/Events")
local GroundWatch = require("./streaming/GroundWatch")
local GuiService = game:GetService("GuiService")
local Hud = require("./Hud")
local ImpactReport = require("@game/ReplicatedStorage/Redline/network/ImpactReport")
local Input = require("./Input")
local InputLogic = require("@game/ReplicatedStorage/Redline/roblox/InputLogic")
local Localization = require("@game/ReplicatedStorage/Redline/roblox/Localization")
local LogService = game:GetService("LogService")
local Menu = require("./Menu")
local Minimap = require("./Minimap")
local PoliceNotice = require("./PoliceNotice")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local NameTag = require("./NameTag")
local Players = game:GetService("Players")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RaceGuide = require("./RaceGuide")
local RouteGuide = require("./RouteGuide")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TestTimers = require("@game/ReplicatedStorage/Redline/world/TestTimers")
local TouchControls = require("./TouchControls")
local SignalView = require("./traffic/SignalView")
local TrafficLoop = require("./TrafficLoop")
local UserInputService = game:GetService("UserInputService")
local VegetationView = require("@game/ReplicatedStorage/Redline/roblox/VegetationView")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")
local WeatherView = require("./weather/WeatherView")
local World = require("@game/ReplicatedStorage/Redline/world/World")
local VehicleSpecs = require("@game/ReplicatedStorage/Redline/roblox/VehicleSpecs")

local ClientMain = {}

local IMPACT_INTERVAL = 0.05 -- s; the strongest contact of each interval is reported
local ASSIST_PRESETS = {
	{ key = "toast.assists_full", abs = 1, tractionControl = 1, stabilityControl = 1 },
	{ key = "toast.assists_sport", abs = 1, tractionControl = 0.5, stabilityControl = 0.4 },
	{ key = "toast.assists_off", abs = 0, tractionControl = 0, stabilityControl = 0 },
}

type RemoteCar = { model: Model, root: BasePart, spec: PhysicsTypes.VehicleSpec, visual: CarModel.CarModel }

local player = Players.LocalPlayer
local language = Localization.language(player.LocaleId)

local function t(key: string): string
	return Localization.text(key, language)
end

local function localizeTag()
	local function apply(item: Instance)
		local key = item:GetAttribute(Localization.KEY_ATTRIBUTE)
		if item:IsA("TextLabel") and type(key) == "string" then
			item.Text = t(key)
		end
	end
	CollectionService:GetInstanceAddedSignal(Localization.TAG):Connect(apply)
	for _, item in CollectionService:GetTagged(Localization.TAG) do
		apply(item)
	end
end

local function loadingScreen(parent: Instance): (ScreenGui, TextLabel)
	local gui = Instance.new("ScreenGui")
	gui.Name = "RedlineLoading"
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10
	local text = Instance.new("TextLabel")
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundColor3 = Color3.fromRGB(12, 14, 18)
	text.TextColor3 = Color3.fromRGB(238, 240, 236)
	text.Font = Enum.Font.Michroma
	text.TextSize = 18
	text.TextWrapped = true
	text.Text = t("state.loading")
	text.Parent = gui
	gui.Parent = parent
	return gui, text
end

type Progress = (step: string, detail: string?) -> ()

-- The car must not be released before all the ground it may drive on has arrived.
local function waitForTrack(progress: Progress)
	progress("state.wait_track")
	local world = workspace:WaitForChild(Protocol.WORLD_FOLDER)
	local solid = world:WaitForChild("Solid")
	while true do
		local expected = world:GetAttribute("SolidCount")
		local arrived = 0
		for _, area in solid:GetChildren() do
			arrived += #area:GetChildren()
		end
		if type(expected) == "number" and arrived >= expected then
			return
		end
		progress("state.wait_track", `{arrived} / {expected or "?"}`)
		task.wait(0.2)
	end
end

-- The driver's car once all its parts have replicated.
local function findOwnCar(except: Model?): Model?
	for _, model in CollectionService:GetTagged(Protocol.CAR_TAG) do
		if model ~= except and model:IsA("Model") and model:GetAttribute(Protocol.ATTRIBUTE_OWNER) == player.UserId then
			local root = model.PrimaryPart
			if root and root:FindFirstChild(ChassisBuilder.TORQUE) and root:FindFirstChild(ChassisBuilder.FORCE) then
				return model
			end
		end
	end
	return nil
end

local function waitForOwnCar(): Model
	while true do
		local model = findOwnCar()
		if model then
			return model
		end
		task.wait(0.1)
	end
end

local function vehicleOf(model: Instance): (string, PhysicsTypes.VehicleSpec?)
	local id = model:GetAttribute(Protocol.ATTRIBUTE_VEHICLE)
	if type(id) ~= "string" then
		return "", nil
	end
	local setup = model:GetAttribute(Protocol.ATTRIBUTE_SETUP)
	return id, VehicleSpecs.get(id, if type(setup) == "string" then setup else "")
end

-- Cars of other players: pose from replication, details from attributes.
local function trackRemoteCars(dents: DeformationView.DeformationView): (dt: number) -> ()
	local cars: { [Instance]: RemoteCar } = {}
	local function remove(model: Instance)
		local car = cars[model]
		if car then
			cars[model] = nil
			dents:forget(car.visual)
			car.visual:destroy()
		end
	end
	CollectionService:GetInstanceRemovedSignal(Protocol.CAR_TAG):Connect(remove)
	return function(dt)
		for _, model in CollectionService:GetTagged(Protocol.CAR_TAG) do
			local root = model:IsA("Model") and model.PrimaryPart
			if root and not cars[model] and model:GetAttribute(Protocol.ATTRIBUTE_OWNER) ~= player.UserId then
				local id, spec = vehicleOf(model)
				if spec then
					local visual = CarModel.new(root, spec, id)
					cars[model] = { model = model :: Model, root = root, spec = spec, visual = visual }
					dents:track(visual, model :: Model, spec)
					NameTag.add(model, root, language)
				end
			end
		end
		for model, car in cars do
			if not car.root.Parent then
				remove(model)
				continue
			end
			local steer = model:GetAttribute(Protocol.ATTRIBUTE_STEER)
			local velocity = Convert.meters(car.root.AssemblyLinearVelocity)
			local forward = vector.dot(velocity, Convert.toVector(car.root.CFrame.LookVector))
			for i, wheel in car.visual.wheels do
				local front = i <= 2
				local radius = if front then car.spec.frontTire.radius else car.spec.rearTire.radius
				wheel.spin += forward / radius * dt
				if front and type(steer) == "number" then
					wheel.steer = steer * car.spec.maxSteerAngle
				end
			end
			car.visual:setLights(
				model:GetAttribute(Protocol.ATTRIBUTE_LIGHTS) == true,
				model:GetAttribute(Protocol.ATTRIBUTE_BRAKE) == true
			)
			car.visual:update()
		end
	end
end

local function run(playerGui: Instance, loading: ScreenGui, progress: Progress)
	GuiService.TouchControlsEnabled = false -- our own controls replace the default ones
	GuiService:SetGameplayPausedNotificationEnabled(false) -- `state.wait_ground` says it
	localizeTag()

	-- Errors in event handlers do not reach the loading screen; the DATA panel shows the last one.
	local lastError = ""
	LogService.MessageOut:Connect(function(message, kind)
		if kind == Enum.MessageType.MessageError then
			lastError = message
		end
	end)

	progress("state.wait_server")
	local remotes = ReplicatedStorage:WaitForChild(Protocol.FOLDER)
	local ready = remotes:WaitForChild(Protocol.READY) :: RemoteEvent
	local reset = remotes:WaitForChild(Protocol.RESET) :: RemoteEvent
	local placed = remotes:WaitForChild(Protocol.CAR_PLACED) :: RemoteEvent
	local stateRemote = remotes:WaitForChild(Protocol.STATE) :: UnreliableRemoteEvent
	local impactRemote = remotes:WaitForChild(Protocol.IMPACT) :: RemoteEvent
	local damageRemote = remotes:WaitForChild(Protocol.DAMAGE) :: RemoteEvent

	local garageRemote = remotes:WaitForChild(Protocol.GARAGE) :: RemoteEvent
	local raceRemote = remotes:WaitForChild(Protocol.RACE) :: RemoteEvent
	local trafficRemote = remotes:WaitForChild(Protocol.TRAFFIC) :: UnreliableRemoteEvent
	local trafficHit = remotes:WaitForChild(Protocol.TRAFFIC_HIT) :: RemoteEvent

	local policeRemote = remotes:WaitForChild(Protocol.POLICE) :: RemoteEvent

	local worldId = remotes:GetAttribute(Protocol.ATTRIBUTE_WORLD)
	assert(World.isId(worldId), "the server names no world")
	local world = World.load(worldId :: any)
	local traffic = if world.network then TrafficLoop.new(trafficRemote, trafficHit) else nil
	waitForTrack(progress)
	-- One state of the weather per physics step, the same for tires and picture
	local seed = remotes:GetAttribute(Protocol.ATTRIBUTE_WEATHER)
	local shift = remotes:GetAttribute(Protocol.ATTRIBUTE_WEATHER_SHIFT)
	local climate = if type(seed) == "number" then Weather.new(seed) else nil
	local shelter = Weather.shelter(world.network)
	local function weatherNow(): Weather.State?
		return if climate
			then Weather.at(climate, workspace:GetServerTimeNow() + (if type(shift) == "number" then shift else 0))
			else nil
	end
	local weather = weatherNow()
	local weatherView = if weather
		then WeatherView.new(
			workspace:WaitForChild(Protocol.WORLD_FOLDER),
			shelter,
			{ workspace:WaitForChild(Protocol.VEHICLE_FOLDER) }
		)
		else nil
	local signals = if world.network then SignalView.new(world.network) else nil
	local plants: VegetationView.VegetationView? = nil
	if world.network then
		-- Beside everything else: the car must not wait for plants.
		task.spawn(function()
			local tier = VegetationView.tier(UserInputService.TouchEnabled, UserInputService.MouseEnabled)
			plants = VegetationView.new(ReplicatedStorage, tier, workspace:WaitForChild(Protocol.WORLD_FOLDER))
		end)
	end
	local input = Input.new()
	local inputState = InputLogic.newState()
	local dents = DeformationView.new()
	local updateRemoteCars = trackRemoteCars(dents)

	-- Everything that belongs to one car; rebuilt when the server hands out a new one.
	progress("state.wait_car")
	local model = waitForOwnCar()
	local firstId, firstSpec = vehicleOf(model)
	local spec: PhysicsTypes.VehicleSpec = assert(firstSpec, `unknown vehicle "{firstId}"`)
	local hud = Hud.new(playerGui, spec, language)
	TouchControls.new(hud.touchArea, input, language)
	local events = Events.list(world)
	local police = PoliceNotice.new(hud.content, policeRemote, t)
	local minimap: Minimap.Minimap? = nil
	local route: RouteGuide.RouteGuide? = nil
	if world.network then
		local starts: { vector } = {}
		for _, event in events do
			table.insert(starts, event.course.gates[1].center)
		end
		minimap = Minimap.new(hud.content, world.network, world.stations[1].position, starts, 156)
		hud.hasMap = true
		route = RouteGuide.new(world.network, world.stations, t)
	end
	local guide = RaceGuide.new(events, t)
	local ground = GroundWatch.new(world, function(number: number, floor: number, terrain: number)
		ready:FireServer(number, floor, terrain)
	end)
	local adapter: ChassisAdapter.ChassisAdapter
	local menu: Menu.Menu
	local function showRoute()
		if route and menu.open then
			menu.state.places, menu.state.route = route:places(adapter.root), route.chosen
		end
	end
	menu = Menu.new(playerGui, language, {
		events = events,
		places = if route then {} else nil,
	}, function(remote, arguments)
		if remote == "route" then
			if route then
				route:choose(arguments[1])
				menu:toggle() -- off he goes
			end
			return
		end
		local target = if remote == "race" then raceRemote else garageRemote
		target:FireServer(table.unpack(arguments))
	end, function(open)
		input:setDriving(not open)
		if open then
			showRoute()
			garageRemote:FireServer("view") -- condition and mileage have changed since
		end
	end)
	local settings = DamageSettings.get("full")
	local timers = TestTimers.new()

	local visual: CarModel.CarModel
	local camera: CameraRig.CameraRig
	local damage: DamageTypes.DamageState? = nil
	local pendingImpact: DamageTypes.Impact? = nil
	local sinceImpact = 0
	local bodySize = vector.zero
	local shiftUp, shiftDown, lights = false, false, false
	local lightsWanted: boolean? = nil -- nil = by themselves, when it gets dark or rains
	local station, preset, sequence, sinceState = 1, 1, 0, 0
	local trackHint: number? = nil

	local function closing(impact: DamageTypes.Impact): number
		return -vector.dot(impact.relativeVelocity, impact.normal)
	end

	local function applyPreset()
		local chosen, assists = ASSIST_PRESETS[preset], adapter.sim.assists
		assists.abs = chosen.abs
		assists.tractionControl = chosen.tractionControl
		assists.stabilityControl = chosen.stabilityControl
	end

	local function attach(newModel: Model)
		local vehicleId, newSpec = vehicleOf(newModel)
		assert(newSpec, `unknown vehicle "{vehicleId}"`)
		model, spec = newModel, newSpec
		local low, high = ChassisBuilder.extents(spec)
		bodySize = high - low
		hud:setSpec(spec)
		local root = newModel.PrimaryPart :: BasePart
		local autoShift = if adapter then adapter.sim.assists.autoShift else nil
		adapter = ChassisAdapter.new(newModel, spec, World.newRefine(world), warn)
		applyPreset()
		if autoShift ~= nil then
			adapter.sim.assists.autoShift = autoShift
		end
		visual = CarModel.new(root, spec, vehicleId, function(placeholder, reason)
			if placeholder then
				warn(`[client] DEV PLACEHOLDER body: {reason}`)
				hud:toast(t("state.placeholder"), 5)
			end
		end)
		dents:track(visual, newModel, spec)
		local mode = if camera then camera.mode else 1
		camera = CameraRig.new(spec, { newModel })
		camera.mode = mode
		adapter.impacts:connect(function(impact: DamageTypes.Impact)
			if not pendingImpact or closing(impact) > closing(pendingImpact) then
				pendingImpact = impact
			end
		end)
		damage = nil
		ready:FireServer()
	end

	-- This client owns the car, so its own copy would win over the pose set by the server.
	placed.OnClientEvent:Connect(function(reason: unknown, frame: unknown, number: unknown)
		local root = adapter.root
		if typeof(frame) == "CFrame" then
			ground:placed(number, frame)
		end
		if typeof(frame) == "CFrame" and root.Parent and not root.Anchored then
			adapter.model:PivotTo(frame)
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end
		if traffic then
			traffic:clear(Protocol.clearance(reason))
		end
		adapter:reset()
		camera:snap()
		visual:resetCockpit()
		pendingImpact = nil
		trackHint = nil
		TestTimers.abort(timers)
		if reason == "reset" then
			hud:toast(t("toast.reset"))
		elseif reason == "corrected" then
			hud:toast(t("toast.corrected"))
		elseif reason == "cleared" then
			hud:toast(t("toast.cleared"), 4)
		end
	end)
	damageRemote.OnClientEvent:Connect(function(car: unknown, payload: unknown)
		if car ~= model then
			return
		end
		local state, problem = Codec.decode(payload)
		if state then
			damage = state
			DamageState.toCondition(state, adapter.sim.condition, settings)
		else
			warn(`[client] damage state rejected: {problem}`)
		end
	end)
	local warnedTemporary = false
	garageRemote.OnClientEvent:Connect(function(update: Protocol.GarageUpdate)
		menu.state.update = update
		if update.answer then
			menu:answer(update.answer.action, update.answer.code)
		end
		menu:refresh()
		if update.garage.temporary and not warnedTemporary then
			hud:toast(t("state.temporary"), 8)
		end
		warnedTemporary = update.garage.temporary
	end)
	raceRemote.OnClientEvent:Connect(function(message: Director.Message)
		local before = menu.state.racingIn
		local notice = guide:receive(message)
		menu.state.racingIn = guide.event
		if notice then
			hud:toast(notice, 4)
		end
		if message.phase == "grid" and menu.open then
			menu:toggle() -- the race starts
		elseif before ~= guide.event or notice then
			menu:refresh()
		end
	end)
	attach(model)

	input:onPressed("Menu", function()
		menu:toggle()
	end)
	input:onPressed("ShiftUp", function()
		shiftUp = true
	end)
	input:onPressed("ShiftDown", function()
		shiftDown = true
	end)
	input:onPressed("Lights", function()
		lightsWanted = not lights
	end)
	input:onPressed("Panel", function()
		hud:nextPanel()
	end)
	input:onPressed("Camera", function()
		hud:toast(`{t("toast.camera")}: {t("camera." .. camera:next())}`, 1.5)
	end)
	input:onPressed("Gearbox", function()
		local assists = adapter.sim.assists
		assists.autoShift = not assists.autoShift
	end)
	input:onPressed("Assists", function()
		preset = preset % #ASSIST_PRESETS + 1
		applyPreset()
		hud:toast(`{t("toast.assists")}: {t(ASSIST_PRESETS[preset].key)}`)
	end)
	input:onPressed("Reset", function()
		reset:FireServer("upright")
	end)
	local function goTo(step: number)
		station = (station - 1 + step) % #world.stations + 1
		reset:FireServer("station", station)
		hud:toast(t(`station.{world.stations[station].id}`))
	end
	input:onPressed("NextStation", function()
		goTo(1)
	end)
	input:onPressed("PreviousStation", function()
		goTo(-1)
	end)

	RunService.PreSimulation:Connect(function(dt)
		local before = weather
		weather = weatherNow()
		local notice = if before and weather then Weather.notice(before, weather) else nil
		if notice then
			hud:toast(t(`weather.{notice}`), 5)
		end
		lights = if lightsWanted ~= nil then lightsWanted else weather ~= nil and weather.carLamps
		adapter.weather = weather
		adapter.exposure = Weather.exposure(shelter, Convert.meters(adapter.root.Position))
		if traffic then
			traffic:update(
				workspace:GetServerTimeNow(),
				dt,
				weather ~= nil and weather.carLamps,
				adapter.root,
				bodySize,
				GuiService.ReducedMotionEnabled
			)
			adapter.loose = traffic:loose()
		end
		local telemetry, engine = adapter.sim.telemetry, spec.engine
		InputLogic.update(
			inputState,
			input:sample(),
			shiftUp,
			shiftDown,
			adapter.sim.assists.autoShift,
			telemetry.speed,
			vector.magnitude(adapter.body.velocity),
			telemetry.gear,
			telemetry.rpm,
			engine.idleRpm,
			engine.redlineRpm,
			dt,
			adapter.controls
		)
		adapter:before(dt)
		if adapter.simulating then
			-- Edge requests live for exactly one simulated step.
			shiftUp, shiftDown = false, false
		end
	end)

	RunService.PostSimulation:Connect(function(dt)
		adapter:after()
		if adapter.simulating then
			local telemetry = adapter.sim.telemetry
			TestTimers.step(timers, telemetry.speed, adapter.controls.brake, dt)
			local fraction: number?
			fraction, trackHint = World.lap(world, adapter.body.position, trackHint)
			TestTimers.lap(timers, fraction, dt)
		end

		sinceImpact += dt
		local impact = pendingImpact
		if impact and sinceImpact >= IMPACT_INTERVAL then
			pendingImpact, sinceImpact = nil, 0
			impactRemote:FireServer(ImpactReport.encode(impact))
		end
		sinceState += dt
		if sinceState >= 1 / DriverState.SEND_RATE then
			sinceState = 0
			sequence = (sequence + 1) % 65536
			local telemetry, controls = adapter.sim.telemetry, adapter.controls
			stateRemote:FireServer(DriverState.encode({
				sequence = sequence,
				steer = telemetry.steerAngle / spec.maxSteerAngle,
				throttle = controls.throttle,
				brake = controls.brake,
				gear = telemetry.gear,
				rpm = telemetry.rpm,
				engineTemperature = telemetry.engineTemperature,
				handbrake = controls.handbrake > 0.5,
				lights = lights,
			}))
		end
	end)

	local frameTime = 0
	local function diagnostics(): string
		local root, sim = adapter.root, adapter.sim
		local grounded = 0
		for _, wheel in sim.telemetry.wheels do
			grounded += if wheel.grounded then 1 else 0
		end
		local force = root:FindFirstChild(ChassisBuilder.FORCE)
		local newtons = if force and force:IsA("VectorForce")
			then force.Force.Magnitude / Convert.force(vector.create(1, 0, 0)).Magnitude
			else 0
		return string.format(
			"own=%s anch=%s age=%.2f pause=%s dt=%.1fms F=%dN gnd=%d faults=%d %s",
			tostring(adapter.model:GetAttribute(Protocol.ATTRIBUTE_OWNER) == player.UserId),
			tostring(root.Anchored),
			root.ReceiveAge,
			tostring(player.GameplayPaused),
			frameTime * 1000,
			newtons,
			grounded,
			sim.faults,
			string.sub(lastError, 1, 120)
		)
	end

	local notSimulating = 0
	RunService:BindToRenderStep("RedlineFrame", Enum.RenderPriority.Camera.Value, function(dt)
		frameTime = dt
		if not adapter.root.Parent then
			-- The server replaced the car (garage, or it fell out of the world).
			local replacement = findOwnCar(model)
			if replacement then
				dents:forget(visual)
				visual:destroy()
				attach(replacement)
			end
			return
		end
		local telemetry = adapter.sim.telemetry
		for i, wheel in visual.wheels do
			local source = telemetry.wheels[i]
			wheel.spin += source.angularVelocity * dt
			wheel.steer = source.steerAngle
			if source.grounded then
				wheel.compression = source.compression
			else
				wheel.compression += (0 - wheel.compression) * (1 - math.exp(-12 * dt)) -- droops
			end
			wheel.attached = adapter.sim.condition.wheels[i].attached
		end
		visual:setLights(lights, adapter.controls.brake > 0.05)
		local inside = CameraRig.MODES[camera.mode] == "cockpit"
		visual:setCockpit(if inside then Cockpit.values(telemetry, adapter.controls.clutch) else nil, dt)
		visual:update()
		updateRemoteCars(dt)
		dents:update(Convert.meters(workspace.CurrentCamera.CFrame.Position), dt)

		camera.eye = visual.eye
		camera.reducedMotion = GuiService.ReducedMotionEnabled
		camera:update(adapter.root, telemetry.accelLong, input:isDown("LookBack"), dt)
		if weatherView and weather then
			weatherView:update(weather, {
				camera = workspace.CurrentCamera.CFrame,
				velocity = Convert.meters(adapter.root.AssemblyLinearVelocity),
				reducedMotion = camera.reducedMotion,
				cockpit = CameraRig.MODES[camera.mode] == "cockpit",
			}, dt)
		end
		if signals then
			signals:update(workspace:GetServerTimeNow(), workspace.CurrentCamera.CFrame.Position)
		end
		if plants then
			plants:update(Convert.meters(workspace.CurrentCamera.CFrame.Position))
		end

		ground:update(spec, os.clock())
		notSimulating = if adapter.simulating then 0 else notSimulating + dt
		-- Not at once: with everything in place the server's answer takes a moment, too.
		local noGround = notSimulating > 0.4 and (ground.missing or player.GameplayPaused)
		if notSimulating > 2 and not noGround then
			hud:toast(t("state.not_simulating"), 0.2)
		end
		if minimap then
			minimap:place(hud.first, not input:isTouch() or hud.panel == 1)
			if guide.event or not route then
				minimap:update(adapter.root, guide:edges(), guide.target, false, dt)
			else
				if route:update(adapter.root, dt) then
					hud:toast(t("route.arrived"), 4)
				end
				minimap:update(adapter.root, route.edges, route.target, route.chosen ~= nil, dt)
			end
		end
		police:update()
		local raceLine = guide:line()
		hud:update({
			telemetry = telemetry,
			automatic = adapter.sim.assists.autoShift,
			handbrake = adapter.controls.handbrake > 0.5,
			results = timers.results,
			damage = damage,
			touch = input:isTouch(),
			menu = menu.open,
			race = if noGround
				then t("state.wait_ground")
				elseif raceLine == "" and route then route:line()
				else raceLine,
			diagnostics = diagnostics,
		}, dt)
	end)

	progress("state.wait_ready")
	while adapter.root.Anchored do
		progress(if ground.missing then "state.wait_ground" else "state.wait_ready")
		task.wait(0.1)
	end
	loading:Destroy()
end

function ClientMain.start()
	local playerGui = player:WaitForChild("PlayerGui")
	local loading, text = loadingScreen(playerGui)
	local function progress(step: string, detail: string?)
		text.Text = `{t("state.loading")}\n{t(step)} {detail or ""}`
	end
	-- A phone has no console: show what went wrong.
	xpcall(run, function(problem)
		warn(`[client] start failed: {debug.traceback(tostring(problem))}`)
		text.Text = `{t("state.error")}\n\n{problem}`
	end, playerGui, loading, progress)
end

return table.freeze(ClientMain)
