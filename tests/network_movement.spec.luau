--!strict
local MovementValidator = require("../src/network/MovementValidator")
local ProvingGround = require("../src/vehicles/ProvingGround")
local T = require("./support/T")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local STEP = 0.1
local LOW, HIGH = vector.create(-1000, -20, -1000), vector.create(1000, 80, 1000)
local function new()
	return MovementValidator.new(MovementValidator.defaultLimits(70, LOW, HIGH))
end
local rank: { [string]: number } = { none = 0, watch = 1, correct = 2, hold = 3 }

-- Drives `motion(t) -> position, velocity` and returns the strongest reaction.
local function drive(
	state: MovementValidator.State,
	seconds: number,
	motion: (number) -> (vector, vector),
	start: number?
): string
	local worst = "none"
	local t0 = start or 0
	for i = 0, math.floor(seconds / STEP) do
		local t = t0 + i * STEP
		local p, v = motion(t)
		local verdict = MovementValidator.sample(state, p, v, t)
		if rank[verdict.action] > rank[worst] then
			worst = verdict.action
		end
	end
	return worst
end

T.test("the real vehicle simulation (launch, then full braking) is never flagged", function()
	local world = ProvingGround.new(spec)
	local state = new()
	local nextSample = 0
	for phase = 1, 2 do
		world.controls.throttle = if phase == 1 then 1 else 0
		world.controls.brake = if phase == 1 then 0 else 1
		ProvingGround.run(world, if phase == 1 then 15 else 6, function(w)
			if w.time >= nextSample then
				nextSample += STEP
				local verdict = MovementValidator.sample(state, w.body.position, w.body.velocity, w.time)
				T.equal(verdict.action, "none", `t={w.time} {verdict.reason}`)
			end
			return nil
		end)
	end
	T.equal(state.score, 0)
	T.truthy(state.trusted ~= nil)
end)

T.test("top speed bound lies above the simulated top speed, but not absurdly", function()
	local simulated = ProvingGround.acceleration(spec, nil, 60).topSpeed
	local bound = MovementValidator.topSpeedBound(spec)
	T.between(bound, simulated, simulated * 1.35)
end)

T.test("bursty replication up to 0.5 s is tolerated at 60 m/s", function()
	local state = new()
	local function lagged(t: number): (vector, vector)
		-- values freeze for 0.5 s and then catch up at once
		local seen = math.floor(t / 0.5) * 0.5
		return vector.create(0, 0, -60 * seen), vector.create(0, 0, -60)
	end
	T.equal(drive(state, 12, lagged), "none")
end)

T.test("a crash from 60 m/s to standstill is legal", function()
	local state = new()
	T.equal(
		drive(state, 6, function(t)
			return vector.create(0, 0, -60 * math.min(t, 3)), vector.create(0, 0, if t < 3 then -60 else 0)
		end),
		"none"
	)
end)

T.test("a single hit by another car is watched at most", function()
	local state = new()
	local worst = drive(state, 6, function(t)
		local v = if t < 3 then 0 else 30
		return vector.create(0, 0, -math.max(0, t - 3) * 30), vector.create(0, 0, -v)
	end)
	T.truthy(worst == "none" or worst == "watch", worst)
end)

T.test("a teleport from standstill is corrected to a trusted place", function()
	local state = new()
	drive(state, 4, function()
		return vector.create(5, 0, 5), vector.zero
	end)
	local verdict = MovementValidator.sample(state, vector.create(205, 0, 5), vector.zero, 4.1)
	T.equal(verdict.action, "correct")
	T.equal(verdict.reason, "teleport")
	T.equal(state.trusted, vector.create(5, 0, 5))
end)

T.test("small repeated teleports add up", function()
	local state = new()
	local worst = drive(state, 5, function(t)
		return vector.create(math.floor(t) * 12, 0, 0), vector.zero
	end)
	T.truthy(rank[worst] >= rank.correct, worst)
end)

