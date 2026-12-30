--!strict
--!native
--[[
	Opponents (src/world/racing_ai) in the full vehicle simulation, refereed by src/race/Race.luau. Offline only: the
	road is the exact surface, kerbs and walls are missing unless `wall` is set, and cars push each other with a simple
	impulse between boxes. Everything printed is `simulated`, nothing here is a measurement from Studio.

	Usage: luau -O2 --codegen tools/world/racing_ai_matrix.luau -a <command> ...
	  solo <event|all> <car|all> <skill,skill,...> [seed]   one car alone per run
	  field <event|all> <skill,skill,...> [seeds]           six cars, slowest in front; one run per seed 1..seeds
	  equal <event|all> <car> <skill,skill,...> [seeds]     the same, all in one car, lowest skill in front
	  summary <event|all> [seeds]                           one line per field: six different cars at skill 0.5, and
	                                                        six equal cars with skills 0.3 to 0.8
	  cost [event]                                          CPU time per car and step at host rates 60 and 240 Hz
	Without a command it only returns the simulator, which tests/racing_ai.spec.luau uses.
]]
local Catalog = require("../../src/vehicles/Catalog")
local Courses = require("../../src/world/racing_ai/Courses")
local Driver = require("../../src/world/racing_ai/Driver")
local Events = require("../../src/race/Events")
local Pace = require("../../src/world/racing_ai/Pace")
local Performance = require("../../src/vehicles/Performance")
local PhysicsTypes = require("../../src/physics/Types")
local ProvingGround = require("../../src/vehicles/ProvingGround")
local Race = require("../../src/race/Race")
local Ribbon = require("../../src/world/racing_ai/Ribbon")
local RoadSurface = require("../../src/world/roads/RoadSurface")
local Track = require("../../src/world/Track")
local Vehicle = require("../../src/physics/Vehicle")
local World = require("../../src/world/World")

export type Entry = {
	car: string,
	skill: number,
	seed: number,
	place: number?,
	-- A car on rails instead of an opponent, for tests with somebody who does not play along: metres past the start
	-- line, metres right of the middle of the road, m/s along it. Leaves the race at once and is not judged.
	script: ((time: number, agents: { Agent }) -> (number, number, number))?,
}
export type CarResult = {
	car: string,
	skill: number,
	rating: string,
	index: number,
	reference: number, -- s, of the rating
	time: number?, -- s after green, by the referee
	status: string,
	place: number,
	offRoad: number, -- s with at least one wheel beside the pavement, up to the finish
	offRoadAfter: number, -- the same after the finish
	farthest: number, -- m of a wheel beyond the paved edge
	resets: number,
	recoveries: number,
	mistakes: number,
	topSpeed: number, -- m/s
	overtakes: number,
	stopped: boolean, -- stands at the end of the run
}
export type RunResult = {
	event: string,
	cars: { CarResult },
	contacts: { { a: number, b: number, speed: number, time: number } }, -- closing speed, m/s
	checksum: number,
	driverTime: number, -- s of CPU
	physicsTime: number,
	steps: number, -- car steps
}
export type Agent = {
	entry: Entry,
	driver: Driver.Driver,
	world: ProvingGround.World,
	car: Driver.Car,
	off: number, -- wheels beside the road in this step
	far: number,
}
export type Options = {
	event: Events.Event,
	prepared: Courses.Prepared,
	world: World.World,
	entries: { Entry },
	rate: number?,
	limit: number?, -- s after green
	wall: number?, -- m beyond the paved edge
	coolDown: number?, -- s simulated after the last finish
	each: ((time: number, agents: { Agent }) -> boolean?)?, -- true ends the run
	water: number?, -- mm
	grip: number?, -- what the drivers are told instead of the water depth
}

local Sim = {}

local GREEN = 1 -- s
local CONTACT_GAP = 1 -- s without touching before the next contact counts anew
local UP = vector.create(0, 1, 0)

local function onTrack(track: Track.Track): PhysicsTypes.GroundQuery
	local hint: number? = nil
	return function(origin: vector, direction: vector, reach: number): PhysicsTypes.GroundHit?
		local p = origin
		local distance, normal = 0, UP
		for _ = 1, 4 do
			local s, u = Track.locate(track, p, hint)
			hint = s
			if u < 0 or u > track.width then
				return nil
			end
			normal = Track.normal(track, s, u)
			distance = vector.dot(Track.point(track, s, u) - origin, normal) / vector.dot(direction, normal)
			p = origin + direction * distance
		end
		if distance < 0 or distance > reach then
			return nil
		end
		return { distance = distance, normal = normal, surface = "asphalt", velocity = vector.zero }
	end
