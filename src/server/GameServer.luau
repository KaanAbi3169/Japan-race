--!strict
--[[
	Proving ground server: builds the track, gives every player one car, hands its simulation to
	the driver's client and checks what comes back. Players have no walking character here, so
	nothing can add mass to the car.

	Visit = one player from `join` to `leave`: validator score, limiters, spawn pause. A new car
	        never clears them.
	Car   = built anchored and without collisions -> client reports Ready -> unanchored, network
	        owner = driver -> validated at 10 Hz -> corrected / held on implausible motion.

	Saved data belongs into `join` (load before `active` is set; it may yield, afterwards check
	that the visit still exists) and `leave` (save before the visit is forgotten).
]]
local CarDamage = require("./CarDamage")
local ChassisBuilder = require("@game/ReplicatedStorage/Redline/roblox/ChassisBuilder")
local CollectionService = game:GetService("CollectionService")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local DriverState = require("@game/ReplicatedStorage/Redline/network/DriverState")
local Layout = require("@game/ReplicatedStorage/Redline/world/ProvingGroundLayout")
local Log = require("@game/ReplicatedStorage/Redline/core/Log")
local MovementValidator = require("@game/ReplicatedStorage/Redline/network/MovementValidator")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Players = game:GetService("Players")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RateLimiter = require("@game/ReplicatedStorage/Redline/network/RateLimiter")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SurfaceTags = require("@game/ReplicatedStorage/Redline/roblox/SurfaceTags")
local VehicleSpecs = require("@game/ReplicatedStorage/Redline/roblox/VehicleSpecs")
local WorldBuilder = require("@game/ReplicatedStorage/Redline/roblox/WorldBuilder")

local GameServer = {}

local VALIDATION_INTERVAL = 0.1
local HOLD_TIME = 3 -- s the server keeps a car after repeated violations
local RESPAWN_PAUSE = 5 -- s between two cars of one player
local MAX_FAILURES = 5 -- consecutive errors after which a car is replaced
local LOG_PAUSE = 5 -- s between two error logs of one player
local NEAR_CAR, NEAR_TIME = 8, 2 -- m, s: a collision between cars is possible
local CLAIM_RADIUS = 15 -- m around a car in which others count for the speed of a claim
local AIR_GAP = 2.5 -- m below the centre of mass without ground = airborne

type Car = {
	model: Model,
	root: BasePart,
	spec: PhysicsTypes.VehicleSpec,
	shell: { BasePart },
	damage: CarDamage.CarDamage,
	released: boolean,
	heldUntil: number?,
	nearCarUntil: number,
	peakSpeed: number, -- m/s since the last validation
	failures: number,
}

type Visit = {
	player: Player,
	active: boolean, -- false until everything the first car needs is loaded
	car: Car?,
	validator: MovementValidator.State?,
	lastSpawn: number,
	lastSequence: number?,
	lastAction: MovementValidator.Action,
	lastErrorLog: number,
	stateLimiter: RateLimiter.Limiter,
	resetLimiter: RateLimiter.Limiter,
	impactLimiter: RateLimiter.Limiter,
}

local log = Log.new({
	level = "info",
	clock = os.clock,
	sink = function(entry)
		local line = `[{entry.scope}] {entry.message}`
		if entry.level == "warn" or entry.level == "error" then
			warn(line)
		else
			print(line)
		end
	end,
})

local visits: { [Player]: Visit } = {}

local function createRemotes(): { [string]: RemoteEvent | UnreliableRemoteEvent }
	local folder = Instance.new("Folder")
	folder.Name = Protocol.FOLDER
	local remotes: { [string]: RemoteEvent | UnreliableRemoteEvent } = {}
	for _, name in { Protocol.READY, Protocol.RESET, Protocol.CAR_PLACED, Protocol.IMPACT, Protocol.DAMAGE } do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	local state = Instance.new("UnreliableRemoteEvent")
	state.Name = Protocol.STATE
	state.Parent = folder
	remotes[Protocol.STATE] = state
	folder.Parent = ReplicatedStorage
	return remotes
