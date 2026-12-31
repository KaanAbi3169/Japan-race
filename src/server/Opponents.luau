--!strict
--!native
--[[
	Opponents of the server in the races of the players (world/racing_ai). Every one is a complete car: the same body,
	vehicle simulation, damage and referee as for a player, only that this server owns it and a Driver holds the wheel.

	Life of a car: built and held on its grid place -> green -> race -> removed a few seconds after the finish, after
	giving up or after the end of the race. The Director decides about the race (`guests` below), this module about
	the car. Physics run in PreSimulation and PostSimulation, everything slower in `step`.
]]
local CarDamage = require("./CarDamage")
local Catalog = require("@game/ReplicatedStorage/Redline/vehicles/Catalog")
local ChassisAdapter = require("@game/ReplicatedStorage/Redline/roblox/ChassisAdapter")
local ChassisBuilder = require("@game/ReplicatedStorage/Redline/roblox/ChassisBuilder")
local CollectionService = game:GetService("CollectionService")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Courses = require("@game/ReplicatedStorage/Redline/world/racing_ai/Courses")
local DamageSettings = require("@game/ReplicatedStorage/Redline/damage/Settings")
local DamageState = require("@game/ReplicatedStorage/Redline/damage/State")
local DamageTypes = require("@game/ReplicatedStorage/Redline/damage/Types")
local Director = require("@game/ReplicatedStorage/Redline/race/Director")
local Driver = require("@game/ReplicatedStorage/Redline/world/racing_ai/Driver")
local Events = require("@game/ReplicatedStorage/Redline/race/Events")
local ImpactReport = require("@game/ReplicatedStorage/Redline/network/ImpactReport")
local Lineup = require("@game/ReplicatedStorage/Redline/race/Lineup")
local Pace = require("@game/ReplicatedStorage/Redline/world/racing_ai/Pace")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RunService = game:GetService("RunService")
local Sight = require("@game/ReplicatedStorage/Redline/world/racing_ai/Sight")
local TrafficHost = require("./TrafficHost")
local VehicleSpecs = require("@game/ReplicatedStorage/Redline/roblox/VehicleSpecs")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")
local World = require("@game/ReplicatedStorage/Redline/world/World")

export type Host = {
	-- Cars of the players on the road, also standing ones
	drivers: () -> { TrafficHost.Driver },
	-- Highest recent speed of what is near, opponents included
	fastest: (position: vector, radius: number, except: BasePart) -> number,
	record: (id: string) -> (number, number), -- races and wins of a player
	weather: () -> Weather.State?,
	clearGrid: (position: vector, greenAt: number) -> (), -- sends parked cars of players away
	moved: (id: string) -> (), -- this module moved the car
	gone: (id: string, fault: boolean) -> (), -- his car is no longer there. fault: not by his own doing
	report: (message: string) -> (), -- an error
	note: (message: string) -> (),
	traffic: TrafficHost.TrafficHost?,
}
type Car = {
	id: string,
	number: number,
	event: string,
	spec: PhysicsTypes.VehicleSpec,
	size: vector,
	model: Model,
	root: BasePart,
	adapter: ChassisAdapter.ChassisAdapter,
	damage: CarDamage.CarDamage,
	driver: Driver.Driver,
	body: Sight.Car, -- how the others see him
	greenAt: number,
	removeAt: number,
	impact: DamageTypes.Impact?, -- hardest since the last report
	failures: number,
}
type Fields = {
	_world: World.World,
	_host: Host,
	_wanted: number, -- cars on a grid, players included
	_courses: { [string]: Courses.Prepared },
	_shelter: Weather.Shelter,
	_cars: { Car },
	_players: { [number]: Sight.Car },
	_seen: { Sight.Car },
	_traffic: { Sight.Car },
	_weather: Weather.State?,
	_nextLook: number,
	_nextWater: number,
	_nextState: number,
	_count: number, -- cars so far, for the ids
	_cost: number, -- s of work per car and frame
	_spent: number, -- s in the present frame
	guests: Director.Guests,
}

local CLAIM_RADIUS = 15 -- m around a car in which others count for the speed of a hit

local Opponents = {}
Opponents.__index = Opponents
export type Opponents = typeof(setmetatable({} :: Fields, Opponents))

