--!strict
--[[
	Civilian traffic of one server. Undamaged vehicles exist only as numbers: the server simulates them and sends
	snapshots, every client draws and collides with its own copies. A vehicle that is hit leaves the simulation and
	becomes a physical wreck in the workspace that everybody sees, until nobody is near any more.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local EmergencyConfig = require("@game/ReplicatedStorage/Redline/world/emergency/EmergencyConfig")
local Footprint = require("@game/ReplicatedStorage/Redline/shared/Footprint")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RoadTypes = require("@game/ReplicatedStorage/Redline/world/roads/RoadTypes")
local Sight = require("@game/ReplicatedStorage/Redline/world/racing_ai/Sight")
local Traffic = require("@game/ReplicatedStorage/Redline/world/traffic/Traffic")
local TrafficBody = require("@game/ReplicatedStorage/Redline/roblox/TrafficBody")
local TrafficCodec = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficCodec")
local TouchWatch = require("@game/ReplicatedStorage/Redline/network/TouchWatch")
local TrafficReport = require("@game/ReplicatedStorage/Redline/network/TrafficReport")
local TrafficTypes = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficTypes")
local VehicleKinds = require("@game/ReplicatedStorage/Redline/world/traffic/VehicleKinds")
local WreckGuard = require("@game/ReplicatedStorage/Redline/network/WreckGuard")

-- player: nil for a car of the server; it is an obstacle, but nobody watches from there.
export type Driver = { player: Player?, root: BasePart, size: vector, id: number }
-- A car of the police. It looks like a vehicle of the traffic to clients, opponents and other vehicles, but PoliceHost
-- moves it. indicator: 0 = no light, 1 = lamps on the roof, 2 = and siren
export type PatrolCar = {
	id: number, -- FIRST_UNIT..255
	kind: number,
	colour: number,
	position: vector,
	heading: number,
	pitch: number,
	roll: number,
	speed: number,
	brake: boolean,
	indicator: number,
	body: VehicleKinds.Kind,
}
-- A player's car met a vehicle; seen from above, velocity of the vehicle before
export type Hit = { player: number, unit: boolean, shape: Footprint.Footprint, velocity: vector }
type Wreck = {
	model: Model,
	root: BasePart,
	id: number,
	since: number,
	size: vector,
	owner: Player?, -- whose machine moves it
	guard: WreckGuard.State,
	frame: CFrame, -- last pose without objection
}
type Fields = {
	_world: TrafficTypes.World,
	_remote: UnreliableRemoteEvent,
	folder: Instance,
	_wrecks: { Wreck },
	_since: number,
	_closed: string,
	units: { PatrolCar },
	hits: { Hit }, -- until PoliceHost takes them; none while it does not run
	-- Set by PoliceHost: called right before each step; may this player be told about the unit; the velocity of his car
	-- before it met the unit
	before: ((sharedTime: number, now: number, dt: number) -> ())?,
	shows: ((player: number, unit: number) -> boolean)?,
	impactVelocity: ((player: number, unit: PatrolCar) -> vector)?,
}

local TrafficHost = {}
TrafficHost.__index = TrafficHost
export type TrafficHost = typeof(setmetatable({} :: Fields, TrafficHost))

local INTERVAL = 0.1 -- s between steps and snapshots
local REACH = 420 -- m around a player that he hears of; beyond the despawn distance
local WRECK_TIME, WRECK_CLEAR = 45, 40 -- s a wreck stays; m without players that let it vanish
local WRECK_LIMIT = 180 -- s, then it goes in any case
local WRECK_MAX = 8
local OWNER_TIME = 5 -- s the driver who hit it moves the wreck, then the server
TrafficHost.FIRST_UNIT = 241 -- ids below belong to the traffic, see Population
-- m/s against each other: slower nobody pushes a unit out of service, whatever does counts as a collision. The client asks
-- for a little more.
local UNIT_CLOSING = EmergencyConfig.COLLISION
local OWNER_CLEAR = 8 -- m to the car of anybody else; closer the server moves it

-- The clients wait for it, also when the streets are empty.
function TrafficHost.folder(parent: Instance): Folder
	local folder = Instance.new("Folder")
	folder.Name = Protocol.TRAFFIC_FOLDER
	folder.Parent = parent
	return folder
end

function TrafficHost.new(
	net: RoadTypes.Network,
	seed: number,
	remote: UnreliableRemoteEvent,
	parent: Instance,
	empty: boolean? -- no traffic, only what PoliceHost adds
): TrafficHost
	local folder = TrafficHost.folder(parent)
	return setmetatable(
		{
			_world = Traffic.new(net, { seed = seed, cap = if empty then 0 else nil }),
			_remote = remote,
			folder = folder,
			_wrecks = {},
			_since = 0,
			_closed = "",
			units = {},
			hits = {},
		} :: Fields,
		TrafficHost
	)
end

local function remove(self: TrafficHost, index: number)
	local wreck = table.remove(self._wrecks, index) :: Wreck
	Traffic.forget(self._world, wreck.id)
	wreck.model:Destroy()
end

local function distance(root: BasePart, position: vector): number
	return vector.magnitude(Convert.meters(root.Position) - position)
end

-- The one that is farthest from everybody
local function makeRoom(self: TrafficHost, drivers: { Driver })
	local index, most = 1, -1
	for i, item in self._wrecks do
		local nearest = math.huge
		for _, driver in drivers do
			nearest = math.min(nearest, distance(driver.root, Convert.meters(item.root.Position)))
		end
		if nearest > most then
			index, most = i, nearest
		end
	end
	remove(self, index)
end

-- A wreck that two drivers can touch, or that moves like none, belongs to the server.
local function watch(self: TrafficHost, item: Wreck, drivers: { Driver }, now: number, dt: number)
	local position = Convert.meters(item.root.Position)
	local pusher, crowded = 0, false
	for _, driver in drivers do
		local gap = distance(driver.root, position)
		if gap < OWNER_CLEAR + item.size.z / 2 then
			pusher = math.max(pusher, vector.magnitude(Convert.meters(driver.root.AssemblyLinearVelocity)))
			crowded = crowded or driver.player ~= item.owner
		end
	end
	for _, other in self._wrecks do
		if other ~= item and distance(other.root, position) < (other.size.z + item.size.z) / 2 + 2 then
			local passed = WreckGuard.passedOn(vector.magnitude(Convert.meters(other.root.AssemblyLinearVelocity)))
			pusher = math.max(pusher, passed)
		end
	end
	local speed = vector.magnitude(Convert.meters(item.root.AssemblyLinearVelocity))
	local fine = WreckGuard.step(item.guard, position, speed, pusher, dt)
	if item.owner and (not fine or crowded or now - item.since > OWNER_TIME) then
		item.owner = nil
		item.root:SetNetworkOwner(nil)
	end
	if fine then
		item.frame = item.model:GetPivot()
	else
		item.model:PivotTo(item.frame)
		item.root.AssemblyLinearVelocity = Vector3.zero
		item.root.AssemblyAngularVelocity = Vector3.zero
		item.guard = WreckGuard.new(Convert.meters(item.root.Position), pusher)
	end
end

local function wreck(
	self: TrafficHost,
	v: TrafficTypes.Vehicle | PatrolCar,
	position: vector,
	heading: number,
	velocity: vector,
	speed: number, -- of the fastest of those that met
	owner: Player?,
	drivers: { Driver },
	now: number
)
	if #self._wrecks >= WRECK_MAX then
		makeRoom(self, drivers)
	end
	local model = TrafficBody.new(v.kind, v.colour)
	model:SetAttribute(Protocol.ATTRIBUTE_TRAFFIC, v.id)
	model:PivotTo(TrafficBody.frame(v.kind, position, heading, v.pitch, v.roll))
	model.Parent = self.folder
	TrafficBody.release(model, velocity)
	local root = model.PrimaryPart :: BasePart
	if owner then
		-- His car pushes it: with one owner for both, the collision is one calculation.
		root:SetNetworkOwner(owner)
	end
	local body = v.body
	table.insert(self._wrecks, {
		model = model,
		root = root,
		id = v.id,
		since = now,
		size = vector.create(body.width, body.height, body.length),
		owner = owner,
		guard = WreckGuard.new(Convert.meters(root.Position), speed),
		frame = model:GetPivot(),
	})
end

local function clean(self: TrafficHost, drivers: { Driver }, now: number, dt: number)
	for i = #self._wrecks, 1, -1 do
		local item = self._wrecks[i]
		local root, age = item.root, now - item.since
		if not root:IsDescendantOf(self.folder) then
			remove(self, i) -- fell out of the world
			continue
		end
		watch(self, item, drivers, now, dt)
		local p = root.Position
		local alone = true
		for _, driver in drivers do
			if vector.magnitude(Convert.meters(driver.root.Position - p)) < WRECK_CLEAR then
				alone = false
			end
		end
		if age > WRECK_LIMIT or (age > WRECK_TIME and alone) then
			remove(self, i)
		end
	end
end

local function shapeOfVehicle(v: TrafficTypes.Vehicle | PatrolCar): Footprint.Footprint
	return {
		position = v.position,
		heading = v.heading,
		halfWidth = v.body.width / 2,
		halfLength = v.body.length / 2,
	}
end

-- What one player may be told, the units first: a full snapshot must not lose them
local function listFor(self: TrafficHost, player: number): { TrafficTypes.Vehicle }
	local shows = self.shows
	if not shows or #self.units == 0 then
		return self._world.vehicles
	end
	local list: { any } = {}
	for _, unit in self.units do
		if shows(player, unit.id) then
			table.insert(list, unit)
		end
	end
	return if #list == 0
		then self._world.vehicles
		else table.move(self._world.vehicles, 1, #self._world.vehicles, #list + 1, list)
end

-- sharedTime: workspace:GetServerTimeNow(), the clock of signals and trains.
function TrafficHost.step(self: TrafficHost, sharedTime: number, now: number, dt: number, drivers: { Driver })
	self._since += dt
	if self._since < INTERVAL then
		return
	end
	local elapsed = self._since
	self._since = 0
	local before = self.before
	if before then
		before(sharedTime, now, elapsed)
	end
	clean(self, drivers, now, elapsed)
	local viewers: { vector }, obstacles: { TrafficTypes.Obstacle } = {}, {}
	local byId: { [number]: Driver } = {}
	local function add(root: BasePart, size: vector, id: number?)
		local look = root.CFrame.LookVector
		table.insert(obstacles, {
			id = id,
			-- The core wants the point on the road below the body
			position = Convert.meters(root.Position) - vector.create(0, 0.5, 0),
			velocity = Convert.meters(root.AssemblyLinearVelocity),
			size = size,
			heading = math.atan2(-look.X, -look.Z),
		})
	end
	for _, driver in drivers do
		if driver.player then
			table.insert(viewers, Convert.meters(driver.root.Position))
		end
		byId[driver.id] = driver
		add(driver.root, driver.size, driver.id)
	end
	for _, item in self._wrecks do
		add(item.root, item.size)
	end
	for _, unit in self.units do
		local body = unit.body
		table.insert(obstacles, {
			id = -1000 - unit.id, -- like a car whose own screen reports: only a lasting overlap is a crash
			position = unit.position,
			velocity = Footprint.axes(unit.heading) * unit.speed,
			size = vector.create(body.width, body.height, body.length),
			heading = unit.heading,
		})
	end
	Traffic.step(self._world, sharedTime, elapsed, viewers, obstacles)
	for _, event in self._world.events do
		local v = event.vehicle
		local driver = if event.obstacleId then byId[event.obstacleId] else nil
		if driver and driver.player and self.before then
			table.insert(
				self.hits,
				{ player = driver.id, unit = false, shape = shapeOfVehicle(v), velocity = event.velocity }
			)
		end
		local own = if driver then vector.magnitude(Convert.meters(driver.root.AssemblyLinearVelocity)) else 0
		local speed = math.max(own, v.speed, vector.magnitude(event.velocity))
		wreck(
			self,
			v,
			v.position,
			v.heading,
			event.velocity,
			speed,
			if driver then driver.player else nil,
			drivers,
			now
		)
	end
	for _, driver in drivers do
		if driver.player then
			local position = Convert.meters(driver.root.Position)
			self._remote:FireClient(
				driver.player,
				TrafficCodec.encode(sharedTime, listFor(self, driver.id), position, REACH)
			)
		end
	end
end

local function shapeOf(driver: Driver): Footprint.Footprint
	local look = driver.root.CFrame.LookVector
	return {
		position = Convert.meters(driver.root.Position),
		heading = math.atan2(-look.X, -look.Z),
		halfWidth = driver.size.x / 2,
		halfLength = driver.size.z / 2,
	}
end

-- Does it stand in a car of the police?
function TrafficHost.onUnit(self: TrafficHost, driver: Driver): boolean
	local mine = shapeOf(driver)
	for _, unit in self.units do
		local theirs = shapeOfVehicle(unit)
		if math.abs(theirs.position.y - mine.position.y) < 3 and Footprint.touching(mine, theirs, 0.2) then
			return true
		end
	end
	return false
end

-- The driver's screen shows a collision. True when the vehicle is a wreck now.
function TrafficHost.report(
	self: TrafficHost,
	payload: unknown,
	driver: Driver,
	carSpeed: number, -- highest of the last moment
	drivers: { Driver },
	now: number
): boolean
	local report = TrafficReport.decode(payload)
	if not report then
		return false
	end
	local index: number? = nil
	for i, unit in self.units do
		index = if unit.id == report.id then i else index
	end
	local candidates: { any } = if index then { self.units[index] } else self._world.vehicles
	for _, v in candidates :: { TrafficTypes.Vehicle } do
		if v.id == report.id then
			local vehicle: TrafficReport.Body = {
				shape = shapeOfVehicle(v),
				velocity = Footprint.axes(v.heading) * v.speed,
			}
			local others: { Footprint.Footprint } = {}
			for _, other in drivers do
				if other.player ~= driver.player then
					table.insert(others, shapeOf(other))
				end
			end
			local car: TrafficReport.Body =
				{ shape = shapeOf(driver), velocity = Convert.meters(driver.root.AssemblyLinearVelocity) }
			local impactVelocity = self.impactVelocity
			if index and impactVelocity then
				car.velocity = impactVelocity(driver.id, self.units[index])
			end
			if not TrafficReport.isPlausible(report, vehicle, car, others) then
				return false
			end
			if index then
				local toward = TouchWatch.normal(car.shape, vehicle.shape)
				if vector.dot(car.velocity - vehicle.velocity, toward) < UNIT_CLOSING then
					return false
				end
				table.remove(self.units, index) -- out of service, PoliceHost misses it in its next step
			else
				Traffic.release(self._world, v.id)
			end
			if self.before then
				table.insert(
					self.hits,
					{ player = driver.id, unit = index ~= nil, shape = shapeOfVehicle(v), velocity = vehicle.velocity }
				)
			end
			local forward = Footprint.axes(report.heading)
			wreck(
				self,
				v,
				report.position,
				report.heading,
				forward * v.speed,
				math.max(carSpeed, v.speed),
				driver.player,
				drivers,
				now
			)
			return true
		end
	end
	return false
end

-- Makes room for a car that is about to be placed here.
-- Units stay: nobody takes them off the road by placing a car beside them.
function TrafficHost.clear(self: TrafficHost, position: vector, radius: number)
	for i = #self._world.vehicles, 1, -1 do
		local v = self._world.vehicles[i]
		if vector.magnitude(v.position - position) < radius then
			Traffic.release(self._world, v.id)
			Traffic.forget(self._world, v.id)
		end
	end
	for i = #self._wrecks, 1, -1 do
		if vector.magnitude(Convert.meters(self._wrecks[i].root.Position) - position) < radius then
			remove(self, i)
		end
	end
end

-- Is this number still on a wreck?
function TrafficHost.isWreck(self: TrafficHost, id: number): boolean
	for _, item in self._wrecks do
		if item.id == id then
			return true
		end
	end
	return false
end

-- Highest speed of traffic within `radius`, nil when there is none.
function TrafficHost.near(self: TrafficHost, position: vector, radius: number): number?
	local fastest: number? = nil
	for _, v in self._world.vehicles do
		if vector.magnitude(v.position - position) < radius then
			fastest = math.max(fastest or 0, v.speed)
		end
	end
	for _, unit in self.units do
		if vector.magnitude(unit.position - position) < radius then
			fastest = math.max(fastest or 0, unit.speed)
		end
	end
	for _, item in self._wrecks do
		if vector.magnitude(Convert.meters(item.root.Position) - position) < radius then
			fastest = math.max(fastest or 0, vector.magnitude(Convert.meters(item.root.AssemblyLinearVelocity)))
		end
	end
	return fastest
end

-- What an opponent sees of the traffic: vehicles and wrecks as in world/racing_ai/Sight.
function TrafficHost.bodies(self: TrafficHost): { Sight.Car }
	local out: { Sight.Car } = {}
	local function add(v: TrafficTypes.Vehicle | PatrolCar)
		local forward = Footprint.axes(v.heading)
		table.insert(out, {
			id = `traffic:{v.id}`,
			position = v.position,
			velocity = forward * v.speed,
			back = -forward,
			halfWidth = v.body.width / 2,
			halfLength = v.body.length / 2,
		})
	end
	for _, v in self._world.vehicles do
		add(v)
	end
	for _, unit in self.units do
		add(unit)
	end
	for _, item in self._wrecks do
		table.insert(out, {
			id = `traffic:{item.id}`,
			position = Convert.meters(item.root.Position),
			velocity = Convert.meters(item.root.AssemblyLinearVelocity),
			back = -Convert.toVector(item.root.CFrame.LookVector),
			halfWidth = item.size.x / 2,
			halfLength = item.size.z / 2,
		})
	end
	return out
end

-- Streets of running races are closed to traffic.
function TrafficHost.close(self: TrafficHost, edges: { number })
	local key = table.concat(edges, ",")
	if key ~= self._closed then
		self._closed = key
		Traffic.setClosed(self._world, edges)
	end
end

-- For the police: changes with every new set of barriers; closed edges, blocked junctions
function TrafficHost.barriers(self: TrafficHost): (string, { [number]: boolean }, { [number]: boolean })
	return self._closed, self._world.closed, self._world.blockedNode
end

-- Water on the road, 0 = dry to 1 = soaked
function TrafficHost.setWetness(self: TrafficHost, wetness: number)
	Traffic.setWetness(self._world, wetness)
end

return table.freeze(TrafficHost)
