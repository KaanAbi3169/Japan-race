--!strict
local ServiceRegistry = require("../src/core/ServiceRegistry")
local T = require("./support/T")

local function setup()
	local trace: { string } = {}
	local errors: { string } = {}
	local registry = ServiceRegistry.new(function(message)
		table.insert(errors, message)
	end)
	-- Registers a service that records its lifecycle; `failAt` makes that phase throw.
	local function add(name: string, dependencies: { string }?, failAt: string?, optional: boolean?)
		local function phase(label: string)
			table.insert(trace, `{label}:{name}`)
			if failAt == label then
				error(`{label} broke`)
			end
		end
		registry:register({
			name = name,
			dependencies = dependencies,
			optional = optional,
			init = function()
				phase("init")
				return { name = name }
			end,
			start = function()
				phase("start")
			end,
			stop = function()
				phase("stop")
			end,
		})
	end
	return registry, add, trace, errors
end

T.test("boots dependencies first and shuts down in exact reverse order", function()
	local registry, add, trace = setup()
	add("race", { "vehicles", "economy" })
	add("vehicles", { "config" })
	add("economy", { "config" })
	add("config")
	T.equal(table.concat(registry:order(), ","), "config,vehicles,economy,race")
	local ok = registry:start()
	T.equal(ok, true)
	T.equal(registry:get("race").name, "race")
	table.clear(trace)
	registry:stop()
	registry:stop()
	T.equal(table.concat(trace, ","), "stop:race,stop:economy,stop:vehicles,stop:config")
	T.equal(registry:get("race"), nil)
	T.equal((registry:status("race")), "stopped")
end)

