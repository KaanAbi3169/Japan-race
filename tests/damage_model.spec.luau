--!strict
-- Impact analysis, merging, damage application, modes.
local DamageModel = require("../src/damage/DamageModel")
local DamageTypes = require("../src/damage/Types")
local ImpactAnalysis = require("../src/damage/ImpactAnalysis")
local Profile = require("../src/damage/Profile")
local Settings = require("../src/damage/Settings")
local State = require("../src/damage/State")
local T = require("./support/T")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local profile = Profile.fromSpec(spec)
local V = vector.create
local FRONT = profile.centerZ - profile.halfLength
local REAR = profile.centerZ + profile.halfLength
local W = profile.halfWidth
local Z, C = DamageTypes.Zone, DamageTypes.Component

local function impact(
	position: vector,
	normal: vector,
	velocity: vector,
	material: string?,
	mass: number?
): DamageTypes.Impact
	return {
		position = position,
		normal = normal,
		relativeVelocity = velocity,
		otherMass = mass or math.huge,
		otherMaterial = (material or "wall") :: any,
		time = 0,
	}
end
local function headOn(kmh: number): DamageTypes.Impact
	return impact(V(0, 0, FRONT), V(0, 0, 1), V(0, 0, -kmh / 3.6))
end
local function analyze(i: DamageTypes.Impact): ImpactAnalysis.Analysis
	local a = ImpactAnalysis.analyze(profile, i)
	assert(a, "expected an analysis")
	return a
end
local function hit(i: DamageTypes.Impact, settings: Settings.Settings?): DamageTypes.DamageState
	local state = State.new()
	DamageModel.apply(state, profile, i, settings)
	return state
end

-- Every "how bad" value of a state, larger = worse.
local function severities(s: DamageTypes.DamageState): { number }
	local list = {}
	for _, group in { s.zones, s.glass, s.lights, s.mirrors, s.parts, s.scratches } do
		for _, x in group do
			table.insert(list, x)
		end
	end
	for _, x in s.health do
		table.insert(list, 1 - x)
	end
	for _, w in s.wheels do
		table.insert(list, math.abs(w.toe))
		table.insert(list, math.abs(w.camber))
		table.insert(list, 1 - w.brake)
		table.insert(list, 1 - w.damper)
		table.insert(list, 1 - w.inflation)
		table.insert(list, w.leak)
		table.insert(list, 1 - w.attached)
	end
	table.insert(list, 1 - s.coolant)
	table.insert(list, s.frame)
	table.insert(list, s.frameHistory)
	return list
end
local function assertNotBetter(before: { number }, after: { number }, label: string)
	for i, x in before do
		if not (after[i] >= x - 1e-9) then
			error(`{label}: value {i} improved from {x} to {after[i]}`, 2)
		end
	end
end

T.test("50 km/h into a rigid wall: energy is the kinetic energy, crush 0.3-0.6 m", function()
	local a = analyze(headOn(50))
	-- 1/2 * 1310 kg * (13.889 m/s)^2 = 126.35 kJ; restitution keeps well below 2 % of it
	T.near(a.effectiveMass, 1310, 0.5)
	T.between(a.energy, 126350 * 0.98, 126350)
	T.between(a.crush, 0.3, 0.6)
	T.between(a.deltaV, 13.889, 13.889 * 1.1)
end)

T.test("effective mass includes rotation (hand calculation)", function()
	-- r = (0.8,0,z), n = +Z: r x n = (0,-0.8,0) -> 1/m' = 1/1310 + 0.64/2080
	local m = ImpactAnalysis.effectiveMass(profile, V(0.8, 0, FRONT), V(0, 0, 1), math.huge)
	T.near(m, 1 / (1 / 1310 + 0.64 / 2080), 0.5)
	-- Centred hit on an equal mass: reduced mass m/2
	T.near(ImpactAnalysis.effectiveMass(profile, V(0, 0, FRONT), V(0, 0, 1), 1310), 655, 0.5)
end)

T.test("equal cars meeting at 50 km/h each equal one car into a wall", function()
	local wall = analyze(headOn(50))
	local i = impact(V(0, 0, FRONT), V(0, 0, 1), V(0, 0, -100 / 3.6), "vehicle", 1310)
	local car = analyze(i)
	-- Total 1/2 * 655 * 27.78^2 = 252.7 kJ, half of it each
	T.near(car.energy, 126350, 126350 * 0.02)
	T.near(car.energy, wall.energy, wall.energy * 0.02)
end)