T.test("constant speed hack is corrected and, if repeated, held", function()
	local state = new()
	local t = 0
	local seen = {}
	for _ = 1, 100 do
		t += STEP
		local verdict =
			MovementValidator.sample(state, vector.create(0, 0, (-140 * t) % 900), vector.create(0, 0, -140), t)
		seen[verdict.action] = true
		if verdict.action == "correct" or verdict.action == "hold" then
			MovementValidator.expectTeleport(state, vector.zero, t)
		end
	end
	T.truthy(seen.correct, "correct expected first")
	T.truthy(seen.hold, "hold expected for repeat offenders")
end)

T.test("server teleports are not violations, ignoring them is", function()
	local state = new()
	drive(state, 3, function()
		return vector.zero, vector.zero
	end)
	local target = vector.create(300, 0, 300)
	MovementValidator.expectTeleport(state, target, 3.1)
	-- stale packet still shows the old place
	T.equal(MovementValidator.sample(state, vector.zero, vector.zero, 3.2).action, "none")
	T.equal(MovementValidator.sample(state, target, vector.zero, 4.2).action, "none")

	MovementValidator.expectTeleport(state, target, 5)
	T.equal(MovementValidator.sample(state, vector.create(-300, 0, -300), vector.zero, 6.1).reason, "ignored teleport")
end)

T.test("NaN, infinity and leaving the world are corrected", function()
	T.equal(MovementValidator.sample(new(), vector.create(0 / 0, 0, 0), vector.zero, 0).action, "correct")
	T.equal(MovementValidator.sample(new(), vector.zero, vector.create(math.huge, 0, 0), 0).action, "correct")
	T.equal(MovementValidator.sample(new(), vector.create(0, -50, 0), vector.zero, 0).action, "correct")
	T.equal(MovementValidator.sample(new(), vector.create(5000, 0, 0), vector.zero, 0).action, "correct")
end)

T.test("the score decays with clean driving", function()
	local state = new()
	state.score = 2
	drive(state, 8, function(t)
		return vector.create(0, 0, -10 * t), vector.create(0, 0, -10)
	end)
	T.equal(state.score, 0)
end)

-- Security review: attack traces -------------------------------------------------------------

local function react(
	state: MovementValidator.State,
	seconds: number,
	start: number,
	motion: (number) -> (vector, vector, MovementValidator.View?)
): string
	local worst = "none"
	for i = 1, math.floor(seconds / STEP) do
		local p, v, view = motion(i * STEP)
		local verdict = MovementValidator.sample(state, p, v, start + i * STEP, view)
		if rank[verdict.action] > rank[worst] then
			worst = verdict.action
		end
	end
	return worst
end

T.test("attack: hovering and flying level are corrected, falling and jumping are not", function()
	for _, speed in { 0, 5, 40 } do
		local worst = react(new(), 8, 0, function(t)
			return vector.create(0, 20, -speed * t), vector.create(0, 0, -speed), { airborne = true }
		end)
		T.truthy(rank[worst] >= rank.correct, `hover at {speed} m/s: {worst}`)
	end
	-- pretending to move while the pose never changes
	local worst = react(new(), 12, 0, function()
		return vector.create(0, 20, 0), vector.create(0, 0, -5), { airborne = true }
	end)
	T.truthy(rank[worst] >= rank.correct, `frozen hover: {worst}`)
	worst = react(new(), 6, 0, function(t)
		local up = 14 -- m/s, far more than any ramp of the test track gives
		local y = math.max(0, up * t - 4.905 * t * t)
		local vy = if y > 0 then up - 9.81 * t else 0
		return vector.create(0, y, -40 * t), vector.create(0, vy, -40), { airborne = y > 1.5 }
	end)
	T.equal(worst, "none", "honest jump")
end)

T.test("attack: spinning the car is corrected, one glitch and a rollover are not", function()
	local function spin(rate: (number) -> number): string
		return react(new(), 3, 0, function(t)
			return vector.zero, vector.zero, { spin = rate(t) }
		end)
	end
	T.truthy(rank[spin(function()
		return 60
	end)] >= rank.correct)
	T.equal(
		spin(function(t)
			return if math.abs(t - 1) < 0.01 then 60 else 12
		end),
		"none"
	)
end)

