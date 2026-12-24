--!strict
-- Damage acting on the real vehicle simulation, progressive failure and repair.
local DamageModel = require("../src/damage/DamageModel")
local DamageTypes = require("../src/damage/Types")
local Failure = require("../src/damage/Failure")
local Profile = require("../src/damage/Profile")
local ProvingGround = require("../src/vehicles/ProvingGround")
local Repair = require("../src/damage/Repair")
local Settings = require("../src/damage/Settings")
local State = require("../src/damage/State")
local T = require("./support/T")
local Vehicle = require("../src/physics/Vehicle")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local profile = Profile.fromSpec(spec)
local V = vector.create
local FRONT = profile.centerZ - profile.halfLength
local W = profile.halfWidth
local C = DamageTypes.Component

local function strike(state: DamageTypes.DamageState, p: vector, n: vector, speed: number, material: string?)
	return DamageModel.apply(state, profile, {
		position = p,
		normal = n,
		relativeVelocity = n * -speed,
		otherMass = math.huge,
		otherMaterial = (material or "wall") :: any,
		time = 0,
	})
end

-- Steering straight ahead, constant 25 m/s: sideways displacement after 3 s (+ = right).
local function drift(state: DamageTypes.DamageState): number
	local world = ProvingGround.new(spec, { speed = 25 })
	State.toCondition(state, world.sim.condition)
	ProvingGround.run(world, 3, function(w)
		w.controls.throttle = math.clamp((25 - ProvingGround.speed(w)) * 0.5 + 0.1, 0, 1)
		return nil
	end)
	return world.body.position.x
end

local function to100(state: DamageTypes.DamageState): number
	local world = ProvingGround.new(spec)
	State.toCondition(state, world.sim.condition)
	ProvingGround.run(world, 1)
	local start = world.time
	world.controls.throttle = 1
	local result = math.huge
	ProvingGround.run(world, 40, function(w)
		if ProvingGround.speed(w) >= 100 / 3.6 then
			result = w.time - start
			return true
		end
		return nil
	end)
	return result
end

T.test("bent front wheel pulls the car to its side", function()
	local z = profile.wheels[1].center.z
	local left, right = State.new(), State.new()
	strike(left, V(-W, -0.33, z), V(1, 0, 0), 4, "kerb")
	strike(right, V(W, -0.33, z), V(-1, 0, 0), 4, "kerb")
	-- Isolate the geometry: tires still inflated, dampers and brakes fine.
	for _, s in { left, right } do
		for _, wheel in s.wheels do
			wheel.damper, wheel.brake = 1, 1
		end
	end
	T.truthy(left.wheels[1].toe > math.rad(0.2), "left wheel knocked inwards = steers right")
	local straight, a, b = drift(State.new()), drift(left), drift(right)
	print(`        drift after 75 m: intact {straight} m, left bent {a} m, right bent {b} m`)
	T.near(straight, 0, 0.05)
	T.truthy(a > 0.5, "must pull right")
	T.truthy(b < -0.5, "must pull left")
	T.near(a, -b, 0.15 * math.abs(a))
end)

T.test("dead radiator overheats under sustained load, a healthy one does not", function()
	-- 12 % climb at full throttle
	local function climb(state: DamageTypes.DamageState): (number, number)
		local world = ProvingGround.new(spec, { slope = math.atan(0.12), speed = 30 })
		local reached = math.huge
		ProvingGround.run(world, 90, function(w)
			w.controls.throttle = 1
			w.controls.steer = math.clamp(-w.body.position.x * 0.02 - w.body.velocity.x * 0.05, -1, 1)
			Failure.tick(state, w.sim.telemetry, w.dt, profile)
			State.toCondition(state, w.sim.condition)
			if w.sim.telemetry.engineTemperature > spec.engine.overheatTemperature then
				reached = math.min(reached, w.time)
			end
			return nil
		end)
		return reached, world.sim.telemetry.engineTemperature
	end
	local healthy, broken = State.new(), State.new()
	local never, temperature = climb(healthy)
	T.equal(never, math.huge, `healthy car overheated ({temperature} degC)`)
	T.equal(healthy.health[C.engine], 1)
	T.equal(healthy.coolant, 1)

	strike(broken, V(0, 0, FRONT), V(0, 0, 1), 50 / 3.6)
	T.truthy(broken.health[C.radiator] < 0.1, "50 km/h must kill the radiator")
	local engineBefore = broken.health[C.engine]
	local after = climb(broken)
	print(`        overheated after {after} s, engine {engineBefore} -> {broken.health[C.engine]}`)
	T.between(after, 3, 60)
	T.truthy(broken.health[C.engine] < engineBefore - 0.05, "overheating must wear the engine")
	T.truthy(broken.coolant < 0.5)
end)