T.test("restitution falls with speed", function()
	T.between(ImpactAnalysis.restitution(1), 0.25, 0.45)
	T.between(ImpactAnalysis.restitution(15), 0.03, 0.12)
end)

T.test("10 km/h bump is cosmetic", function()
	local s = hit(headOn(10))
	T.truthy(s.zones[Z.bumperFront] > 0.01, "bumper must show it")
	T.truthy(#s.dents == 1)
	T.truthy(s.zones[Z.frontCenter] < 0.05)
	for i, health in s.health do
		T.truthy(health > 0.98, `{DamageTypes.COMPONENTS[i]} damaged at 10 km/h`)
	end
	T.equal(s.frame, 0)
end)

T.test("glancing hit does less than head-on at the same speed", function()
	local angle = math.rad(15)
	local n = V(math.cos(angle), 0, math.sin(angle))
	local a = analyze(impact(V(-W, 0, FRONT), n, V(0, 0, -80 / 3.6)))
	local b = analyze(headOn(80))
	T.near(a.closingSpeed, 80 / 3.6 * math.sin(angle), 1e-3)
	T.truthy(a.energy < 0.1 * b.energy, "normal energy ~ sin^2")
	T.truthy(a.crush < 0.5 * b.crush)
	T.truthy(a.scrapeEnergy > 5000 and b.scrapeEnergy == 0, "it scrapes instead")
end)

T.test("friction work never exceeds the kinetic energy of the slide", function()
	for vt = 1, 60, 5 do
		local a = analyze(impact(V(-W, 0, 0), V(1, 0, 0), V(-5, 0, -vt), "tirewall"))
		T.truthy(a.scrapeEnergy <= 0.5 * 1310 * vt * vt + 1)
	end
end)

T.test("a pole intrudes deeper than a wall", function()
	local pole = headOn(40)
	pole.otherMaterial = "pole"
	T.truthy(analyze(pole).crush > 1.3 * analyze(headOn(40)).crush)
end)

T.test("kerbs, floor contact and light touches do nothing", function()
	local none = {
		headOn(2),
		impact(V(0, 0, FRONT), V(0, 0, 1), V(0, 0, 5)), -- separating
		impact(V(-0.75, profile.groundY, -1.2), V(0, 1, 0), V(0, -1.5, -30), "kerb"),
		impact(V(0, -0.4, 0), V(0, 1, 0), V(0, -0.5, 0), "ground"),
		impact(V(0, 0, FRONT), V(0, 0, 1), V(0, 0, -10), "prop", 0.05),
	}
	for index, i in none do
		local s = State.new()
		T.equal(DamageModel.apply(s, profile, i), nil, `case {index}`)
		assertNotBetter(severities(s), severities(State.new()), `case {index}`)
	end
end)

T.test("hard sideways kerb strike damages the wheel, not the body", function()
	local s = hit(impact(V(-W, -0.33, profile.wheels[1].center.z), V(1, 0, 0), V(-15 / 3.6, 0, -8), "kerb"))
	T.truthy(s.wheels[1].toe ~= 0 and s.wheels[1].leak > 0 and s.wheels[1].damper < 1)
	T.equal(s.wheels[2].toe, 0)
	T.truthy(s.zones[Z.sideLeft] < 0.05)
	T.equal(s.frame, 0)
end)

T.test("protection order: bumper, radiator, engine", function()
	local order = { light = 0, radiator = 0, engine = 0 }
	for kmh = 5, 90 do
		local s = hit(headOn(kmh))
		if order.light == 0 and s.zones[Z.bumperFront] > 0.02 then
			order.light = kmh
		end
		if order.radiator == 0 and s.health[C.radiator] < 0.95 then
			order.radiator = kmh
		end
		if order.engine == 0 and s.health[C.engine] < 0.95 then
			order.engine = kmh
		end
		T.truthy(s.health[C.engine] >= s.health[C.radiator])
	end
	T.truthy(order.light > 0 and order.light < order.radiator, "bumper first")
	T.truthy(order.radiator < order.engine, "radiator before engine")
end)

T.test("rear impact spares a front engine and hits a rear one", function()
	local i = impact(V(0, 0, REAR), V(0, 0, -1), V(0, 0, 70 / 3.6))
	T.equal(hit(i).health[C.engine], 1)
	local rearEngined = Profile.fromSpec(spec, { engineBay = "rear" })
	local s = State.new()
	DamageModel.apply(s, rearEngined, i)
	T.truthy(s.health[C.engine] < 0.9)
	T.equal(s.health[C.radiator], 1)
end)

T.test("mirrored impacts give mirrored damage", function()
	local swapZones = { 3, 2, 1, 6, 5, 4, 8, 7, 9, 10, 11, 13, 12, 15, 14, 17, 16, 18, 19, 20 }
	math.randomseed(7)
	local function r(lo: number, hi: number): number
		return lo + math.random() * (hi - lo)
	end
	for _ = 1, 200 do
		local p = V(r(-W, W), r(-0.4, 0.6), r(FRONT, REAR))
		local n = vector.normalize(V(r(-1, 1), r(-0.5, 0.5), r(-1, 1)))
		local v = n * -r(1, 30) + V(r(-5, 5), 0, r(-5, 5))
		local flip = V(-1, 1, 1)
		local a, b = hit(impact(p, n, v)), hit(impact(p * flip, n * flip, v * flip))
		for i, j in swapZones do
			T.near(a.zones[i], b.zones[j], 1e-4, DamageTypes.ZONES[i])
		end
		for i, j in { 2, 1, 4, 3 } do
			T.near(a.wheels[i].toe, -b.wheels[j].toe, 1e-4, "toe")
			T.near(a.wheels[i].camber, b.wheels[j].camber, 1e-4, "camber")
			T.near(a.lights[i], b.lights[j], 1e-3, "lights")
		end
		for i, x in a.health do
			T.near(x, b.health[i], 1e-3, DamageTypes.COMPONENTS[i])
		end
		T.equal(#a.dents, #b.dents)
		if a.dents[1] then
			T.near(a.dents[1].x, -b.dents[1].x, 0.0101)
			T.near(a.dents[1].dx, -b.dents[1].dx, 0.01)
		end
	end
end)

T.test("monotone in speed", function()
	local shapes: { { any } } = {
		{ V(0.3, 0, FRONT), V(0, 0, 1), "wall" },
		{ V(-W, -0.1, -1), V(1, 0, 0), "pole" },
		{ V(W, 0, FRONT), vector.normalize(V(-1, 0, 1)), "vehicle" },
		{ V(0, 0.8, 0), V(0, -1, 0), "ground" },
		{ V(0.5, -0.1, REAR), V(0, 0, -1), "wall" },
	}
	for index, shape in shapes do
		local previous = severities(State.new())
		for speed = 1, 60 do
			local s = hit(impact(shape[1], shape[2], shape[2] * -speed, shape[3]))
			local now = severities(s)
			assertNotBetter(previous, now, `shape {index} at {speed} m/s`)
			previous = now
		end
	end
end)

T.test("no impact ever heals, whatever the history", function()
	math.randomseed(11)
	local materials = { "wall", "pole", "vehicle", "kerb", "ground", "tirewall" }
	local modes = { Settings.get("full"), Settings.get("reduced"), Settings.get("visual") }
	for _ = 1, 40 do
		local s = State.new()
		local previous = severities(s)
		for step = 1, 25 do
			local n = vector.normalize(V(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) + V(0, 0, 1e-3))
			local p = V((math.random() - 0.5) * 2, math.random() - 0.4, (math.random() - 0.5) * 5)
			local i = impact(p, n, n * (-25 * math.random()) + V(0, 0, -5), materials[math.random(#materials)])
			DamageModel.apply(s, profile, i, modes[math.random(#modes)])
			local now = severities(s)
			assertNotBetter(previous, now, `step {step}`)
			previous = now
			T.truthy(#s.dents <= DamageTypes.MAX_DENTS)
		end
	end
end)

T.test("deterministic", function()
	local a, b = hit(headOn(63)), hit(headOn(63))
	for i, x in severities(a) do
		T.equal(severities(b)[i], x)
	end
end)

T.test("dent list keeps the most significant one", function()
	local s = State.new()
	DamageModel.apply(s, profile, headOn(80))
	for k = 0, 40 do
		local p = V(if k % 2 == 0 then W else -W, 0.05 * (k % 5), -2 + 0.1 * k)
		DamageModel.apply(
			s,
			profile,
			impact(p, V(if k % 2 == 0 then -1 else 1, 0, 0), V(if k % 2 == 0 then 2.5 else -2.5, 0, 0), "pole")
		)
	end
	T.equal(#s.dents, DamageTypes.MAX_DENTS)
	local deepest = 0
	for _, dent in s.dents do
		deepest = math.max(deepest, dent.depth)
	end
	T.truthy(deepest > 0.7, "the 80 km/h dent must survive")
end)

T.test("contacts of one crash merge into one impact", function()
	local merger = ImpactAnalysis.newMerger()
	for k = 0, 7 do
		local i = headOn(50 - k) -- solver reports falling speeds
		i.position = V(if k % 2 == 0 then -0.6 else 0.6, 0, FRONT)
		i.time = 10 + k * 0.01
		i.otherId = 5
		T.truthy(ImpactAnalysis.add(merger, i))
	end
	T.equal(#ImpactAnalysis.flush(merger, 10.05), 0, "window still open")
	local merged = ImpactAnalysis.flush(merger, 10.11)
	T.equal(#merged, 1)
	T.near(analyze(merged[1]).closingSpeed, 50 / 3.6, 1e-3)
	T.near(merged[1].position.x, 0, 0.05)
	T.near(analyze(merged[1]).energy, analyze(headOn(50)).energy, 1500, "energy counted once")
	T.equal(#ImpactAnalysis.flush(merger, 11), 0)
end)

T.test("different objects, faces and later hits stay separate", function()
	local merger = ImpactAnalysis.newMerger()
	local a, b, c = headOn(30), headOn(30), impact(V(-W, 0, 0), V(1, 0, 0), V(-5, 0, 0))
	a.otherId, b.otherId = 1, 2
	ImpactAnalysis.add(merger, a)
	ImpactAnalysis.add(merger, b)
	ImpactAnalysis.add(merger, c)
	local later = headOn(30)
	later.otherId, later.time = 1, 0.5
	ImpactAnalysis.add(merger, later)
	T.equal(#ImpactAnalysis.flush(merger, 0.45), 3)
	T.equal(#ImpactAnalysis.flush(merger, 1), 1)
end)

T.test("measured scrape energy is summed and only scratches", function()
	local merger = ImpactAnalysis.newMerger()
	for k = 1, 5 do
		local i = impact(V(-W, 0, 0), V(1, 0, 0), V(0, 0, -30), "guardrail")
		i.time, i.scrapeEnergy = k * 0.01, 2000
		ImpactAnalysis.add(merger, i)
	end
	local s = hit(ImpactAnalysis.flush(merger, 1)[1])
	-- 10 kJ -> 1 - exp(-0.5) = 0.393
	T.near(s.scratches[3], 0.393, 0.001)
	T.equal(s.scratches[4], 0)
	T.equal(s.zones[Z.sideLeft], 0)
end)

T.test("modes: off, visual, reduced, full", function()
	local crash = headOn(70)
	local off, visual = hit(crash, Settings.get("off")), hit(crash, Settings.get("visual"))
	local reduced, full = hit(crash, Settings.get("reduced")), hit(crash, Settings.get("full"))
	T.equal(off.zones[Z.frontCenter], 0)
	T.equal(#off.dents, 0)
	T.equal(visual.zones[Z.frontCenter], full.zones[Z.frontCenter])
	for i in full.health do
		T.equal(visual.health[i], 1)
		T.truthy(reduced.health[i] >= full.health[i] and reduced.health[i] >= 0.35)
	end
	T.truthy(reduced.health[C.engine] > full.health[C.engine] and reduced.health[C.engine] < 1)
	T.throws(function()
		Settings.get("easy" :: any)
	end, "unknown damage mode")
	T.throws(function()
		(Settings.get("full") :: any).mechanical = 0
	end)
end)

T.test("fuzz: garbage impacts never error and never corrupt the state", function()
	math.randomseed(3)
	local bad = { 0 / 0, math.huge, -math.huge, 0, 1e30, -1e30, 1e-30, 1, -5 }
	local function pick(): number
		return bad[math.random(#bad)]
	end
	local s = State.new()
	local merger = ImpactAnalysis.newMerger()
	for k = 1, 5000 do
		local i: any =
			impact(V(pick(), pick(), pick()), V(pick(), pick(), pick()), V(pick(), pick(), pick()), "wall", pick())
		i.time, i.width, i.scrapeEnergy = pick(), pick(), pick()
		i.otherMaterial = if k % 3 == 0 then "nonsense" else "vehicle"
		DamageModel.apply(s, profile, i)
		ImpactAnalysis.add(merger, i)
		for _, merged in ImpactAnalysis.flush(merger, pick()) do
			DamageModel.apply(s, profile, merged)
		end
	end
	for _, x in severities(s) do
		T.between(x, 0, DamageTypes.MAX_CRUSH)
	end
	for _, dent in s.dents do
		for _, x in dent :: any do
			T.between(x, -20, 20)
		end
	end
end)

T.finish()
