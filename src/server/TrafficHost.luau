--!strict
--[[
	Civilian traffic of one server. Undamaged vehicles exist only as numbers: the server simulates them and sends
	snapshots, every client draws and collides with its own copies. A vehicle that is hit leaves the simulation and
	becomes a physical wreck in the workspace that everybody sees, until nobody is near any more.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RoadTypes = require("@game/ReplicatedStorage/Redline/world/roads/RoadTypes")
local Traffic = require("@game/ReplicatedStorage/Redline/world/traffic/Traffic")
local TrafficBody = require("@game/ReplicatedStorage/Redline/roblox/TrafficBody")
local TrafficCodec = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficCodec")
local TrafficReport = require("@game/ReplicatedStorage/Redline/network/TrafficReport")
local TrafficTypes = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficTypes")

export type Driver = { player: Player, root: BasePart, size: vector, id: number }
type Wreck = { model: Model, root: BasePart, id: number, since: number, size: vector }
type Fields = {
	_world: TrafficTypes.World,
	_remote: UnreliableRemoteEvent,
	folder: Instance,
	_wrecks: { Wreck },
	_since: number,
	_closed: string,
}

local TrafficHost = {}
TrafficHost.__index = TrafficHost
export type TrafficHost = typeof(setmetatable({} :: Fields, TrafficHost))

local INTERVAL = 0.1 -- s between steps and snapshots
local REACH = 420 -- m around a player that he hears of; beyond the despawn distance
local WRECK_TIME, WRECK_CLEAR = 45, 40 -- s a wreck stays; m without players that let it vanish
local WRECK_LIMIT = 180 -- s, then it goes in any case
local WRECK_MAX = 8
local WRECK_SPEED = 70 -- m/s, faster only a manipulated client moves it

function TrafficHost.new(
	net: RoadTypes.Network,
	seed: number,
	remote: UnreliableRemoteEvent,
	parent: Instance
): TrafficHost
	local folder = Instance.new("Folder")
	folder.Name = Protocol.TRAFFIC_FOLDER
	folder.Parent = parent
	return setmetatable(
		{
			_world = Traffic.new(net, { seed = seed }),
			_remote = remote,
			folder = folder,
			_wrecks = {},
			_since = 0,
			_closed = "",
		} :: Fields,
		TrafficHost
	)
end

local function remove(self: TrafficHost, index: number)
	local wreck = table.remove(self._wrecks, index) :: Wreck
	Traffic.forget(self._world, wreck.id)
	wreck.model:Destroy()
end

local function wreck(
	self: TrafficHost,
	v: TrafficTypes.Vehicle,
	position: vector,
	heading: number,
	velocity: vector,
	owner: Player?,
	now: number
)
	if #self._wrecks >= WRECK_MAX then
		remove(self, 1)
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
	})
end

local function clean(self: TrafficHost, drivers: { Driver }, now: number)
	for i = #self._wrecks, 1, -1 do
		local item = self._wrecks[i]
		local root, age = item.root, now - item.since
		if not root:IsDescendantOf(self.folder) then
			remove(self, i) -- fell out of the world
			continue
		end
		local p, v = root.Position, root.AssemblyLinearVelocity
		local alone = true
		for _, driver in drivers do
			if vector.magnitude(Convert.meters(driver.root.Position - p)) < WRECK_CLEAR then
				alone = false
			end
		end
		local sane = vector.magnitude(Convert.meters(v)) < WRECK_SPEED
		if not sane or age > WRECK_LIMIT or (age > WRECK_TIME and alone) then
			remove(self, i)
		end
	end
end

-- sharedTime: workspace:GetServerTimeNow(), the clock of signals and trains.
function TrafficHost.step(self: TrafficHost, sharedTime: number, now: number, dt: number, drivers: { Driver })
	self._since += dt
	if self._since < INTERVAL then
		return
	end
	local elapsed = self._since
	self._since = 0
	clean(self, drivers, now)
	local viewers: { vector }, obstacles: { TrafficTypes.Obstacle } = {}, {}
	local byId: { [number]: Player } = {}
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
		table.insert(viewers, Convert.meters(driver.root.Position))
		byId[driver.id] = driver.player
		add(driver.root, driver.size, driver.id)
	end
	for _, item in self._wrecks do
		add(item.root, item.size)
	end
	Traffic.step(self._world, sharedTime, elapsed, viewers, obstacles)
	for _, event in self._world.events do
		local v = event.vehicle
		local owner = if event.obstacleId then byId[event.obstacleId] else nil
		wreck(self, v, v.position, v.heading, event.velocity, owner, now)
	end
	for i, driver in drivers do
		self._remote:FireClient(driver.player, TrafficCodec.encode(sharedTime, self._world.vehicles, viewers[i], REACH))
	end
end

-- The driver's screen shows a collision. True when the vehicle is a wreck now.
function TrafficHost.report(self: TrafficHost, payload: unknown, driver: Driver, carSpeed: number, now: number): boolean
	local report = TrafficReport.decode(payload)
	if not report then
		return false
	end
	for _, v in self._world.vehicles do
		if v.id == report.id then
			local car = Convert.meters(driver.root.Position)
			if not TrafficReport.isPlausible(report, v.position, v.speed, v.body.length, car, carSpeed) then
				return false
			end
			local forward = vector.create(-math.sin(report.heading), 0, -math.cos(report.heading))
			Traffic.release(self._world, v.id)
			wreck(self, v, report.position, report.heading, forward * v.speed, driver.player, now)
			return true
		end
	end
	return false
end

-- Makes room for a car that is about to be placed here.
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

-- Highest speed of traffic within `radius`, nil when there is none.
function TrafficHost.near(self: TrafficHost, position: vector, radius: number): number?
	local fastest: number? = nil
	for _, v in self._world.vehicles do
		if vector.magnitude(v.position - position) < radius then
			fastest = math.max(fastest or 0, v.speed)
		end
	end
	for _, item in self._wrecks do
		if vector.magnitude(Convert.meters(item.root.Position) - position) < radius then
			fastest = math.max(fastest or 0, vector.magnitude(Convert.meters(item.root.AssemblyLinearVelocity)))
		end
	end
	return fastest
end

-- Streets of running races are closed to traffic.
function TrafficHost.close(self: TrafficHost, edges: { number })
	local key = table.concat(edges, ",")
	if key ~= self._closed then
		self._closed = key
		Traffic.setClosed(self._world, edges)
	end
end

return table.freeze(TrafficHost)