T.test("engine damage slows the car, repair restores the 0-100 time", function()
	local s = State.new()
	local new = to100(s)
	strike(s, V(0, 0, FRONT), V(0, 0, 1), 65 / 3.6)
	T.truthy(s.health[C.engine] < 0.8 and s.health[C.engine] > 0)
	local damaged = to100(s)
	local history = s.frameHistory
	T.truthy(history > 0)
	local bill = Repair.apply(s, profile)
	local repaired = to100(s)
	print(`        0-100: new {new} s, damaged {damaged} s, repaired {repaired} s, bill {bill.costFactor}`)
	T.truthy(damaged > new * 1.15)
	T.near(repaired, new, 1e-9)
	T.equal(#Repair.estimate(s), 0)
	T.equal(#s.dents, 0)
	T.equal(s.frame, 0)
	T.equal(s.frameHistory, history, "accident history must remain")
end)

T.test("engine health alone slows the car", function()
	local s = State.new()
	s.health[C.engine] = 0.6
	T.truthy(to100(s) > to100(State.new()) * 1.2)
end)

T.test("full repair restores a pristine Condition", function()
	local s = State.new()
	math.randomseed(2)
	for _ = 1, 10 do
		local n = vector.normalize(V(math.random() - 0.5, 0, math.random() - 0.5))
		strike(s, n * -1.5, n, 25 * math.random(), "pole")
	end
	s.coolant, s.wheels[4].inflation, s.wheels[1].attached = 0.2, 0, 0
	Repair.apply(s, profile)
	local condition, pristine = Vehicle.newCondition(), Vehicle.newCondition()
	State.toCondition(s, condition)
	for key, value in pristine :: any do
		if key ~= "wheels" then
			T.equal((condition :: any)[key], value, key)
		end
	end
	for i, wheel in pristine.wheels do
		for key, value in wheel :: any do
			T.equal((condition.wheels[i] :: any)[key], value, `{i}.{key}`)
		end
	end
end)

T.test("visual mode never reaches the physics", function()
	local s = State.new()
	strike(s, V(0, 0, FRONT), V(0, 0, 1), 30) -- full damage recorded earlier
	local condition = Vehicle.newCondition()
	State.toCondition(s, condition, Settings.get("visual"))
	T.equal(condition.engine, 1)
	T.equal(condition.aero, 1)
	T.equal(condition.wheels[1].toeOffset, 0)
	T.equal(condition.wheels[1].attached, true)
end)

local function telemetry()
	local t = Vehicle.new(spec).telemetry
	t.engineTemperature, t.rpm = 90, 3000
	return t
end

T.test("punctured tire goes flat at the stated rate, frame-rate independent", function()
	local levels = {}
	for index, fps in { 20, 60, 240 } do
		local s = State.new()
		s.wheels[3].leak = 0.05
		for _ = 1, 10 * fps do
			Failure.tick(s, telemetry(), 1 / fps, profile)
		end
		levels[index] = s.wheels[3].inflation
		T.near(levels[index], 0.5, 1e-6) -- 1 - 0.05/s * 10 s
		T.equal(s.wheels[1].inflation, 1)
	end
end)

T.test("wear: over-revving, overheating, worn tires", function()
	local s, t = State.new(), telemetry()
	t.rpm = spec.engine.limiterRpm
	for _ = 1, 600 do
		Failure.tick(s, t, 1 / 60, profile)
	end
	T.equal(s.health[C.engine], 1, "the limiter itself is safe")
	t.rpm = spec.engine.limiterRpm * 1.25
	Failure.tick(s, t, 1, profile)
	T.truthy(s.health[C.engine] < 0.9)

	local hot, th = State.new(), telemetry()
	th.engineTemperature = spec.engine.overheatTemperature + 25
	for _ = 1, 10 do
		Failure.tick(hot, th, 1, profile)
	end
	T.near(hot.health[C.engine], 1 - 10 * 0.012, 1e-6)

	local worn, tw = State.new(), telemetry()
	tw.wheels[2].wear = 1
	Failure.tick(worn, tw, 1, profile)
	T.truthy(worn.wheels[2].inflation < 1)
end)

T.test("effects: calm when healthy, smoke and fire only for wrecked hot engines", function()
	local s = State.new()
	local calm = Failure.effects(s, 95, profile)
	T.equal(calm.steam + calm.smoke + calm.fire, 0)
	s.health[C.radiator] = 0.2
	T.truthy(Failure.effects(s, 100, profile).steam > 0.5)
	s.health[C.engine] = 0.1
	T.equal(Failure.effects(s, 80, profile).fire, 0)
	T.truthy(Failure.effects(s, 140, profile).fire > 0.8)
	T.truthy(Failure.effects(s, 80, profile).smoke > 0.5)
end)

T.test("tick and effects tolerate NaN; visual mode does not wear", function()
	local nan = 0 / 0
	local s, t = State.new(), telemetry()
	t.engineTemperature, t.rpm, t.wheels[1].wear = nan, nan, nan
	for _, dt in { nan, math.huge, -1, 0, 1 / 60 } do
		local e = Failure.tick(s, t, dt, profile)
		T.between(e.steam + e.smoke + e.fire, 0, 3)
	end
	T.equal(s.health[C.engine], 1)
	T.equal(s.coolant, 1)
	t.engineTemperature = 200
	Failure.tick(s, t, 1, profile, Settings.get("visual"))
	T.equal(s.health[C.engine], 1)
end)

T.test("repair cost and labour rise with impact speed", function()
	local lastCost, lastMinutes = 0, 0
	for speed = 1, 45 do
		local s = State.new()
		strike(s, V(0.4, 0, FRONT), V(0, 0, 1), speed)
		local cost, minutes = Repair.total(Repair.estimate(s))
		T.truthy(cost >= lastCost and minutes >= lastMinutes, `cheaper at {speed} m/s`)
		lastCost, lastMinutes = cost, minutes
	end
	T.between(lastCost, 0.3, 1.5, "a wreck costs about the car's value")
end)

T.test("selected and partial repairs", function()
	local base = State.new()
	strike(base, V(0, 0, FRONT), V(0, 0, 1), 18)
	local fullCost = Repair.total(Repair.estimate(base))

	local s = State.clone(base)
	local bill = Repair.apply(s, profile, { "component:radiator" })
	T.equal(#bill.jobs, 1)
	T.equal(s.health[C.radiator], 1)
	T.equal(s.health[C.engine], base.health[C.engine])
	T.equal(#s.dents, #base.dents)

	-- The new radiator is not immune although the nose is still crushed.
	strike(s, V(0, 0, FRONT), V(0, 0, 1), 12)
	T.truthy(s.health[C.radiator] < 0.5)

	for _, f in { 0.1, 0.5, 0.9 } do
		local p = State.clone(base)
		local first = Repair.apply(p, profile, nil, f)
		T.near(p.health[C.engine], 1 - (1 - base.health[C.engine]) * (1 - f), 1e-9)
		local rest = Repair.apply(p, profile)
		T.truthy(first.costFactor + rest.costFactor >= fullCost - 1e-9, "splitting must not be cheaper")
		T.equal(#Repair.estimate(p), 0)
	end
	local untouched = State.clone(base)
	for _, f in { 0, -1, 0 / 0 } do
		T.equal(Repair.apply(untouched, profile, nil, f).costFactor, 0)
	end
	T.equal(untouched.frame, base.frame)
end)

T.test("tiny repairs are no loophole", function()
	local base = State.new()
	strike(base, V(0, 0, FRONT), V(0, 0, 1), 22)
	strike(base, V(-W, 0, -0.2), V(1, 0, 0), 12, "pole")
	local bumper = DamageTypes.Part.bumperFront
	T.equal(base.parts[bumper], 1)
	local fullCost = Repair.total(Repair.estimate(base))

	local s = State.clone(base)
	local spent = 0
	for _ = 1, 200 do
		spent += Repair.apply(s, profile, nil, 0.002).costFactor
	end
	-- 0.998^200 = 0.67 of the damage is left; replacements have not been done at all
	for i, d in s.dents do
		T.truthy(d.depth >= 0.6 * base.dents[i].depth, "dents vanished")
	end
	T.equal(#s.dents, #base.dents)
	T.equal(s.parts[bumper], 1, "a detached part cannot be refitted in part")
	T.truthy(base.health[C.radiator] < 0.4)
	T.equal(s.health[C.radiator], base.health[C.radiator])
	local rest = Repair.apply(s, profile)
	T.truthy(spent + rest.costFactor >= fullCost - 1e-9)
	T.equal(#s.dents, 0)

	-- Whatever is done in part never contains a replacement
	for _, job in Repair.estimate(base) do
		local copy = State.clone(base)
		T.equal(#Repair.apply(copy, profile, { job.id }, 0.99).jobs, if job.replace then 0 else 1, job.id)
	end
end)

T.test("job ids from outside may be anything", function()
	local s = State.new()
	strike(s, V(0, 0, FRONT), V(0, 0, 1), 18)
	local ids: any = { 0 / 0, 5, {}, true, "nonsense", vector.zero, "component:radiator" }
	T.equal(#Repair.apply(s, profile, ids).jobs, 1)
	T.equal(s.health[C.radiator], 1)
end)

T.test("write-off: repair dearer than the car", function()
	local s = State.new()
	T.equal(Repair.isWriteOff(s), false)
	strike(s, V(0, 0, FRONT), V(0, 0, 1), 18)
	T.equal(Repair.isWriteOff(s), false)
	for _, n in { V(0, 0, 1), V(0, 0, -1), V(1, 0, 0), V(-1, 0, 0) } do
		strike(s, V(-n.x * W, 0, profile.centerZ - n.z * profile.halfLength), n, 40)
	end
	T.truthy(Repair.total(Repair.estimate(s)) > 1)
	T.equal(Repair.isWriteOff(s), true)
	Repair.apply(s, profile)
	T.equal(Repair.isWriteOff(s), false)
end)

T.test("reduced mode halves the aero loss as well", function()
	local s = State.new()
	strike(s, V(0, 0, FRONT), V(0, 0, 1), 22)
	local full, reduced = Vehicle.newCondition(), Vehicle.newCondition()
	State.toCondition(s, full, Settings.get("full"))
	State.toCondition(s, reduced, Settings.get("reduced"))
	T.truthy(full.aero < 0.8)
	T.near(1 - reduced.aero, 0.5 * (1 - full.aero), 1e-9)
end)

T.finish()
