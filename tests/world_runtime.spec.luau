--!strict
-- Pure helpers of the Roblox runtime: mass properties, impact reconstruction, input, timers.
local DamageModel = require("../src/damage/DamageModel")
local DamageProfile = require("../src/damage/Profile")
local DamageState = require("../src/damage/State")
local ImpactAnalysis = require("../src/damage/ImpactAnalysis")
local ImpactEstimator = require("../src/roblox/ImpactEstimator")
local InertiaBox = require("../src/roblox/InertiaBox")
local InputLogic = require("../src/roblox/InputLogic")
local KerbContact = require("../src/roblox/KerbContact")
local MeshCodec = require("../src/roblox/MeshCodec")
local T = require("./support/T")
local TestTimers = require("../src/world/TestTimers")
local Types = require("../src/physics/Types")
local Vehicle = require("../src/physics/Vehicle")
local spec = require("../src/vehicles/catalog/tsurugane_yoiyami_rs")

T.test("inertia box reproduces mass and tensor of the hero car", function()
	local size, density = InertiaBox.solve(spec.mass, spec.inertia)
	T.near(size.x * size.y * size.z * density, spec.mass, 1e-2)
	local i = InertiaBox.inertia(spec.mass, size)
	T.near(i.x, spec.inertia.x, 0.01)
	T.near(i.y, spec.inertia.y, 0.01)
	T.near(i.z, spec.inertia.z, 0.01)
	-- 1000 kg cube with 1 m edges: I = m/6
	local cube, d = InertiaBox.solve(1000, vector.create(1000 / 6, 1000 / 6, 1000 / 6))
	T.near(cube.x, 1, 1e-5)
	T.near(d, 1000, 0.1)
end)

-- Leaks of the four tires after a kerb strike whose lanes are given.
local function strikeKerb(position: vector, normal: vector, lanes: { boolean }): { number }
	local profile, state = DamageProfile.fromSpec(spec), DamageState.new()
	local merger = ImpactAnalysis.newMerger()
	local contacts = KerbContact.perWheel(profile, position, normal, function(wheel)
		return lanes[wheel]
	end)
	for wheel, point in contacts do
		ImpactAnalysis.add(merger, {
			position = point,
			normal = normal,
			relativeVelocity = normal * -25,
			otherMass = math.huge,
			otherMaterial = "kerb",
			time = 0,
			otherId = 3 + wheel / 8,
		})
	end
	for _, impact in ImpactAnalysis.flush(merger, 1) do
		DamageModel.apply(state, profile, impact)
	end
	local leaks = {}
	for i, wheel in state.wheels do
		leaks[i] = wheel.leak
	end
	return leaks
end

