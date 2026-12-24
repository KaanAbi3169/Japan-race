--!strict
local Scheduler = require("../src/core/Scheduler")
local T = require("./support/T")

local now = 0
local errors: { string } = {}

local function setup(frameBudget: number?): Scheduler.Scheduler
	now = 0
	errors = {}
	return Scheduler.new({
		frameBudget = frameBudget or 0.008,
		clock = function()
			return now
		end,
		onError = function(message)
			table.insert(errors, message)
		end,
	})
end

local function noop() end

T.test("fixed rate is independent of the frame rate", function()
	for _, frameRate in { 24, 30, 60, 75, 144, 240 } do
		local scheduler = setup()
		local steps, simulated = 0, 0
		scheduler:add({
			name = "ai",
			rate = 20,
			update = function(dt)
				steps += 1
				simulated += dt
			end,
		})
		for _ = 1, frameRate * 60 do
			scheduler:step(1 / frameRate)
		end
		T.equal(steps, 1200, `steps in 60 s at {frameRate} fps`)
		T.near(simulated, 60, 1e-6)
	end
end)

T.test("rate equal to frame rate runs exactly once per frame, no jitter", function()
	local scheduler = setup()
	local inFrame = 0
	scheduler:add({
		name = "s",
		rate = 60,
		update = function()
			inFrame += 1
		end,
	})
	for frame = 1, 10000 do
		inFrame = 0
		scheduler:step(1 / 60)
		T.equal(inFrame, 1, `frame {frame}`)
	end
end)

