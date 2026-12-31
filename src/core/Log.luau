--!strict
-- Levelled logging with a bounded history. The sink (print, analytics, file) is injected.
local Log = {}
Log.__index = Log

export type Level = "debug" | "info" | "warn" | "error"
export type Entry = { sequence: number, time: number, level: Level, scope: string, message: string }
export type Options = {
	level: Level?, -- lowest level that is kept, default "info"
	capacity: number?, -- entries kept in the ring buffer, default 200
	sink: ((entry: Entry) -> ())?,
	clock: (() -> number)?,
}
type Fields = {
	_threshold: number,
	_capacity: number,
	_sink: ((entry: Entry) -> ())?,
	_clock: () -> number,
	_ring: { Entry },
	_sequence: number,
	sinkFailures: number,
}
export type Log = typeof(setmetatable({} :: Fields, Log))

local RANK: { [Level]: number } = { debug = 1, info = 2, warn = 3, error = 4 }

function Log.new(options: Options?): Log
	local o: Options = options or {}
	local capacity = o.capacity or 200
	local level: Level = o.level or "info"
	assert(capacity >= 1 and capacity % 1 == 0, "Log capacity must be a positive integer")
	local self: Fields = {
		_threshold = RANK[level],
		_capacity = capacity,
		_sink = o.sink,
		_clock = o.clock or os.clock,
		_ring = {},
		_sequence = 0,
		sinkFailures = 0,
	}
	return setmetatable(self, Log)
end

function Log.setLevel(self: Log, level: Level)
	self._threshold = RANK[level]
end

function Log.write(self: Log, level: Level, scope: string, message: string)
	if RANK[level] < self._threshold then
		return
	end
	self._sequence += 1
	local entry: Entry =
		{ sequence = self._sequence, time = self._clock(), level = level, scope = scope, message = message }
	self._ring[(self._sequence - 1) % self._capacity + 1] = entry
	local sink = self._sink
	if sink and not pcall(sink, entry) then
		self.sinkFailures += 1
	end
end

function Log.debug(self: Log, scope: string, message: string)
	self:write("debug", scope, message)
end

function Log.info(self: Log, scope: string, message: string)
	self:write("info", scope, message)
end

function Log.warn(self: Log, scope: string, message: string)
	self:write("warn", scope, message)
end

function Log.error(self: Log, scope: string, message: string)
	self:write("error", scope, message)
end

-- Error reporter for the other core services.
function Log.reporter(self: Log, scope: string): (message: string) -> ()
	return function(message: string)
		self:write("error", scope, message)
	end
end

-- Newest `count` entries (default: all kept), oldest first.
function Log.recent(self: Log, count: number?): { Entry }
	local kept = #self._ring
	local n = math.clamp(count or kept, 0, kept)
	local out: { Entry } = {}
	for sequence = self._sequence - n + 1, self._sequence do
		table.insert(out, self._ring[(sequence - 1) % self._capacity + 1])
	end
	return out
end

return Log
