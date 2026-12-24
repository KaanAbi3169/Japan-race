--!strict
--!nolint DeprecatedApi
local EventBus = require("../src/core/EventBus")
local Log = require("../src/core/Log")
local Signal = require("../src/core/Signal")
local T = require("./support/T")

local function silent(_message: string) end

local function recorder(): ({ string }, (tag: string) -> () -> ())
	local calls: { string } = {}
	return calls, function(tag: string)
		return function()
			table.insert(calls, tag)
		end
	end
end

T.test("Signal passes every argument including nil, in connection order", function()
	local signal = Signal.new(silent) :: Signal.Signal<...any>
	local seen: { string } = {}
	for _, tag in { "a", "b", "c" } do
		signal:connect(function(...: any)
			table.insert(seen, `{tag}{select("#", ...)}{tostring((select(2, ...)))}`)
		end)
	end
	signal:emit(1, nil, nil)
	T.equal(table.concat(seen, " "), "a3nil b3nil c3nil")
end)

T.test("Signal: listener that disconnects itself does not make its neighbour miss the event", function()
	local calls, record = recorder()
	local signal = Signal.new(silent) :: Signal.Signal<>
	local own: Signal.Connection
	signal:connect(record("a"))
	own = signal:connect(function()
		table.insert(calls, "self")
		own:disconnect()
	end)
	signal:connect(record("b"))
	signal:emit()
	signal:emit()
	T.equal(table.concat(calls, ","), "a,self,b,a,b")
end)

T.test("Signal: disconnecting others during emit takes effect at once", function()
	local calls, record = recorder()
	local signal = Signal.new(silent) :: Signal.Signal<>
	local first: Signal.Connection, last: Signal.Connection
	first = signal:connect(record("first"))
	signal:connect(function()
		first:disconnect()
		last:disconnect()
	end)
	signal:connect(record("middle"))
	last = signal:connect(record("last"))
	signal:emit()
	signal:emit()
	T.equal(table.concat(calls, ","), "first,middle,middle")
	T.equal(signal:listenerCount(), 2)
	T.equal(last.connected, false)
end)

T.test("Signal: connecting during emit waits for the next emit, also after a disconnect", function()
	local calls, record = recorder()
	local signal = Signal.new(silent) :: Signal.Signal<>
	local victim = signal:connect(record("victim"))
	signal:once(function()
		signal:connect(record("late1"))
		victim:disconnect()
		signal:connect(record("late2"))
	end)
	signal:emit()
	T.equal(table.concat(calls, ","), "victim")
	signal:emit()
	T.equal(table.concat(calls, ","), "victim,late1,late2")
end)

T.test("Signal: once fires once even when it emits again itself", function()
	local signal = Signal.new(silent) :: Signal.Signal<>
	local count = 0
	signal:once(function()
		count += 1
		signal:emit()
	end)
	signal:emit()
	T.equal(count, 1)
	T.equal(signal:listenerCount(), 0)
end)