T.test("variable-rate system gets the frame time", function()
	local scheduler = setup()
	local seen: { number } = {}
	scheduler:add({
		name = "camera",
		update = function(dt)
			table.insert(seen, dt)
		end,
	})
	scheduler:step(0.01)
	scheduler:step(0.03)
	T.equal(#seen, 2)
	T.near(seen[1], 0.01, 1e-12)
	T.near(seen[2], 0.03, 1e-12)
end)

T.test("catch-up is limited, the backlog is dropped and does not return", function()
	local scheduler = setup()
	local steps = 0
	scheduler:add({
		name = "s",
		rate = 100,
		maxCatchUp = 4,
		critical = true,
		update = function()
			steps += 1
		end,
	})
	scheduler:step(0.2) -- 20 due
	T.equal(steps, 4)
	T.equal(scheduler:stats("s").droppedSteps, 16)
	scheduler:step(0.01)
	T.equal(steps, 5)
	scheduler:step(100) -- clamped to 0.25 s = 25 due
	T.equal(scheduler:stats("s").droppedSteps, 16 + 21)
end)

T.test("order: priority first, then registration", function()
	local scheduler = setup()
	local order: { string } = {}
	local function add(name: string, priority: number?)
		scheduler:add({
			name = name,
			priority = priority,
			update = function()
				table.insert(order, name)
			end,
		})
	end
	add("late", 10)
	add("x")
	add("y")
	add("z", 0)
	add("early", -5)
	scheduler:step(0.016)
	T.equal(table.concat(order, ","), "early,x,y,z,late")
end)

T.test("systems of equal rate are spread over frames, average rate stays right", function()
	local scheduler = setup()
	local perFrame = 0
	for index = 1, 5 do
		scheduler:add({
			name = `s{index}`,
			rate = 10,
			update = function()
				perFrame += 1
			end,
		})
	end
	local worst, total = 0, 0
	for _ = 1, 600 do
		perFrame = 0
		scheduler:step(1 / 60)
		worst = math.max(worst, perFrame)
		total += perFrame
	end
	T.between(worst, 1, 2, "5 systems on 6 frames must not pile up")
	T.between(total, 500, 505)
end)

T.test("explicit phase brings the first run forward", function()
	local scheduler = setup()
	local steps = 0
	scheduler:add({
		name = "s",
		rate = 10,
		phase = 0.5,
		update = function()
			steps += 1
		end,
	})
	scheduler:step(0.049)
	T.equal(steps, 0)
	scheduler:step(0.002)
	T.equal(steps, 1)
end)

T.test("over budget: non-critical systems are shed, critical ones never", function()
	local scheduler = setup(0.008)
	local ran: { [string]: number } = { physics = 0, traffic = 0, net = 0 }
	local physicsCost = 0.009
	scheduler:add({
		name = "physics",
		critical = true,
		priority = 1,
		update = function()
			now += physicsCost
			ran.physics += 1
		end,
	})
	scheduler:add({
		name = "traffic",
		priority = 2,
		update = function()
			ran.traffic += 1
		end,
	})
	scheduler:add({
		name = "net",
		critical = true,
		priority = 3,
		update = function()
			ran.net += 1
		end,
	})
	for _ = 1, 5 do
		scheduler:step(0.016)
	end
	T.equal(ran.physics, 5)
	T.equal(ran.net, 5)
	T.equal(ran.traffic, 0)
	T.equal(scheduler:stats("traffic").shed, 5)
	T.equal(scheduler.framesOverBudget, 5)
	physicsCost = 0.001
	scheduler:step(0.016)
	T.equal(ran.traffic, 1)
	T.equal(scheduler.framesOverBudget, 5)
end)

T.test("shed time is not lost: the next run receives it", function()
	local scheduler = setup(0.008)
	local cost, received, fixedSteps = 0.02, 0, 0
	scheduler:add({
		name = "heavy",
		critical = true,
		update = function()
			now += cost
		end,
	})
	scheduler:add({
		name = "variable",
		update = function(dt)
			received = dt
		end,
	})
	scheduler:add({
		name = "fixed",
		rate = 50,
		update = function()
			fixedSteps += 1
		end,
	})
	scheduler:step(0.02)
	scheduler:step(0.02)
	T.equal(fixedSteps, 0)
	cost = 0
	scheduler:step(0.02)
	T.near(received, 0.06, 1e-12)
	T.equal(fixedSteps, 3)
end)

T.test("declared budget is reserved in advance, but fits when there is room", function()
	local scheduler = setup(0.008)
	local cost, big, small = 0.005, 0, 0
	scheduler:add({
		name = "base",
		critical = true,
		update = function()
			now += cost
		end,
	})
	scheduler:add({
		name = "big",
		budget = 0.004,
		update = function()
			big += 1
			now += 0.006
		end,
	})
	scheduler:add({
		name = "small",
		budget = 0.001,
		update = function()
			small += 1
		end,
	})
	scheduler:step(0.016)
	T.equal(big, 0)
	T.equal(small, 1)
	cost = 0
	scheduler:step(0.016)
	T.equal(big, 1)
	T.equal(scheduler:stats("big").overBudget, 1)
	T.equal(scheduler:stats("small").overBudget, 0)
end)

T.test("a non-critical system cannot blow the frame with its own catch-up", function()
	local scheduler = setup(0.008)
	local steps = 0
	scheduler:add({
		name = "slow",
		rate = 100,
		update = function()
			steps += 1
			now += 0.005
		end,
	})
	scheduler:step(0.04) -- 4 due; after two updates 10 ms are used
	T.equal(steps, 2)
end)

T.test("timing statistics come from the injected clock", function()
	local scheduler = setup()
	local costs = { 0.001, 0.004, 0.002 }
	local index = 0
	scheduler:add({
		name = "s",
		update = function()
			index += 1
			now += costs[index]
		end,
	})
	for _ = 1, 3 do
		scheduler:step(0.016)
	end
	local stats = scheduler:stats("s")
	T.equal(stats.runs, 3)
	T.near(stats.totalTime, 0.007, 1e-12)
	T.near(stats.maxTime, 0.004, 1e-12)
	T.near(stats.lastTime, 0.002, 1e-12)
	T.near(scheduler.lastFrameTime, 0.002, 1e-12)
end)

T.test("errors are isolated; N in a row disable the system and raise the event once", function()
	local scheduler = setup()
	local calls, healthy = 0, 0
	local disabled: { string } = {}
	scheduler.systemDisabled:connect(function(name, message)
		table.insert(disabled, name)
		T.truthy((string.find(message, "kaputt")))
	end)
	scheduler:add({
		name = "bad",
		update = function()
			calls += 1
			error("kaputt")
		end,
	})
	scheduler:add({
		name = "good",
		update = function()
			healthy += 1
		end,
	})
	for _ = 1, 6 do
		scheduler:step(0.016)
	end
	T.equal(calls, 3)
	T.equal(healthy, 6)
	T.equal(table.concat(disabled, ","), "bad")
	T.equal(#errors, 3)
	T.equal(scheduler:stats("bad").enabled, false)
	scheduler:setEnabled("bad", true)
	scheduler:step(0.016)
	T.equal(calls, 4)
	T.equal(scheduler:stats("bad").enabled, true, "failure count restarts after re-enabling")
end)

T.test("occasional errors never disable: a success resets the count", function()
	local scheduler = setup()
	local calls = 0
	scheduler:add({
		name = "flaky",
		update = function()
			calls += 1
			assert(calls % 3 == 0, "two of three fail")
		end,
	})
	for _ = 1, 30 do
		scheduler:step(0.016)
	end
	T.equal(calls, 30)
	T.equal(scheduler:stats("flaky").failures, 20)
end)

T.test("systems can be added and removed from inside an update", function()
	local scheduler = setup()
	local order: { string } = {}
	scheduler:add({
		name = "a",
		update = function()
			table.insert(order, "a")
			scheduler:remove("a")
			scheduler:remove("b")
			scheduler:add({
				name = "d",
				update = function()
					table.insert(order, "d")
				end,
			})
		end,
	})
	for _, name in { "b", "c" } do
		scheduler:add({
			name = name,
			update = function()
				table.insert(order, name)
			end,
		})
	end
	scheduler:step(0.016)
	T.equal(table.concat(order, ","), "a,c")
	scheduler:step(0.016)
	T.equal(table.concat(order, ","), "a,c,c,d")
end)

T.test("invalid frame times are ignored and reported", function()
	local scheduler = setup()
	local calls = 0
	scheduler:add({
		name = "s",
		update = function()
			calls += 1
		end,
	})
	scheduler:step(0 / 0)
	scheduler:step(-1)
	scheduler:step(math.huge)
	T.equal(calls, 0)
	T.equal(#errors, 3)
	scheduler:step(0.016)
	T.equal(calls, 1)
end)

T.test("bad definitions are rejected", function()
	local scheduler = setup(0.008)
	T.throws(function()
		scheduler:add({ name = "s", rate = 0, update = noop })
	end, "rate")
	T.throws(function()
		scheduler:add({ name = "s", budget = 0.009, update = noop })
	end, "never fit")
	T.throws(function()
		scheduler:add({ name = "s", rate = 1, phase = 1, update = noop })
	end, "phase")
	scheduler:add({ name = "s", update = noop })
	T.throws(function()
		scheduler:add({ name = "s", update = noop })
	end, "added twice")
	T.throws(function()
		scheduler:stats("missing")
	end, "unknown system")
end)

T.finish()