T.test("attack: driving through a barrier is corrected", function()
	local state = new()
	local worst = react(state, 4, 0, function(t)
		return vector.create(0, 0, -20 * t), vector.create(0, 0, -20), { blocked = math.abs(t - 3) < 0.01 }
	end)
	T.equal(worst, "correct")
end)

T.test("attack: jumping away during the grace second is limited to what a car can drive", function()
	for distance, expected in { [10] = "none", [20] = "correct", [60] = "correct", [130] = "correct" } do
		local state = new()
		MovementValidator.expectTeleport(state, vector.zero, 0)
		local worst = react(state, 1.5, 0, function(t)
			return vector.create(if t > 0.5 then distance else 0, 0, 0), vector.zero, nil
		end)
		T.equal(worst, expected, `{distance} m`)
	end
end)

T.test("attack: full speed right after a placement is corrected, an honest launch is not", function()
	local cheat = new()
	MovementValidator.expectTeleport(cheat, vector.zero, 0)
	T.equal(
		react(cheat, 1.5, 0, function(t)
			return vector.create(0, 0, -13 * math.min(t, 1) - 65 * math.max(0, t - 1)), vector.create(0, 0, -65), nil
		end),
		"correct"
	)

	for _, id in { "tsurugane_setsuna_rs", "veltrani_falcetta" } do
		local car = (require :: any)(`../src/vehicles/catalog/{id}`)
		local world = ProvingGround.new(car)
		local state =
			MovementValidator.new(MovementValidator.defaultLimits(MovementValidator.topSpeedBound(car), LOW, HIGH))
		MovementValidator.expectTeleport(state, world.body.position, world.time)
		world.controls.throttle = 1
		local nextSample = 0
		ProvingGround.run(world, 6, function(w)
			if w.time >= nextSample then
				nextSample += STEP
				local verdict = MovementValidator.sample(state, w.body.position, w.body.velocity, w.time)
				T.equal(verdict.action, "none", `{id} t={w.time} {verdict.reason}`)
			end
			return nil
		end)
		T.equal(state.score, 0, id)
		T.equal(state.accepted, state.position, id)
	end
end)

T.test("only undisputed positions are evidence", function()
	local state = new()
	drive(state, 3, function()
		return vector.zero, vector.zero
	end)
	T.equal(state.accepted, vector.zero)
	MovementValidator.sample(state, vector.create(0, 0, -400), vector.zero, 3.1)
	T.equal(state.accepted, vector.zero)
	MovementValidator.expectTeleport(state, vector.zero, 3.1)
	T.equal(state.accepted, nil)
end)

T.test("attack: leaving the world during the grace second is noticed", function()
	for _, place in { vector.create(5000, 0, 0), vector.create(0, -200, 0), vector.create(0, 500, 0) } do
		local state = new()
		MovementValidator.expectTeleport(state, vector.zero, 0)
		T.truthy(rank[react(state, 0.95, 0, function()
			return place, vector.zero, nil
		end)] >= rank.correct)
	end
end)

T.test("attack: a new car keeps the score and the strikes", function()
	local state = new()
	local held = false
	for i = 1, 6 do
		local verdict = MovementValidator.sample(state, vector.create(0, -300, 0), vector.zero, i * 5)
		held = held or verdict.action == "hold"
		MovementValidator.rebase(state, state.limits, vector.zero, i * 5 + 0.1)
	end
	T.truthy(held)
end)

T.test("attack: reporting 97 m/s while moving 121 m/s is held, 250 m/s bursts are seen", function()
	local bound = MovementValidator.topSpeedBound(spec)
	local state = MovementValidator.new(MovementValidator.defaultLimits(bound, LOW, HIGH))
	T.truthy(rank[react(state, 10, 0, function(t)
		return vector.create(0, 0, 600 - bound * 1.25 * t), vector.create(0, 0, -bound), nil
	end)] >= rank.correct)
	-- fast between two validations only
	T.truthy(rank[react(new(), 6, 0, function()
		return vector.zero, vector.zero, { peakSpeed = 250 }
	end)] >= rank.correct)
end)

