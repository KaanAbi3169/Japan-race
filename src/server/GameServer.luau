--!strict
--[[
	Game server: builds the world, gives every player one car, hands its simulation to
	the driver's client and checks what comes back. Players have no walking character here, so
	nothing can add mass to the car.

	Visit = one player from `join` to `leave`: validator score, limiters, spawn pause. A new car
	        never clears them.
	Car   = built anchored and without collisions -> client reports Ready -> unanchored, network
	        owner = driver -> validated at 10 Hz -> corrected / held on implausible motion.
	        Wherever the server puts it, it stands anchored until the ground there exists on the server and on the
	        driver's device (world/streaming/Release).

	The driven car is the active car of the profile. Its damage is the table in the profile, so it is always
	stored; distance is booked every few seconds and before anything reads the record.
	A garage action that changes the driven car builds it again in the paddock.
	A race holds its cars until green. Whatever else moves or replaces a car retires it, except a reset on the spot.
]]
local CarDamage = require("./CarDamage")
local ChassisBuilder = require("@game/ReplicatedStorage/Redline/roblox/ChassisBuilder")
local CollectionService = game:GetService("CollectionService")
local Consequences = require("@game/ReplicatedStorage/Redline/world/emergency/Consequences")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Director = require("@game/ReplicatedStorage/Redline/race/Director")
local RollOut = require("@game/ReplicatedStorage/Redline/race/RollOut")
local DriverState = require("@game/ReplicatedStorage/Redline/network/DriverState")
local EmergencyTypes = require("@game/ReplicatedStorage/Redline/world/emergency/EmergencyTypes")
local Events = require("@game/ReplicatedStorage/Redline/race/Events")
local Ground = require("@game/ReplicatedStorage/Redline/world/ground/Ground")
local GarageDesk = require("@game/ReplicatedStorage/Redline/profile/GarageDesk")
local Localization = require("@game/ReplicatedStorage/Redline/roblox/Localization")
local Log = require("@game/ReplicatedStorage/Redline/core/Log")
local MovementValidator = require("@game/ReplicatedStorage/Redline/network/MovementValidator")
local LookAhead = require("@game/ReplicatedStorage/Redline/world/streaming/LookAhead")
local Opponents = require("./Opponents")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local PlayerData = require("./PlayerData")
local PoliceHost = require("./PoliceHost")
local Players = game:GetService("Players")
local Profile = require("@game/ReplicatedStorage/Redline/profile/Profile")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RateLimiter = require("@game/ReplicatedStorage/Redline/network/RateLimiter")
local Ratings = require("./Ratings")
local Release = require("@game/ReplicatedStorage/Redline/world/streaming/Release")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SetupCodec = require("@game/ReplicatedStorage/Redline/vehicles/SetupCodec")
local SurfaceTags = require("@game/ReplicatedStorage/Redline/roblox/SurfaceTags")
local TerrainBuilder = require("@game/ReplicatedStorage/Redline/roblox/TerrainBuilder")
local TrafficHost = require("./TrafficHost")
local VehicleRecord = require("@game/ReplicatedStorage/Redline/vehicles/VehicleRecord")
local VehicleSpecs = require("@game/ReplicatedStorage/Redline/roblox/VehicleSpecs")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")
local World = require("@game/ReplicatedStorage/Redline/world/World")
local VegetationView = require("@game/ReplicatedStorage/Redline/roblox/VegetationView")
local WorldBuilder = require("@game/ReplicatedStorage/Redline/roblox/WorldBuilder")

local GameServer = {}

local VALIDATION_INTERVAL = 0.1
local HOLD_TIME = 3 -- s the server keeps a car after repeated violations
local RESPAWN_PAUSE = 5 -- s between two cars of one player
local MAX_FAILURES = 5 -- consecutive errors after which a car is replaced
local LOG_PAUSE = 5 -- s between two error logs of one player
local NEAR_CAR, NEAR_TIME = 8, 2 -- m, s: a collision between cars is possible
local CLAIM_RADIUS = 15 -- m around a car in which others count for the speed of a claim
local STEEP = 0.5 -- upward share of a normal below which nothing can stand
local AIR_GAP = 2.5 -- m below the centre of mass without ground = airborne
local BOOKING_INTERVAL = 10 -- s between two entries of the driven distance
local STANDING = 2 -- m/s, below this the workshop may touch the car
local REQUEST_LIMIT = LookAhead.LONGEST -- s the engine tries to send requested ground; meanwhile no other request
local SAME_PLACE = 5 -- m: another placement within goes on with the same wait
local GRID_INTERVAL = 2 -- s between two requests for the ground of the grid while the lobby is open
local GRID_CLEARANCE = 5 -- m around a grid place that other cars have to leave

-- The car stands until the ground around its new place exists.
type Waiting = {
	number: number, -- of the placement
	since: number,
	nextCheck: number,
	device: Release.Count?, -- last report of the driver's device
	warned: boolean,
}