end

-- The road below one car; nil beside the pavement.
local function roadQuery(world: World.World, event: Events.Event, ribbon: Ribbon.Ribbon): PhysicsTypes.GroundQuery
	local net, layout = world.network, world.provingGround
	if net then
		return RoadSurface.groundQuery(net.field)
	elseif event.course.circuit and layout then
		return onTrack(layout.track)
	end
	local plane = ProvingGround.plane(0, "asphalt")
	return function(origin, direction, reach)
		local _, _, d = Ribbon.locate(ribbon, origin.x, origin.z)
		if math.abs(d) > ribbon.left[1] then
			return nil
		end
		return plane(origin, direction, reach)
	end
end

local figuresOf: { [string]: Pace.Figures } = {}

local function newAgent(o: Options, entry: Entry, index: number): Agent
	local item = Catalog.get(entry.car)
	local measured = Catalog.performance(entry.car)
	assert(item and measured, `no car {entry.car}`)
	local spec = item.spec
	local figures = figuresOf[entry.car] or Pace.figures(spec, measured)
	figuresOf[entry.car] = figures
	local ribbon = o.prepared.ribbon
	local agent: Agent
	local road = roadQuery(o.world, o.event, ribbon)
	local lastPoint, lastNormal = vector.zero, UP
	-- Beside the pavement: grass that goes on with the slope of the last contact
	local function query(origin: vector, direction: vector, reach: number): PhysicsTypes.GroundHit?
		local hit = road(origin, direction, reach)
		if hit then
			lastPoint, lastNormal = origin + direction * hit.distance, hit.normal
			return hit
		end
		agent.off += 1
		local distance = vector.dot(lastPoint - origin, lastNormal) / vector.dot(direction, lastNormal)
		local i, _, d = Ribbon.locate(ribbon, origin.x, origin.z, agent.driver._station)
		agent.far = math.max(agent.far, if d < 0 then -d - ribbon.left[i] else d - ribbon.right[i])
		if distance < 0 or distance > reach then
			return nil
		end
		return { distance = distance, normal = lastNormal, surface = "grass", velocity = vector.zero }
	end
	local sim = ProvingGround.new(spec, { dt = 1 / (o.rate or 60), query = query, waterDepth = o.water })
	local place = o.event.grid[entry.place or index]
	assert(place, "no place on the grid")
	Sim.put(sim, place.position, place.heading, road)
	agent = {
		entry = entry,
		driver = Driver.new({
			ribbon = ribbon,
			line = o.prepared.line,
			spec = spec,
			figures = figures,
			skill = entry.skill,
			seed = entry.seed,
			greenAt = GREEN,
			laps = o.event.laps,
			grip = o.grip,
			water = if o.grip then nil else o.water,
		}),
		world = sim,
		car = {
			id = index :: any,
			position = sim.body.position,
			velocity = vector.zero,
			back = sim.body.back,
			halfWidth = spec.width / 2,
			halfLength = spec.length / 2,
		},
		off = 0,
		far = 0,
	}
	return agent
end

function Sim.put(sim: ProvingGround.World, position: vector, heading: number, road: PhysicsTypes.GroundQuery)
	local body = sim.body
	local hit = road(position + UP * 1.5, -UP, 4)
	local normal = if hit then hit.normal else UP
	local ground = if hit then position + UP * (1.5 - hit.distance) else position
	local forward = Track.forward(heading)
	body.right = vector.normalize(vector.cross(forward, normal))
	body.up = normal
	body.back = -vector.normalize(vector.cross(normal, body.right))
	body.position = ground + normal * sim.sim.spec.cgHeight
	body.velocity = vector.zero
	body.angularVelocity = vector.zero
end

