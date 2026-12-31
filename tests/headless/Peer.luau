--!nonstrict
--[[
	Headless stand-in, NOT Roblox: one data model (server or client) with its scheduler, signals, instances and require().
	Every peer has its own module copies and its own clock offset, like separate machines.
	Classes, members and types come from Api.luau. Behaviour is added in Services.luau through `getters`, `setters` and
	`methods` ("Class.Member"); a member without behaviour or known value raises instead of returning something.
]]
local Values = require("./Values")

local Peer = {}
Peer.__index = Peer

Peer.getters = {} :: { [string]: any }
Peer.setters = {} :: { [string]: any }
Peer.methods = {} :: { [string]: any }

local typeof, describe = Values.typeof, Values.describe
local api: any
local descriptions: { [string]: any } = {}
local nextId = 0

-- Classes -----------------------------------------------------------------------------------------

local function classDescription(class: string): any
	local found = descriptions[class]
	if found then
		return found
	end
	local entry = api.classes[class]
	if not entry then
		error(`"{class}" is not a class`, 3)
	elseif not entry.facts then
		error(`stand-in: class {class} is not modelled (add it with tests/headless/api_facts.py)`, 3)
	end
	local desc = { name = class, is = {}, members = {} }
	local facts = entry.facts
	local flags = {}
	for _, kind in { "readonly", "locked", "yields" } do
		flags[kind] = {}
		for _, name in facts[kind] do
			flags[kind][name] = true
		end
	end
	local level: string? = class
	while level do
		desc.is[level] = true
		local c = api.classes[level]
		local function add(name: string, member: any)
			local key = `{level}.{name}`
			member.name, member.key = name, key
			member.locked = flags.locked[name]
			member.get, member.set, member.call = Peer.getters[key], Peer.setters[key], Peer.methods[key]
			desc.members[name] = desc.members[name] or member
		end
		for name, kind in c.p do
			local default = facts.defaults[name]
			add(name, {
				kind = "property",
				type = kind,
				readonly = flags.readonly[name],
				default = if default then Values.parse(default[1], default[2]) else nil,
				nullable = type(kind) == "table" and kind[1] == "?"
					or api.classes[kind] ~= nil
					or (default and default[1] == "nil"),
			})
		end
		for _, name in c.e do
			add(name, { kind = "event" })
		end
		for name, overloads in c.m do
			add(name, { kind = "method", overloads = overloads })
		end
		for _, name in c.d do
			add(name, { kind = "deprecated" })
		end
		level = c.parent
	end
	-- Methods are shared by all instances of the class
	for name, member in desc.members do
		if member.kind == "method" then
			member.wrapper = function(self, ...)
				if typeof(self) ~= "Instance" or not self._i.desc.members[name] then
					error(`{class}.{name} must be called with ":" on an instance, got {describe(self)}`, 2)
				end
				Values.checkArguments(`{class}:{name}`, member.overloads, ...)
				if not member.call then
					error(`stand-in: {class}:{name} is not modelled`, 2)
				end
				return member.call(self, ...)
			end
		end
	end
	descriptions[class] = desc
	return desc
end

-- Signals -----------------------------------------------------------------------------------------

local Connection = { __rbx = "RBXScriptConnection" }
Connection.__index = function(self, key)
	if key == "Connected" then
		return self._on
	elseif key == "Disconnect" then
		return Connection._disconnect
	end
	error(`{tostring(key)} is not a valid member of RBXScriptConnection`, 2)
end
function Connection._disconnect(self)
	if self._on then
		self._on = false
		self._signal._peer.connections -= 1
		local list = self._signal._list
		table.remove(list, assert(table.find(list, self)))
	end
end

local SignalMethods = {}
local Signal = { __rbx = "RBXScriptSignal" }
Signal.__index = function(_, key)
	return SignalMethods[key] or error(`{tostring(key)} is not a valid member of RBXScriptSignal`, 2)
end

local function connect(self, callback, once: boolean)
	if typeof(self) ~= "RBXScriptSignal" then
		error('Connect must be called with ":"', 3)
	elseif type(callback) ~= "function" then
		error(`Attempt to connect failed: Passed value is not a function ({self._name})`, 3)
	end
	local peer = self._peer
	local connection = setmetatable({ _on = true, _signal = self, _callback = callback, _once = once }, Connection)
	-- a new list, so that a running fire keeps its own
	self._list = table.clone(self._list)
	table.insert(self._list, connection)
	peer.connections += 1
	peer.connected[self._name] = (peer.connected[self._name] or 0) + 1
	if self._queue then
		-- Remote events keep what arrived before the first listener.
		local queue = self._queue
		self._queue = false
		for _, arguments in queue do
			peer:fire(self, table.unpack(arguments, 1, arguments.n))
		end
	end
	return connection
