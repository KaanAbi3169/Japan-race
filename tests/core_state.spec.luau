--!strict
local Config = require("../src/core/Config")
local FeatureFlags = require("../src/core/FeatureFlags")
local Guard = require("../src/core/Guard")
local StateMachine = require("../src/core/StateMachine")
local T = require("./support/T")

local NAN = 0 / 0

type Race = { trace: { string }, ready: boolean, failEnter: boolean, failExit: boolean }

local function race(): (StateMachine.StateMachine<Race>, Race)
	local context: Race = { trace = {}, ready = false, failEnter = false, failExit = false }
	local machine = StateMachine.new(
		{
			initial = "lobby",
			states = {
				lobby = {
					enter = function(c: Race, from: string?)
						table.insert(c.trace, `+lobby({tostring(from)})`)
					end,
					exit = function(c: Race, to: string)
						table.insert(c.trace, `-lobby({to})`)
						assert(not c.failExit, "exit failed")
					end,
				},
				countdown = {
					enter = function(c: Race, from: string?)
						table.insert(c.trace, `+countdown({tostring(from)})`)
						assert(not c.failEnter, "enter failed")
					end,
					tick = function(_c: Race, dt: number): string?
						return if dt > 1 then "racing" else nil
					end,
				},
				racing = {},
			},
			transitions = {
				lobby = {
					countdown = function(c: Race)
						return c.ready
					end,
				},
				countdown = { racing = true, lobby = true },
			},
		} :: StateMachine.Definition<Race>,
		context
	)
	return machine, context
end

T.test("StateMachine: guard blocks, then exit runs before enter with the right partners", function()
	local machine, context = race()
	local ok, reason = machine:go("countdown")
	T.equal(ok, false)
	T.truthy((string.find(tostring(reason), "guard")))
	T.equal(machine.current, "lobby")
	context.ready = true
	T.equal((machine:go("countdown")), true)
	T.equal(table.concat(context.trace, " "), "+lobby(nil) -lobby(countdown) +countdown(lobby)")
end)