T.test("a kerb hits every wheel in its way, squarely or not", function()
	local low = DamageProfile.fromSpec(spec).groundY + 0.15
	local back = vector.create(0, 0, 1)
	local both = strikeKerb(vector.create(0, low, -2.1), back, { true, true, true, true })
	T.truthy(both[1] > 0 and both[2] > 0, "both front wheels")
	T.equal(both[3] + both[4], 0, "the rear wheels come later")
	local left = strikeKerb(vector.create(0, low, -2.1), back, { true, false, true, false })
	T.truthy(left[1] > 0)
	T.equal(left[2] + left[3] + left[4], 0)
	local side = strikeKerb(vector.create(-0.9, low, 0), vector.create(1, 0, 0), { true, true, true, true })
	T.truthy(side[1] > 0 and side[3] > 0, "sliding sideways")
	T.equal(side[2] + side[4], 0)
	T.equal(#strikeKerb(vector.create(0, low, 0), vector.create(0, 1, 0), { true, true, true, true }), 4)
end)

T.test("impossible inertia is rejected", function()
	T.throws(function()
		InertiaBox.solve(1000, vector.create(100, 1000, 100))
	end, "triangle")
end)

local mass, inertia = 1300, vector.create(1850, 2080, 460)
local half, center = vector.create(0.9, 0.6, 2.2), vector.create(0, 0.1, 0)

local function push(point: vector, impulse: vector): (vector, vector)
	local moment = vector.cross(point, impulse)
	return impulse / mass, vector.create(moment.x / inertia.x, moment.y / inertia.y, moment.z / inertia.z)
end

T.test("frontal offset hit is located on the front face", function()
	local point = vector.create(-0.6, 0.05, -2.2)
	local dv, dw = push(point, vector.create(0, 0, 9000))
	local c = ImpactEstimator.estimate(mass, inertia, half, center, dv, dw)
	assert(c)
	T.truthy(vector.magnitude(c.position - point) < 1e-3)
	T.near(c.normal.z, 1, 1e-6, "normal points into the car")
	T.near(c.impulse, 9000, 0.01)
end)

T.test("side hit behind the centre is located on the right flank", function()
	local point = vector.create(0.9, 0.2, 1.3)
	local dv, dw = push(point, vector.create(-4000, 0, 0))
	local c = ImpactEstimator.estimate(mass, inertia, half, center, dv, dw)
	assert(c)
	T.truthy(vector.magnitude(c.position - point) < 1e-3)
	T.near(c.normal.x, -1, 1e-6)
end)

T.test("contact point never leaves the body, no contact without velocity change", function()
	local c = ImpactEstimator.estimate(mass, inertia, half, center, vector.create(0, 0, 1), vector.create(0, 50, 0))
	assert(c)
	T.truthy(math.abs(c.position.x) <= 0.9 + 1e-6 and math.abs(c.position.z) <= 2.2 + 1e-6)
	T.equal(ImpactEstimator.estimate(mass, inertia, half, center, vector.zero, vector.zero), nil)
end)

T.test("free motion prediction: ballistics and conserved angular momentum", function()
	local m = spec.mass
	local v = ImpactEstimator.predict(
		m,
		spec.inertia,
		9.80665,
		vector.create(10, 0, 0),
		vector.zero,
		vector.create(0, m * 9.80665, -m * 4),
		vector.zero,
		0.5
	)
	T.truthy(vector.magnitude(v - vector.create(10, 0, -2)) < 1e-3)
	local spin = vector.create(0.4, 1.2, 0.3)
	local function momentum(w: vector): number
		return vector.magnitude(vector.create(1850 * w.x, 2080 * w.y, 460 * w.z))
	end
	local _, after = ImpactEstimator.predict(m, spec.inertia, 9.80665, vector.zero, spin, vector.zero, vector.zero, 0.5)
	T.near(momentum(after) / momentum(spin), 1, 0.005)
end)

T.test("mesh chunks decode to metres around the bounding box centre", function()
	T.equal(buffer.tostring(MeshCodec.base64("UmVkbGluZQ==")), "Redline")
	T.equal(buffer.tostring(MeshCodec.base64("Sg==")), "J")
	T.throws(function()
		MeshCodec.base64("a*b")
	end, "base64")
	local part: MeshCodec.Part =
		{ name = "x", material = "paint", pivot = { 1, 0, 0 }, vertices = 3, triangles = 1, chunks = {} }
	local b = buffer.create(3 * 13 + 6)
	buffer.writei16(b, 6, 10000) -- vertex 2 at x = 1 m
	buffer.writei16(b, 14, -20000) -- vertex 3 at y = -2 m
	for i = 0, 2 do
		buffer.writei8(b, 18 + i * 3 + 2, 127)
		buffer.writeu16(b, 39 + i * 2, i)
	end
	local g = MeshCodec.decode(part, b)
	T.near(vector.magnitude(g.center - vector.create(1.5, -1, 0)), 0, 1e-5)
	T.near(vector.magnitude(g.positions[2] - vector.create(0.5, 1, 0)), 0, 1e-5)
	T.near(g.normals[1].z, 1, 1e-6)
	T.equal(g.indices[1][3], 3)
	buffer.writeu16(b, 39, 9)
	T.throws(function()
		MeshCodec.decode(part, b)
	end, "missing vertex")
end)

T.test("wheel parts are recognised by name or position", function()
	local function role(name: string, x: number, z: number): string
		local r = MeshCodec.wheelRole(name, vector.create(x, 0.3, z))
		return if r then `{r.corner}{if r.spins then "s" else "f"}` else "body"
	end
	T.equal(role("wheel_fr_tire", 0, 0), "2s")
	T.equal(role("caliper_rl", 0, 0), "3f")
	T.equal(role("tire", 0.75, 1.2), "4s")
	T.equal(role("rim", 0, 0), "0s")
	T.equal(role("steering_wheel", -0.35, -0.4), "body")
	T.equal(role("hood", 0, -1), "body")
	T.equal(role("trim_rear", 0, 2), "body")
end)

T.test("a shared wheel belongs to one axle or to both", function()
	local function role(name: string, x: number?, z: number?): string
		local r = assert(MeshCodec.wheelRole(name, vector.create(x or 0, 0.3, z or 0)))
		local first, last = MeshCodec.corners(r)
		return `{first}-{last}`
	end
	T.equal(role("wheel_tire"), "1-4")
	T.equal(role("wheel_front_tire"), "1-2")
	T.equal(role("wheel_rear_disc"), "3-4")
	T.equal(role("wheel_RL_rim"), "3-3") -- the names from before still win
	T.equal(role("front_rim", 0.75, 1.2), "4-4")
	T.equal(MeshCodec.wheelRole("bumper_front", vector.create(0, 0.4, -2)), nil)
	T.equal(MeshCodec.wheelRole("door_rear_R", vector.create(0.8, 0.5, 0.3)), nil)
end)

T.test("a wheel is drawn no higher than the opening allows", function()
	local room = { { 0, 0.08 }, { 0.2, 0.05 }, { 0.6, 0.04 } }
	T.near(MeshCodec.wheelLift(room, 0, 0.09), 0.08, 1e-9)
	T.near(MeshCodec.wheelLift(room, 0.1, 0.09), 0.065, 1e-9)
	T.near(MeshCodec.wheelLift(room, -0.1, 0.09), 0.065, 1e-9)
	T.near(MeshCodec.wheelLift(room, 0.9, 0.09), 0.04, 1e-9) -- beyond the last angle
	T.near(MeshCodec.wheelLift(room, 0.6, 0.03), 0.03, 1e-9) -- free movement is not touched
	T.near(MeshCodec.wheelLift(room, 0.6, -0.1), -0.1, 1e-9) -- droop neither
	T.near(MeshCodec.wheelLift({ { 0, 0.07 } }, 0.3, 0.09), 0.07, 1e-9)
	T.near(MeshCodec.wheelLift(nil, 0.3, 0.09), 0.09, 1e-9)
	T.near(MeshCodec.wheelLift({}, 0.3, 0.09), 0.09, 1e-9)
end)

-- Generated modules: contract, names of the design sheets, wheel room against the bump stops of the physics.
local FOUR_DOORS = { kobune_hiyori_1600 = true, kaltenrode_markgraf_v8 = true }
local OPEN = { shiranami_isoshigi = true } -- no doors, no roof, front wheels in the open
for _, id in
	{
		"tsurugane_yoiyami_rs",
		"kobune_hiyori_1600",
		"kobune_tomari",
		"kaltenrode_markgraf_v8",
		"ridgemark_saltpan_70",
		"veltrani_falcetta",
		"shiranami_isoshigi",
	}
do
	T.test(`{id}: mesh modules fit the car`, function()
		local manifest = (require :: any)(`../src/roblox/meshes/{id}`)
		local car: any = (require :: any)(`../src/vehicles/catalog/{id}`)
		T.equal(manifest.vehicle, id)
		local names: { [string]: any } = {}
		for _, part in manifest.parts do
			names[part.name] = part
		end
		for _, name in { "body", "hood", "trunk", "bumper_front", "bumper_rear", "glass", "steering_wheel" } do
			T.truthy(names[name], name)
		end
		for _, name in { "door_R", "door_L" } do
			T.equal(names[name] ~= nil, not OPEN[id], name)
		end
		for _, name in { "side_R", "side_L", "caliper_FR_wing", "caliper_FL_wing" } do
			T.equal(names[name] ~= nil, OPEN[id] == true, name)
		end
		T.equal(names.door_rear_R ~= nil, FOUR_DOORS[id] == true)
		for name, part in names do
			local side = string.match(name, "^door_.*([RL])$")
			if side then
				-- hinges at the front edge: the rear doors behind the front ones, left and right mirrored
				local sign = if side == "R" then 1 else -1
				T.truthy(part.pivot.x * sign > 0.6, `{name} turns on its own side`)
				local other = names[string.sub(name, 1, -2) .. (if side == "R" then "L" else "R")]
				T.near(other.pivot.x, -part.pivot.x, 1e-6)
				T.near(other.pivot.z, part.pivot.z, 1e-6)
				if string.find(name, "rear") then
					T.truthy(part.pivot.z > names[`door_{side}`].pivot.z + 0.8, `{name} hangs on the middle pillar`)
				end
			end
		end
		for i, axle in { "front", "rear" } do
			local rows = manifest.wheelRoom[axle]
			if OPEN[id] and i == 1 then
				T.equal(rows, nil) -- nothing above the wheel that it could touch
				continue
			end
			local suspension = if i == 1 then car.frontSuspension else car.rearSuspension
			local share = if i == 1 then car.frontWeight else 1 - car.frontWeight
			local bump = suspension.travel - car.mass * 9.81 * share / 2 / suspension.springRate
			for k, row in rows do
				T.truthy(row[2] >= 0 and row[2] <= bump + 1e-3, `{axle} {row[2]} of {bump} m`)
				T.truthy(k == 1 or row[1] > rows[k - 1][1], "angles rise")
			end
			T.truthy(i == 2 or math.abs(rows[#rows][1] - car.maxSteerAngle) < 1e-3, "covers the full lock")
		end
	end)
end

T.test("every car but the hero brings the first colour of its design", function()
	local paints: { [string]: string } = {
		kobune_hiyori_1600 = "230 227 214", -- Ferry White, #E6E3D6
		kobune_tomari = "156 201 184", -- Harbour Mint, #9CC9B8
		kaltenrode_markgraf_v8 = "89 98 106", -- Gauge Grey, #59626A
		ridgemark_saltpan_70 = "185 119 46", -- Dry Lake Ochre, #B9772E
		veltrani_falcetta = "169 129 47", -- Brass Reed, #A9812F
		shiranami_isoshigi = "233 236 234", -- Foam White, #E9ECEA
	}
	for id, paint in paints do
		local manifest = (require :: any)("../src/roblox/meshes/" .. id)
		T.equal(table.concat(manifest.colors.paint, " "), paint)
		for material, rgb in manifest.colors do
			T.equal(#rgb, 3, material)
			for _, value in rgb do
				T.truthy(value >= 0 and value <= 255 and value % 1 == 0, material)
			end
		end
	end
end)

T.test("deadzone rescales without a jump and keeps the sign", function()
	T.equal(InputLogic.axis(0.1, 0.12, 1), 0)
	T.near(InputLogic.axis(0.121, 0.12, 1), 0, 0.002)
	T.near(InputLogic.axis(-1, 0.12, 1.5), -1, 1e-9)
	T.near(InputLogic.axis(0.5, 0.12, 1), 0.5, 1e-9) -- symmetric dead bands keep the middle
	T.equal(InputLogic.axis(0 / 0, 0.1, 1), 0)
end)

local function rig(automatic: boolean)
	local state, out = InputLogic.newState(), Vehicle.neutralControls()
	local raw: InputLogic.Raw = {
		throttle = 0,
		brake = 0,
		steer = 0,
		digitalPedals = false,
		digitalSteer = false,
		handbrake = false,
		clutch = false,
	}
	local pace: number? = nil -- nil: straight ahead
	local function sideways(value: number?)
		pace = value
	end
	local function run(seconds: number, speed: number, gear: number, rpm: number?): Types.Controls
		for _ = 1, math.max(1, math.floor(seconds * 60 + 0.5)) do
			local total = pace or math.abs(speed)
			InputLogic.update(
				state,
				raw,
				false,
				false,
				automatic,
				speed,
				total,
				gear,
				rpm or 850,
				850,
				7200,
				1 / 60,
				out
			)
		end
		return out
	end
	return raw, run, state, out, sideways
end

T.test("automatic: brake stops, then reverses after a delay, then pedals swap back", function()
	local raw, run = rig(true)
	raw.brake = 1
	local c = run(1, 20, 3)
	T.equal(c.brake, 1)
	T.equal(c.reverseRequested, false, "never reverse while moving")
	c = run(0.1, 0, 1)
	T.equal(c.reverseRequested, false, "delay")
	c = run(0.3, 0, 1)
	T.equal(c.reverseRequested, true)
	T.equal(c.throttle, 1)
	T.equal(c.brake, 0)
	raw.brake, raw.throttle = 0, 1
	c = run(0.1, -5, -1)
	T.equal(c.brake, 1, "forward pedal brakes a car rolling backwards")
	T.equal(c.throttle, 0)
	c = run(0.1, -0.1, -1)
	T.equal(c.reverseRequested, false)
	T.equal(c.throttle, 1)
end)

T.test("automatic: a standing car without pedals is held, a rolling one is not", function()
	local raw, run, _, _, sideways = rig(true)
	T.equal(run(0.1, 5, 1).handbrake, 0, "coasting")
	T.equal(run(0.05, 0, 1).handbrake, 0, "not at once")
	T.equal(run(0.3, 0, 1).handbrake, 1)
	T.equal(run(0.1, 0.5, 1).handbrake, 1, "a push does not release it")
	raw.throttle = 0.5
	T.equal(run(0.1, 0, 1).handbrake, 0, "GAS releases it")
	raw.throttle = 0
	T.equal(run(0.3, 0, 1).handbrake, 1)
	T.equal(run(0.1, -8, 1).handbrake, 0, "a car that was rammed rolls")
	sideways(15)
	T.equal(run(1, 0, 1).handbrake, 0, "sliding sideways is not standing")
	sideways(nil)
	raw.brake = 1
	T.equal(run(1, 0, 1).handbrake, 0, "reversing")
	local _, manual = rig(false)
	T.equal(manual(0.1, 0, 1).handbrake, 0, "manual drivers use the lever")
end)

T.test("manual: reverse only from neutral at standstill, clutch aid prevents stalling", function()
	local raw, run, state, out = rig(false)
	InputLogic.update(state, raw, false, true, false, 10, 10, 0, 3000, 850, 7200, 1 / 60, out)
	T.equal(out.reverseRequested, false)
	InputLogic.update(state, raw, false, true, false, 0, 0, 0, 850, 850, 7200, 1 / 60, out)
	T.equal(out.reverseRequested, true)
	T.near(run(0.5, 0, 1, 850).clutch, 1, 1e-9)
	T.near(run(0.5, 20, 3, 5000).clutch, 0, 1e-9)
end)

T.test("keyboard steering ramps independent of frame rate", function()
	for _, rate in { 30, 60, 240 } do
		local state, out = InputLogic.newState(), Vehicle.neutralControls()
		local raw: InputLogic.Raw = {
			throttle = 1,
			brake = 0,
			steer = -1,
			digitalPedals = true,
			digitalSteer = true,
			handbrake = false,
			clutch = false,
		}
		for _ = 1, rate // 10 do
			InputLogic.update(state, raw, false, false, true, 0, 0, 1, 850, 850, 7200, 1 / rate, out)
		end
		T.near(out.steer, -0.3, 1e-6)
		T.near(out.throttle, 0.6, 1e-6)
	end
end)

T.test("acceleration timers match constant acceleration by hand at any frame rate", function()
	local a = 5
	for _, rate in { 20, 60, 144 } do
		local s = TestTimers.new()
		TestTimers.step(s, 0, 0, 1 / rate)
		for i = 1, 20 * rate do
			TestTimers.step(s, a * i / rate, 0, 1 / rate)
		end
		local r = s.results
		T.equal(r.source, "measured")
		T.near(r.to100 or 0, 100 / 3.6 / a, 0.01, "0-100")
		T.near(r.from100to200 or 0, 100 / 3.6 / a, 0.01, "100-200")
		T.near(r.quarterMile or 0, math.sqrt(2 * 402.336 / a), 0.02, "quarter mile")
	end
end)

T.test("brake distance is v^2/2a and a released brake cancels the run", function()
	local function brakeRun(pedal: number): TestTimers.Results
		local s = TestTimers.new()
		for i = 0, 300 do
			TestTimers.step(s, math.max(0, 33 - 10 * i / 60), pedal, 1 / 60)
		end
		return s.results
	end
	T.near(brakeRun(1).brakeDistance or 0, (100 / 3.6) ^ 2 / 20, 0.05)
	T.equal(brakeRun(0.1).brakeDistance, nil)
end)

T.test("a rolling start or a teleport gives no 0-100 time", function()
	local s = TestTimers.new()
	for v = 10, 40 do
		TestTimers.step(s, v, 0, 0.1)
	end
	T.equal(s.results.to100, nil)
	TestTimers.step(s, 0, 0, 0.1)
	TestTimers.step(s, 5, 0, 0.1)
	TestTimers.abort(s)
	for v = 5, 40 do
		TestTimers.step(s, v, 0, 0.1)
	end
	T.equal(s.results.to100, nil)
end)

T.test("lap needs all sectors in order", function()
	local s = TestTimers.new()
	local function drive(from: number, to: number)
		local n = 100
		for i = 0, n do
			TestTimers.lap(s, (from + (to - from) * i / n) % 1, 0.5)
		end
	end
	drive(0.9, 0.999)
	drive(0.0, 0.999)
	drive(0.0, 0.01)
	T.near(s.results.lastLap or 0, 101 * 0.5, 0.51)
	-- cut from sector 0 to sector 3
	local lap = s.results.lastLap
	s.results.lastLap = nil
	drive(0.8, 0.999)
	drive(0.0, 0.01)
	T.equal(s.results.lastLap, nil, `cut lap counted ({lap})`)
end)

T.finish()