end
function SignalMethods.Connect(self, callback)
	return connect(self, callback, false)
end
function SignalMethods.Once(self, callback)
	return connect(self, callback, true)
end
function SignalMethods.Wait(self)
	local thread = coroutine.running()
	connect(self, function(...)
		self._peer:resume(thread, ...)
	end, true)
	return coroutine.yield()
end

function Peer.newSignal(self, name: string): any
	return setmetatable({ _peer = self, _name = name, _list = {}, _queue = false }, Signal)
end

local function call(self, signal: any, ...: any)
	for _, connection in table.clone(signal._list) do
		if connection._on then
			if connection._once then
				Connection._disconnect(connection)
			end
			self:resume(coroutine.create(connection._callback), ...)
		end
	end
end

-- Workspace.SignalBehavior = Deferred: listeners run at the next resumption point.
function Peer.fire(self, signal: any, ...: any)
	if #signal._list > 0 then
		local arguments = table.pack(...)
		table.insert(self.deferred, function()
			call(self, signal, table.unpack(arguments, 1, arguments.n))
		end)
	end
end

-- Scheduler ---------------------------------------------------------------------------------------

-- LogService.MessageOut, once somebody has asked for the service
function Peer.message(self, text: string, kind: string)
	local service = self.services.LogService
	if service then
		Peer.notify(service, "MessageOut", text, Values.enums.MessageType[kind])
	end
end

function Peer.report(self, message: string, thread: thread?)
	message = string.gsub(message, "%.[%w_%-/%.]*/src/", "src/")
	local trace = if thread then debug.traceback(thread) else ""
	trace = string.gsub(trace, "%.[%w_%-/%.]*/src/", "src/")
	local found = self.errorIndex[message]
	if found then
		found.count += 1
		return
	end
	found = { message = message, trace = trace, count = 1, time = self.clock.t }
	self.errorIndex[message] = found
	table.insert(self.errors, found)
	Peer.message(self, message, "MessageError")
	print(`    [{self.name}] ERROR {message}\n      {string.gsub(trace, "\n", "\n      ")}`)
end

function Peer.resume(self, thread: thread, ...: any)
	if self.cancelled[thread] or coroutine.status(thread) == "dead" then
		return
	end
	local ok, problem = coroutine.resume(thread, ...)
	if not ok then
		self:report(tostring(problem), thread)
	end
end

function Peer.flush(self)
	local rounds = 0
	while #self.deferred > 0 do
		rounds += 1
		if rounds > 200 then
			self:report("signals fire each other endlessly")
			table.clear(self.deferred)
			return
		end
		local list = self.deferred
		self.deferred = {}
		for _, item in list do
			item()
		end
	end
end

-- Engine phase (PreSimulation, Heartbeat, ...) followed by a resumption point
function Peer.phase(self, service: string, event: string, ...: any)
	local signal = self:service(service)._i.signals[event]
	if signal then
		call(self, signal, ...)
	end
	self:flush()
end

function Peer.pause(self, seconds: number): number
	local started = self.clock.t
	table.insert(self.sleeping, { thread = coroutine.running(), at = started + seconds, frame = self.clock.frame })
	coroutine.yield()
	return self.clock.t - started
end

function Peer.wake(self)
	local list = self.sleeping
	self.sleeping = {}
	for _, item in list do
		if item.at <= self.clock.t + 1e-9 and item.frame < self.clock.frame then
			if item.callback then
				self:resume(item.thread, table.unpack(item.arguments, 1, item.arguments.n))
			else
				self:resume(item.thread)
			end
		else
			table.insert(self.sleeping, item)
		end
	end
	self:flush()
end

local function threadOf(value: any): thread
	if type(value) == "thread" then
		return value
	elseif type(value) == "function" then
		return coroutine.create(value)
	end
	error(`task: expected a function or thread, got {describe(value)}`, 3)
end