T.test("Signal: disconnectAll during emit silences the rest; disconnect twice is harmless", function()
	local calls, record = recorder()
	local signal = Signal.new(silent) :: Signal.Signal<>
	local connection = signal:connect(function()
		signal:disconnectAll()
	end)
	signal:connect(record("x"))
	signal:emit()
	T.equal(#calls, 0)
	signal:connect(record("new"))
	connection:disconnect()
	connection:disconnect()
	signal:emit()
	T.equal(table.concat(calls, ","), "new")
end)

T.test("Signal: a throwing listener is reported and the others still run, even if the reporter throws", function()
	local calls, record = recorder()
	local reports: { string } = {}
	local signal = Signal.new(function(message)
		table.insert(reports, message)
		error("reporter broken")
	end) :: Signal.Signal<>
	signal:connect(function()
		error("boom")
	end)
	signal:connect(record("after"))
	signal:emit()
	T.equal(#calls, 1)
	T.equal(#reports, 1)
	T.truthy(string.find(reports[1], "boom"), "original error must be in the report")
end)

T.test("EventBus separates topics, rejects unknown ones and names the topic in errors", function()
	local log = Log.new()
	local bus = EventBus.new({ "race.finished", "race.started" }, log:reporter("bus"))
	local place = 0
	bus:connect("race.finished", function(value: number)
		place = value
	end)
	bus:connect("race.finished", function()
		error("bad listener")
	end)
	bus:emit("race.started", 9)
	T.equal(place, 0)
	bus:emit("race.finished", 2)
	T.equal(place, 2)
	local entry = log:recent()[1]
	T.equal(entry.level, "error")
	T.truthy((string.find(entry.message, "race.finished", 1, true)))
	T.throws(function()
		bus:emit("race.finnished")
	end, "unknown topic")
	T.throws(function()
		bus:connect("nope", silent)
	end, "unknown topic")
	T.throws(function()
		EventBus.new({ "a", "a" }, silent)
	end, "declared twice")
end)

T.test("Log filters by level and keeps the newest entries in order after wrapping", function()
	local now = 0
	local written = 0
	local log = Log.new({
		capacity = 3,
		clock = function()
			now += 1
			return now
		end,
		sink = function()
			written += 1
		end,
	})
	log:debug("t", "hidden")
	T.equal(#log:recent(), 0)
	for index = 1, 7 do
		log:info("t", `m{index}`)
	end
	local texts = {}
	for _, entry in log:recent() do
		table.insert(texts, `{entry.message}@{entry.time}`)
	end
	T.equal(table.concat(texts, ","), "m5@5,m6@6,m7@7")
	T.equal(log:recent(2)[1].message, "m6")
	T.equal(#log:recent(0), 0)
	T.equal(written, 7)
	log:setLevel("error")
	log:warn("t", "hidden")
	T.equal(written, 7)
end)

T.test("Log survives a throwing sink and counts it", function()
	local log = Log.new({
		sink = function()
			error("disk full")
		end,
	})
	log:error("t", "kept")
	T.equal(log.sinkFailures, 1)
	T.equal(log:recent()[1].message, "kept")
end)

T.test("Signal: runaway recursion is cut off, reported once, and the signal keeps working", function()
	for _, listeners in { 1, 4 } do
		local calls, reports, outer = 0, 0, 0
		local signal = Signal.new(function()
			reports += 1
		end) :: Signal.Signal<number>
		for _ = 1, listeners do
			signal:connect(function(level)
				calls += 1
				if calls > 5000 then
					return -- keeps the test finite if the limit is missing
				end
				signal:emit(level + 1)
			end)
		end
		signal:connect(function(level)
			if level == 1 then
				outer += 1
			end
		end)
		signal:emit(1)
		T.equal(reports, 1)
		T.between(calls, 16, 16 * listeners)
		T.equal(outer, 1, "other listeners still get the original event")
		signal:emit(1)
		T.equal(reports, 2, "the limit must be released after the outermost emit")
		T.equal(outer, 2)
	end
end)

T.test("Signal: legitimate nesting works and sleeping listeners do not use up the limit", function()
	local reports = 0
	local signal = Signal.new(function()
		reports += 1
	end) :: Signal.Signal<number>
	local deepest = 0
	signal:connect(function(level)
		deepest = math.max(deepest, level)
		if level > 0 and level < 16 then
			signal:emit(level + 1)
		elseif level == -1 then
			coroutine.yield()
		end
	end)
	signal:emit(1)
	T.equal(deepest, 16)
	for _ = 1, 40 do
		coroutine.resume(coroutine.create(function()
			signal:emit(-1)
		end))
	end
	deepest = 0
	signal:emit(1)
	T.equal(deepest, 16)
	T.equal(reports, 0)
end)

T.test("Signal: a closed connection does not keep its listener alive", function()
	local signal = Signal.new(silent) :: Signal.Signal<>
	local weak: { any } = setmetatable({}, { __mode = "v" }) :: any
	local kept: { Signal.Connection } = {}
	local function connect(index: number)
		local payload = table.create(10, index)
		weak[index] = payload
		kept[index] = signal:connect(function()
			payload[1] += 1
		end)
	end
	connect(1)
	kept[1]:disconnect()
	connect(2)
	signal:disconnectAll()
	-- overwrite stale stack slots, then collect
	local function churn(depth: number): number
		return if depth > 0 then churn(depth - 1) + 1 else 0
	end
	churn(50)
	local collect = (getfenv(1) :: any).collectgarbage -- CLI only, unknown to the analyser
	collect("collect")
	collect("collect")
	T.equal(weak[1], nil)
	T.equal(weak[2], nil)
	T.equal(#kept, 2)
end)

T.finish()