local function onRails(agent: Agent, ribbon: Ribbon.Ribbon, time: number, agents: { Agent })
	local script = agent.entry.script :: (number, { Agent }) -> (number, number, number)
	local distance, d, speed = script(time, agents)
	local s = (distance + ribbon.start) / ribbon.step
	local i = Ribbon.at(ribbon, s // 1 + 1)
	local a, b = Ribbon.point(ribbon, i, d), Ribbon.point(ribbon, Ribbon.at(ribbon, i + 1), d)
	local body = agent.world.body
	local forward = vector.normalize(vector.create(ribbon.tx[i], 0, ribbon.tz[i]))
	body.position = a + (b - a) * (s % 1) + UP * agent.world.sim.spec.cgHeight
	body.velocity, body.angularVelocity = forward * speed, vector.zero
	body.back, body.up = if speed < 0 then forward else -forward, UP
	body.right = vector.cross(UP, body.back)
end

-- Point masses with yaw: an impulse at the middle of the overlap, a little bounce, some friction, and separation.
local function push(a: Agent, b: Agent): number?
	local pa, pb = a.world.body, b.world.body
	local d = pb.position - pa.position
	if d.x * d.x + d.z * d.z > 36 or math.abs(d.y) > 1.5 then
		return nil
	end
	local axes = { pa.right, pa.back, pb.right, pb.back }
	local best, normal = math.huge, UP
	for _, axis in axes do
		local flat = vector.normalize(vector.create(axis.x, 0, axis.z))
		local reach = math.abs(vector.dot(flat, pa.right)) * a.car.halfWidth
			+ math.abs(vector.dot(flat, pa.back)) * a.car.halfLength
			+ math.abs(vector.dot(flat, pb.right)) * b.car.halfWidth
			+ math.abs(vector.dot(flat, pb.back)) * b.car.halfLength
		local along = vector.dot(d, flat)
		local depth = reach - math.abs(along)
		if depth <= 0 then
			return nil
		elseif depth < best then
			best, normal = depth, flat * (if along < 0 then -1 else 1)
		end
	end
	local ma, mb = a.world.sim.spec.mass, b.world.sim.spec.mass
	local closing = vector.dot(pa.velocity - pb.velocity, normal)
	local share = mb / (ma + mb)
	pa.position -= normal * (best * share)
	pb.position += normal * (best * (1 - share))
	if closing > 0 then
		local impulse = 1.15 * closing / (1 / ma + 1 / mb)
		pa.velocity -= normal * (impulse / ma)
		pb.velocity += normal * (impulse / mb)
		-- Lever of the hit about each centre, half of it because the contact is an area
		local middle = (pa.position + pb.position) / 2
		local ta = vector.cross(middle - pa.position, normal).y * -impulse * 0.5
		local tb = vector.cross(middle - pb.position, normal).y * impulse * 0.5
		pa.angularVelocity += vector.create(0, ta / a.world.sim.spec.inertia.y, 0)
		pb.angularVelocity += vector.create(0, tb / b.world.sim.spec.inertia.y, 0)
	end
	return math.max(closing, 0)
end

-- A wall along the ribbon: corners of the car do not get through.
local function hold(agent: Agent, ribbon: Ribbon.Ribbon, beyond: number)
	local body, car = agent.world.body, agent.car
	for corner = 0, 3 do
		local p = body.position
			+ body.right * (car.halfWidth * (corner % 2 * 2 - 1))
			+ body.back * (car.halfLength * (corner // 2 * 2 - 1))
		local i, _, d = Ribbon.locate(ribbon, p.x, p.z, agent.driver._station)
		local over = if d < 0 then -d - ribbon.left[i] - beyond else d - ribbon.right[i] - beyond
		if over > 0 then
			local side = if d < 0 then -1 else 1
			local inwards = vector.create(ribbon.tz[i], 0, -ribbon.tx[i]) * side
			body.position += inwards * over
			local speed = vector.dot(body.velocity, inwards)
			if speed < 0 then
				body.velocity -= inwards * speed
				body.velocity *= 0.985
				local arm = p - body.position
				body.angularVelocity += vector.create(0, vector.cross(arm, inwards).y * -speed * 0.12, 0)
			end
		end
	end
end

function Sim.run(o: Options): RunResult
	local ribbon = o.prepared.ribbon
	local rate = o.rate or 60
	local dt = 1 / rate
	local agents: { Agent } = {}
	local race = Race.new(
		o.event.course,
		{ laps = o.event.laps, greenAt = GREEN, timeLimit = o.limit or o.event.timeLimit, graceAfterFirst = 120 }
	)
	local cars: { Driver.Car } = {}
	local results: { CarResult } = {}
	for i, entry in o.entries do
		local agent = newAgent(o, entry, i)
		agents[i], cars[i] = agent, agent.car
		local measured = Catalog.performance(entry.car) :: Performance.Result
		local index = Performance.index(measured)
		local rating = Performance.rating(index)
		Race.join(race, tostring(i), measured.topSpeed, measured.quarterMile)
		if entry.script then
			Race.retire(race, tostring(i))
		end
		results[i] = {
			car = entry.car,
			skill = entry.skill,
			rating = rating,
			index = index,
			reference = o.event.classes[rating].referenceTime,
			time = nil,
			status = "racing",
			place = 0,
			offRoad = 0,
			offRoadAfter = 0,
			farthest = 0,
			resets = 0,
			recoveries = 0,
			mistakes = 0,
			topSpeed = 0,
			overtakes = 0,
			stopped = false,
		}
	end
	local touched: { [number]: number } = {}
	local out: RunResult =
		{ event = o.event.id, cars = results, contacts = {}, checksum = 0, driverTime = 0, physicsTime = 0, steps = 0 }
	local states: { [number]: string } = {}
	local leads: { [number]: boolean } = {}
	local step, overSince = 0, math.huge
	while true do
		local now = step * dt
		for i, agent in agents do
			local body = agent.world.body
			if agent.entry.script then
				onRails(agent, ribbon, now - GREEN, agents)
			end
			agent.car.position, agent.car.velocity, agent.car.back = body.position, body.velocity, body.back
			Race.sample(race, tostring(i), body.position, now)
		end
		if Race.step(race, now) then
			overSince = now
		end
		local middle = os.clock()
		for i, agent in agents do
			if agent.entry.script then
				continue
			end
			local body = agent.world.body
			local p, v, back, spin = body.position, body.velocity, body.back, body.angularVelocity
			Driver.inspect(agent.driver, agent.world.sim.condition)
			Driver.update(agent.driver, now, dt, body, cars, agent.car, agent.world.controls)
			assert(
				p == body.position and v == body.velocity and back == body.back and spin == body.angularVelocity,
				"a driver moved his car by hand"
			)
			if agent.driver.state == "recover" and states[i] ~= "recover" then
				results[i].recoveries += 1
			end
			states[i] = agent.driver.state
			local entrant = Race.find(race, tostring(i))
			if entrant and entrant.missed and not agent.driver.wantsReset then
				Driver.goBack(agent.driver, o.event.course.gates[entrant.gate].center)
			end
			if agent.driver.wantsReset then
				local place, heading = Driver.resetPlace(agent.driver, cars)
				if place and heading then
					results[i].resets += 1
					Sim.put(agent.world, place, heading, agent.world.query)
					Vehicle.resetTransients(agent.world.sim)
					Driver.reset(agent.driver)
					Race.moved(race, tostring(i))
				end
			end
		end
		local after = os.clock()
		for i, agent in agents do
			if agent.entry.script then
				continue
			end
			agent.off = 0
			agent.far = 0
			ProvingGround.step(agent.world)
			local result = results[i]
			if agent.off > 0 then
				if agent.driver.finished then
					result.offRoadAfter += dt
				else
					result.offRoad += dt
					result.farthest = math.max(result.farthest, agent.far)
				end
			end
			result.topSpeed = math.max(result.topSpeed, ProvingGround.speed(agent.world))
			if o.wall then
				hold(agent, ribbon, o.wall)
			end
		end
		out.driverTime += after - middle
		out.physicsTime += os.clock() - after
		out.steps += #agents
		for i = 1, #agents do
			for k = i + 1, #agents do
				local closing = push(agents[i], agents[k])
				local key = i * 100 + k
				if closing then
					if now - (touched[key] or -math.huge) > CONTACT_GAP then
						table.insert(out.contacts, { a = i, b = k, speed = closing, time = now - GREEN })
					else
						local last = out.contacts[#out.contacts]
						for n = #out.contacts, 1, -1 do
							if out.contacts[n].a == i and out.contacts[n].b == k then
								last = out.contacts[n]
								break
							end
						end
						last.speed = math.max(last.speed, closing)
					end
					touched[key] = now
				end
				-- Order on the road, with a car length of hysteresis
				local lead = agents[i].driver.distance - agents[k].driver.distance
				if math.abs(lead) > 5 and agents[i].driver.state ~= "done" and agents[k].driver.state ~= "done" then
					local first = lead > 0
					if leads[key] ~= nil and leads[key] ~= first then
						results[if first then i else k].overtakes += 1
					end
					leads[key] = first
				end
			end
		end
		step += 1
		if (o.each and o.each(now - GREEN, agents)) or now > overSince + (o.coolDown or 0) then
			break
		end
	end
	for place, standing in Race.standings(race) do
		local i = tonumber(standing.id) :: number
		local result = results[i]
		result.time, result.status, result.place = standing.time, standing.status, place
		local p = agents[i].world.body.position
		result.mistakes = agents[i].driver.mistakes
		result.stopped = vector.magnitude(agents[i].world.body.velocity) < 0.5
		out.checksum = (out.checksum * 31 + p.x * 1009 + p.z * 1013 + (standing.time or 0) * 1e4) % 1e9
	end
	return out
end

export type Setup = { world: World.World, events: { [string]: Events.Event }, prepared: { [string]: Courses.Prepared } }

function Sim.setup(id: World.Id, wanted: { string }?): Setup
	local world = World.load(id)
	local out: Setup = { world = world, events = {}, prepared = {} }
	for _, event in Events.list(world) do
		if not wanted or table.find(wanted, event.id) then
			out.events[event.id] = event
			out.prepared[event.id] = Courses.prepare(world, event.id, event.course.circuit, event.course.gates)
		end
	end
	return out
end

Sim.CARS = {
	"kobune_hiyori_1600",
	"kobune_tomari",
	"tsurugane_yoiyami_rs",
	"ridgemark_saltpan_70",
	"kaltenrode_markgraf_v8",
	"veltrani_falcetta",
	"shiranami_isoshigi",
}
Sim.EVENTS = { "town_circuit", "pass_run", "ring_circuit", "river_sprint", "oval_lap", "quarter_mile" }

local function describe(r: CarResult): string
	return string.format(
		"%-23s %s %3d  skill %.2f  %s %7.2f s  ref %3d  %+5.1f %%  top %3.0f km/h  off road %.2f s (%.2f m), after finish %.2f s  recoveries %d resets %d mistakes %d",
		r.car,
		r.rating,
		r.index,
		r.skill,
		r.status,
		r.time or 0 / 0,
		r.reference,
		((r.time or 0 / 0) / r.reference - 1) * 100,
		r.topSpeed * 3.6,
		r.offRoad,
		r.farthest,
		r.offRoadAfter,
		r.recoveries,
		r.resets,
		r.mistakes
	)
end

local function list(text: string?, all: { string }): { string }
	return if text == nil or text == "all" then all else string.split(text, ",")
end

local function setupFor(events: { string }): { [string]: Setup }
	local proving: { string }, district: { string } = {}, {}
	for _, id in events do
		table.insert(if id == "oval_lap" or id == "quarter_mile" then proving else district, id)
	end
	local out: { [string]: Setup } = {}
	local a = if #district > 0 then Sim.setup("district", district) else nil
	local b = if #proving > 0 then Sim.setup("proving_ground", proving) else nil
	for _, id in events do
		out[id] = (if table.find(proving, id) then b else a) :: Setup
	end
	return out
end

local function printField(result: RunResult, seed: number)
	print(`{result.event}, seed {seed}`)
	local order = table.clone(result.cars)
	table.sort(order, function(a: CarResult, b: CarResult)
		return a.place < b.place
	end)
	for _, r in order do
		print(`  {r.place}. {describe(r)} overtakes {r.overtakes}{if r.stopped then "" else " (rolling)"}`)
	end
	local hardest, over2 = 0, 0
	for _, c in result.contacts do
		hardest = math.max(hardest, c.speed)
		over2 += if c.speed > 2 then 1 else 0
		if c.speed > 2 then
			print(
				string.format(
					"     %s - %s at %.1f s, %.1f m/s",
					result.cars[c.a].car,
					result.cars[c.b].car,
					c.time,
					c.speed
				)
			)
		end
	end
	print(
		string.format(
			"  contacts %d, harder than 2 m/s %d, hardest %.1f m/s; per car step: driver %.1f us, physics %.1f us",
			#result.contacts,
			over2,
			hardest,
			result.driverTime / result.steps * 1e6,
			result.physicsTime / result.steps * 1e6
		)
	)
end

local function printSummary(result: RunResult, name: string, seed: number)
	local finished, off, farthest, recoveries, resets, overtakes = 0, 0, 0, 0, 0, 0
	for _, r in result.cars do
		finished += if r.status == "finished" then 1 else 0
		off += r.offRoad
		farthest = math.max(farthest, r.farthest)
		recoveries += r.recoveries
		resets += r.resets
		overtakes += r.overtakes
	end
	local hardest, over2 = 0, 0
	for _, c in result.contacts do
		hardest = math.max(hardest, c.speed)
		over2 += if c.speed > 2 then 1 else 0
	end
	print(
		string.format(
			"%-14s %s seed %d: finished %d/%d, off road %.1f s (%.1f m), recoveries %d, resets %d, overtakes %d, contacts %d, harder than 2 m/s %d, hardest %.1f m/s",
			result.event,
			name,
			seed,
			finished,
			#result.cars,
			off,
			farthest,
			recoveries,
			resets,
			overtakes,
			#result.contacts,
			over2,
			hardest
		)
	)
end

local command, a1, a2, a3, a4 = ...
if command == "solo" then
	local events = list(a1, Sim.EVENTS)
	local setups = setupFor(events)
	for _, id in events do
		print(id)
		local setup = setups[id]
		for _, car in list(a2, Sim.CARS) do
			for _, skill in string.split(a3 or "0.5", ",") do
				local result = Sim.run({
					event = setup.events[id],
					prepared = setup.prepared[id],
					world = setup.world,
					entries = { { car = car, skill = tonumber(skill) :: number, seed = tonumber(a4 or "1") :: number } },
					coolDown = 12,
				})
				print("  " .. describe(result.cars[1]) .. (if result.cars[1].stopped then "" else " (rolling)"))
			end
		end
	end
elseif command == "field" or command == "equal" then
	local equal = command == "equal"
	local events = list(a1, Sim.EVENTS)
	local setups = setupFor(events)
	local skills = string.split((if equal then a3 else a2) or "0.5", ",")
	for _, id in events do
		local setup = setups[id]
		for seed = 1, tonumber((if equal then a4 else a3) or "1") :: number do
			local entries: { Entry } = {}
			for i = 1, math.min(6, #setup.events[id].grid) do
				local car = if equal then a2 :: string else Sim.CARS[(i - 1) % #Sim.CARS + 1]
				table.insert(
					entries,
					{ car = car, skill = tonumber(skills[(i - 1) % #skills + 1]) :: number, seed = seed * 100 + i }
				)
			end
			local result = Sim.run({
				event = setup.events[id],
				prepared = setup.prepared[id],
				world = setup.world,
				entries = entries,
				coolDown = 12,
			})
			printField(result, seed)
		end
	end
elseif command == "summary" then
	local events = list(a1, Sim.EVENTS)
	local setups = setupFor(events)
	for _, id in events do
		for _, equal in { false, true } do
			for seed = 1, tonumber(a2 or "1") :: number do
				local setup = setups[id]
				local entries: { Entry } = {}
				for i = 1, math.min(6, #setup.events[id].grid) do
					entries[i] = {
						car = if equal then "tsurugane_yoiyami_rs" else Sim.CARS[i],
						skill = if equal then 0.2 + 0.1 * i else 0.5,
						seed = seed * 100 + i,
					}
				end
				local result = Sim.run({
					event = setup.events[id],
					prepared = setup.prepared[id],
					world = setup.world,
					entries = entries,
					coolDown = 20,
				})
				printSummary(result, if equal then "equal" else "mixed", seed)
			end
		end
	end
elseif command == "cost" then
	local id = a1 or "town_circuit"
	local setup = setupFor({ id })[id]
	for _, count in { 1, 6 } do
		for _, rate in { 60, 240 } do
			local entries: { Entry } = {}
			for i = 1, count do
				entries[i] = { car = "tsurugane_yoiyami_rs", skill = 0.5, seed = i }
			end
			local result = Sim.run({
				event = setup.events[id],
				prepared = setup.prepared[id],
				world = setup.world,
				entries = entries,
				rate = rate,
				each = function(time)
					return time > 40
				end,
			})
			local driver, physics = result.driverTime / result.steps * 1e6, result.physicsTime / result.steps * 1e6
			print(
				string.format(
					"%s, %d car(s), host %d Hz: driver %.1f us, physics %.1f us per car step; %.2f ms of CPU per car and second",
					id,
					count,
					rate,
					driver,
					physics,
					(driver + physics) * rate / 1000
				)
			)
		end
	end
end

return Sim