local function taskLibrary(self): any
	local library = {}
	function library.spawn(f, ...)
		local thread = threadOf(f)
		self:resume(thread, ...)
		return thread
	end
	function library.defer(f, ...)
		local thread, arguments = threadOf(f), table.pack(...)
		table.insert(self.deferred, function()
			self:resume(thread, table.unpack(arguments, 1, arguments.n))
		end)
		return thread
	end
	function library.delay(seconds, f, ...)
		Values.checkArguments("task.delay", { { { "?", "number" }, "any", { "...", "any" } } }, seconds, f, ...)
		local thread = threadOf(f)
		table.insert(self.sleeping, {
			thread = thread,
			at = self.clock.t + (seconds or 0),
			frame = self.clock.frame,
			callback = true,
			arguments = table.pack(...),
		})
		return thread
	end
	function library.wait(...)
		Values.checkArguments("task.wait", { { { "?", "number" } } }, ...)
		return self:pause((...) or 0)
	end
	function library.cancel(thread)
		if type(thread) ~= "thread" then
			error(`task.cancel: expected a thread, got {describe(thread)}`, 2)
		end
		self.cancelled[thread] = true
	end
	return setmetatable(library, {
		__index = function(_, key)
			error(`{tostring(key)} is not a valid member of task`, 2)
		end,
	})
end

-- Instances ---------------------------------------------------------------------------------------

local Instance = { __rbx = "Instance" }

function Peer.create(self, class: string): any
	local desc = classDescription(class)
	local inner = {
		class = class,
		desc = desc,
		peer = self,
		props = {},
		children = {},
		attributes = {},
		tags = {},
		signals = {},
		inGame = false,
		inWorld = false,
	}
	local instance = setmetatable({ _i = inner }, Instance)
	inner.instance = instance
	return instance
end

local function findChild(instance: any, name: string): any
	for _, child in instance._i.children do
		if child.Name == name then
			return child
		end
	end
	return nil
end
Peer.findChild = findChild

local function signalOf(instance: any, name: string): any
	local inner = instance._i
	local signal = inner.signals[name]
	if not signal then
		signal = inner.peer:newSignal(`{inner.class}.{name}`)
		inner.signals[name] = signal
	end
	return signal
end
Peer.signalOf = signalOf

-- Fires an event only when somebody ever asked for it
local function notify(instance: any, name: string, ...: any)
	local signal = instance._i.signals[name]
	if signal then
		instance._i.peer:fire(signal, ...)
	end
end
Peer.notify = notify

Instance.__index = function(self, key)
	local inner = rawget(self, "_i")
	local member = inner.desc.members[key]
	if not member then
		local child = if type(key) == "string" then findChild(self, key) else nil
		if child then
			return child
		end
		error(`{tostring(key)} is not a valid member of {inner.class} "{self:GetFullName()}"`, 2)
	end
	local kind = member.kind
	if member.locked then
		error(`{inner.class}.{key} is not accessible to game scripts`, 2)
	elseif kind == "property" then
		if member.get then
			return member.get(self, inner)
		end
		local value = inner.props[key]
		if value == nil then
			value = member.default
			if value == nil and not member.nullable then
				error(`stand-in: value of {inner.class}.{key} is not known`, 2)
			end
		end
		return value
	elseif kind == "event" then
		if member.get then
			member.get(self, inner)
		end
		return signalOf(self, key)
	elseif kind == "deprecated" then
		error(`{inner.class}.{key} is deprecated`, 2)
	end
	return member.wrapper
end

-- NaN or infinity in a transform or a force destroys the assembly in the engine.
local function finite(value: any): boolean
	if type(value) == "number" then
		return value == value
	elseif type(value) == "vector" then
		return vector.dot(value, value) < math.huge
	elseif typeof(value) == "CFrame" then
		return finite(value._p) and finite(value._r) and finite(value._u) and finite(value._b)
	end
	return true
end

Instance.__newindex = function(self, key, value)
	local inner = rawget(self, "_i")
	local member = inner.desc.members[key]
	if not member then
		error(`{tostring(key)} is not a valid member of {inner.class} "{self:GetFullName()}"`, 2)
	elseif member.kind ~= "property" then
		error(`{inner.class}.{key} cannot be assigned to`, 2)
	elseif member.readonly or member.locked then
		error(`Unable to assign property {key}. Property is read only ({inner.class})`, 2)
	elseif not (value == nil and member.nullable) and not Values.is(value, member.type) then
		error(
			`Unable to assign property {key} of {inner.class}. {Values.typeText(member.type)} expected, got {describe(
				value
			)}`,
			2
		)
	elseif not finite(value) then
		error(`{inner.class}.{key} is set to a non-finite value ({value})`, 2)
	end
	if member.set then
		member.set(self, inner, value)
	else
		if inner.props[key] == value and value ~= nil then
			return
		end
		inner.props[key] = value
	end
	inner.peer:changed(inner, "property", key, value)
	notify(self, `Changed:{key}`)
	notify(self, "Changed", key)
