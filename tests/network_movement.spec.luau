--!strict
local MovementValidator = require("../src/network/MovementValidator")
local ProvingGround = require("../src/vehicles/ProvingGround")
local T = require("./support/T")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local STEP = 0.1
local function new()
	return MovementValidator.new(MovementValidator.defaultLimits(70))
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

T.finish()
