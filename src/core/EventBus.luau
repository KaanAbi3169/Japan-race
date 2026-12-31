--!strict
-- Named signals. Topics are declared up front so that a misspelt topic fails instead of staying silent.
local Call = require("./Call")
local Signal = require("./Signal")

local EventBus = {}
EventBus.__index = EventBus

type Fields = { _topics: { [string]: Signal.Signal<...any> } }
export type EventBus = typeof(setmetatable({} :: Fields, EventBus))

function EventBus.new(topics: { string }, onError: Call.ErrorReporter): EventBus
	local signals: { [string]: Signal.Signal<...any> } = {}
	for _, topic in topics do
		assert(signals[topic] == nil, `topic "{topic}" declared twice`)
		signals[topic] = Signal.new(function(message)
			onError(`[{topic}] {message}`)
		end)
	end
	return setmetatable({ _topics = signals } :: Fields, EventBus)
end

-- Cast the result once to get typed payloads: `bus:topic("lap") :: Signal.Signal<number, number>`.
function EventBus.topic(self: EventBus, topic: string): Signal.Signal<...any>
	local signal = self._topics[topic]
	if not signal then
		error(`unknown topic "{topic}"`, 2)
	end
	return signal
end

function EventBus.connect(self: EventBus, topic: string, listener: (...any) -> ()): Signal.Connection
	return self:topic(topic):connect(listener)
end

function EventBus.once(self: EventBus, topic: string, listener: (...any) -> ()): Signal.Connection
	return self:topic(topic):once(listener)
end

function EventBus.emit(self: EventBus, topic: string, ...: any)
	self:topic(topic):emit(...)
end

return EventBus