end
Instance.__tostring = function(self)
	return self.Name
end
Instance.__iter = function(self)
	error(`cannot iterate over {describe(self)}`, 2)
end
Instance.__len = function(self)
	error(`attempt to get length of an Instance value ({describe(self)})`, 2)
end

-- Overridden by the network of the server
function Peer.changed(_self, _inner: any, _what: string, _key: any, _value: any) end
function Peer.entered(_self, _instance: any) end
function Peer.leaving(_self, _instance: any) end

local function walk(instance: any, visit: (any) -> ())
	visit(instance)
	for _, child in table.clone(instance._i.children) do
		walk(child, visit)
	end
end
Peer.walk = walk

local function under(instance: any, ancestor: any): boolean
	local at = instance
	while at do
		if at == ancestor then
			return true
		end
		at = at._i.parent
	end
	return false
end
Peer.under = under

function Peer.setParent(self, instance: any, parent: any)
	local inner = instance._i
	local old = inner.parent
	if old == parent then
		return
	elseif inner.destroyed then
		error(`The Parent property of {instance.Name} is locked, current parent: NULL, new parent {parent}`, 3)
	elseif parent and parent._i.peer ~= self then
		error("stand-in: instance of another data model")
	elseif parent and under(parent, instance) then
		error(
			`Attempt to set {parent:GetFullName()} as the parent of {instance:GetFullName()} would result in circular reference`,
			3
		)
	elseif parent and parent._i.destroyed then
		error(`{instance.Name} is parented to the destroyed instance {parent.Name}`, 3)
	end
	local inGame = parent ~= nil and (parent._i.inGame or parent == self.game)
	local inWorld = parent ~= nil and (parent._i.inWorld or parent == self.workspace)
	if old then
		if inner.inGame and not inGame then
			self:leaving(instance)
		end
		local list = old._i.children
		table.remove(list, assert(table.find(list, instance)))
		notify(old, "ChildRemoved", instance)
	end
	inner.parent = parent
	if parent then
		table.insert(parent._i.children, instance)
	end
	walk(instance, function(item)
		local i = item._i
		if i.inWorld ~= inWorld then
			i.inWorld = inWorld
			self.physics:worldChanged(item, i)
		end
		if i.inGame ~= inGame then
			i.inGame = inGame
			for tag in i.tags do
				self:tagChanged(item, tag, inGame)
			end
		end
	end)
	if parent then
		notify(parent, "ChildAdded", instance)
		local at = parent
		while at do
			if at._i.signals.DescendantAdded then
				notify(at, "DescendantAdded", instance)
			end
			at = at._i.parent
		end
	end
	if inGame then
		self:entered(instance)
	end
	notify(instance, "AncestryChanged", instance, parent)
end

function Peer.destroy(self, instance: any)
	local inner = instance._i
	if inner.destroyed then
		return
	end
	notify(instance, "Destroying")
	self:setParent(instance, nil)
	walk(instance, function(item)
		local i = item._i
		i.destroyed = true
		i.parent = nil
		for _, signal in i.signals do
			local destroying = signal._name == `{i.class}.Destroying`
			for _, connection in table.clone(signal._list) do
				if not destroying then
					Connection._disconnect(connection)
				end
			end
		end
	end)
	walk(instance, function(item)
		table.clear(item._i.children)
	end)
end

function Peer.clone(self, source: any): any
	local map = {}
	local function copy(item: any): any
		local i = item._i
		local new = self:create(i.class)
		map[item] = new
		local n = new._i
		n.props = table.clone(i.props)
		n.attributes = table.clone(i.attributes)
		n.tags = table.clone(i.tags)
		n.file, n.source, n.kind = i.file, i.source, i.kind
		n.points, n.normals, n.triangles = i.points, i.normals, i.triangles
		for _, child in i.children do
			local c = copy(child)
			c._i.parent = new
			table.insert(n.children, c)
		end
		return new
	end
	local new = copy(source)
	for _, item in map do
		for key, value in item._i.props do
			if map[value] then
				item._i.props[key] = map[value]
			end
		end
	end
	return new
end

