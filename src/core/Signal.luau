--!strict
--[[
	Synchronous signal. Listeners run in connection order.
	* connected while emitting: first called on the next emit
	* disconnected while emitting: not called any more, not even in the running emit
	* a throwing listener is reported and does not stop the others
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
type State = { _links: { Link }, _onError: Call.ErrorReporter }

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
	local links = self._links
	for index = 1, #links do -- the length is evaluated once, so later connections are not visited
		local link = links[index]
		if link.connected then
			if link.once then
				link:disconnect() -- before the call, so a nested emit cannot fire it twice
			end
			local ok, err = Call.protected(link.listener, ...)
			if not ok then
				Call.report(self._onError, `signal listener failed: {err}`)
			end
		end
	end
end

function methods.disconnectAll(self: State)
	for _, link in self._links do
		link.connected = false
	end
	self._links = {}
end

function methods.listenerCount(self: State): number
	return #self._links
end

function Signal.new<T...>(onError: Call.ErrorReporter): Signal<T...>
	assert(type(onError) == "function", "Signal needs an error reporter")
	local state: State = { _links = {}, _onError = onError }
	return setmetatable(state, metatable) :: any
end

return Signal
