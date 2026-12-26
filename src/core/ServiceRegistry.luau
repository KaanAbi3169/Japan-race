--!strict
--[[
	Dependency injection and lifecycle.

	Services boot one after another in dependency order: init(deps) creates the instance that dependents
	receive, then start(instance). Shutdown runs in exact reverse order. `stop` is called exactly once for every
	service whose init succeeded, also when its own start failed.

	Failure of a required service: everything already running is stopped, start() returns false.
	Failure of an `optional` service: it becomes "degraded" and booting continues. Services listing it in
	`dependencies` fail as well (and degrade if optional); services listing it in `optionalDependencies` get nil.
	stop() during start(), from another coroutine or from inside init/start: the service being booted finishes the
	call it is in, nothing further boots, everything created is stopped, start() returns false "stopped during start".
]]
local Call = require("./Call")

local ServiceRegistry = {}
ServiceRegistry.__index = ServiceRegistry

export type Status = "registered" | "running" | "degraded" | "failed" | "stopped"
export type Definition = {
	name: string,
	dependencies: { string }?,
	optionalDependencies: { string }?,
	optional: boolean?,
	init: (deps: { [string]: any }) -> any, -- must return the service instance
	start: ((instance: any) -> ())?,
	stop: ((instance: any) -> ())?,
}
type Record = { definition: Definition, status: Status, instance: any, reason: string? }
type Fields = {
	_records: { [string]: Record },
	_names: { string }, -- registration order
	_running: { Record }, -- boot order
	_active: boolean,
	_booting: boolean,
	_bootThread: thread?,
	_stopRequested: boolean,
	_onError: Call.ErrorReporter,
}
export type ServiceRegistry = typeof(setmetatable({} :: Fields, ServiceRegistry))

function ServiceRegistry.new(onError: Call.ErrorReporter): ServiceRegistry
	local self: Fields = {
		_records = {},
		_names = {},
		_running = {},
		_active = false,
		_booting = false,
		_bootThread = nil,
		_stopRequested = false,
		_onError = onError,
	}
	return setmetatable(self, ServiceRegistry)
end

function ServiceRegistry.register(self: ServiceRegistry, definition: Definition)
	local name = definition.name
	assert(not self._active, "cannot register services while running")
	assert(type(name) == "string" and name ~= "", "service needs a name")
	assert(type(definition.init) == "function", `service "{name}" needs an init function`)
	assert(self._records[name] == nil, `service "{name}" registered twice`)
	self._records[name] = { definition = definition, status = "registered" :: Status, instance = nil, reason = nil }
	table.insert(self._names, name)
end

-- Dependency order; independent services keep registration order. Throws on cycles and missing dependencies.
function ServiceRegistry.order(self: ServiceRegistry): { string }
	local out: { string } = {}
	local done: { [string]: boolean } = {}
	local path: { string } = {}

	local function visit(name: string)
		if done[name] then
			return
		end
		local start = table.find(path, name)
		if start then
			error(`dependency cycle: {table.concat(path, " -> ", start)} -> {name}`, 0)
		end
		table.insert(path, name)
		local definition = self._records[name].definition
		for _, dependency in definition.dependencies or {} do
			if not self._records[dependency] then
				error(`service "{name}" depends on unknown service "{dependency}"`, 0)
			end
			visit(dependency)
		end
		for _, dependency in definition.optionalDependencies or {} do
			if self._records[dependency] then
				visit(dependency)
			end
		end
		table.remove(path)
		done[name] = true
		table.insert(out, name)
	end

	for _, name in self._names do
		visit(name)
	end
	return out
end

local function injectedDependencies(self: ServiceRegistry, definition: Definition): { [string]: any }
	local deps: { [string]: any } = {}
	local declared: { [any]: boolean } = {}
	for _, name in definition.dependencies or {} do
		local record = self._records[name]
		if record.status ~= "running" then
			error(`dependency "{name}" is {record.status}`, 0)
		end
		declared[name] = true
		deps[name] = record.instance
	end
	for _, name in definition.optionalDependencies or {} do
		local record = self._records[name]
		declared[name] = true
		if record and record.status == "running" then
			deps[name] = record.instance
		end
	end
	return setmetatable(deps, {
		__index = function(_, key: any): any
			if not declared[key] then
				error(`service "{definition.name}" uses undeclared dependency "{tostring(key)}"`, 2)
			end
			return nil
		end,
	}) :: any
end

local function stopRecord(self: ServiceRegistry, record: Record)
	local stop = record.definition.stop
	if stop then
		local ok, err = Call.protected(stop, record.instance)
		if not ok then
			Call.report(self._onError, `service "{record.definition.name}" failed to stop: {err}`)
		end
	end
	record.instance = nil
end

local function boot(self: ServiceRegistry, record: Record): (boolean, string?)
	local definition = record.definition
	local initialised, result = Call.protected(function()
		local instance = definition.init(injectedDependencies(self, definition))
		if instance == nil then
			error("init returned nil", 0)
		end
		return instance
	end)
	if not initialised then
		return false, result
	end
	record.instance = result
	if definition.start and not self._stopRequested then
		local started, err = Call.protected(definition.start, result)
		if not started then
			stopRecord(self, record)
			return false, err
		end
	end
	return true, nil
end

-- Returns false and the reason when a required service failed. Wiring mistakes (cycle, missing name) throw.
function ServiceRegistry.start(self: ServiceRegistry): (boolean, string?)
	assert(not self._active, "registry is already running")
	local order = self:order()
	self._active = true
	self._booting, self._bootThread, self._stopRequested = true, coroutine.running(), false
	for _, name in order do
		local record = self._records[name]
		record.status, record.reason = "registered", nil
	end
	for _, name in order do
		local record = self._records[name]
		local ok, err = boot(self, record)
		if ok then
			record.status = "running"
			table.insert(self._running, record)
		else
			local optional = record.definition.optional == true
			local message = `service "{name}" failed: {err}`
			record.status = if optional then "degraded" else "failed"
			record.reason = err
			Call.report(self._onError, message)
			if not optional then
				self._booting = false
				self:stop()
				return false, message
			end
		end
		if self._stopRequested then
			self._booting = false
			self:stop()
			return false, "stopped during start"
		end
	end
	self._booting = false
	return true, nil
end

-- Safe to call repeatedly. The registry can be started again afterwards.
-- While start() is still running this only requests the stop; start() carries it out and returns false.
function ServiceRegistry.stop(self: ServiceRegistry)
	if self._booting then
		local thread = self._bootThread
		if not (thread and coroutine.status(thread) == "dead") then
			self._stopRequested = true
			return
		end
		self._booting = false -- the booting thread was cancelled, nobody else will clean up
		for _, record in self._records do
			if record.status == "registered" and record.instance ~= nil then -- cancelled inside its start()
				record.status = "stopped"
				stopRecord(self, record)
			end
		end
	end
	while true do
		local record = table.remove(self._running)
		if not record then
			break
		end
		record.status = "stopped" -- first, so a re-entrant stop() cannot stop it twice
		stopRecord(self, record)
	end
	self._active = false
end

function ServiceRegistry.get(self: ServiceRegistry, name: string): any
	local record = self._records[name]
	if not record then
		error(`unknown service "{name}"`, 2)
	end
	return if record.status == "running" then record.instance else nil
end

function ServiceRegistry.status(self: ServiceRegistry, name: string): (Status, string?)
	local record = self._records[name]
	if not record then
		error(`unknown service "{name}"`, 2)
	end
	return record.status, record.reason
end

return ServiceRegistry