Opponents.ATTRIBUTE = "Opponents" -- on the workspace: cars on a grid, 0 = players only
Opponents.ATTRIBUTE_NAME = "DriverName" -- on a car: localisation key
local GRID = 6 -- cars on a grid with the players, if nothing else is asked for
local MOST = 10 -- on the server at once
local BUDGET = 0.002 -- s of a frame for all of them, of the 10 ms in PERFORMANCE_BUDGETS.md
local AFTER_FINISH, AFTER_GIVING_UP = 6, 3 -- s until the car is taken away; the first is enough to roll out
local LOOK, WATER, STATE = 0.1, 1, 1 / 15 -- s between looks at weather and traffic, at the water, attributes
local MAX_FAILURES = 5
-- m around the car of a player: his device shows the opponent where he was a moment ago, and this server the player,
-- so the two meet although neither side sees it coming
local BLUR = vector.create(0.3, 0, 0.6)

local function see(body: Sight.Car, root: BasePart)
	local frame = root.CFrame
	body.position = Convert.meters(frame.Position)
	body.velocity = Convert.meters(root.AssemblyLinearVelocity)
	body.back = Convert.toVector(frame.ZVector)
end

local function newBody(id: number | string, size: vector): Sight.Car
	return {
		id = id,
		position = vector.zero,
		velocity = vector.zero,
		back = vector.create(0, 0, 1),
		halfWidth = size.x / 2,
		halfLength = size.z / 2,
	}
end

local function find(self: Opponents, id: string): Car?
	for _, car in self._cars do
		if car.id == id then
			return car
		end
	end
	return nil
end

local function remove(self: Opponents, car: Car)
	local index = table.find(self._cars, car)
	if index then
		table.remove(self._cars, index)
	end
	car.model:Destroy()
	-- Without effect once he is no longer in a race
	self._host.gone(car.id, car.driver.state ~= "retired")
end

-- Puts the car somewhere: no old speeds, no phantom crash.
local function put(self: Opponents, car: Car, position: vector, heading: number, clearance: number)
	local traffic = self._host.traffic
	if traffic then
		traffic:clear(position, clearance)
	end
	car.damage:placed(os.clock())
	car.model:PivotTo(ChassisBuilder.restFrame(car.spec, position, heading, World.normal(self._world, position)))
	car.root.AssemblyLinearVelocity = Vector3.zero
	car.root.AssemblyAngularVelocity = Vector3.zero
	car.adapter:reset()
	car.impact = nil
end

local function build(self: Opponents, guest: Lineup.Guest, event: Events.Event, greenAt: number): Car
	local spec = assert(VehicleSpecs.get(guest.car, ""), `no car {guest.car}`)
	local course = self._courses[event.id]
		or Courses.prepare(self._world, event.id, event.course.circuit, event.course.gates)
	self._courses[event.id] = course
	local model = ChassisBuilder.build(spec)
	local root = model.PrimaryPart :: BasePart
	model:SetAttribute(Protocol.ATTRIBUTE_VEHICLE, guest.car)
	model:SetAttribute(Protocol.ATTRIBUTE_SETUP, "")
	model:SetAttribute(Opponents.ATTRIBUTE_NAME, guest.name)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	self._count += 1
	local id = `opponent:{self._count}`
	local low, high = ChassisBuilder.extents(spec)
	local car: Car = {
		id = id,
		number = self._count,
		event = event.id,
		spec = spec,
		size = high - low,
		model = model,
		root = root,
		adapter = ChassisAdapter.new(model, spec, World.newRefine(self._world), self._host.report),
		damage = CarDamage.new(model, root, spec, "full", DamageState.new()),
		driver = Driver.new({
			ribbon = course.ribbon,
			line = course.line,
			spec = spec,
			figures = Pace.figures(spec, assert(Catalog.performance(guest.car))),
			skill = guest.skill,
			seed = guest.seed,
			greenAt = greenAt,
			laps = event.laps,
			water = if self._weather then self._weather.waterDepth else 0,
		}),
		body = newBody(id, high - low),
		greenAt = greenAt,
		removeAt = math.huge,
		failures = 0,
	}
	car.adapter.impacts:connect(function(impact)
		local before = car.impact
		local function closing(i: DamageTypes.Impact): number
			return -vector.dot(i.relativeVelocity, i.normal)
		end
		if not before or closing(impact) > closing(before) then
			car.impact = impact
		end
	end)
	return car
end