-- Collection tags
function Peer.tagSignal(self, kind: string, tag: string): any
	local key = `{kind}:{tag}`
	local signal = self.tagSignals[key] or self:newSignal(`CollectionService.{kind}`)
	self.tagSignals[key] = signal
	return signal
end

function Peer.tagChanged(self, instance: any, tag: string, present: boolean)
	local list = self.tagged[tag] or {}
	self.tagged[tag] = list
	local at = table.find(list, instance)
	if present and not at then
		table.insert(list, instance)
		self:fire(self:tagSignal("added", tag), instance)
	elseif not present and at then
		table.remove(list, at)
		self:fire(self:tagSignal("removed", tag), instance)
	end
end

function Peer.service(self, name: string): any
	local found = self.services[name]
	if found then
		return found
	end
	if not api.services[name] then
		error(`'{name}' is not a valid Service name`, 3)
	end
	local instance = self:create(name)
	instance._i.props.Name = name
	self.services[name] = instance
	self:setParent(instance, self.game)
	return instance
end

-- require -----------------------------------------------------------------------------------------

function Peer.require(self, from: any, target: any): any
	local module = target
	if type(target) == "string" then
		local parts = string.split(target, "/")
		local head = table.remove(parts, 1)
		if head == "@game" then
			module = self.game
		elseif head == "." then
			module = from._i.parent
		elseif head == ".." then
			module = from._i.parent._i.parent
		elseif head == "@self" then
			module = from
		else
			error(`require path "{target}" must start with "./", "../", "@self" or "@game"`, 3)
		end
		for _, name in parts do
			local next = if name == ".." then module._i.parent else findChild(module, name)
			if not next then
				error(`error requiring module "{target}": could not resolve child component "{name}" ({self.name})`, 3)
			end
			module = next
		end
	end
	if typeof(module) ~= "Instance" or module._i.class ~= "ModuleScript" then
		error(`Attempted to call require with invalid argument(s): {describe(module)}`, 3)
	end
	local loaded = self.modules[module]
	if loaded == "loading" then
		error(`Requested module was required recursively: {module:GetFullName()}`, 3)
	elseif loaded == nil then
		self.modules[module] = "loading"
		local ok, result = pcall(function()
			local results = table.pack(self:execute(module))
			if results.n ~= 1 then
				error(`Module code did not return exactly one value: {module:GetFullName()}`)
			end
			return results[1]
		end)
		if not ok then
			self.modules[module] = nil
			error(`{result}\nRequested module experienced an error while loading: {module:GetFullName()}`, 0)
		end
		self.modules[module] = { result }
		return result
	end
	return loaded[1]
end

