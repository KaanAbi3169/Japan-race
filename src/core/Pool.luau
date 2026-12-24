--!strict
--[[
	Object pool for tables and Instances. `maxSize` limits all objects that exist, in use or idle;
	acquire() returns nil at the limit so that callers can skip the effect instead of allocating more.
]]
local Pool = {}

export type Options<T> = {
	maxSize: number,
	create: () -> T,
	reset: ((object: T) -> ())?, -- runs on release; an object whose reset fails is destroyed
	destroy: ((object: T) -> ())?,
	clock: (() -> number)?,
}
export type Stats = {
	inUse: number,
	idle: number,
	peakInUse: number,
	created: number,
	exhausted: number, -- acquire() calls that returned nil
	badReleases: number, -- double releases and foreign objects
	destroyFailures: number, -- destroy() calls that threw
}
export type Leak<T> = { object: T, age: number }
export type Pool<T> = {
	acquire: (self: Pool<T>) -> T?,
	release: (self: Pool<T>, object: T) -> boolean, -- false: object was not in use
	prewarm: (self: Pool<T>, count: number) -> (),
	clearIdle: (self: Pool<T>) -> (),
	stats: (self: Pool<T>) -> Stats,
	leaks: (self: Pool<T>, olderThan: number) -> { Leak<T> }, -- in use longer than that, oldest first
}
type Self = {
	_options: Options<any>,
	_clock: () -> number,
	_idle: { any },
	_acquiredAt: { [any]: number },
	_stats: Stats,
}

local methods = {}
local metatable = { __index = methods }

local function create(self: Self): any
	local object = self._options.create()
	assert(object ~= nil, "pool create() returned nil")
	self._stats.created += 1
	return object
end

local function destroy(self: Self, object: any)
	local fn = self._options.destroy
	if fn and not pcall(fn, object) then
		self._stats.destroyFailures += 1
	end
end

function methods.acquire(self: Self): any
	local stats = self._stats
	local object = table.remove(self._idle)
	if object == nil then
		if stats.inUse >= self._options.maxSize then
			stats.exhausted += 1
			return nil
		end
		object = create(self)
	end
	self._acquiredAt[object] = self._clock()
	stats.inUse += 1
	stats.peakInUse = math.max(stats.peakInUse, stats.inUse)
	return object
end

function methods.release(self: Self, object: any): boolean
	if object == nil or self._acquiredAt[object] == nil then
		self._stats.badReleases += 1
		return false
	end
	self._acquiredAt[object] = nil
	-- The object keeps its place in the limit until reset is done: reset may call acquire().
	local reset = self._options.reset
	if reset then
		local ok, err = pcall(reset, object)
		if not ok then
			self._stats.inUse -= 1
			destroy(self, object)
			error(`pool reset failed: {err}`, 2)
		end
	end
	self._stats.inUse -= 1
	table.insert(self._idle, object)
	return true
end

function methods.prewarm(self: Self, count: number)
	while #self._idle < count and #self._idle + self._stats.inUse < self._options.maxSize do
		table.insert(self._idle, create(self))
	end
end

function methods.clearIdle(self: Self)
	local idle = self._idle
	self._idle = {}
	for _, object in idle do
		destroy(self, object)
	end
end

function methods.stats(self: Self): Stats
	local stats = table.clone(self._stats)
	stats.idle = #self._idle
	return stats
end

function methods.leaks(self: Self, olderThan: number): { Leak<any> }
	local now = self._clock()
	local out: { Leak<any> } = {}
	for object, acquiredAt in self._acquiredAt do
		if now - acquiredAt > olderThan then
			table.insert(out, { object = object, age = now - acquiredAt })
		end
	end
	table.sort(out, function(a: Leak<any>, b: Leak<any>)
		return a.age > b.age
	end)
	return out
end

function Pool.new<T>(options: Options<T>): Pool<T>
	assert(options.maxSize >= 1 and options.maxSize % 1 == 0, "maxSize must be a positive integer")
	local self: Self = {
		_options = options :: any,
		_clock = options.clock or os.clock,
		_idle = {},
		_acquiredAt = {},
		_stats = {
			inUse = 0,
			idle = 0,
			peakInUse = 0,
			created = 0,
			exhausted = 0,
			badReleases = 0,
			destroyFailures = 0,
		},
	}
	return setmetatable(self, metatable) :: any
end

return Pool