end

function GameServer.start()
	local layout = Layout.generate()
	local remotes = createRemotes()
	local ready = remotes[Protocol.READY] :: RemoteEvent
	local reset = remotes[Protocol.RESET] :: RemoteEvent
	local placed = remotes[Protocol.CAR_PLACED] :: RemoteEvent
	local impact = remotes[Protocol.IMPACT] :: RemoteEvent
	local damage = remotes[Protocol.DAMAGE] :: RemoteEvent
	local driverState = remotes[Protocol.STATE] :: UnreliableRemoteEvent

	local vehicles = Instance.new("Folder")
	vehicles.Name = Protocol.VEHICLE_FOLDER
	vehicles.Parent = workspace

	-- Clients never send these two; without a listener the engine would queue such events.
	placed.OnServerEvent:Connect(function() end)
	damage.OnServerEvent:Connect(function() end)

	local barrierRay = RaycastParams.new()
	barrierRay.FilterType = Enum.RaycastFilterType.Include
	local trackRay = RaycastParams.new() -- the world without cars
	trackRay.FilterType = Enum.RaycastFilterType.Exclude
	trackRay.FilterDescendantsInstances = { vehicles }
	trackRay.RespectCanCollide = true

	local function driver(player: Player): (Visit?, Car?)
		local visit = visits[player]
		local car = if visit then visit.car else nil
		return visit, if car and car.released then car else nil
	end

	-- Cars that wait for their driver must not push others around.
	local function setSolid(car: Car, solid: boolean)
		for _, part in car.shell do
			part.CanCollide = solid
		end
	end

	--[[
		Moves a car. The server's pose is the authority for validation, but the owning client keeps
		simulating its own copy: it gets the frame and has to move the car as well.
	]]
	local function place(visit: Visit, car: Car, frame: CFrame, reason: string, repair: boolean)
		local root, now = car.root, os.clock()
		car.damage:placed(now, repair)
		if car.released and not root.Anchored then
			root:SetNetworkOwner(nil)
		end
		car.model:PivotTo(frame)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		car.peakSpeed = 0
		if visit.validator then
			MovementValidator.expectTeleport(visit.validator, Convert.meters(frame.Position), now)
		end
		if car.heldUntil then
			root.Anchored = true -- nobody computes the suspension meanwhile
		elseif car.released then
			root:SetNetworkOwner(visit.player)
		end
		placed:FireClient(visit.player, reason, frame)
	end

	local function isFree(position: vector, except: Car?): boolean
		for _, other in visits do
			local car = other.car
			if car and car ~= except and vector.magnitude(Convert.meters(car.root.Position) - position) < 6 then
				return false
			end
		end
		return true
	end

	-- First free place: in line behind the station, then in lines beside it.
	local function stationFrame(spec: PhysicsTypes.VehicleSpec, except: Car?, index: number): CFrame
		local station = layout.stations[index]
		for _, x in { 0, 6, -6, 12, -12, 18, -18 } do
			for row = 0, 10 do
				local position = station.position + vector.create(x, 0, row * 7)
				if isFree(position, except) then
					return ChassisBuilder.restFrame(spec, position, station.heading)
				end
			end
		end
		return ChassisBuilder.restFrame(spec, station.position, station.heading)
	end

	-- Last trusted place, wheels down, keeping the heading.
	local function uprightFrame(visit: Visit, car: Car): CFrame
		local validator = visit.validator
		local trusted = validator and validator.trusted or layout.stations[1].position
		local look = car.root.CFrame.LookVector
		local heading = if math.abs(look.X) + math.abs(look.Z) > 0.1 then math.atan2(-look.X, -look.Z) else 0
		local origin = Convert.studs(trusted + vector.create(0, 3, 0))
		local hit = workspace:Raycast(origin, Convert.studs(vector.create(0, -30, 0)), trackRay)
		if not hit then
			return ChassisBuilder.restFrame(car.spec, vector.create(trusted.x, 0, trusted.z), heading)
		end
		-- Align with banked or sloped ground.
		local up = hit.Normal
		local right = CFrame.Angles(0, heading, 0).LookVector:Cross(up).Unit
		return CFrame.fromMatrix(
			hit.Position + up * Convert.studs(vector.create(0, car.spec.cgHeight + 0.02, 0)).Y,
			right,
			up
		)
	end

	local function removeCar(visit: Visit)
		local car = visit.car
		visit.car = nil
		if car then
			car.model:Destroy()
		end
	end

	local function spawnCar(visit: Visit)
		local player, now = visit.player, os.clock()
		visit.lastSpawn = now
		local id = VehicleSpecs.DEFAULT
		local spec = VehicleSpecs.get(id)
		if not spec then
			log:error("spawn", `vehicle "{id}" is missing from the catalogue`)
			return
		end
		local model = ChassisBuilder.build(spec)
		local root = model.PrimaryPart :: BasePart
		model:SetAttribute(Protocol.ATTRIBUTE_VEHICLE, id)
		model:SetAttribute(Protocol.ATTRIBUTE_OWNER, player.UserId)
		model.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
		local shell: { BasePart } = {}
		for _, part in model:GetChildren() do
			if part:IsA("BasePart") and part ~= root then
				table.insert(shell, part)
			end
		end
		local car: Car = {
			model = model,
			root = root,
			spec = spec,
			shell = shell,
			damage = CarDamage.new(model, root, spec, "full"),
			released = false,
			nearCarUntil = 0,
			peakSpeed = 0,
			failures = 0,
		}
		setSolid(car, false)
		local frame = stationFrame(spec, car, 1)
		model:PivotTo(frame)
		local limits = MovementValidator.defaultLimits(MovementValidator.topSpeedBound(spec))
		local validator = visit.validator or MovementValidator.new(limits)
		visit.validator = validator
		MovementValidator.rebase(validator, limits, Convert.meters(frame.Position), now)
		visit.car = car
		model.Parent = vehicles
		model:AddPersistentPlayer(player)
		CollectionService:AddTag(model, Protocol.CAR_TAG)
		player.ReplicationFocus = root
	end

	local function join(player: Player)
		if visits[player] then
			return
		end
		local now = os.clock()
		local visit: Visit = {
			player = player,
			active = false,
			lastSpawn = -math.huge,
			lastAction = "none",
			lastErrorLog = -math.huge,
			stateLimiter = RateLimiter.new(DriverState.SEND_RATE * 1.5, 10, now),
			resetLimiter = RateLimiter.new(0.5, 3, now),
			impactLimiter = RateLimiter.new(30, 30, now),
		}
		visits[player] = visit
		-- Load saved data here.
		visit.active = true -- the next frame spawns the car
	end

	local function leave(player: Player)
		local visit = visits[player]
		visits[player] = nil
		if visit then
			removeCar(visit)
		end
	end

	ready.OnServerEvent:Connect(function(player)
		local visit = visits[player]
		local car = if visit then visit.car else nil
		if not visit or not car or car.released then
			return
		end
		setSolid(car, true)
		car.root.Anchored = false
		car.released = true
		local problems = ChassisBuilder.verify(car.model, car.spec)
		for _, problem in problems do
			log:warn("chassis", problem)
		end
		if #problems == 0 then
			log:info("chassis", `{car.spec.id}: mass, centre of mass and gravity match the spec`)
		end
		place(visit, car, stationFrame(car.spec, car, 1), "spawn", true)
		-- Only the driver: damage of other cars is not shown yet. Once it is, a client also needs
		-- the state of every car that streams in.
		damage:FireClient(player, car.model, car.damage.encoded)
	end)

	reset.OnServerEvent:Connect(function(player, kind: unknown, index: unknown)
		local visit, car = driver(player)
		if not visit or not car or car.heldUntil then
			return
		end
		local request = Protocol.parseReset(kind, index, #layout.stations)
		if not request or not RateLimiter.allow(visit.resetLimiter, os.clock()) then
			return
		end
		if request.kind == "station" then
			-- Test track rule: every station starts with a repaired car.
			place(visit, car, stationFrame(car.spec, car, request.station), "station", true)
		else
			place(visit, car, uprightFrame(visit, car), "reset", false)
		end
	end)

	impact.OnServerEvent:Connect(function(player, payload: unknown)
		local visit, car = driver(player)
		local now = os.clock()
		if not visit or not car or not RateLimiter.allow(visit.impactLimiter, now) then
			return
		end
		local nearby = 0
		for _, other in visits do
			local otherCar = other.car
			if otherCar and otherCar ~= car and otherCar.released then
				local gap = vector.magnitude(Convert.meters(otherCar.root.Position - car.root.Position))
				if gap < CLAIM_RADIUS then
					nearby = math.max(nearby, otherCar.damage.recentSpeed)
				end
			end
		end
		car.damage:claim(payload, now, nearby)
	end)

	driverState.OnServerEvent:Connect(function(player, payload: unknown)
		local visit, car = driver(player)
		if not visit or not car or not RateLimiter.allow(visit.stateLimiter, os.clock()) then
			return
		end
		local state = DriverState.decode(payload)
		local last = visit.lastSequence
		if not state or (last and not DriverState.isNewer(state.sequence, last)) then
			return
		end
		visit.lastSequence = state.sequence
		car.damage:driverState(state)
		-- Attributes only replicate when the value changes, hence the coarse steps.
		car.model:SetAttribute(Protocol.ATTRIBUTE_STEER, math.round(state.steer * 20) / 20)
		car.model:SetAttribute(Protocol.ATTRIBUTE_BRAKE, state.brake > 0.05)
		car.model:SetAttribute(Protocol.ATTRIBUTE_LIGHTS, state.lights)
	end)

	-- What the world around the car says about its last move.
	local function observe(
		car: Car,
		validator: MovementValidator.State,
		position: vector,
		now: number
	): MovementValidator.View
		local root = car.root
		local view: MovementValidator.View = {
			peakSpeed = car.peakSpeed,
			spin = root.AssemblyAngularVelocity.Magnitude,
			nearCar = now < car.nearCarUntil,
		}
		car.peakSpeed = 0
		if not (vector.dot(position, position) < 1e8) then
			return view -- far outside or not a number: no raycasts from there
		end
		local below = RaycastParams.new()
		below.FilterType = Enum.RaycastFilterType.Exclude
		below.FilterDescendantsInstances = { car.model }
		below.RespectCanCollide = true
		view.airborne = workspace:Raycast(root.Position, Convert.studs(vector.create(0, -AIR_GAP, 0)), below) == nil
		local from = validator.position or validator.expected
		if from and vector.magnitude(position - from) > 0.01 then
			local start = Convert.studs(from)
			view.blocked = workspace:Raycast(start, root.Position - start, barrierRay) ~= nil
		end
		return view
	end

	local function react(visit: Visit, car: Car, verdict: MovementValidator.Verdict, now: number)
		if verdict.action == "none" then
			if verdict.score < 1 then
				visit.lastAction = "none"
			end
			return
		end
		if verdict.action ~= visit.lastAction then
			visit.lastAction = verdict.action
			log:warn(
				"movement",
				`{visit.player.UserId}: {verdict.action} ({verdict.reason}, score {math.round(verdict.score * 10) / 10})`
			)
		end
		if verdict.action == "watch" then
			return
		end
		if verdict.action == "hold" then
			car.heldUntil = now + HOLD_TIME
		end
		place(visit, car, uprightFrame(visit, car), "corrected", false)
	end

	local function isIntact(car: Car): boolean
		if car.model.Parent ~= vehicles or car.root.Parent ~= car.model then
			return false
		end
		for _, part in car.shell do
			if part.Parent ~= car.model then
				return false -- fell out of the world
			end
		end
		return true
	end

	-- One player, one frame. Must not yield and must not add or remove visits.
	local function update(visit: Visit, validate: boolean, now: number, dt: number)
		local car = visit.car
		if not car then
			if visit.active and now - visit.lastSpawn >= RESPAWN_PAUSE then
				spawnCar(visit)
			end
			return
		end
		if not isIntact(car) then
			removeCar(visit)
			return
		end
		if not car.released then
			return
		end
		local root = car.root
		local changed = car.damage:step(now, dt)
		if changed then
			damage:FireClient(visit.player, car.model, changed)
		end
		local held = car.heldUntil
		if held then
			if now >= held then
				car.heldUntil = nil
				root.Anchored = false
				place(visit, car, root.CFrame, "released", false)
			end
			return
		end
		local velocity = Convert.meters(root.AssemblyLinearVelocity)
		local speed = vector.magnitude(velocity)
		car.peakSpeed = if speed == speed then math.max(car.peakSpeed, speed) else math.huge
		local validator = visit.validator
		if validate and validator then
			local position = Convert.meters(root.Position)
			local view = observe(car, validator, position, now)
			react(visit, car, MovementValidator.sample(validator, position, velocity, now, view), now)
		end
	end

	local function noteNearbyCars(now: number)
		local cars: { Car } = {}
		for _, visit in visits do
			local car = visit.car
			if car and car.released then
				table.insert(cars, car)
			end
		end
		for i, a in cars do
			for j = i + 1, #cars do
				local b = cars[j]
				if vector.magnitude(Convert.meters(a.root.Position - b.root.Position)) < NEAR_CAR then
					a.nearCarUntil, b.nearCarUntil = now + NEAR_TIME, now + NEAR_TIME
				end
			end
		end
	end

	-- An error with one car must never stop the others.
	local function fail(visit: Visit, problem: string, now: number)
		if now - visit.lastErrorLog >= LOG_PAUSE then
			visit.lastErrorLog = now
			log:error("update", `{visit.player.UserId}: {problem}`)
		end
		local car = visit.car
		if car then
			car.failures += 1
			if car.failures >= MAX_FAILURES then
				removeCar(visit)
			end
		end
	end

	local sinceValidation = 0
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		sinceValidation += dt
		local validate = sinceValidation >= VALIDATION_INTERVAL
		if validate then
			sinceValidation = 0
			noteNearbyCars(now)
		end
		for _, visit in visits do
			local ok, problem = pcall(update, visit, validate, now, dt)
			local car = visit.car
			if not ok then
				fail(visit, tostring(problem), now)
			elseif car and validate then
				car.failures = 0
			end
		end
	end)

	Players.PlayerRemoving:Connect(leave)
	local started = os.clock()
	local world = WorldBuilder.build(layout, workspace)
	local barriers: { Instance } = {}
	for _, part in world:GetDescendants() do
		local material = part:GetAttribute(SurfaceTags.DAMAGE)
		if material and material ~= "ground" and material ~= "kerb" then
			table.insert(barriers, part)
		end
	end
	barrierRay.FilterDescendantsInstances = barriers
	log:info(
		"world",
		`{#layout.primitives} parts ({world:GetAttribute("SolidCount")} persistent, {#barriers} barriers) in {math.round(
			(os.clock() - started) * 1000
		)} ms`
	)
	Players.PlayerAdded:Connect(join)
	for _, player in Players:GetPlayers() do
		task.spawn(join, player)
	end
end

return table.freeze(GameServer)