T.test("attack: not-a-number every sample ends in a hold", function()
	local state = new()
	local worst = react(state, 1, 0, function()
		return vector.create(0 / 0, 0, 0), vector.zero, nil
	end)
	T.equal(worst, "hold")
end)

-- Honest traces -------------------------------------------------------------------------------

T.test("honest: a stalled connection at top speed is forgiven once", function()
	for _, freeze in { 0.6, 1, 1.4, 2, 2.8 } do
		local state = new()
		local worst = react(state, 14, 0, function(t)
			local seen = if t > 5 and t < 5 + freeze then 5 else t
			return vector.create(0, 0, 900 - 68 * seen), vector.create(0, 0, -68), nil
		end)
		T.equal(worst, "none", `freeze {freeze} s`)
	end
	-- Used as a cheat it does not pay twice.
	local state = new()
	local worst = react(state, 9, 0, function(t)
		return vector.create(0, 0, -(t // 1.5) * 150), vector.create(0, 0, -50), nil
	end)
	T.truthy(rank[worst] >= rank.correct, worst)
end)

T.test("honest: after a correction the same mistake is not punished at once", function()
	local state = new()
	drive(state, 3, function()
		return vector.zero, vector.zero
	end)
	T.equal(MovementValidator.sample(state, vector.create(100, 0, 0), vector.zero, 3.1).action, "correct")
	T.between(state.score, 1, 2)
	MovementValidator.expectTeleport(state, vector.zero, 3.1)
	T.equal(
		react(state, 5, 3.1, function()
			return vector.zero, vector.zero, nil
		end),
		"none"
	)
end)

T.test("honest: random delay, loss and freezes never cause a correction", function()
	local seed = 7
	local function random(): number
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end
	for run = 1, 200 do
		local state = new()
		state.limits.low, state.limits.high = LOW * 100, HIGH * 100
		local top = 20 + 49 * random()
		local seen, clear = 0, 0
		local worst = react(state, 40, 0, function(t)
			if t >= clear then
				seen = math.max(seen, t - 0.05 - 0.25 * random())
				if random() < 0.03 then
					clear = t + 0.7 * random() -- lost packets
				end
			end
			-- accelerates, brakes, repeats
			local phase = seen % 16
			local v = if phase < 8 then math.min(top, 9 * phase) else math.max(0, math.min(top, 72) - 10 * (phase - 8))
			local x, step = 0, 0.02
			for i = 0, math.floor(seen / step) do
				local q = (i * step) % 16
				x += (if q < 8 then math.min(top, 9 * q) else math.max(0, math.min(top, 72) - 10 * (q - 8))) * step
			end
			return vector.create(x, 0, 0), vector.create(v, 0, 0), nil
		end)
		T.truthy(rank[worst] < rank.correct, `run {run}: {worst}`)
	end
end)

T.test("honest: being rammed repeatedly is not a speed hack", function()
	local state = new()
	local x, v = 0, 0
	local worst = react(state, 9, 0, function(t)
		v = if math.floor(t * 10 + 0.5) % 20 == 0 then 28 else math.max(0, v - 1)
		x += v * STEP
		return vector.create(x, 0, 0), vector.create(v, 0, 0), { nearCar = true, pushSpeed = 26 }
	end)
	T.equal(worst, "none")
	T.equal(state.score, 0)
end)

T.test("a car nearby explains its own speed, not any speed", function()
	local function jump(to: number, pushSpeed: number): string
		local state = new()
		return react(state, 3, 0, function(t)
			local v = if t < 1 then 0 else to
			return vector.create(math.max(0, t - 1) * v, 0, 0),
				vector.create(v, 0, 0),
				{ nearCar = true, pushSpeed = pushSpeed }
		end)
	end
	T.equal(jump(30, 25), "none")
	T.truthy(jump(60, 0) ~= "none", "a standing wreck beside it")
	T.truthy(jump(60, 10) ~= "none")
end)

T.finish()