T.test("dependents receive the instance; undeclared access is an error", function()
	local registry, add, _, errors = setup()
	add("config")
	add("secret")
	local received: any
	registry:register({
		name = "user",
		dependencies = { "config" },
		init = function(deps)
			received = deps.config
			return deps.secret
		end,
	})
	local ok, reason = registry:start()
	T.equal(received.name, "config")
	T.equal(ok, false)
	T.truthy((string.find(tostring(reason), 'undeclared dependency "secret"')))
	T.equal(#errors, 1)
end)

T.test("cycle is reported with its path only, without the services leading to it", function()
	local registry, add = setup()
	add("entry", { "a" })
	add("a", { "b" })
	add("b", { "c" })
	add("c", { "a" })
	T.throws(function()
		registry:start()
	end, "^dependency cycle: a %-> b %-> c %-> a$")
end)

T.test("self dependency, unknown dependency and duplicate names are rejected", function()
	local registry, add = setup()
	add("a", { "a" })
	T.throws(function()
		registry:order()
	end, "a %-> a")
	T.throws(function()
		add("a")
	end, "registered twice")
	local other, addOther = setup()
	addOther("x", { "ghost" })
	T.throws(function()
		other:start()
	end, '"x" depends on unknown service "ghost"')
end)

T.test("init failure stops what already runs and never touches later services", function()
	local registry, add, trace, errors = setup()
	add("a")
	add("b", { "a" })
	add("bad", { "b" }, "init")
	add("later")
	local ok, reason = registry:start()
	T.equal(ok, false)
	T.truthy((string.find(tostring(reason), "bad")))
	T.equal(table.concat(trace, ","), "init:a,start:a,init:b,start:b,init:bad,stop:b,stop:a")
	T.equal((registry:status("bad")), "failed")
	T.equal((registry:status("later")), "registered")
	T.equal(#errors, 1)
end)

T.test("start failure also stops the failing service, because its init had succeeded", function()
	local registry, add, trace = setup()
	add("a")
	add("bad", { "a" }, "start")
	registry:start()
	T.equal(table.concat(trace, ","), "init:a,start:a,init:bad,start:bad,stop:bad,stop:a")
end)

T.test("a stop that throws is reported and does not block the others", function()
	local registry, add, trace, errors = setup()
	add("a")
	add("b", nil, "stop")
	add("c")
	registry:start()
	table.clear(trace)
	registry:stop()
	T.equal(table.concat(trace, ","), "stop:c,stop:b,stop:a")
	T.equal(#errors, 1)
end)

T.test("optional failure degrades it and its hard dependents; soft dependents get nil", function()
	local registry, add, trace = setup()
	add("core")
	add("music", { "core" }, "start", true)
	add("radio", { "music" }, nil, true)
	local sawMusic: any = "unset"
	registry:register({
		name = "hud",
		optionalDependencies = { "music", "notRegistered" },
		init = function(deps)
			sawMusic = deps.music
			assert(deps.notRegistered == nil)
			return {}
		end,
	})
	local ok = registry:start()
	T.equal(ok, true)
	T.equal(sawMusic, nil)
	T.equal((registry:status("music")), "degraded")
	local status, reason = registry:status("radio")
	T.equal(status, "degraded")
	T.truthy((string.find(tostring(reason), 'dependency "music" is degraded')))
	T.equal((registry:status("hud")), "running")
	T.equal(table.find(trace, "init:radio"), nil)
	table.clear(trace)
	registry:stop()
	T.equal(table.concat(trace, ","), "stop:core", "degraded services must not be stopped again")
end)

T.test("a required service cannot run on a degraded hard dependency", function()
	local registry, add, trace = setup()
	add("music", nil, "init", true)
	add("race", { "music" })
	local ok = registry:start()
	T.equal(ok, false)
	T.equal(table.find(trace, "init:race"), nil)
end)

T.test("a registry can restart after a failed boot", function()
	local attempts = 0
	local registry = ServiceRegistry.new(function() end)
	registry:register({
		name = "flaky",
		init = function()
			attempts += 1
			assert(attempts > 1, "first attempt fails")
			return { attempts = attempts }
		end,
	})
	T.equal((registry:start()), false)
	T.equal((registry:start()), true)
	T.equal(registry:get("flaky").attempts, 2)
	T.throws(function()
		registry:start()
	end, "already running")
end)

for _, phase in { "init", "start" } do
	for _, yields in { false, true } do
		T.test(`stop() {if yields then "while" else "inside"} a service's {phase} ends the boot cleanly`, function()
			local trace: { string } = {}
			local registry = ServiceRegistry.new(function() end)
			local function interrupt()
				if yields then
					coroutine.yield()
				else
					registry:stop()
				end
			end
			for _, name in { "db", "mid", "late" } do
				registry:register({
					name = name,
					init = function()
						table.insert(trace, `init:{name}`)
						if name == "mid" and phase == "init" then
							interrupt()
						end
						return {}
					end,
					start = function()
						if name == "mid" then
							table.insert(trace, "start:mid")
						end
						if name == "mid" and phase == "start" then
							interrupt()
						end
					end,
					stop = function()
						table.insert(trace, `stop:{name}`)
					end,
				})
			end
			local ok: boolean?, reason: string? = nil, nil
			local thread = coroutine.create(function()
				ok, reason = registry:start()
			end)
			coroutine.resume(thread)
			if yields then
				registry:stop()
				T.throws(function()
					registry:start()
				end, "already running", "a second boot must wait until the first has unwound")
				coroutine.resume(thread)
			end
			T.equal(ok, false)
			T.equal(reason, "stopped during start")
			local started = if phase == "start" then "start:mid," else ""
			T.equal(table.concat(trace, ","), `init:db,init:mid,{started}stop:mid,stop:db`)
			T.equal((registry:status("mid")), "stopped")
			local events = #trace
			T.equal((registry:status("late")), "registered")
			registry:stop()
			T.equal(#trace, events)
		end)
	end
end

T.test("a boot whose thread was cancelled can be stopped and started again", function()
	local stopped: { string } = {}
	local sleep = true
	local registry = ServiceRegistry.new(function() end)
	for _, name in { "a", "b" } do
		registry:register({
			name = name,
			init = function()
				return {}
			end,
			start = function()
				if name == "b" and sleep then
					coroutine.yield()
				end
			end,
			stop = function()
				table.insert(stopped, name)
			end,
		})
	end
	local thread = coroutine.create(function()
		registry:start()
	end)
	coroutine.resume(thread)
	coroutine.close(thread)
	registry:stop()
	T.equal(table.concat(stopped, ","), "b,a")
	sleep = false
	T.equal((registry:start()), true)
end)

T.finish()