function Peer.execute(self, container: any): ...any
	local inner = container._i
	if inner.source then
		return inner.source()
	end
	local factory = self.files[inner.file] or error(`no source for {container:GetFullName()}`)
	local special = {
		script = container,
		require = function(target)
			return self:require(container, target)
		end,
	}
	local arguments = {}
	for i, name in self.globalNames do
		local value = special[name]
		if value == nil then
			value = self.globals[name]
		end
		arguments[i] = if value == nil then error(`no global {name}`) else value
	end
	return factory(table.unpack(arguments, 1, #self.globalNames))
end

-- options: name, isServer, clock = { t, frame }, offset (s), config
function Peer.new(place: any, options: any): any
	local self: any = setmetatable({
		name = options.name,
		isServer = options.isServer,
		clock = options.clock,
		config = options.config or {},
		files = place.files,
		globalNames = place.globals,
		deferred = {},
		sleeping = {},
		cancelled = setmetatable({}, { __mode = "k" }),
		connections = 0,
		connected = {},
		errors = {},
		errorIndex = {},
		log = {},
		tagged = {},
		tagSignals = {},
		services = {},
		modules = {},
		byId = {},
		renderSteps = {},
	}, Peer)
	self.game = self:create("DataModel")
	self.game._i.props.Name = "Game"
	self.workspace = nil

	local function build(node: any, parent: any)
		local instance
		if parent == nil then
			instance = self.game
		elseif parent == self.game then
			-- Clients never receive server code.
			if node.class == "ServerScriptService" and not self.isServer then
				return
			end
			if node.class == "Workspace" then
				instance = self.workspace
			else
				instance = self:service(node.class)
			end
		else
			instance = self:create(node.class)
			instance._i.props.Name = node.name
			instance._i.file = node.file
			self:setParent(instance, parent)
		end
		for name, value in node.props or {} do
			local member = instance._i.desc.members[name]
			if not member then
				if not table.find(api.classes[node.class].facts.locked, name) then
					error(`{node.class} has no property {name} (project file)`)
				end
				continue -- exists, but scripts cannot see it
			end
			local kind = member.type
			if type(kind) == "string" and string.sub(kind, 1, 4) == "Enum" then
				value = Values.enums[string.sub(kind, 5)][value]
					or error(`{value} is not a valid value of {node.class}.{name} (project file)`)
			elseif kind == "Color3" then
				value = place.G.Color3.new(table.unpack(value))
			end
			if not Values.is(value, kind) then
				error(`{node.class}.{name} has the wrong type (project file)`)
			end
			instance._i.props[name] = value
		end
		-- Both sides number the static tree in the same order.
		instance._i.id = node.id
		self.byId[node.id] = instance
		for _, child in node.children do
			build(child, instance)
		end
	end
	self.physics = options.physics
	self.workspace = self:create("Workspace")
	self.workspace._i.props.Name = "Workspace"
	self.services.Workspace = self.workspace
	self:setParent(self.workspace, self.game)
	build(place.tree, nil)

	local offset = options.offset or 0
	local function output(kind: string)
		return function(...)
			local parts = {}
			for i = 1, select("#", ...) do
				parts[i] = tostring((select(i, ...)))
			end
			local line = table.concat(parts, " ")
			table.insert(self.log, { kind = kind, text = line, time = self.clock.t })
			Peer.message(self, line, if kind == "warn" then "MessageWarning" else "MessageOutput")
		end
	end
	local function retired(name: string, instead: string)
		return function()
			error(`{name}() is deprecated, use {instead}`, 2)
		end
	end
	local globals: { [string]: any } = table.clone(place.G)
	globals.game = self.game
	globals.workspace = self.workspace
	globals.task = taskLibrary(self)
	globals.typeof = typeof
	globals.type = Values.type
	globals.print = output("print")
	globals.warn = output("warn")
	globals.shared = {}
	globals.os = table.freeze({
		clock = function()
			-- `work`: s this frame has cost so far, see Terrain.WriteVoxelChannels. config.slow: s that pass between
			-- two looks at the clock; without it time stands still within a frame.
			if self.config.slow then
				self.work = (if self.workFrame == self.clock.frame then self.work else 0) + self.config.slow
				self.workFrame = self.clock.frame
				self.longest = math.max(self.longest or 0, self.work)
			end
			return self.clock.t + offset + (if self.workFrame == self.clock.frame then self.work else 0)
		end,
		time = function()
			return 1_700_000_000 + math.floor(self.clock.t)
		end,
	})
	globals.wait = retired("wait", "task.wait")
	globals.spawn = retired("spawn", "task.spawn")
	globals.delay = retired("delay", "task.delay")
	globals.tick = retired("tick", "os.clock")
	globals.time = function()
		return self.clock.t
	end
	globals.__v = Values.vectorField
	globals.__vc = Values.vectorCall
	globals.Instance = setmetatable({
		new = function(...)
			local class, parent = ...
			Values.checkArguments("Instance.new", { { "string", { "?", "Instance" } } }, ...)
			if not api.classes[class] then
				error(`Unable to create an Instance of type "{class}"`, 2)
			elseif not api.creatable[class] then
				error(`Unable to create an Instance of type "{class}": the class is not creatable`, 2)
			end
			local instance = self:create(class)
			if parent then
				instance.Parent = parent
			end
			return instance
		end,
	}, {
		__index = function(_, key)
			error(`{tostring(key)} is not a valid member of Instance`, 2)
		end,
	})
	self.globals = globals
	return self
end

-- place: { api, tree, files, globals } from main.luau
function Peer.setup(place: any)
	api = place.api
	place.G = Values.setup(place.api)
	for _, list in { Peer.getters, Peer.setters, Peer.methods } do
		for key in list do
			local parts = string.split(key, ".")
			local c = api.classes[parts[1]]
			assert(
				c and c.p and (c.p[parts[2]] or c.m[parts[2]] or table.find(c.e, parts[2])),
				`stand-in invents {key}`
			)
		end
	end
	local function number(node: any)
		node.id = Peer.newId()
		for _, child in node.children do
			number(child)
		end
	end
	number(place.tree)
end

function Peer.newId(): number
	nextId += 1
	return nextId
end

Peer.describeClass = classDescription

return Peer
