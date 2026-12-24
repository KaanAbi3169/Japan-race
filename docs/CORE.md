# REDLINE CORE (`src/core`)

Runtime services in pure strict Luau: no Roblox API, clocks and error sinks are injected. Seconds everywhere.
Tests: `luau tests/core_*.spec.luau`, one process per file. NOT RUN IN STUDIO.

Conventions: programming mistakes (unknown topic, key, state, cycle) throw. Expected runtime outcomes return
`false`/`nil` plus a reason. Every service that isolates errors takes a reporter `(message) -> ()`,
normally `log:reporter("scope")`.

## Log
`new{level?, capacity?, sink?, clock?}`, `debug/info/warn/error(scope, message)`, `setLevel`, `recent(n?)`,
`reporter(scope)`, `sinkFailures`. Keeps the newest `capacity` entries.
```lua
local log = Log.new({ level = "info", sink = function(e) print(e.level, e.scope, e.message) end })
log:info("race", "started")
```

## Signal / EventBus
`Signal.new(reporter)`: `connect`, `once`, `emit`, `disconnectAll`, `listenerCount`; a connection has `connected` and
`disconnect()`. Connected during an emit: called from the next emit on. Disconnected during an emit: silent at once.
`EventBus.new(topics, reporter)`: `topic(name)`, `connect`, `once`, `emit`. Payloads are untyped unless `topic()` is cast.
Listeners should not yield: the emitter waits for them.
```lua
local bus = EventBus.new({ "race.finished" }, log:reporter("bus"))
local finished = bus:topic("race.finished") :: Signal.Signal<string, number>
finished:connect(function(player, place) print(player, place) end)
finished:emit("player1", 1)
```

## ServiceRegistry
`register{name, init, start?, stop?, dependencies?, optionalDependencies?, optional?}`, `start() -> ok, reason`, `stop()`,
`order()`, `get(name)`, `status(name) -> status, reason`.
Each service runs `init(deps)` and then `start(instance)` before the next one begins; shutdown is the exact reverse.
`stop` runs once for every service whose `init` succeeded, also if its `start` failed, so it must cope with that.
A failed `optional` service is `degraded`; hard dependents fail with it, soft dependents receive `nil`.
Do not call `stop()` on the registry from inside `init` or `start`.
```lua
local registry = ServiceRegistry.new(log:reporter("services"))
registry:register({ name = "config", init = function() return { limit = 40 } end })
registry:register({ name = "traffic", dependencies = { "config" }, init = function(deps)
	return { cars = deps.config.limit }
end })
assert(registry:start())
```

## Scheduler
`new{frameBudget, onError, clock?, maxFrameTime?, maxFailures?}`, `add(definition)`, `remove`, `setEnabled`, `step(dt)`,
`stats(name)`, `systemDisabled` (signal: name, message), `lastFrameTime`, `framesOverBudget`.
Definition: `name, update(dt), rate?, priority?, budget?, critical?, maxCatchUp?, phase?`.
* Lower priority number runs first. Each system runs all its due steps before the next system.
* Non-critical systems are skipped if `elapsed + budget > frameBudget`. Their time is carried over, but only up to
  `maxCatchUp` steps (fixed rate) or `maxFrameTime` (variable rate).
* There is no fairness: under permanent overload the last systems starve. Watch `stats().shed`.
* A critical system that keeps failing is disabled too. The host must listen to `systemDisabled`.
```lua
local scheduler = Scheduler.new({ frameBudget = 0.006, onError = log:reporter("scheduler") })
scheduler:add({ name = "trafficAi", rate = 10, budget = 0.001, update = function(dt) end })
scheduler:step(1 / 60)
```

## StateMachine
`new(definition, context)`, `go(to) -> ok, reason`, `can(to)`, `tick(dt)`, `current`, `timeInState`.
Only listed transitions are possible. `tick` handlers may return the next state; other handlers cannot start transitions.
Handler errors reach the caller: failed `exit` keeps the old state, failed `enter` leaves the new one.
```lua
local machine = StateMachine.new({
	initial = "lobby",
	states = { lobby = {}, racing = { enter = function(race) race.running = true end } },
	transitions = { lobby = { racing = function(race) return race.players > 0 end } },
}, { players = 2, running = false })
assert(machine:go("racing"))
```

## Config / FeatureFlags
`Config.new(schema, layers)` (weakest first), `setLayer(name, values) -> ok, problems` (all or nothing), `number/string/boolean(key)`,
`resolve(key) -> value, layer`. Rules: `default, min?, max?, integer?, oneOf?`. Scalars only.
`FeatureFlags.new(defaults)`: `isEnabled`, `override(flag, bool?)`, `kill(flag, reason)`, `revive`, `killReason`. Kill beats overrides.
```lua
local config = Config.new({ ["traffic.max"] = { default = 40, min = 0, max = 200, integer = true } }, { "server" })
config:setLayer("server", { ["traffic.max"] = 60 })
local flags = FeatureFlags.new({ police = true })
flags:kill("police", "pathfinding bug")
```

## Rng
sfc32, identical on every platform. `new(seed)`, `next`, `range(min, max)`, `int(min, max)`, `pick`, `weighted(items, weights)`,
`shuffle` (in place), `uint32`, `fork(label)`, `serialize`, `Rng.deserialize`.
`fork` depends only on seed and label, so systems do not disturb each other; the same label gives the same stream.
Not suitable for secrets.
```lua
local rng = Rng.new(2024):fork("traffic")
local body = rng:weighted({ "kei", "van", "truck" }, { 6, 3, 1 })
```

## Guard
`isFinite`, `isFiniteVector`, `finiteOr`, `clamp(value, min, max, fallback)`, `expectFinite(value, name)`,
`watchdog(stuckAfter, minProgress)` with `check(dt, progress, active) -> "ok" | "stuck" | "invalid"` and `reset()`.
```lua
local dog = Guard.watchdog(4, 2) -- 2 m of route progress within 4 s
if dog:check(1 / 10, 120.5, true) ~= "ok" then dog:reset() end
```

## Pool
`new{maxSize, create, reset?, destroy?, clock?}`, `acquire() -> object?`, `release(object) -> ok`, `prewarm(n)`, `clearIdle()`,
`stats()`, `leaks(olderThan)`. `acquire` returns nil at the limit; double releases are refused and counted.
```lua
local pool = Pool.new({ maxSize = 64, create = function() return { alpha = 1 } end })
local smoke = pool:acquire()
if smoke then pool:release(smoke) end
```

## SpatialHash
`new(cellSize)`, `insert(item, x, z, radius?)`, `move`, `remove`, `queryRadius(x, z, radius, out?)`, `count`.
Results are unordered and unique; pass `out` to avoid allocations. The largest radius ever inserted widens all queries.
```lua
local grid = SpatialHash.new(50)
grid:insert("car1", 10, 20, 2)
local near = grid:queryRadius(0, 0, 100)
```

## SaveSchema
`new(versions)`, `load(stored) -> { ok, data, fromVersion } | { ok = false, code, message }`, `pack(data) -> envelope?, problem?`,
`SaveSchema.copy(value) -> copy?, problem?`. Codes: `corrupt, newer_version, migration_failed, invalid`.
Handle "no save yet" before calling `load`. On any error, do not overwrite the stored save.
```lua
local schema = SaveSchema.new({
	{},
	{ migrate = function(old) return { yen = old.cash } end, validate = function(d) return if d.yen >= 0 then nil else "debt" end },
})
local result = schema:load({ version = 1, data = { cash = 500 } })
if result.ok then print(result.data.yen) end
```

`Call.luau` (protected call with traceback) is internal to this package.
