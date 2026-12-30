--!strict
-- Racing opponents: line, speed profile, racecraft and whole races in the vehicle simulation. The large matrix is
-- tools/world/racing_ai_matrix.luau.
local Catalog = require("../src/vehicles/Catalog")
local Driver = require("../src/world/racing_ai/Driver")
local Events = require("../src/race/Events")
local Pace = require("../src/world/racing_ai/Pace")
local PhysicsTypes = require("../src/physics/Types")
local ProvingGround = require("../src/vehicles/ProvingGround")
local Racecraft = require("../src/world/racing_ai/Racecraft")
local Ribbon = require("../src/world/racing_ai/Ribbon")
local RoadSurface = require("../src/world/roads/RoadSurface")
local Sim = require("../tools/world/racing_ai_matrix")
local Sight = require("../src/world/racing_ai/Sight")
local Skill = require("../src/world/racing_ai/Skill")
local T = require("./support/T")
local Vehicle = require("../src/physics/Vehicle")

local COUPE = "tsurugane_yoiyami_rs"
local district = Sim.setup("district", { "town_circuit", "river_sprint" })
local oval = Sim.setup("proving_ground", { "oval_lap" })
local town, townRoad = district.events.town_circuit :: Events.Event, district.prepared.town_circuit
local network = assert(district.world.network)

local function figuresOf(car: string): Pace.Figures
	local item, measured = assert(Catalog.get(car)), assert(Catalog.performance(car))
	return Pace.figures(item.spec, measured)
end

local function race(entries: { Sim.Entry }, change: ((o: Sim.Options) -> ())?): Sim.RunResult
	local options: Sim.Options =
		{ event = town, prepared = townRoad, world = district.world, entries = entries, coolDown = 0 }
	if change then
		change(options)
	end
	return Sim.run(options)
end

T.test("the racing line stays on the road and is straighter than its middle", function()
	for id, prepared in district.prepared do
		local ribbon, line = prepared.ribbon, prepared.line
		local bent, middle = 0, 0
		for i = 1, ribbon.count do
			local p = Ribbon.point(ribbon, i, line.offset[i])
			local _, _, d = Ribbon.locate(ribbon, p.x, p.z, i)
			T.between(d, -ribbon.left[i] + 1.3, ribbon.right[i] - 1.3, `{id} station {i}`)
			bent += line.curvature[i] ^ 2
			middle += ribbon.curvature[i] ^ 2
		end
		T.truthy(bent < 0.75 * middle, `{id}: {bent} against {middle}`)
	end
end)

T.test("the speed profile keeps to the friction circle", function()
	local figures = figuresOf(COUPE)
	local ribbon, line = townRoad.ribbon, townRoad.line
	local speed = Pace.profile(line, figures, ribbon.closed, 1, 1)
	for i = 1, ribbon.count do
		local v, after = speed[i], speed[Ribbon.at(ribbon, i + 1)]
		-- Crossfall and dips carry a little more than a level road
		T.truthy(v * v * math.abs(line.curvature[i]) < figures.grip * 1.25, `station {i} sideways`)
		T.truthy((v * v - after * after) / (2 * ribbon.step) < figures.brake * 1.2, `station {i} braking`)
		T.truthy(v <= figures.top + 1e-6, `station {i} top speed`)
	end
	local timid = Pace.profile(line, figures, ribbon.closed, 0.5, 0.5)
	for i = 1, ribbon.count do
		T.truthy(timid[i] <= speed[i] + 1e-6, `less grip is not faster at {i}`)
	end
end)

T.test("acceleration from the data sheet agrees with the simulated car", function()
	for _, car in Sim.CARS do
		local figures = figuresOf(car)
		local seconds = 0
		for v = 0, 27 do
			local a = (figures.accel[v + 1] + figures.accel[v + 2]) / 2
			seconds += (if v == 27 then 0.78 else 1) / a
		end
		local measured = assert(assert(Catalog.performance(car)).to100)
		T.near(seconds / measured, 1, 0.2, `{car} 0-100 {seconds} s, simulated {measured} s`)
	end
end)

T.test("the driver knows the lock the steering assist leaves him", function()
	local spec = assert(Catalog.get(COUPE)).spec
	local checked = 0
	for _, speed in { 3, 8, 11, 20, 40 } do
		local world = ProvingGround.new(spec, { dt = 1 / 60 })
		world.body.velocity = -world.body.back * speed
		for _ = 1, 60 do
			world.controls.steer = 1
			ProvingGround.step(world)
			local body = world.body
			local forward = vector.dot(body.velocity, -body.back)
			if world.sim.steer > 0.99 and forward > 1 then
				local slip = if forward > 3 then math.atan2(vector.dot(body.velocity, body.right), forward) else 0
				checked += 1
				T.near(world.sim.telemetry.steerAngle, Driver.lock(spec, forward, slip), 0.02, `at {speed} m/s`)
			end
		end
	end
	T.truthy(checked > 100, `{checked} steps compared`)
end)