type Car = {
	id: string, -- in the profile
	vehicleId: string, -- in the catalogue
	setup: string, -- SetupCodec
	distance: number, -- m and s since the last booking
	runTime: number,
	model: Model,
	root: BasePart,
	size: vector, -- m, width, height, length
	spec: PhysicsTypes.VehicleSpec,
	shell: { BasePart },
	damage: CarDamage.CarDamage,
	released: boolean,
	heldUntil: number?,
	waiting: Waiting?,
	ghost: boolean?, -- waited too long: not solid, neither for cars nor for traffic, until it may drive again
	blockedSince: number?, -- somebody stands in the ghost
	gas: number, -- pedal of the driver as last reported, 0..1
	nearCarUntil: number,
	pushSpeed: number, -- m/s, fastest that was close until then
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
	placements: number, -- so far
	nextRequest: number, -- earliest time to ask for the ground ahead
	requesting: boolean,
	nextGround: vector?, -- of a placement, asked for as soon as the running request is over
	lastRequest: number, -- look-ahead
	grid: { position: vector, nextRequest: number, till: number }?, -- of the race he waits for
	stateLimiter: RateLimiter.Limiter,
	resetLimiter: RateLimiter.Limiter,
	impactLimiter: RateLimiter.Limiter,
	trafficLimiter: RateLimiter.Limiter,
	menuLimiter: RateLimiter.Limiter,
	permitUntil: number, -- organised race, or rolling out after it
	raceCars: { [string]: string }, -- event -> car that started in it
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
local closing = false -- the server shuts down: nothing may change any more

local function setupOf(car: Profile.Car): string
	return SetupCodec.encode({ parts = car.record.setup.parts, settings = car.record.setup.settings :: any })
end

local function createRemotes(world: World.Id): { [string]: RemoteEvent | UnreliableRemoteEvent }
	local folder = Instance.new("Folder")
	folder.Name = Protocol.FOLDER
	local remotes: { [string]: RemoteEvent | UnreliableRemoteEvent } = {}
	for _, name in
		{
			Protocol.READY,
			Protocol.RESET,
			Protocol.CAR_PLACED,
			Protocol.IMPACT,
			Protocol.DAMAGE,
			Protocol.GARAGE,
			Protocol.RACE,
			Protocol.TRAFFIC_HIT,
			Protocol.POLICE,
		}
	do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	for _, name in { Protocol.STATE, Protocol.TRAFFIC } do
		local remote = Instance.new("UnreliableRemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	folder:SetAttribute(Protocol.ATTRIBUTE_WORLD, world)
	-- The proving ground stays dry, its expected figures need that. Set on the workspace: a chosen weather anywhere.
	local seed = workspace:GetAttribute(Protocol.ATTRIBUTE_WEATHER)
	if type(seed) ~= "number" and world == "district" then
		seed = math.random(1, 2 ^ 30)
	end
	if type(seed) == "number" then
		local shift = workspace:GetAttribute(Protocol.ATTRIBUTE_WEATHER_SHIFT)
		folder:SetAttribute(Protocol.ATTRIBUTE_WEATHER, seed)
		folder:SetAttribute(Protocol.ATTRIBUTE_WEATHER_SHIFT, if type(shift) == "number" then shift else 0)
	end
	folder.Parent = ReplicatedStorage
	return remotes
end

function GameServer.start()
	-- The place can ask for the proving ground; without a wish it is the game.
	local wanted = workspace:GetAttribute(Protocol.ATTRIBUTE_WORLD)
	local world = World.load(if World.isId(wanted) then wanted :: any else World.DEFAULT)
	local remotes = createRemotes(world.id)
	local ready = remotes[Protocol.READY] :: RemoteEvent
	local reset = remotes[Protocol.RESET] :: RemoteEvent
	local placed = remotes[Protocol.CAR_PLACED] :: RemoteEvent
	local impact = remotes[Protocol.IMPACT] :: RemoteEvent
	local trafficHit = remotes[Protocol.TRAFFIC_HIT] :: RemoteEvent
	local damage = remotes[Protocol.DAMAGE] :: RemoteEvent
	local garage = remotes[Protocol.GARAGE] :: RemoteEvent
	local raceRemote = remotes[Protocol.RACE] :: RemoteEvent
	local driverState = remotes[Protocol.STATE] :: UnreliableRemoteEvent

	local weatherSeed = ready.Parent and ready.Parent:GetAttribute(Protocol.ATTRIBUTE_WEATHER)
	local shift = ready.Parent and ready.Parent:GetAttribute(Protocol.ATTRIBUTE_WEATHER_SHIFT)
	local climate = if type(weatherSeed) == "number" then Weather.new(weatherSeed) else nil
	local weatherShift = if type(shift) == "number" then shift else 0
	local function wetness(sharedTime: number): number
		-- The tires count half a millimetre as soaked, see Tire.gripFactor.
		return if climate then math.clamp(Weather.at(climate, sharedTime + weatherShift).waterDepth / 0.5, 0, 1) else 0
	end

	local vehicles = Instance.new("Folder")
	vehicles.Name = Protocol.VEHICLE_FOLDER
	vehicles.Parent = workspace

	local policeRemote = remotes[Protocol.POLICE] :: RemoteEvent
	-- Clients never send these; without a listener the engine would queue such events.
	placed.OnServerEvent:Connect(function() end)
	damage.OnServerEvent:Connect(function() end)
	policeRemote.OnServerEvent:Connect(function() end)

	local barrierRay = RaycastParams.new()
	barrierRay.FilterType = Enum.RaycastFilterType.Include
	local trackRay = RaycastParams.new() -- the world without cars
	trackRay.FilterType = Enum.RaycastFilterType.Exclude
	trackRay.FilterDescendantsInstances = { vehicles }
	trackRay.RespectCanCollide = true

	local groundRay = RaycastParams.new()
	groundRay.FilterType = Enum.RaycastFilterType.Include
	groundRay.FilterDescendantsInstances = { workspace.Terrain }

	local data: PlayerData.PlayerData
	local director: Director.Director
	local clearStart: (racer: string, asked: boolean?) -> ()
	local events = Events.list(world)
	local opponents: Opponents.Opponents
	-- Only the district has streets for others.
	local empty = workspace:GetAttribute(Protocol.ATTRIBUTE_TRAFFIC_ON) == false
	local patrolled = workspace:GetAttribute(Protocol.ATTRIBUTE_POLICE_ON)
	if type(patrolled) ~= "boolean" then
		patrolled = not empty -- empty streets are asked for by tests
	end
	-- One draw for both, so that the police change nothing in the numbers of anybody else
	local streetSeed = if world.network and (patrolled or not empty) then math.random(1, 2 ^ 30) else 0
	-- The cars of the police travel in the snapshots of the traffic.
	local traffic: TrafficHost.TrafficHost? = if world.network and (patrolled or not empty)
		then TrafficHost.new(
			world.network,
			streetSeed,
			remotes[Protocol.TRAFFIC] :: UnreliableRemoteEvent,
			workspace,
			empty
		)
		else nil
	if world.network and not traffic then
		TrafficHost.folder(workspace)
	end
	if traffic then
		trackRay.FilterDescendantsInstances = { vehicles, traffic.folder }
	end
	local police: PoliceHost.PoliceHost? = nil
	local ratings: Ratings.Ratings

	local function racerId(player: Player): string
		return tostring(player.UserId)
	end
	local function visitOf(racer: string): Visit?
		for player, visit in visits do
			if racerId(player) == racer then
				return visit
			end
		end
		return nil
	end

	local function trafficDriver(visit: Visit, car: Car): TrafficHost.Driver
		return {
			player = visit.player,
			root = car.root,
			size = car.size,
			id = visit.player.UserId,
		}
	end

	local function trafficDrivers(): { TrafficHost.Driver }
		local drivers: { TrafficHost.Driver } = {}
		for _, visit in visits do
			local car = visit.car
			if car and car.released and not car.ghost then
				table.insert(drivers, trafficDriver(visit, car))
			end
		end
		return drivers
	end

	-- The same with the opponents
	local function obstacles(): { TrafficHost.Driver }
		local out = trafficDrivers()
		opponents:obstacles(out)
		return out
	end

	-- Highest recent speed of any vehicle near: what could have caused a hit
	local function fastestNear(position: vector, radius: number, except: BasePart): number
		local nearby = opponents:near(position, radius, except) or 0
		for _, other in visits do
			local car = other.car
			if car and car.root ~= except and car.released then
				if vector.magnitude(Convert.meters(car.root.Position) - position) < radius then
					nearby = math.max(nearby, car.damage.recentSpeed)
				end
			end
		end
		return if traffic then math.max(nearby, traffic:near(position, radius) or 0) else nearby
	end

	local function noteNear(car: Car, speed: number, now: number)
		car.pushSpeed = if now < car.nearCarUntil then math.max(car.pushSpeed, speed) else speed
		car.nearCarUntil = now + NEAR_TIME
	end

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

	-- Stands because the server says so
	local function stands(car: Car): boolean
		return car.heldUntil ~= nil or car.waiting ~= nil or car.ghost == true
	end

	-- Asks the engine to send the surroundings of a place now. Without effect on what a car may do. One request at a
	-- time; a placement (`must`) waits for its turn, everything else is dropped.
	local function requestGround(visit: Visit, position: vector, must: boolean)
		if visit.requesting then
			visit.nextGround = if must then position else visit.nextGround
			return
		end
		visit.requesting = true
		task.spawn(function()
			local ok, problem = pcall(function()
				visit.player:RequestStreamAroundAsync(Convert.studs(position), REQUEST_LIMIT)
			end)
			visit.requesting = false
			if visits[visit.player] ~= visit then
				return
			elseif not ok then
				log:warn("streaming", `{visit.player.UserId}: {problem}`)
			end
			local waiting = visit.nextGround
			visit.nextGround = nil
			if waiting then
				requestGround(visit, waiting, true)
			end
		end)
	end

	-- Does it stand in a car of the police?
	local function onUnit(car: Car): boolean
		return traffic ~= nil and traffic:onUnit({ root = car.root, size = car.size, id = 0 })
	end

	--[[
		Moves a car. The server's pose is the authority for validation, but the owning client keeps
		simulating its own copy: it gets the frame and has to move the car as well.
		asked: he wanted it himself (reset, station, race). It decides what leaving an open police case costs.
	]]
	local function place(visit: Visit, car: Car, frame: CFrame, reason: string, asked: boolean?)
		local root, now = car.root, os.clock()
		car.damage:placed(now)
		local freed = reason == "released" or reason == "returned"
		if police and reason ~= "held" and not freed then
			-- On a grid, over a barrier or through a wall he can bring himself; see PoliceHost.moved
			local evasion: EmergencyTypes.Evasion? = if reason == "cleared"
				then "wish"
				elseif reason == "corrected" then "mail"
				else nil
			police:moved(visit.player.UserId, not asked, evasion)
		end
		if reason ~= "grid" and not freed then
			director:moved(racerId(visit.player))
		end
		if car.released and not root.Anchored then
			root:SetNetworkOwner(nil)
		end
		if traffic then
			traffic:clear(Convert.meters(frame.Position), Protocol.clearance(reason))
		end
		local before = car.waiting
		local moved = (frame.Position - root.Position).Magnitude
		car.model:PivotTo(frame)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		car.peakSpeed = 0
		if visit.validator then
			MovementValidator.expectTeleport(visit.validator, Convert.meters(frame.Position), now)
		end
		if freed then
			root:SetNetworkOwner(visit.player)
			placed:FireClient(visit.player, reason, frame)
			return
		end
		root.Anchored = true -- nobody computes the suspension meanwhile
		if onUnit(car) and not car.ghost then
			car.ghost = true -- the unit stays, so he waits until it has driven on
			setSolid(car, false)
		end
		visit.placements += 1
		local same = before ~= nil and Convert.studs(vector.create(SAME_PLACE, 0, 0)).X > moved
		car.waiting = {
			number = visit.placements,
			since = if before and same then before.since else now,
			nextCheck = now,
			warned = before ~= nil and same and before.warned,
		}
		car.blockedSince = nil
		requestGround(visit, Convert.meters(frame.Position), true)
		placed:FireClient(visit.player, reason, frame, visit.placements)
	end

	local function isFree(position: vector, except: Car?): boolean
		for _, other in visits do
			local car = other.car
			if car and car ~= except and vector.magnitude(Convert.meters(car.root.Position) - position) < 6 then
				return false
			end
		end
		local units: { TrafficHost.PatrolCar } = if traffic then traffic.units else {}
		for _, unit in units do
			if vector.magnitude(unit.position - position) < 6 then
				return false
			end
		end
		return opponents:near(position, 6) == nil
	end

	-- First free place on pavement: in line behind the station, then in lines beside it.
	local function stationFrame(spec: PhysicsTypes.VehicleSpec, except: Car?, index: number): CFrame
		local station = world.stations[index]
		for _, x in { 0, 6, -6, 12, -12, 18, -18 } do
			for row = 0, 10 do
				local position, normal = World.place(world, station, x, row * 7)
				if position and isFree(position, except) then
					return ChassisBuilder.restFrame(spec, position, station.heading, normal)
				end
			end
		end
		return ChassisBuilder.restFrame(spec, station.position, station.heading, World.normal(world, station.position))
	end

	-- Last trusted place, wheels down, keeping the heading.
	local function uprightFrame(visit: Visit, car: Car): CFrame
		local validator = visit.validator
		local trusted = validator and validator.trusted or world.stations[1].position
		local look = car.root.CFrame.LookVector
		local heading = if math.abs(look.X) + math.abs(look.Z) > 0.1 then math.atan2(-look.X, -look.Z) else 0
		local origin = Convert.studs(trusted + vector.create(0, 3, 0))
		local depth = Convert.studs(vector.create(0, -30, 0))
		local hit = workspace:Raycast(origin, depth, trackRay)
		if hit and hit.Normal.Y < STEEP then
			-- Perhaps only the joint between two parts of the road: look beside it, for what the car stood on.
			local best, level = hit, trusted.y - car.spec.cgHeight
			local nearest = math.huge
			for _, aside in { vector.create(0.15, 0, 0.1), vector.create(-0.15, 0, -0.1) } do
				local other = workspace:Raycast(origin + Convert.studs(aside), depth, trackRay)
				if other and other.Normal.Y >= STEEP then
					local gap = math.abs(Convert.meters(other.Position).y - level)
					if gap < nearest then
						best, nearest = other, gap
					end
				end
			end
			hit = best
		end
		for _ = 1, 8 do
			if not hit or hit.Normal.Y >= STEEP then
				break
			end
			-- The side of a wall or a rail: the ground is further down.
			local below = hit.Position - Convert.studs(vector.create(0, 0.02, 0))
			hit = workspace:Raycast(below, origin + depth - below, trackRay)
		end
		if not hit or hit.Normal.Y < STEEP then
			return ChassisBuilder.restFrame(car.spec, trusted, heading)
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

	local function serverRay(origin: vector, direction: vector, terrain: boolean): boolean
		local params = if terrain then groundRay else trackRay
		return workspace:Raycast(Convert.studs(origin), Convert.studs(direction), params) ~= nil
	end

	local function isInside(car: Car): boolean
		for _, visit in visits do
			local other = visit.car
			if other and other ~= car and other.released and not other.ghost then
				local gap = vector.magnitude(Convert.meters(other.root.Position - car.root.Position))
				if gap < (vector.magnitude(other.size) + vector.magnitude(car.size)) / 2 then
					return true
				end
			end
		end
		if onUnit(car) then
			return true
		end
		local position, reach = Convert.meters(car.root.Position), vector.magnitude(car.size)
		return opponents:near(position, reach) ~= nil
	end

	-- Both reasons to stand have to be over: the hold (race, violations) and the wait for the ground.
	local function stand(visit: Visit, car: Car, now: number)
		local root, waiting = car.root, car.waiting
		if waiting and now >= waiting.nextCheck then
			waiting.nextCheck = now + Release.INTERVAL
			local frame = root.CFrame
			local position = Convert.meters(frame.Position)
			local hasTerrain = world.network ~= nil
			local count = Release.count(serverRay, car.spec, {
				position = position,
				right = Convert.toVector(frame.RightVector),
				up = Convert.toVector(frame.UpVector),
				back = Convert.toVector(-frame.LookVector),
			}, world.low, world.high, hasTerrain)
			local total = if hasTerrain then #Release.around(position, world.low, world.high) else 0
			local waited = now - waiting.since
			local decision = Release.decide(count, waiting.device, total, waited)
			local device = waiting.device
			local state =
				`{math.round(waited * 10) / 10} s, server {count.floor} wheels {count.terrain}/{total} terrain, device {if device
					then `{device.floor} wheels {device.terrain} terrain`
					else "no report"}`
			if decision == "lost" then
				log:error(
					"streaming",
					`{visit.player.UserId}: no ground at {position}, moved to the first station ({state})`
				)
				car.heldUntil = nil
				place(visit, car, stationFrame(car.spec, car, 1), "corrected")
				return
			elseif decision == "wait" then
				if waited >= Release.LIMIT then
					if not waiting.warned then
						waiting.warned = true
						log:warn("streaming", `{visit.player.UserId}: still waits for the ground ({state})`)
					end
					if not car.ghost then
						car.ghost = true
						setSolid(car, false) -- the road belongs to the others now
					end
				end
			else
				car.waiting = nil
				if decision == "late" then
					log:warn("streaming", `{visit.player.UserId}: released without all terrain ({state})`)
				elseif waited > 2 then
					log:info("streaming", `{visit.player.UserId}: the ground came late ({state})`)
				end
			end
		end
		if car.waiting or now < (car.heldUntil or 0) then
			return
		end
		local reason = "released"
		if car.ghost then
			if isInside(car) then
				local since = car.blockedSince or now
				car.blockedSince = since
				if now - since >= Release.LIMIT then
					place(visit, car, stationFrame(car.spec, car, 1), "corrected") -- somebody parks there
				end
				return
			end
			car.ghost, car.blockedSince = nil, nil
			setSolid(car, true)
			reason = "returned"
		end
		car.heldUntil = nil
		root.Anchored = false
		place(visit, car, root.CFrame, reason)
	end

	-- Enters distance and running time into the record of the car.
	local function book(visit: Visit)
		local car, profile = visit.car, data:profile(visit.player)
		local owned = if car and profile then profile.cars[car.id] else nil
		if car and owned and car.runTime > 0 then
			owned.record = VehicleRecord.addUse(owned.record, car.distance / 1000, car.runTime)
			car.distance, car.runTime = 0, 0
		end
	end

	local function hasPermit(visit: Visit, car: Car, now: number): boolean
		local racing = director:isRacing(racerId(visit.player))
		local speed = vector.magnitude(Convert.meters(car.root.AssemblyLinearVelocity))
		local allowed, till = RollOut.permit(visit.permitUntil, racing, speed, now)
		visit.permitUntil = till
		return allowed or stands(car)
	end

	-- Every player with a car, for the police. Opponents of the server are not among them.
	local function suspects(): { PoliceHost.Suspect }
		local out: { PoliceHost.Suspect } = {}
		local now = os.clock()
		for player, visit in visits do
			local car = visit.car
			if car and car.released and car.root:IsDescendantOf(workspace) then
				table.insert(out, {
					id = player.UserId,
					root = car.root,
					size = car.size,
					body = car.vehicleId,
					colour = "as built", -- cars have one colour each so far
					plate = `{player.UserId}/{car.id}`,
					lamps = car.model:GetAttribute(Protocol.ATTRIBUTE_LIGHTS) == true,
					permit = hasPermit(visit, car, now),
					solid = not car.ghost,
				})
			end
		end
		return out
	end

	-- What the player may see of the garage, with the answer to the last request.
	local function showGarage(visit: Visit, action: string?, code: string?)
		local profile, car = data:profile(visit.player), visit.car
		if not profile then
			return
		end
		book(visit)
		local rated = if car then ratings:get(visit.player, car.vehicleId, car.setup, car.spec) else nil
		local message: Protocol.GarageUpdate = {
			garage = GarageDesk.view(profile, os.time(), data:isTemporary(visit.player)),
			index = if rated then rated.index else nil,
			rating = if rated then rated.rating else nil,
			answer = if action then { action = action, code = code } else nil,
		}
		garage:FireClient(visit.player, message)
	end

	-- One failing step must not keep the others from happening.
	local function attempt(visit: Visit, step: string, callback: () -> ())
		local ok, problem = pcall(callback)
		if not ok then
			log:error(step, `{visit.player.UserId}: {problem}`)
		end
	end

	-- forced: it was not the player who wanted that
	local function removeCar(visit: Visit, forced: boolean, evasion: EmergencyTypes.Evasion?)
		local car = visit.car
		if not car then
			return
		end
		attempt(visit, "police", function()
			if police and not closing then
				police:moved(visit.player.UserId, forced, evasion)
			end
		end)
		attempt(visit, "race", function()
			director:leave(racerId(visit.player), os.clock())
		end)
		if car.released then
			-- A crash a moment ago still counts.
			attempt(visit, "damage", function()
				car.damage:settle(os.clock())
			end)
		end
		attempt(visit, "record", function()
			book(visit)
		end)
		visit.car = nil
		car.model:Destroy()
	end

	local function spawnCar(visit: Visit)
		local player, now = visit.player, os.clock()
		visit.lastSpawn = now
		local profile = data:profile(player)
		local owned = if profile then GarageDesk.activeCar(profile) else nil
		if not profile or not owned then
			log:error("spawn", `{player.UserId}: no car to drive`)
			return
		end
		local id, setup = owned.record.catalogId, setupOf(owned)
		local tuned = VehicleSpecs.get(id, setup)
		if not tuned then
			log:error("spawn", `{player.UserId}: {id} cannot be built with "{setup}"`)
			setup = ""
		end
		local spec = tuned or assert(VehicleSpecs.get(id, ""), `vehicle "{id}" is missing from the catalogue`)
		local model = ChassisBuilder.build(spec)
		local root = model.PrimaryPart :: BasePart
		model:SetAttribute(Protocol.ATTRIBUTE_VEHICLE, id)
		model:SetAttribute(Protocol.ATTRIBUTE_SETUP, setup)
		model:SetAttribute(Protocol.ATTRIBUTE_OWNER, player.UserId)
		model.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
		local shell: { BasePart } = {}
		for _, part in model:GetChildren() do
			if part:IsA("BasePart") and part ~= root then
				table.insert(shell, part)
			end
		end
		local low, high = ChassisBuilder.extents(spec)
		local car: Car = {
			id = profile.activeCar :: string,
			vehicleId = id,
			setup = setup,
			distance = 0,
			runTime = 0,
			gas = 0,
			model = model,
			root = root,
			size = high - low,
			spec = spec,
			shell = shell,
			damage = CarDamage.new(model, root, spec, "full", owned.damage),
			released = false,
			nearCarUntil = 0,
			pushSpeed = 0,
			peakSpeed = 0,
			failures = 0,
		}
		setSolid(car, false)
		local frame = stationFrame(spec, car, 1)
		model:PivotTo(frame)
		local limits = MovementValidator.defaultLimits(MovementValidator.topSpeedBound(spec), world.low, world.high)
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
			placements = 0,
			nextRequest = 0,
			requesting = false,
			lastRequest = 0,
			stateLimiter = RateLimiter.new(DriverState.SEND_RATE * 1.5, 10, now),
			resetLimiter = RateLimiter.new(0.5, 3, now),
			impactLimiter = RateLimiter.new(30, 30, now),
			trafficLimiter = RateLimiter.new(4, 8, now),
			menuLimiter = RateLimiter.new(3, 8, now),
			permitUntil = 0,
			raceCars = {},
		}
		visits[player] = visit
		if not data:open(player) or visits[player] ~= visit then
			return -- left while loading
		end
		visit.active = true -- the next frame spawns the car
	end

	local function leave(player: Player)
		local visit = visits[player]
		if visit then
			visit.active = false
			attempt(visit, "race", function()
				director:settle(racerId(player))
			end)
			removeCar(visit, false) -- also settles an open police case, before the profile is closed
			ratings:forget(player)
			visits[player] = nil
			data:close(player)
		end
	end

	ready.OnServerEvent:Connect(function(player, number: unknown, floor: unknown, terrain: unknown)
		local visit = visits[player]
		local car = if visit then visit.car else nil
		if not visit or not car then
			return
		elseif car.released then
			local waiting = car.waiting
			local report = Release.parse(floor, terrain)
			if waiting and report and number == waiting.number then
				waiting.device = report
				waiting.nextCheck = 0 -- at once
			end
			return
		elseif number ~= nil then
			return -- about a car that is gone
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
		-- The complete state is for the driver only. The dents, which everybody sees, are an attribute of the model.
		damage:FireClient(player, car.model, car.damage.encoded)
		showGarage(visit)
	end)

	-- The end of a police case. Returns what he paid; the money moves here and nowhere else.
	local function charge(userId: number, outcome: Consequences.Outcome, level: number): number?
		local visit = visitOf(tostring(userId))
		local profile = if visit then data:profile(visit.player) else nil
		if closing or not visit or not profile then
			return nil
		end
		local due = Consequences.of(outcome, level, profile.money)
		if due.fine > 0 then
			local problem = Profile.debit(profile, due.fine, "police_fine", os.time())
			if problem then
				log:warn("police", `{userId}: fine of {due.fine} refused, {problem}`)
				return nil
			end
			showGarage(visit)
		end
		local car = visit.car
		if
			due.wait > 0
			and car
			and car.released
			and not stands(car)
			and not director:isRacing(racerId(visit.player))
		then
			car.heldUntil = os.clock() + due.wait
			if due.towed then
				place(visit, car, stationFrame(car.spec, car, 1), "towed")
			else
				place(visit, car, car.root.CFrame, "held")
			end
		end
		return due.fine
	end

	-- Actions on the driven car need it to stand in peace; buying does not touch it.
	local function refusal(visit: Visit, action: unknown): string?
		local car = visit.car
		if action == "buy" then
			return nil
		elseif director:isBusy(racerId(visit.player)) then
			return "already_racing"
		elseif car and not (vector.magnitude(Convert.meters(car.root.AssemblyLinearVelocity)) < STANDING) then
			return "stop_first"
		elseif car and stands(car) then
			return "no_car"
		end
		return nil
	end

	garage.OnServerEvent:Connect(function(player, action: unknown, subject: unknown, detail: unknown)
		local visit = visits[player]
		local profile = data:profile(player)
		if closing or not visit or not visit.active or not profile or type(action) ~= "string" then
			return
		elseif not RateLimiter.allow(visit.menuLimiter, os.clock()) then
			return
		elseif action == "view" then
			showGarage(visit)
			return
		end
		book(visit) -- a sale depends on the odometer
		local code = refusal(visit, action)
		if not code then
			local driven = visit.car
			if driven and driven.released and action ~= "buy" then
				driven.damage:settle(os.clock()) -- price and condition include a crash a moment ago
			end
			local answer = GarageDesk.request(profile, action, subject, detail, PlayerData.serial(), os.time())
			code = answer.code
			local car, active = visit.car, GarageDesk.activeCar(profile)
			if answer.changed and car and active then
				if car.id == profile.activeCar and car.setup == setupOf(active) then
					car.damage:adopt(active.damage)
				else
					removeCar(visit, false)
					visit.lastSpawn = -math.huge -- the next frame builds the other car
				end
			end
		end
		showGarage(visit, string.sub(action, 1, 20), code)
	end)

	raceRemote.OnServerEvent:Connect(function(player, kind: unknown, event: unknown)
		local visit, car = driver(player)
		local now = os.clock()
		if not visit or not car or not RateLimiter.allow(visit.menuLimiter, now) then
			return
		elseif kind == "enter" then
			local code = director:enter(racerId(player), event, now)
			if code then
				raceRemote:FireClient(player, { phase = "refused", code = code })
				return
			end
			for _, entered in events do
				if entered.id == event then
					local position = entered.grid[1].position
					visit.grid =
						{ position = position, nextRequest = now + GRID_INTERVAL, till = now + Director.LOBBY_TIME }
					requestGround(visit, position, true)
				end
			end
		elseif kind == "leave" then
			visit.grid = nil
			if director:quit(racerId(player), now) then
				clearStart(racerId(player), true)
			end
		end
	end)

	reset.OnServerEvent:Connect(function(player, kind: unknown, index: unknown)
		local visit, car = driver(player)
		if not visit or not car or os.clock() < (car.heldUntil or 0) then
			return
		end
		local request = Protocol.parseReset(kind, index, #world.stations)
		if not request or not RateLimiter.allow(visit.resetLimiter, os.clock()) then
			return
		end
		if request.kind == "station" then
			director:quit(racerId(player), os.clock())
			place(visit, car, stationFrame(car.spec, car, request.station), "station", true)
		else
			place(visit, car, uprightFrame(visit, car), "reset", true)
		end
	end)

	impact.OnServerEvent:Connect(function(player, payload: unknown)
		local visit, car = driver(player)
		local now = os.clock()
		if not visit or not car or not RateLimiter.allow(visit.impactLimiter, now) then
			return
		end
		car.damage:claim(payload, now, fastestNear(Convert.meters(car.root.Position), CLAIM_RADIUS, car.root))
	end)

	-- An untouched vehicle is not in the workspace; the report turns it into a wreck, and that is what `claim` finds.
	trafficHit.OnServerEvent:Connect(function(player, payload: unknown)
		local visit, car = driver(player)
		local now = os.clock()
		if not traffic or not visit or not car or not RateLimiter.allow(visit.trafficLimiter, now) then
			return
		end
		if
			car.released
			and not car.root.Anchored
			and traffic:report(payload, trafficDriver(visit, car), car.damage.recentSpeed, obstacles(), now)
		then
			noteNear(car, traffic:near(Convert.meters(car.root.Position), NEAR_CAR) or 0, now)
		end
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
		car.gas = state.throttle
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
			pushSpeed = car.pushSpeed,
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
		place(visit, car, uprightFrame(visit, car), "corrected")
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
			removeCar(visit, true, "mail")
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
		if stands(car) then
			stand(visit, car, now)
			return
		end
		local velocity = Convert.meters(root.AssemblyLinearVelocity)
		local speed = vector.magnitude(velocity)
		car.peakSpeed = if speed == speed then math.max(car.peakSpeed, speed) else math.huge
		if speed < 200 then
			car.distance += speed * dt
		end
		car.runTime += dt
		if car.runTime >= BOOKING_INTERVAL then
			book(visit)
		end
		local validator = visit.validator
		if now >= visit.nextRequest then
			visit.nextRequest = now + LookAhead.INTERVAL
			local grid = visit.grid
			if grid and now >= grid.till then
				visit.grid = nil
			elseif grid and now >= grid.nextRequest then
				grid.nextRequest = now + GRID_INTERVAL
				requestGround(visit, grid.position, true)
			elseif not visit.requesting then
				local time = LookAhead.time(now - visit.lastRequest)
				local ahead = LookAhead.point(world.network, Convert.meters(root.Position), velocity, time)
				if ahead then
					visit.lastRequest = now
					requestGround(visit, ahead, false)
				end
			end
		end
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
					noteNear(a, b.damage.recentSpeed, now)
					noteNear(b, a.damage.recentSpeed, now)
				end
			end
			local others, position = traffic, Convert.meters(a.root.Position)
			local speed = if others then others:near(position, NEAR_CAR) else nil
			if speed then
				noteNear(a, speed, now)
			end
			local rival = opponents:near(position, NEAR_CAR)
			if rival then
				noteNear(a, rival, now)
			end
		end
	end

	local nextWetness = 0
	local function stepTraffic(host: TrafficHost.TrafficHost, now: number, dt: number)
		local closed: { number } = {}
		for _, id in director:running() do
			for _, event in events do
				if event.id == id then
					table.move(event.edges or {}, 1, #(event.edges or {}), #closed + 1, closed)
				end
			end
		end
		host:close(closed)
		local sharedTime = workspace:GetServerTimeNow()
		if now >= nextWetness then
			nextWetness = now + 1
			host:setWetness(wetness(sharedTime))
		end
		host:step(sharedTime, now, dt, obstacles())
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
				removeCar(visit, true)
			end
		end
	end

	data = PlayerData.new({
		replaced = function(player)
			local visit = visits[player]
			local car = if visit then visit.car else nil
			if visit and car then
				car.distance, car.runTime = 0, 0 -- driven with the temporary car
				table.clear(visit.raceCars)
				removeCar(visit, true)
				visit.lastSpawn = -math.huge
			end
		end,
		lost = function(player)
			player:Kick(Localization.text("kick.profile_lost", Localization.language(player.LocaleId)))
		end,
		report = function(message)
			log:warn("profile", message)
		end,
	})
	ratings = Ratings.new(function(key)
		for _, visit in visits do
			local car = visit.car
			if car and Ratings.key(car.vehicleId, car.setup) == key then
				showGarage(visit)
			end
		end
	end, function(message)
		log:error("rating", message)
	end)
	-- Sends the cars away that do not start from here.
	local function clearGrid(position: vector, greenAt: number, except: Car?)
		for _, other in visits do
			local parked = other.car
			if
				parked
				and parked ~= except
				and parked.released
				and parked.heldUntil ~= greenAt
				and vector.magnitude(Convert.meters(parked.root.Position) - position) < GRID_CLEARANCE
			then
				place(other, parked, stationFrame(parked.spec, parked, 1), "cleared")
			end
		end
	end
	opponents = Opponents.new(world, events, {
		drivers = trafficDrivers,
		fastest = fastestNear,
		record = function(racer): (number, number)
			local visit = visitOf(racer)
			local profile = if visit then data:profile(visit.player) else nil
			local races, wins = 0, 0
			for _, owned in if profile then profile.cars else {} do
				races += owned.record.races
				wins += owned.record.wins
			end
			return races, wins
		end,
		weather = function()
			return if climate then Weather.at(climate, workspace:GetServerTimeNow() + weatherShift) else nil
		end,
		clearGrid = function(position, greenAt)
			clearGrid(position, greenAt)
		end,
		moved = function(racer)
			director:moved(racer)
		end,
		gone = function(racer, fault)
			director:leave(racer, os.clock(), fault)
		end,
		report = function(message)
			log:error("opponent", message)
		end,
		note = function(message)
			log:info("opponent", message)
		end,
		traffic = traffic,
	})
	-- Takes a car that is in the way at the start of a race to the first station
	function clearStart(racer: string, asked: boolean?)
		local visit = visitOf(racer)
		local car = if visit then visit.car else nil
		if visit and car and car.released then
			car.heldUntil = nil
			place(visit, car, stationFrame(car.spec, car, 1), "cleared", asked)
		end
	end
	director = Director.new(events, {
		guests = opponents.guests,
		idle = function(racer)
			clearStart(racer)
		end,
		tries = function(racer)
			local visit = visitOf(racer)
			local car = if visit then visit.car else nil
			return car ~= nil and car.gas > 0.1
		end,
		ticket = function(racer): (Director.Ticket?, string?)
			local visit = visitOf(racer)
			local car = if visit then visit.car else nil
			if not visit or not car or not car.released or car.ghost then
				return nil, "no_car"
			end
			local rated = ratings:get(visit.player, car.vehicleId, car.setup, car.spec)
			if not rated then
				return nil, "measuring"
			end
			return {
				rating = rated.rating,
				topSpeed = rated.topSpeed or MovementValidator.topSpeedBound(car.spec),
				quarterMile = rated.quarterMile,
			},
				nil
		end,
		grid = function(racer, event, spot, greenAt)
			local visit = visitOf(racer)
			local car = if visit then visit.car else nil
			if not visit or not car then
				error("no car")
			end
			clearGrid(spot.position, greenAt, car)
			visit.raceCars[event.id] = car.id
			car.heldUntil, car.gas = greenAt, 0
			local normal = World.normal(world, spot.position)
			place(visit, car, ChassisBuilder.restFrame(car.spec, spot.position, spot.heading, normal), "grid", true)
		end,
		position = function(racer)
			local visit = visitOf(racer)
			local car = if visit then visit.car else nil
			if not visit or not car then
				return nil
			elseif stands(car) then
				return Convert.meters(car.root.Position)
			end
			-- The client owns the car: only positions the validator had no objection to are evidence.
			local validator = visit.validator
			-- Right after a placement that is the place the server chose, so a gate just ahead still counts.
			return if validator then validator.accepted or validator.expected else nil
		end,
		waits = function(racer)
			local visit = visitOf(racer)
			local car = if visit then visit.car else nil
			return car ~= nil and (car.waiting ~= nil or car.ghost == true)
		end,
		wetness = function()
			return wetness(workspace:GetServerTimeNow())
		end,
		send = function(racer, message)
			local visit = visitOf(racer)
			if visit then
				raceRemote:FireClient(visit.player, message)
			end
		end,
		pay = function(racer, event, standing, reward, field)
			local visit = visitOf(racer)
			local profile = if visit then data:profile(visit.player) else nil
			if not visit or not profile then
				return
			end
			local date = os.time()
			local problem = if reward > 0 then Profile.credit(profile, reward, "race_prize", date) else nil
			if problem then
				log:warn("race", `{racer}: prize of {reward} refused, {problem}`)
			end
			local owned = profile.cars[visit.raceCars[event.id] or ""]
			if owned then
				local won = standing.place == 1 and field > 1 and standing.status == "finished"
				local lap: { track: string, time: number }? = if standing.time
					then { track = event.id, time = standing.time }
					else nil
				owned.record = VehicleRecord.addRace(owned.record, date, won, lap)
			end
			showGarage(visit)
		end,
		report = function(message)
			log:error("race", message)
		end,
	})

	local lastRaceError, lastTrafficError = -math.huge, -math.huge
	local sinceValidation = 0
	RunService.Heartbeat:Connect(function(dt)
		if closing then
			return
		end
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
		local ok, problem = pcall(director.step, director, now)
		if not ok and now - lastRaceError >= LOG_PAUSE then
			lastRaceError = now
			log:error("race", tostring(problem))
		end
		opponents:step(now, dt)
		if traffic then
			local fine, trouble = pcall(stepTraffic, traffic, now, dt)
			if not fine and now - lastTrafficError >= LOG_PAUSE then
				lastTrafficError = now
				log:error("traffic", tostring(trouble))
			end
		end
	end)

	Players.PlayerRemoving:Connect(leave)
	game:BindToClose(function()
		closing = true
		for player, visit in visits do
			attempt(visit, "race", function()
				director:settle(racerId(player))
			end)
			local car = visit.car
			if car and car.released then
				attempt(visit, "damage", function()
					car.damage:settle(os.clock())
				end)
			end
			attempt(visit, "record", function()
				book(visit)
			end)
		end
		data:closeAll()
	end)
	local started = os.clock()
	local primitives, ground, planting, houses = World.build(world)
	local folder = WorldBuilder.build(primitives, workspace)
	if planting then
		VegetationView.publish(planting, ReplicatedStorage)
	end
	local barriers: { Instance } = {}
	for _, part in folder:GetDescendants() do
		local material = part:GetAttribute(SurfaceTags.DAMAGE)
		if material and material ~= "ground" and material ~= "kerb" then
			table.insert(barriers, part)
		end
	end
	barrierRay.FilterDescendantsInstances = barriers
	log:info(
		"world",
		`{world.id}: {#primitives} parts ({folder:GetAttribute("SolidCount")} persistent, {#barriers} barriers) in {math.round(
			(os.clock() - started) * 1000
		)} ms`
	)
	if ground then
		-- Roads are parts and complete. The terrain follows, the surroundings of the players first.
		local spawn = world.stations[1].position
		task.spawn(function()
			local began = os.clock()
			local chunks, busy = TerrainBuilder.build(ground, function(): { vector }
				local places: { vector } = {}
				for _, visit in visits do
					local car = visit.car
					if car then
						local position = Convert.meters(car.root.Position)
						table.insert(places, position)
						local velocity = Convert.meters(car.root.AssemblyLinearVelocity)
						local ahead = LookAhead.point(world.network, position, velocity, LookAhead.time(0))
						if ahead then
							table.insert(places, ahead)
						end
					end
				end
				return if #places > 0 then places else { spawn }
			end)
			log:info(
				"world",
				`terrain: {chunks} chunks, {math.round(busy * 1000)} ms of work in {math.round(os.clock() - began)} s`
			)
		end)
	end
	if patrolled and traffic and world.network and ground and houses then
		police = PoliceHost.new(
			world.network,
			houses,
			function(x, z)
				return Ground.height(ground, x, z)
			end,
			streetSeed,
			traffic,
			{
				suspects = suspects,
				others = function()
					local out: { TrafficHost.Driver } = {}
					opponents:obstacles(out)
					return out
				end,
				conditions = function()
					local now = if climate
						then Weather.at(climate, workspace:GetServerTimeNow() + weatherShift)
						else nil
					return if now
						then { daylight = now.daylight, rain = now.rain, fog = now.fog }
						else { daylight = 1, rain = 0, fog = 0 }
				end,
				fine = charge,
				tell = function(userId, message)
					local visit = visitOf(tostring(userId))
					if visit then
						policeRemote:FireClient(visit.player, message)
					end
				end,
				report = function(message)
					log:error("police", message)
				end,
			}
		)
	end
	Players.PlayerAdded:Connect(join)
	for _, player in Players:GetPlayers() do
		task.spawn(join, player)
	end
end

return table.freeze(GameServer)
