--!strict
--[[
	Synchronous signal. Listeners run in connection order.
	* connected while emitting: first called on the next emit
	* disconnected while emitting: not called any more, not even in the running emit
	* a throwing listener is reported and does not stop the others
	* a listener may emit the same signal again, up to MAX_DEPTH levels. A deeper emit is refused and reported
	  once; further nested emits are refused until the outermost one has finished (no exponential growth).
]]
local Call = require("./Call")

local Signal = {}

export type Connection = { connected: boolean, disconnect: (self: Connection) -> () }
export type Signal<T...> = {
	connect: (self: Signal<T...>, listener: (T...) -> ()) -> Connection,
	once: (self: Signal<T...>, listener: (T...) -> ()) -> Connection,
	emit: (self: Signal<T...>, T...) -> (),
	disconnectAll: (self: Signal<T...>) -> (),
	listenerCount: (self: Signal<T...>) -> number,
}

type Link = { connected: boolean, once: boolean, listener: (...any) -> (), disconnect: (self: any) -> () }
type State = {
	_links: { Link },
	_onError: Call.ErrorReporter,
	-- Running emits per coroutine. Weak, so a listener whose thread is cancelled cannot block the signal.
	_depth: { [any]: number },
}

local MAX_DEPTH = 16
local MAIN_THREAD = {} -- key for the CLI main thread, where coroutine.running() is nil
local WEAK_KEYS = { __mode = "k" }

local function released() end -- replaces the listener of a closed connection, so that it can be collected

local methods = {}
local metatable = { __index = methods }

local function attach(self: State, listener: (...any) -> (), once: boolean): Connection
	assert(type(listener) == "function", "listener must be a function")
	local link: Link
	link = {
		connected = true,
		once = once,
		listener = listener,
		disconnect = function()
			if not link.connected then
				return
			end
			link.connected = false
			link.listener = released
			-- Replace instead of editing: a running emit keeps iterating its own array.
			local links = table.clone(self._links)
			local index = table.find(links, link)
			if index then
				table.remove(links, index)
			end
			self._links = links
		end,
	}
	table.insert(self._links, link)
	return link :: any
end

function methods.connect(self: State, listener: (...any) -> ()): Connection
	return attach(self, listener, false)
end

function methods.once(self: State, listener: (...any) -> ()): Connection
	return attach(self, listener, true)
end

function methods.emit(self: State, ...: any)
	local thread = coroutine.running() or MAIN_THREAD
	local depth = self._depth[thread] or 0
	if depth >= MAX_DEPTH then
		if depth ~= math.huge then
			self._depth[thread] = math.huge -- refuses all nested emits from now on
			Call.report(self._onError, `signal emits itself more than {MAX_DEPTH} levels deep, emit refused`)
		end
		return
	end
	self._depth[thread] = depth + 1
	local links = self._links
	for index = 1, #links do -- the length is evaluated once, so later connections are not visited
		local link = links[index]
		if link.connected then
			local listener = link.listener
			if link.once then
				link:disconnect() -- before the call, so a nested emit cannot fire it twice
			end
			local ok, err = Call.protected(listener, ...)
			if not ok then
				Call.report(self._onError, `signal listener failed: {err}`)
			end
		end
	end
	if depth == 0 then
		self._depth[thread] = nil
	elseif self._depth[thread] ~= math.huge then
		self._depth[thread] = depth
	end
end

function methods.disconnectAll(self: State)
	for _, link in self._links do
		link.connected = false
		link.listener = released
	end
	self._links = {}
end

function methods.listenerCount(self: State): number
	return #self._links
end

function Signal.new<T...>(onError: Call.ErrorReporter): Signal<T...>
	assert(type(onError) == "function", "Signal needs an error reporter")
	local state: State = { _links = {}, _onError = onError, _depth = setmetatable({}, WEAK_KEYS) :: any }
	return setmetatable(state, metatable) :: any
end

return Signal