local function me(change: { [string]: any }): Racecraft.Situation
	local base: any = {
		s = 0,
		d = 0,
		v = 30,
		halfWidth = 0.9,
		halfLength = 2.2,
		nose = 0,
		pace = 30,
		sway = 0,
		low = -2.4,
		high = 2.4,
		brake = 7,
		reaction = 0.4,
		room = 0.5,
		side = 0,
		committed = false,
		patient = false,
		starting = false,
		backing = false,
	}
	for key, value in change do
		base[key] = value
	end
	return base
end

local function car(id: number, s: number, d: number, v: number): Racecraft.Seen
	return { id = id, s = s, d = d, line = 0, v = v, a = 0, drift = 0, halfAcross = 0.9, halfAlong = 2.2 }
end

T.test("following: he stops behind a car that brakes to a standstill", function()
	for _, start in { 10, 25, 45 } do
		local gap, mine, other = start, start, start
		local dt, brake, reaction = 0.02, 7, 0.4
		local delayed: { number } = {}
		while mine > 0.1 or other > 0.1 do
			table.insert(delayed, Racecraft.safeSpeed(gap, other, brake, reaction))
			local wish = delayed[math.max(#delayed - reaction / dt // 1, 1)]
			mine = math.max(mine - math.clamp(mine - wish, 0, brake * dt), 0)
			other = math.max(other - brake * dt, 0)
			gap += (other - mine) * dt
			T.truthy(gap > 0, `from {start} m/s: touched at {mine} m/s`)
			if #delayed > 3000 then
				break
			end
		end
	end
end)

T.test("passing: the free side, and nobody drives into a gap that is taken", function()
	local right = Racecraft.decide(me({}), { car(2, 15, -1.2, 22) })
	T.equal(right.side, 1)
	T.truthy(assert(right.want) >= -1.2 + 1.8 + 0.2, "room beside the slower car")
	local left = Racecraft.decide(me({}), { car(2, 15, 1.2, 22) })
	T.equal(left.side, -1)
	local taken = Racecraft.decide(me({}), { car(2, 15, -1.2, 22), car(3, 14, 1.3, 22) })
	T.equal(taken.side, 0)
	T.truthy(taken.cap < 30, "waits behind")
	local level = Racecraft.decide(me({ pace = 22 }), { car(2, 15, -1.2, 22) })
	T.equal(level.side, 0, "not faster, no pass")
end)

T.test("beside: both keep room, and who has less than half a car alongside gives way", function()
	local a = Racecraft.decide(me({ d = -1.2, side = -1 }), { car(2, 1, 1.2, 30) })
	local b = Racecraft.decide(me({ d = 1.2, s = 1 }), { car(1, 0, -1.2, 30) })
	T.truthy(a.beside and b.beside)
	T.truthy(a.high <= 1.2 - 1.8 + 1e-6 and b.low >= -1.2 + 1.8 - 1e-6, "neither may move into the other")
	-- The road narrows and the overlap is only his nose
	local late = Racecraft.decide(me({ d = -1.9, low = -1.9, s = 0 }), { car(2, 3.5, 0, 28) })
	T.truthy(late.cap <= 26 + 1e-6, `cap {late.cap}`)
end)

T.test("skill changes the driver, never the car or his controls", function()
	for _, level in { 0, 0.5, 1 } do
		local skill = Skill.of(level)
		T.truthy(skill.grip < 1 and skill.brake < 1 and skill.throttle <= 1, "plans within what the car has")
	end
	race({ { car = COUPE, skill = 1, seed = 3 } }, function(o)
		local spec = assert(Catalog.get(COUPE)).spec
		o.each = function(time: number, agents: { Sim.Agent }): boolean?
			local agent = agents[1]
			local c = agent.world.controls
			T.equal(agent.world.sim.spec, spec, "the catalogue car, not a copy")
			T.between(c.steer, -1, 1)
			T.between(c.throttle, 0, 1)
			T.between(c.brake, 0, 1)
			T.equal(c.handbrake, 0)
			return time > 20
		end
	end)
	-- `update` must not touch the body
	local body = ProvingGround.new(assert(Catalog.get(COUPE)).spec).body
	local place, heading = Ribbon.point(townRoad.ribbon, 80, 0), 0
	body.position = place
	local before = { body.position, body.velocity, body.back, body.angularVelocity }
	local spec = assert(Catalog.get(COUPE)).spec
	local driver = Driver.new({
		ribbon = townRoad.ribbon,
		line = townRoad.line,
		spec = spec,
		figures = figuresOf(COUPE),
		skill = 1,
		seed = 1,
		greenAt = heading,
	})
	local controls = ProvingGround.new(spec).controls
	local own: Driver.Car =
		{ position = body.position, velocity = body.velocity, back = body.back, halfWidth = 0.9, halfLength = 2.2 }
	for step = 1, 60 do
		Driver.update(driver, step / 60, 1 / 60, body, { own }, own, controls)
	end
	T.truthy(
		before[1] == body.position
			and before[2] == body.velocity
			and before[3] == body.back
			and before[4] == body.angularVelocity
	)
end)

T.test("every car class finishes the town circuit alone on the road", function()
	for _, id in Sim.CARS do
		local result = race({ { car = id, skill = 0.5, seed = 1 } }).cars[1]
		T.equal(result.status, "finished", id)
		T.equal(result.offRoad, 0, `{id} off the road`)
		T.equal(result.resets + result.recoveries, 0, `{id} resets`)
		T.near(assert(result.time) / result.reference, 1, 0.1, `{id} against the reference of its rating`)
	end
end)

T.test("a higher skill is faster on every kind of course", function()
	for id in district.events do
		local last = math.huge
		for _, skill in { 0, 0.5, 1 } do
			local result = race({ { car = COUPE, skill = skill, seed = 2 } }, function(o)
				o.event, o.prepared = district.events[id], district.prepared[id]
			end).cars[1]
			T.equal(result.status, "finished", id)
			T.equal(result.offRoad, 0, `{id} skill {skill} off the road`)
			local time = assert(result.time)
			T.truthy(time < last * 0.97, `{id}: skill {skill} takes {time} s after {last} s`)
			last = time
		end
	end
end)

local function field(seed: number): { Sim.Entry }
	local entries: { Sim.Entry } = {}
	for i = 1, 6 do
		entries[i] = { car = Sim.CARS[i], skill = 0.5, seed = seed * 100 + i }
	end
	return entries
end

T.test("six cars: all finish, faster ones get past, no heavy crash; the same seed is the same race", function()
	local result = race(field(1))
	local overtakes, hardest = 0, 0
	for _, r in result.cars do
		T.equal(r.status, "finished", r.car)
		T.equal(r.resets, 0, `{r.car} resets`)
		T.truthy(r.offRoad < 3, `{r.car} {r.offRoad} s off the road`)
		overtakes += r.overtakes
	end
	for _, contact in result.contacts do
		hardest = math.max(hardest, contact.speed)
	end
	T.truthy(overtakes >= 3, `{overtakes} overtakes`)
	T.truthy(#result.contacts <= 12, `{#result.contacts} contacts`)
	T.truthy(hardest < 10, `hardest contact {hardest} m/s`)
	T.equal(race(field(1)).checksum, result.checksum, "same seed")
	T.truthy(race(field(2)).checksum ~= result.checksum, "another seed")
end)

local road = RoadSurface.groundQuery(network.field)
local function throwCar(agent: Sim.Agent, turned: number, d: number)
	local ribbon, i = townRoad.ribbon, agent.driver._station or 1
	local heading = math.atan2(-ribbon.tx[i], -ribbon.tz[i])
	Sim.put(agent.world, Ribbon.point(ribbon, i, d), heading + turned, road)
	Vehicle.resetTransients(agent.world.sim)
end

T.test("after a spin, or with the nose at a wall, he turns round and drives on", function()
	for _, case in { { math.pi, 0 }, { math.pi / 2, -1.5 }, { -math.pi / 2, 1.5 } } do
		local thrown, back = false, false
		local result = race({ { car = "kobune_hiyori_1600", skill = 0.5, seed = 1 } }, function(o)
			o.wall = 1
			o.each = function(time: number, agents: { Sim.Agent }): boolean?
				local agent = agents[1]
				if not thrown and time > 2 then
					thrown = true
					throwCar(agent, case[1], case[2])
				elseif time > 3 and agent.driver.state == "race" then
					back = back or vector.dot(agent.world.body.velocity, -agent.world.body.back) > 10
				end
				return back or time > 20
			end
		end)
		T.truthy(back, `turned by {case[1]}: not under way after 18 s`)
		T.equal(result.cars[1].resets, 0)
		T.truthy(result.cars[1].recoveries >= 1)
	end
end)

T.test("a car that cannot move asks for a reset and gets a place on the road", function()
	local result = race({ { car = COUPE, skill = 0.5, seed = 1 } }, function(o)
		o.each = function(time: number, agents: { Sim.Agent }): boolean?
			if time > 5 and time < 30 then
				agents[1].world.body.velocity = vector.zero
			end
			return time > 42
		end
	end).cars[1]
	T.equal(result.resets, 1)
	T.truthy(result.offRoad == 0, "stands on the road")
end)

-- Closing speed of the hardest contact
local function hardest(result: Sim.RunResult): number
	local speed = 0
	for _, contact in result.contacts do
		speed = math.max(speed, contact.speed)
	end
	return speed
end

local function parked(at: number, d: number): Sim.Entry
	return {
		car = "kobune_tomari",
		skill = 0,
		seed = 9,
		script = function()
			return at, d, 0
		end,
	}
end

T.test("rain: from damp to a downpour every skill stays on the road", function()
	for _, id in { COUPE, "veltrani_falcetta" } do
		for _, skill in { 0, 0.5, 1 } do
			local last = 0
			for _, depth in { 0.3, 0.5, 0.8, 1.2 } do
				local result = race({ { car = id, skill = skill, seed = 1 } }, function(o)
					o.water = depth
				end).cars[1]
				local name = `{id} skill {skill} at {depth} mm`
				T.equal(result.status, "finished", name)
				T.equal(result.resets, 0, name)
				T.truthy(result.offRoad < 0.5, `{name}: {result.offRoad} s off the road`)
				T.truthy(assert(result.time) > last * 0.995, `{name} faster than with less water`)
				last = assert(result.time)
			end
		end
	end
end)

T.test("deep water takes more grip the faster he goes, and he knows", function()
	local spec, figures = assert(Catalog.get(COUPE)).spec, figuresOf(COUPE)
	T.equal(Pace.wet(spec, 0, figures.top), nil)
	local deep = assert(Pace.wet(spec, 1.2, figures.top))
	T.truthy(deep[56] < 0.8 * deep[11], `{deep[56]} at 55 m/s, {deep[11]} at 10 m/s`)
	local road = oval.prepared.oval_lap
	local function fastest(wet: { number }?): number
		return math.max(table.unpack(Pace.profile(road.line, figures, true, 0.9, 0.8, nil, wet)))
	end
	T.truthy(fastest(deep) < 0.85 * fastest(nil), `{fastest(deep)} m/s in deep water`)
	-- The same road if the grip did not fall with speed before the tires float
	local flat = table.clone(deep)
	for v, share in deep do
		flat[v] = if share > 0.88 * deep[1] then deep[1] else share
	end
	local slower = 0
	local real = Pace.profile(townRoad.line, figures, true, 0.7, 0.7, nil, deep)
	for i, v in Pace.profile(townRoad.line, figures, true, 0.7, 0.7, nil, flat) do
		slower = math.max(slower, v - real[i])
	end
	T.truthy(slower > 0.1, `{slower} m/s slower in the bends`)
end)

T.test("rain that starts during the race: he slows down when he is told", function()
	local dry = race({ { car = COUPE, skill = 1, seed = 1 } }).cars[1]
	local result = race({ { car = COUPE, skill = 1, seed = 1 } }, function(o)
		o.each = function(time: number, agents: { Sim.Agent }): boolean?
			local depth = math.clamp((time - 15) / 10, 0, 1.2)
			agents[1].world.env.waterDepth = depth
			Driver.setWater(agents[1].driver, depth)
			return nil
		end
	end).cars[1]
	T.equal(result.status, "finished")
	T.equal(result.offRoad, 0)
	T.truthy(assert(result.time) > assert(dry.time) * 1.04)
end)

T.test("a car parked on his line is seen in time and passed", function()
	for _, skill in { 0, 0.5, 1 } do
		for _, at in { 350, 750, 950, 1550 } do
			local i = Ribbon.at(townRoad.ribbon, (townRoad.ribbon.start + at) // townRoad.ribbon.step + 1)
			local passed = false
			local result = race({
				{ car = "veltrani_falcetta", skill = skill, seed = 1 },
				parked(at, townRoad.line.offset[i]),
			}, function(o)
				o.each = function(time: number, agents: { Sim.Agent }): boolean?
					passed = agents[1].driver.distance > at + 10
					return passed or time > 100
				end
			end)
			T.truthy(passed, `skill {skill}: stands behind the car at {at} m`)
			T.truthy(hardest(result) < 1, `skill {skill} at {at} m: hit at {hardest(result)} m/s`)
			T.equal(result.cars[1].resets, 0)
		end
	end
end)

T.test("an oncoming car is not a standing one", function()
	local early = Racecraft.decide(me({ v = 30 }), { car(2, 130, 0, -30) })
	T.truthy(early.side ~= 0, "moves aside long before")
	local close = Racecraft.decide(me({ v = 5, side = 1, d = 0.6 }), { car(2, 25, 0, -15) })
	T.equal(close.side, 1)
	T.truthy(close.cap >= 7 and not close.back and not close.around, "keeps moving until he is aside")
	local standing = Racecraft.decide(me({ v = 30 }), { car(2, 90, 0, 0) })
	local oncoming = Racecraft.decide(me({ v = 30 }), { car(2, 90, 0, -30) })
	T.truthy(oncoming.cap < standing.cap - 5, "only his share of the gap is his to brake in")
end)

T.test("somebody comes towards him: he makes way", function()
	for _, skill in { 0, 0.5, 1 } do
		local result = race({
			{ car = COUPE, skill = skill, seed = 1 },
			{
				car = "kobune_tomari",
				skill = 0,
				seed = 9,
				script = function(time: number)
					return 1400 - 15 * math.max(time, 0), 0, -15
				end,
			},
		}, function(o)
			o.each = function(time: number): boolean?
				return time > 45
			end
		end)
		T.truthy(hardest(result) < 1, `skill {skill}: hit at {hardest(result)} m/s`)
	end
end)

T.test("a player who stays on the grid: the other five get away and pass him again a lap later", function()
	local ribbon = townRoad.ribbon
	local position = town.grid[1].position
	local i, f, d = Ribbon.locate(ribbon, position.x, position.z)
	local at = (i - 1 + f) * ribbon.step - ribbon.start
	if at > ribbon.count * ribbon.step / 2 then
		at -= ribbon.count * ribbon.step
	end
	local entries = { parked(at, d) }
	for k = 2, 6 do
		entries[k] = { car = COUPE, skill = 0.5, seed = k }
	end
	local result = race(entries)
	for k = 2, 6 do
		T.equal(result.cars[k].status, "finished", `car {k}`)
		T.equal(result.cars[k].resets, 0, `car {k}`)
	end
	T.truthy(hardest(result) < 5, `hit at {hardest(result)} m/s`)
end)

T.test("a car beside him that keeps its lane is given room through the bends", function()
	for _, side in { -1, 1 } do
		local ribbon = townRoad.ribbon
		local result = race({
			{ car = COUPE, skill = 1, seed = 1 },
			{
				car = "veltrani_falcetta",
				skill = 0,
				seed = 9,
				script = function(time: number, agents: { Sim.Agent })
					local driver = agents[1].driver
					local station = driver._station or 1
					local edge = (if side > 0 then ribbon.right[station] else ribbon.left[station]) - 1.1
					if time < 10 then
						return -40, side * edge, 0
					end
					local speed = vector.magnitude(agents[1].world.body.velocity)
					return driver.distance + 0.5, side * edge, speed
				end,
			},
		}, function(o)
			o.each = function(time: number): boolean?
				return time > 30
			end
		end)
		T.truthy(hardest(result) < 2, `side {side}: {hardest(result)} m/s`)
		T.equal(result.cars[1].offRoad, 0)
	end
end)

T.test("others he cannot see change nothing: no rubber band, no hidden help", function()
	local function path(other: Sim.Entry?): number
		local sum = 0
		local entries: { Sim.Entry } = { { car = COUPE, skill = 0.5, seed = 4 } }
		if other then
			table.insert(entries, other)
		end
		race(entries, function(o)
			o.each = function(time: number, agents: { Sim.Agent }): boolean?
				local p = agents[1].world.body.position
				sum = (sum * 31 + p.x * 1009 + p.z * 1013) % 1e9
				return time > 40
			end
		end)
		return sum
	end
	local alone = path(nil)
	local function follow(offset: number): Sim.Entry
		return {
			car = "kobune_tomari",
			skill = 0,
			seed = 9,
			script = function(_time: number, agents: { Sim.Agent })
				local first = agents[1]
				local distance = if first.driver.distance > -1000 then first.driver.distance else 0
				return distance + offset, 0, vector.magnitude(first.world.body.velocity)
			end,
		}
	end
	T.equal(path(follow(-150)), alone, "a player 150 m behind")
	T.equal(path(follow(350)), alone, "a player 350 m ahead, just as fast")
end)

T.test("he reacts as late as his skill says, to the lamps and to brakes", function()
	for _, level in { 0, 0.5, 1 } do
		local skill = Skill.of(level)
		local spec = assert(Catalog.get(COUPE)).spec
		local body = ProvingGround.new(spec).body
		body.position = Ribbon.point(townRoad.ribbon, 2, 0)
		local own: Driver.Car =
			{ position = body.position, velocity = body.velocity, back = body.back, halfWidth = 0.9, halfLength = 2.2 }
		local soonest: number, latest: number = math.huge, 0
		for seed = 1, 20 do
			local driver = Driver.new({
				ribbon = townRoad.ribbon,
				line = townRoad.line,
				spec = spec,
				figures = figuresOf(COUPE),
				skill = level,
				seed = seed,
				greenAt = 1,
			})
			local controls = ProvingGround.new(spec).controls
			local now = 0
			repeat
				now += 1 / 120
				Driver.update(driver, now, 1 / 120, body, { own }, own, controls)
			until controls.throttle > 0 or now > 3
			soonest = math.min(soonest, now - 1)
			latest = math.max(latest, now - 1)
		end
		T.truthy(soonest >= 0.2, `skill {level} starts {soonest} s after green`)
		T.truthy(latest > soonest and latest < 1, `skill {level} {soonest} to {latest} s`)

		local brakesAt, answersAt = 15, nil :: number?
		local ahead, speed = 0, 0
		race({
			{ car = COUPE, skill = level, seed = 1 },
			{
				car = "kobune_tomari",
				skill = 0,
				seed = 9,
				script = function(time: number, agents: { Sim.Agent })
					local first = agents[1]
					if time < 1 then
						return 200, 0, 0
					elseif time < brakesAt then
						ahead = first.driver.distance + 30 -- closer he already brakes now and then
						speed = vector.magnitude(first.world.body.velocity)
					else
						speed = math.max(speed - 9 / 60, 0)
						ahead += speed / 60
					end
					return ahead, 0, speed
				end,
			},
		}, function(o)
			o.event, o.prepared = oval.events.oval_lap, oval.prepared.oval_lap
			o.world = oval.world
			o.each = function(time: number, agents: { Sim.Agent }): boolean?
				if time > brakesAt and agents[1].world.controls.brake > 0.02 then
					answersAt = time
				end
				return answersAt ~= nil or time > 20
			end
		end)
		local delay = assert(answersAt, "never brakes") - brakesAt
		T.between(delay, skill.reaction, skill.reaction + 0.35, `skill {level}`)
	end
	local sight = Sight.new()
	local own: Driver.Car =
		{ position = vector.zero, velocity = vector.zero, back = vector.zero, halfWidth = 1, halfLength = 2 }
	Sight.look(sight, townRoad.ribbon, townRoad.line.offset, 5, {}, own, 1, 0)
	T.equal(#Sight.recall(sight, 5.1, 0.3), 0)
end)

T.test("weak drivers make mistakes and no two races are alike", function()
	for _, case in { { 0, 0.4, 1.8 }, { 0.5, 0.15, 1.2 } } do
		local sum, squares, mistakes, n = 0, 0, 0, 8
		for seed = 1, n do
			local result = race({ { car = COUPE, skill = case[1], seed = seed } }).cars[1]
			local time = assert(result.time)
			sum += time
			squares += time * time
			mistakes += result.mistakes
			T.equal(result.offRoad, 0, `skill {case[1]} seed {seed}`)
		end
		local spread = math.sqrt(math.max(squares / n - (sum / n) ^ 2, 0) * n / (n - 1)) / (sum / n) * 100
		T.between(spread, case[2], case[3], `skill {case[1]}: spread in %`)
		if case[1] == 0 then
			T.truthy(mistakes >= 3, `{mistakes} mistakes in {n} races`)
		end
	end
end)

T.test("the wheel is calm", function()
	local last, turned, turns = 0, 1, 0
	race({ { car = COUPE, skill = 1, seed = 1 } }, function(o)
		o.each = function(time: number, agents: { Sim.Agent }): boolean?
			local steer = agents[1].world.controls.steer
			if (steer - last) * turned > 0 then
				last = steer
			elseif math.abs(steer - last) > 0.02 then
				turned, last = -turned, steer
				turns += 1
			end
			return time > 60
		end
	end)
	T.truthy(turns / 60 < 2.5, `{turns / 60} changes of direction per second`)
end)

T.test("after the finish he slows down gently, clears the line and stands", function()
	for id in district.events do
		local hard, speed = 0, nil :: number?
		local before, frames = 0, 0
		local result = race(
			{ { car = "veltrani_falcetta", skill = 1, seed = 1 }, { car = COUPE, skill = 1, seed = 2 } },
			function(o)
				o.event, o.prepared = district.events[id], district.prepared[id]
				o.coolDown = 28
				o.each = function(_time: number, agents: { Sim.Agent }): boolean?
					local driver = agents[1].driver
					local now = vector.magnitude(agents[1].world.body.velocity)
					if driver.finished then
						T.equal(driver.state, "done")
						if speed and now > 4 then
							frames += 1
							if frames % 30 == 0 then
								hard = math.max(hard, (before - now) * 2)
								before = now
							end
						end
						speed = now
					end
					return nil
				end
			end
		)
		T.truthy(speed ~= nil, "never finished")
		-- The river sprint ends at the entry of a bend he has to brake for anyway
		T.truthy(hard < (if id == "river_sprint" then 11 else 5), `{id}: slows down with {hard} m/s2`)
		for _, r in result.cars do
			T.truthy(r.stopped, `{id} {r.car} still rolls`)
			T.equal(r.offRoadAfter, 0, id)
		end
		T.truthy(hardest(result) < 2, `{id}: {hardest(result)} m/s`)
	end
end)

local function driverAt(station: number): (Driver.Driver, PhysicsTypes.BodyState, Driver.Car, PhysicsTypes.Controls)
	local spec = assert(Catalog.get(COUPE)).spec
	local world = ProvingGround.new(spec)
	local ribbon = townRoad.ribbon
	local back = -vector.create(ribbon.tx[station], 0, ribbon.tz[station])
	world.body.position = Ribbon.point(ribbon, station, 0)
	world.body.back, world.body.right = back, vector.cross(vector.create(0, 1, 0), back)
	local own: Driver.Car = {
		id = "me" :: any,
		position = world.body.position,
		velocity = vector.zero,
		back = back,
		halfWidth = spec.width / 2,
		halfLength = spec.length / 2,
	}
	local driver = Driver.new({
		ribbon = ribbon,
		line = townRoad.line,
		spec = spec,
		figures = figuresOf(COUPE),
		skill = 0.5,
		seed = 1,
		greenAt = 0,
	})
	for step = 1, 60 do
		Driver.update(driver, step / 60, 1 / 60, world.body, { own }, own, world.controls)
	end
	return driver, world.body, own, world.controls
end

local function standing(station: number, d: number): Driver.Car
	local ribbon = townRoad.ribbon
	return {
		id = `{station} {d}` :: any,
		position = Ribbon.point(ribbon, station, d),
		velocity = vector.zero,
		back = -vector.create(ribbon.tx[station], 0, ribbon.tz[station]),
		halfWidth = 0.9,
		halfLength = 2.2,
	}
end

T.test("the place after a reset is free, or there is none for now", function()
	local driver, _, own = driverAt(200)
	local place = assert((Driver.resetPlace(driver, { own })))
	T.truthy(vector.magnitude(place - own.position) < 4, "alone: where he is")
	local other = standing(200, 0)
	local free = assert((Driver.resetPlace(driver, { own, other })))
	local offset = free - other.position
	local along = math.abs(vector.dot(offset, other.back))
	local across = math.sqrt(math.max(vector.dot(offset, offset) - along * along, 0))
	T.truthy(along > 4.4 or across > 1.8, `{along} m along, {across} m across from the other car`)
	local cars = { own }
	for station = 130, 206, 2 do
		for _, d in { -2.4, 0, 2.4 } do
			table.insert(cars, standing(station, d))
		end
	end
	T.equal((Driver.resetPlace(driver, cars)), nil, "a full road")
	-- Somebody at speed 60 m behind: not right in front of him
	local fast = standing(170, 0)
	fast.velocity = -fast.back * 30
	local safe = Driver.resetPlace(driver, { own, fast })
	if safe then
		T.truthy(vector.dot(safe - fast.position, -fast.back) < 0 or vector.magnitude(safe - fast.position) > 150)
	end
end)

T.test("a frame without time or with a broken pose changes nothing", function()
	local driver, body, own, controls = driverAt(200)
	local broken = 0 / 0
	local position, velocity = body.position, body.velocity
	local throttle, steer, distance = controls.throttle, controls.steer, driver.distance
	local function same(name: string)
		T.equal(controls.throttle, throttle, name)
		T.equal(controls.steer, steer, name)
		T.equal(driver.distance, distance, name)
	end
	for _, dt in { 0, -1 / 60, broken, math.huge } do
		Driver.update(driver, 1, dt, body, { own }, own, controls)
		same(`dt {dt}`)
	end
	body.position = vector.create(broken, 0, 0)
	Driver.update(driver, 1.1, 1 / 60, body, { own }, own, controls)
	same("position")
	body.position, body.velocity = position, vector.create(0, broken, 0)
	Driver.update(driver, 1.1, 1 / 60, body, { own }, own, controls)
	same("velocity")
	body.velocity = velocity
	local other = standing(210, 0)
	other.position = vector.create(broken, broken, broken)
	for step = 1, 30 do
		Driver.update(driver, 1.1 + step / 60, 1 / 60, body, { own, other }, own, controls)
	end
	T.truthy(controls.throttle > 0 and controls.steer == controls.steer, "drives on")
end)

T.test("a broken car retires and stops; three resets in a short time do the same", function()
	local result = race({ { car = COUPE, skill = 0.5, seed = 1 } }, function(o)
		o.each = function(time: number, agents: { Sim.Agent }): boolean?
			local agent = agents[1]
			if time > 10 then
				agent.world.sim.condition.steering = 0.2
			end
			if time > 11 then
				T.equal(agent.driver.state, "retired")
			end
			return time > 40
		end
	end)
	T.truthy(result.cars[1].stopped)
	T.equal(result.cars[1].resets, 0)

	local driver = driverAt(200)
	for n = 1, 3 do
		T.equal(driver.state, "race")
		driver.wantsReset = true
		Driver.reset(driver)
		T.equal(driver.state, if n < 3 then "race" else "retired")
	end
	T.equal(driver.wantsReset, false)
end)

T.test("worn brakes: he brakes earlier and stays on the road", function()
	local result = race({ { car = COUPE, skill = 1, seed = 1 } }, function(o)
		o.each = function(time: number, agents: { Sim.Agent }): boolean?
			if time > 10 then
				local wheels = agents[1].world.sim.condition.wheels
				wheels[1].brake, wheels[2].brake = 0.3, 0.3
			end
			return nil
		end
	end).cars[1]
	T.equal(result.status, "finished")
	T.equal(result.offRoad, 0)
end)

T.test("past a gate: back to the road before it", function()
	local driver, body = driverAt(300)
	Driver.goBack(driver, Ribbon.point(townRoad.ribbon, 320, 0))
	T.equal(driver.wantsReset, false, "the gate is still ahead")
	local gate = Ribbon.point(townRoad.ribbon, 280, 0)
	Driver.goBack(driver, gate)
	T.equal(driver.wantsReset, true)
	local place = assert((Driver.resetPlace(driver)))
	T.between(vector.dot(place - gate, body.back), 5, 20, "before the gate")
end)

T.test("less grip than he knows of: he runs wide, learns and takes it easier", function()
	local form = 1
	local result = race({ { car = "kobune_hiyori_1600", skill = 0.6, seed = 1 } }, function(o)
		o.event = table.clone(town)
		o.event.laps, o.event.timeLimit = 6, 2000
		o.water, o.grip = 0.3, 1 -- a wet road, and nobody told him
		local start = nil :: number?
		o.each = function(_time: number, agents: { Sim.Agent }): boolean?
			local driver = agents[1].driver
			start = start or driver._form
			form = driver._form / (start :: number)
			return nil
		end
	end).cars[1]
	T.equal(result.status, "finished")
	T.between(form, 0.7, 0.98, "share of his usual speed")
	T.equal(result.resets, 0)
end)

T.test("in a banked turn he holds the line he wants", function()
	local ribbon = oval.prepared.oval_lap.ribbon
	local worst, frames = 0, 0
	race({ { car = "veltrani_falcetta", skill = 0.9, seed = 6 } }, function(o)
		o.event, o.prepared, o.world = oval.events.oval_lap, oval.prepared.oval_lap, oval.world
		o.each = function(_time: number, agents: { Sim.Agent }): boolean?
			local driver, body = agents[1].driver, agents[1].world.body
			local i, _, d = Ribbon.locate(ribbon, body.position.x, body.position.z, driver._station)
			local ahead = (i + 7) % ribbon.count + 1
			local behind = (i - 9) % ribbon.count + 1
			-- Well inside the turn, where the bank is constant
			if ribbon.bank[i] > 0.5 and ribbon.bank[ahead] > 0.5 and ribbon.bank[behind] > 0.5 then
				worst += math.abs(d - driver.path.offset[i] - driver._shift)
				frames += 1
			end
			return nil
		end
	end)
	T.truthy(frames > 100, "no banked turn")
	T.truthy(worst / frames < 0.3, `{worst / frames} m beside his line`)
end)

T.test("after the finish he does not cut across somebody who still races", function()
	for _, gap in { 20, 80 } do
		local ribbon = oval.prepared.oval_lap.ribbon
		local from, speed = nil :: number?, 0
		local since = 0
		local result = race({
			{ car = COUPE, skill = 0.5, seed = 1 },
			{
				car = "veltrani_falcetta",
				skill = 0,
				seed = 9,
				script = function(time: number, agents: { Sim.Agent })
					local driver = agents[1].driver
					local edge = 1.6 - ribbon.left[driver._station or 1]
					if time < 10 then
						return -60, edge, 0
					end
					if driver.finished and not from then
						from, since = driver.distance - gap, time
						speed = 0.6 * vector.magnitude(agents[1].world.body.velocity)
					end
					if from then
						return from + speed * (time - since), edge, speed
					end
					return driver.distance - gap, edge, vector.magnitude(agents[1].world.body.velocity)
				end,
			},
		}, function(o)
			o.event, o.prepared, o.world = oval.events.oval_lap, oval.prepared.oval_lap, oval.world
			o.coolDown = 20
		end)
		T.equal(#result.contacts, 0, `gap {gap}`)
	end
end)

T.test("two parked cars on opposite sides: he winds through between them", function()
	for _, spacing in { 8, 10, 15 } do
		for _, side in { -1, 1 } do
			local passed = false
			local result = race({
				{ car = COUPE, skill = 0.5, seed = 3 },
				parked(600, -1.6 * side),
				parked(600 + spacing, 1.6 * side),
			}, function(o)
				o.each = function(time: number, agents: { Sim.Agent }): boolean?
					passed = agents[1].driver.distance > 610 + spacing
					return passed or time > 60
				end
			end)
			T.truthy(passed, `{spacing} m apart, side {side}: never past`)
			T.equal(result.cars[1].resets, 0)
			T.truthy(hardest(result) < 1, `{spacing} m apart, side {side}: {hardest(result)} m/s`)
		end
	end
end)

T.test("little room beside a standing car: he slows down from full sight, wherever he drives", function()
	-- His line passes it with 0.5 m; for now he is 2 m further aside
	for _, d in { 2.3, 4.3 } do
		local cap = Racecraft.decide(me({ d = d, v = 45, pace = 45, sway = 2.3, high = 5 }), { car(2, 120, 0, 0) }).cap
		T.truthy(cap < 45, `{cap} m/s from {d} m`)
	end
	for _, at in { 300, 600, 1040 } do
		local result = race({ { car = COUPE, skill = 1, seed = 3 }, parked(at, 0.3) }, function(o)
			o.event, o.prepared = district.events.river_sprint, district.prepared.river_sprint
			o.each = function(time: number, agents: { Sim.Agent }): boolean?
				return agents[1].driver.distance > at + 10 or time > 60
			end
		end)
		T.truthy(hardest(result) < 3, `at {at} m: {hardest(result)} m/s`)
	end
end)

T.test("he sees where the others really are", function()
	local worst, looks = 0, 0
	race({ { car = COUPE, skill = 1, seed = 1 }, parked(400, 3) }, function(o)
		o.each = function(_time: number, agents: { Sim.Agent }): boolean?
			for _, other in agents[1].driver._seen do
				worst = math.max(worst, math.abs(other.s - 400))
				looks += 1
			end
			return agents[1].driver.distance > 420
		end
	end)
	T.truthy(looks > 100 and worst < 0.3, `{worst} m wrong`)
end)

T.test("without electronics he doses the pedals himself; without a known grip he counts on asphalt", function()
	local hardestBrake, whole = 0, 0
	for _, electronics in { 1, 0 } do
		local result = race({ { car = COUPE, skill = 1, seed = 1 } }, function(o)
			o.each = function(time: number, agents: { Sim.Agent }): boolean?
				agents[1].world.sim.condition.electronics = electronics
				if time > 5 then
					hardestBrake = math.max(hardestBrake, agents[1].world.controls.brake)
				end
				return nil
			end
		end).cars[1]
		T.equal(result.status, "finished")
		T.truthy(result.offRoad < 0.5, `{result.offRoad} s off the road`)
		if electronics == 1 then
			whole, hardestBrake = hardestBrake, 0
		end
	end
	T.truthy(hardestBrake < 0.9 * whole, `pedal {hardestBrake}, with ABS {whole}`)

	local function planned(grip: number?): number
		local driver = Driver.new({
			ribbon = townRoad.ribbon,
			line = townRoad.line,
			spec = assert(Catalog.get(COUPE)).spec,
			figures = figuresOf(COUPE),
			skill = 0.5,
			seed = 1,
			greenAt = 0,
			grip = grip,
			water = grip,
		})
		return driver._profile[100]
	end
	T.equal(planned(0 / 0), planned(nil))
end)

T.finish()