-- How many opponents may still come
local function room(self: Opponents, players: number): number
	local most = MOST
	if self._cost > 0 then
		most = math.clamp(math.floor(BUDGET / self._cost), 1, MOST)
	end
	return math.max(math.min(self._wanted - players, most - #self._cars), 0)
end

local function newGuests(self: Opponents): Director.Guests
	return {
		fill = function(event, players, free, greenAt): ({ Director.Guest }, number)
			for i = #self._cars, 1, -1 do
				if self._cars[i].event == event.id then
					remove(self, self._cars[i]) -- still rolling out from the last race
				end
			end
			local skill = 0
			local ratings = {}
			for _, player in players do
				skill += Lineup.skill(self._host.record(player.id)) / #players
				table.insert(ratings, player.rating)
			end
			local count = math.min(free, room(self, #players))
			local out: { Director.Guest } = {}
			for _, guest in Lineup.pick(event, ratings, skill, count, math.random(1, 2 ^ 30)) do
				local ok, car = pcall(build, self, guest, event, greenAt)
				if not ok then
					self._host.report(`{guest.car}: {car}`)
					continue
				end
				table.insert(self._cars, car :: Car)
				local measured = assert(Catalog.performance(guest.car))
				table.insert(out, {
					id = (car :: Car).id,
					rating = guest.rating,
					topSpeed = measured.topSpeed,
					level = guest.level,
				})
			end
			return out, Lineup.ahead(skill, #out)
		end,
		grid = function(id, _, place, greenAt)
			local car = assert(find(self, id), "no car")
			self._host.clearGrid(place.position, greenAt)
			car.root.Anchored = true
			put(self, car, place.position, place.heading, Protocol.clearance("grid"))
			car.model.Parent = workspace:FindFirstChild(Protocol.VEHICLE_FOLDER)
			CollectionService:AddTag(car.model, Protocol.CAR_TAG)
		end,
		position = function(id)
			local car = find(self, id)
			return if car then Convert.meters(car.root.Position) else nil
		end,
		missed = function(id, gate)
			local car = find(self, id)
			if car then
				Driver.goBack(car.driver, gate)
			end
		end,
		done = function(id, out)
			local car = find(self, id)
			if car then
				if out then
					Driver.giveUp(car.driver)
				end
				local wait = if car.driver.state == "retired" then AFTER_GIVING_UP else AFTER_FINISH
				car.removeAt = math.min(car.removeAt, os.clock() + wait)
			end
		end,
	}
end

function Opponents.new(world: World.World, events: { Events.Event }, host: Host): Opponents
	local wanted = workspace:GetAttribute(Opponents.ATTRIBUTE)
	local self: Opponents
	self = setmetatable(
		{
			_world = world,
			_host = host,
			-- The proving ground is there to measure and to practise alone.
			_wanted = if type(wanted) == "number" then wanted elseif world.network then GRID else 0,
			_courses = {},
			_shelter = Weather.shelter(world.network),
			_cars = {},
			_players = {},
			_seen = {},
			_traffic = {},
			_nextLook = 0,
			_nextWater = 0,
			_nextState = 0,
			_count = 0,
			_cost = 0,
			_spent = 0,
			guests = nil :: any,
		} :: Fields,
		Opponents
	)
	self.guests = newGuests(self)
	RunService.PreSimulation:Connect(function(dt)
		self:_before(os.clock(), dt)
	end)
	RunService.PostSimulation:Connect(function()
		self:_after()
	end)
	if self._wanted > 0 then
		-- Tens of milliseconds each: not in the frame in which the first race starts.
		task.spawn(function()
			for _, event in events do
				task.wait(0.5)
				self._courses[event.id] = self._courses[event.id]
					or Courses.prepare(world, event.id, event.course.circuit, event.course.gates)
			end
		end)
	end
	return self
end

-- One failing car must not stop the others.
local function attempt(self: Opponents, car: Car, callback: () -> ())
	local ok, problem = pcall(callback)
	if ok then
		car.failures = 0
		return
	end
	car.failures += 1
	if car.failures == 1 then
		self._host.report(`{car.id}: {problem}`)
	elseif car.failures >= MAX_FAILURES then
		car.removeAt = 0
	end
end

local function look(self: Opponents, now: number)
	self._nextLook = now + LOOK
	local weather, traffic = self._host.weather(), self._host.traffic
	self._weather = weather
	self._traffic = if traffic then traffic:bodies() else {}
	for _, car in self._cars do
		car.adapter.weather = weather
		car.adapter.exposure = Weather.exposure(self._shelter, car.body.position)
	end
	if weather and now >= self._nextWater then
		self._nextWater = now + WATER
		for _, car in self._cars do
			Driver.setWater(car.driver, weather.waterDepth)
		end
	end
end

function Opponents._before(self: Opponents, now: number, dt: number)
	if #self._cars == 0 then
		table.clear(self._players)
		return
	end
	local began = os.clock()
	if now >= self._nextLook then
		look(self, now)
	end
	local seen = self._seen
	table.clear(seen)
	for _, driver in self._host.drivers() do
		local body = self._players[driver.id]
		if not body or body.halfLength ~= driver.size.z / 2 + BLUR.z then
			body = newBody(`player:{driver.id}`, driver.size + BLUR * 2)
			self._players[driver.id] = body
		end
		see(body, driver.root)
		table.insert(seen, body)
	end
	for _, car in self._cars do
		see(car.body, car.root)
		table.insert(seen, car.body)
	end
	table.move(self._traffic, 1, #self._traffic, #seen + 1, seen)
	for _, car in self._cars do
		attempt(self, car, function()
			if car.root.Anchored and now >= car.greenAt then
				car.root.Anchored = false
				car.root:SetNetworkOwner(nil) -- otherwise the engine gives him to a player nearby
			end
			local adapter = car.adapter
			adapter:read()
			Driver.update(car.driver, now, dt, adapter.body, seen, car.body, adapter.controls)
			adapter:before(dt)
		end)
	end
	self._spent = os.clock() - began
end

function Opponents._after(self: Opponents)
	local count = #self._cars
	if count == 0 then
		return
	end
	local began = os.clock()
	for _, car in self._cars do
		attempt(self, car, function()
			car.adapter:after()
		end)
	end
	local cost = (self._spent + os.clock() - began) / count
	self._cost += (cost - self._cost) * (if self._cost == 0 then 1 else 0.01)
end

local function around(self: Opponents, car: Car): number
	return self._host.fastest(Convert.meters(car.root.Position), CLAIM_RADIUS, car.root)
end

-- Has he fallen out of the world? The body is welded and falls as a whole.
local function isIntact(car: Car): boolean
	return car.root:IsDescendantOf(workspace)
end

-- Once per frame, after the physics
function Opponents.step(self: Opponents, now: number, dt: number)
	local publish = now >= self._nextState
	if publish then
		self._nextState = now + STATE
	end
	for i = #self._cars, 1, -1 do
		local car = self._cars[i]
		local driver, telemetry = car.driver, car.adapter.sim.telemetry
		if driver.state == "retired" then
			if car.removeAt == math.huge then
				self._host.note(`{car.id} ({car.spec.id}) gives up in {car.event}`)
			end
			car.removeAt = math.min(car.removeAt, now + AFTER_GIVING_UP)
		end
		if now >= car.removeAt or not isIntact(car) then
			remove(self, car)
			continue
		end
		attempt(self, car, function()
			local impact = car.impact
			if impact then
				-- Checked like the report of a player, whose device calculates the same
				car.impact = nil
				car.damage:claim(ImpactReport.encode(impact), now, around(self, car))
			end
			if car.damage:step(now, dt) then
				DamageState.toCondition(car.damage.state, car.adapter.sim.condition, DamageSettings.get("full"))
				Driver.inspect(driver, car.adapter.sim.condition)
			end
			if driver.wantsReset then
				local position, heading = Driver.resetPlace(driver)
				if position and heading then -- otherwise again in the next frame
					put(self, car, position, heading, Protocol.clearance("reset"))
					Driver.reset(driver)
					self._host.moved(car.id)
				end
			end
			if publish then
				local brakes = Driver.lights(driver)
				local steer = telemetry.steerAngle / car.spec.maxSteerAngle
				car.damage:driverState({
					sequence = 0,
					steer = steer,
					throttle = 0,
					brake = 0,
					gear = telemetry.gear,
					rpm = telemetry.rpm,
					engineTemperature = telemetry.engineTemperature,
					handbrake = false,
					lights = false,
				})
				-- Coarse, because every change is sent to everybody
				car.model:SetAttribute(Protocol.ATTRIBUTE_STEER, math.round(steer * 20) / 20)
				car.model:SetAttribute(Protocol.ATTRIBUTE_BRAKE, brakes)
				car.model:SetAttribute(Protocol.ATTRIBUTE_LIGHTS, self._weather ~= nil and self._weather.carLamps)
			end
		end)
	end
end

-- Highest recent speed of an opponent within `radius`, nil when there is none
function Opponents.near(self: Opponents, position: vector, radius: number, except: BasePart?): number?
	local fastest: number? = nil
	for _, car in self._cars do
		if car.root ~= except and vector.magnitude(Convert.meters(car.root.Position) - position) < radius then
			fastest = math.max(fastest or 0, car.damage.recentSpeed)
		end
	end
	return fastest
end

-- For the traffic: obstacles nobody watches from. Negative ids, those of players are positive.
function Opponents.obstacles(self: Opponents, out: { TrafficHost.Driver })
	for _, car in self._cars do
		table.insert(out, { root = car.root, size = car.size, id = -car.number })
	end
end

return table.freeze(Opponents)