T.test("StateMachine: undeclared transitions have no side effect, unknown states throw", function()
	local machine, context = race()
	local ok, reason = machine:go("racing")
	T.equal(ok, false)
	T.truthy((string.find(tostring(reason), 'no transition "lobby" -> "racing"', 1, true)))
	T.equal((machine:go("lobby")), false, "self transition must be declared")
	T.equal(#context.trace, 1)
	T.throws(function()
		machine:go("racign")
	end, "unknown state")
end)

T.test("StateMachine: tick measures time and follows the returned state; final states stay", function()
	local machine, context = race()
	context.ready = true
	machine:tick(3)
	machine:go("countdown")
	T.equal(machine.timeInState, 0)
	machine:tick(0.5)
	machine:tick(0.5)
	T.near(machine.timeInState, 1, 1e-12)
	T.equal(machine.current, "countdown")
	machine:tick(2)
	T.equal(machine.current, "racing")
	T.equal(machine.timeInState, 0)
	machine:tick(5)
	T.equal((machine:go("lobby")), false)
end)

T.test("StateMachine: handler errors leave a defined, usable state", function()
	local machine, context = race()
	context.ready = true
	context.failExit = true
	T.throws(function()
		machine:go("countdown")
	end, "exit failed")
	T.equal(machine.current, "lobby")
	context.failExit = false
	context.failEnter = true
	T.throws(function()
		machine:go("countdown")
	end, "enter failed")
	T.equal(machine.current, "countdown")
	T.equal((machine:go("racing")), true, "machine must not stay locked")
end)

T.test("StateMachine: transitions from inside a handler are rejected", function()
	local machine: StateMachine.StateMachine<any>
	local inner: boolean?
	machine = StateMachine.new(
		{
			initial = "a",
			states = {
				a = {},
				b = {
					enter = function()
						inner = machine:go("c")
					end,
				},
				c = {},
			},
			transitions = { a = { b = true }, b = { c = true } },
		} :: StateMachine.Definition<any>,
		nil
	)
	machine:go("b")
	T.equal(inner, false)
	T.equal(machine.current, "b")
	T.equal((machine:go("c")), true)
end)

T.test("StateMachine: typos in the table fail at construction", function()
	T.throws(function()
		StateMachine.new({ initial = "a", states = { a = {} }, transitions = { a = { zz = true } } } :: any, nil)
	end, 'unknown state "zz"')
	T.throws(function()
		StateMachine.new({ initial = "x", states = { a = {} }, transitions = {} } :: any, nil)
	end, "unknown initial")
end)

local schema: Config.Schema = {
	["traffic.max"] = { default = 40, min = 0, max = 200, integer = true },
	["net.rate"] = { default = 20.5, min = 1 },
	["region"] = { default = "tokyo", oneOf = { "tokyo", "osaka" } },
	["police"] = { default = true },
}

T.test("Config: strongest layer wins regardless of the order of setting", function()
	local config = Config.new(schema, { "place", "server" })
	T.equal(config:number("traffic.max"), 40)
	config:setLayer("server", { ["traffic.max"] = 10, police = false })
	config:setLayer("place", { ["traffic.max"] = 80, region = "osaka" })
	T.equal(config:number("traffic.max"), 10)
	T.equal(config:string("region"), "osaka")
	T.equal(config:boolean("police"), false, "false must override true")
	local _, origin = config:resolve("region")
	T.equal(origin, "place")
	config:setLayer("server", {})
	T.equal(config:number("traffic.max"), 80)
	local _, defaultOrigin = config:resolve("net.rate")
	T.equal(defaultOrigin, "default")
end)

T.test("Config: one bad value rejects the whole layer and keeps the old one", function()
	local config = Config.new(schema, { "server" })
	config:setLayer("server", { ["traffic.max"] = 7 })
	local bad: { [string]: any } = {
		police = false,
		["traffic.max"] = 201,
		["net.rate"] = NAN,
		region = "kyoto",
		unknown = 1,
	}
	local ok, problems = config:setLayer("server", bad)
	T.equal(ok, false)
	T.equal(#problems, 4)
	T.equal(config:number("traffic.max"), 7)
	T.equal(config:boolean("police"), true)
	local cases: { any } = { 1.5, "5", -1, math.huge }
	for _, value in cases do
		T.equal((config:setLayer("server", { ["traffic.max"] = value })), false, tostring(value))
	end
end)

T.test("Config: later edits of the passed table have no effect; misuse throws", function()
	local config = Config.new(schema, { "server" })
	local values: { [string]: any } = { ["traffic.max"] = 7 }
	config:setLayer("server", values)
	values["traffic.max"] = 9999
	T.equal(config:number("traffic.max"), 7)
	T.throws(function()
		config:number("trafic.max")
	end, "unknown config key")
	T.throws(function()
		config:number("region")
	end, "not a number")
	T.throws(function()
		Config.new({ a = { default = 5, max = 1 } }, {})
	end, "invalid default")
end)

T.test("FeatureFlags: kill beats overrides made before and after it", function()
	local flags = FeatureFlags.new({ police = true, drift = false })
	flags:override("drift", true)
	T.equal(flags:isEnabled("drift"), true)
	flags:kill("drift", "exploit")
	T.equal(flags:isEnabled("drift"), false)
	flags:override("drift", true)
	T.equal(flags:isEnabled("drift"), false)
	T.equal(flags:killReason("drift"), "exploit")
	flags:revive("drift")
	T.equal(flags:isEnabled("drift"), true)
	flags:override("drift", nil)
	T.equal(flags:isEnabled("drift"), false)
	flags:override("police", false)
	T.equal(flags:isEnabled("police"), false)
	T.throws(function()
		flags:isEnabled("polcie")
	end, "unknown feature flag")
end)

T.test("Guard: NaN, infinities and foreign types never get through", function()
	local bad: { any } = { NAN, math.huge, -math.huge, "1", {} }
	for _, value in bad do
		T.equal(Guard.isFinite(value), false, tostring(value))
		T.equal(Guard.finiteOr(value, 3), 3)
		T.throws(function()
			Guard.expectFinite(value, "speed")
		end, "speed must be")
	end
	T.equal(Guard.isFinite(0), true)
	T.equal(Guard.expectFinite(-1e300, "x"), -1e300)
	T.equal(Guard.clamp(NAN, 0, 1, 0.5), 0.5)
	T.equal(Guard.clamp(nil, 0, 1, 0), 0)
	T.equal(Guard.clamp(math.huge, 0, 1, 0), 1)
	T.equal(Guard.clamp(-5, 0, 1, 0.5), 0)
	T.equal(Guard.isFiniteVector(vector.create(1, 2, 3)), true)
	T.equal(Guard.isFiniteVector(vector.create(1, NAN, 3)), false)
	T.equal(Guard.isFiniteVector(vector.create(1, 2, -math.huge)), false)
end)

T.test("Watchdog: reports stuck in time, recovers on progress, ignores expected stops", function()
	local dog = Guard.watchdog(2, 1)
	T.equal(dog:check(0.5, 10, true), "ok")
	for _ = 1, 3 do
		T.equal(dog:check(0.5, 10.4, true), "ok")
	end
	T.equal(dog:check(0.5, 10.4, true), "stuck")
	T.equal(dog:check(0.5, 10.4, true), "stuck")
	T.equal(dog:check(0.5, 11.5, true), "ok")
	for _ = 1, 20 do
		T.equal(dog:check(0.5, 11.5, false), "ok")
	end
	for _ = 1, 3 do
		T.equal(dog:check(0.5, 11.5, true), "ok", "waiting time must not count")
	end
	T.equal(dog:check(0.5, 11.5, true), "stuck")
	dog:reset()
	T.equal(dog:check(0.5, 11.5, true), "ok")
end)

T.test("Watchdog: slow continuous movement is fine, trembling is stuck, NaN is invalid", function()
	local slow = Guard.watchdog(2, 1)
	for index = 1, 100 do
		T.equal(slow:check(0.1, index * 0.1, true), "ok")
	end
	local tremble = Guard.watchdog(2, 1)
	local last: string = "ok"
	for index = 1, 30 do
		last = tremble:check(0.1, 5 + (index % 2) * 0.5, true)
	end
	T.equal(last, "stuck")
	T.equal(tremble:check(0.1, NAN, true), "invalid")
end)

T.test("StateMachine: a guard cannot move the machine and an error in it does not lock it", function()
	local machine: StateMachine.StateMachine<any>
	local inner: boolean?
	local fail = false
	machine = StateMachine.new(
		{
			initial = "a",
			states = { a = {}, b = {}, c = {} },
			transitions = {
				a = {
					b = function()
						assert(not fail, "guard broke")
						inner = machine:go("c")
						return true
					end,
					c = true,
				},
			},
		} :: StateMachine.Definition<any>,
		nil
	)
	fail = true
	T.throws(function()
		machine:go("b")
	end, "guard broke")
	fail = false
	T.equal((machine:go("b")), true)
	T.equal(inner, false)
	T.equal(machine.current, "b")
end)

T.test("StateMachine: tick asking for an unlisted transition throws, a rejecting guard does not", function()
	local target = "c"
	local machine = StateMachine.new(
		{
			initial = "a",
			states = {
				a = {
					tick = function(): string?
						return target
					end,
				},
				b = {},
				c = {},
			},
			transitions = {
				a = {
					b = function()
						return false
					end,
				},
			},
		} :: StateMachine.Definition<any>,
		nil
	)
	T.throws(function()
		machine:tick(1)
	end, 'tick requested "c"')
	target = "b"
	machine:tick(1)
	T.equal(machine.current, "a")
end)

T.test("FeatureFlags: kill without a reason still kills", function()
	local flags = FeatureFlags.new({ police = true })
	flags:kill("police")
	T.equal(flags:isEnabled("police"), false)
	T.truthy(flags:killReason("police") ~= nil)
	flags:revive("police")
	T.equal(flags:isEnabled("police"), true)
end)

T.test("Config: NaN limits in the schema are rejected", function()
	for _, rule in { { default = 5, min = NAN }, { default = 5, max = NAN } } :: { Config.Rule } do
		T.throws(function()
			Config.new({ a = rule }, {})
		end, "must not be NaN")
	end
end)

T.finish()
