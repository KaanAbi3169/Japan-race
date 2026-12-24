--!strict
--[[
	Runs systems inside one host frame.

	* Order: ascending `priority`, then order of registration. A fixed-rate system runs all its due steps in a row.
	* Fixed rate: at most `maxCatchUp` steps per frame, older backlog is dropped (and counted).
	* Shedding: a non-critical system is skipped when `elapsed + its budget` exceeds the frame budget.
	  Its time is kept (within the catch-up limit), so it continues in a later frame.
	* Starvation guard: of the systems shed for 30 frames in a row, the longest waiting one gets one step per frame.
	* `maxFailures` consecutive errors (at most one is counted per frame) disable a system and emit
	  `systemDisabled(name, message)`. Critical systems are retried after 1 s, then 2, 4, ... up to 30 s.
	* `update` must not yield. If it still sleeps when the next step() arrives, the system is disabled and reported
	  as above and the rest of the old frame is abandoned.
]]
local Call = require("./Call")
local Signal = require("./Signal")

local Scheduler = {}
Scheduler.__index = Scheduler

export type SystemDefinition = {
	name: string,
	update: (dt: number) -> (),
	rate: number?, -- Hz; nil = once per frame with the frame time
	priority: number?, -- lower runs first, default 0
	budget: number?, -- expected seconds per update, default 0
	critical: boolean?, -- never shed
	maxCatchUp: number?, -- fixed-rate steps per frame, default 4
	phase: number?, -- 0..1 of a period head start; default spreads systems of equal rate
}
export type Options = {
	frameBudget: number, -- seconds
	onError: Call.ErrorReporter,
	clock: (() -> number)?,
	maxFrameTime: number?, -- longer frames are clamped, default 0.25 s
	maxFailures: number?, -- default 3
}
export type Stats = {
	enabled: boolean,
	runs: number,
	failures: number,
	shed: number, -- frames in which due work was skipped
	droppedSteps: number, -- fixed steps lost to the catch-up and frame time limits
	overBudget: number, -- updates slower than `budget`
	lastTime: number,
	maxTime: number,
	totalTime: number,
}
type System = {
	definition: SystemDefinition,
	priority: number,
	sequence: number,
	budget: number,
	period: number?,
	maxCatchUp: number,
	pending: number, -- unsimulated seconds
	consecutiveFailures: number,
	removed: boolean,
	cutTime: number, -- seconds lost to maxFrameTime, not yet counted as a whole dropped step
	starved: number, -- consecutive frames with due work but no step
	frame: number, -- last frame that gave this system time
	thread: thread?, -- set while update runs
	retryIn: number?, -- seconds until a failed critical system is enabled again
	retryDelay: number,
	stats: Stats,
}
type Fields = {
	_systems: { System }, -- sorted; replaced, never edited, so changes during step() are safe
	_byName: { [string]: System },
	_sequence: number,
	_rateCounts: { [number]: number },
	_clock: () -> number,
	_onError: Call.ErrorReporter,
	_maxFrameTime: number,
	_maxFailures: number,
	_stepping: boolean,
	_frame: number, -- token; a step that finds it changed has been abandoned
	_thread: thread?, -- coroutine of the running step
	_current: System?,
	frameBudget: number,
	lastFrameTime: number,
	framesOverBudget: number,
	systemDisabled: Signal.Signal<string, string>,
}
export type Scheduler = typeof(setmetatable({} :: Fields, Scheduler))

local GOLDEN_RATIO = 0.6180339887498949
local STARVED_FRAMES = 30
local FIRST_RETRY, LAST_RETRY = 1, 30 -- seconds
local STEP_EPSILON = 1e-6 -- fraction of a period; absorbs rounding of the accumulator

local function positive(value: number, what: string): number
	assert(value > 0 and value < math.huge, `{what} must be positive and finite`)
	return value
end

function Scheduler.new(options: Options): Scheduler
	local self: Fields = {
		_systems = {},
		_byName = {},
		_sequence = 0,
		_rateCounts = {},
		_clock = options.clock or os.clock,
		_onError = options.onError,
		_maxFrameTime = positive(options.maxFrameTime or 0.25, "maxFrameTime"),
		_maxFailures = positive(options.maxFailures or 3, "maxFailures"),
		_stepping = false,
		_frame = 0,
		_thread = nil,
		_current = nil,
		frameBudget = positive(options.frameBudget, "frameBudget"),
		lastFrameTime = 0,
		framesOverBudget = 0,
		systemDisabled = Signal.new(options.onError),
	}
	return setmetatable(self, Scheduler)
end

function Scheduler.add(self: Scheduler, definition: SystemDefinition)
	local name, rate = definition.name, definition.rate
	local budget, maxCatchUp = definition.budget or 0, definition.maxCatchUp or 4
	assert(self._byName[name] == nil, `system "{name}" added twice`)
	assert(budget >= 0 and budget < math.huge, `system "{name}": invalid budget`)
	assert(definition.critical or budget <= self.frameBudget, `system "{name}" could never fit the frame budget`)
	assert(maxCatchUp >= 1 and maxCatchUp % 1 == 0, `system "{name}": maxCatchUp must be a positive integer`)

	local period: number? = nil
	local pending = 0
	if rate then
		period = 1 / positive(rate, `system "{name}": rate`)
		local index = self._rateCounts[rate] or 0
		self._rateCounts[rate] = index + 1
		local phase = definition.phase or (index * GOLDEN_RATIO) % 1
		assert(phase >= 0 and phase < 1, `system "{name}": phase must be in 0..1`)
		pending = phase / rate
	end

	self._sequence += 1
	local system: System = {
		definition = definition,
		priority = definition.priority or 0,
		sequence = self._sequence,
		budget = budget,
		period = period,
		maxCatchUp = maxCatchUp,
		pending = pending,
		consecutiveFailures = 0,
		removed = false,
		cutTime = 0,
		starved = 0,
		frame = 0,
		thread = nil,
		retryIn = nil,
		retryDelay = 0,
		stats = {
			enabled = true,
			runs = 0,
			failures = 0,
			shed = 0,
			droppedSteps = 0,
			overBudget = 0,
			lastTime = 0,
			maxTime = 0,
			totalTime = 0,
		},
	}
	local systems = table.clone(self._systems)
	table.insert(systems, system)
	table.sort(systems, function(a: System, b: System)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		return a.sequence < b.sequence
	end)
	self._systems = systems
	self._byName[name] = system
end

local function find(self: Scheduler, name: string): System
	local system = self._byName[name]
	if not system then
		error(`unknown system "{name}"`, 3)
	end
	return system
end

function Scheduler.remove(self: Scheduler, name: string)
	local system = find(self, name)
	system.removed = true
	self._byName[name] = nil
	local systems = table.clone(self._systems)
	table.remove(systems, table.find(systems, system) :: number)
	self._systems = systems
end

-- Enabling again clears the failure count and any time that passed while disabled; it takes effect next frame.
-- Either value cancels the automatic retry of a critical system.
function Scheduler.setEnabled(self: Scheduler, name: string, enabled: boolean)
	local system = find(self, name)
	if enabled and not system.stats.enabled then
		system.consecutiveFailures = 0
		system.retryDelay = 0
		system.pending = 0
		system.frame = 0
	end
	system.starved = 0
	system.retryIn = nil
	system.stats.enabled = enabled
end

-- Snapshot, safe to keep.
function Scheduler.stats(self: Scheduler, name: string): Stats
	return table.clone(find(self, name).stats)
end

local function disable(self: Scheduler, system: System, message: string)
	if not system.stats.enabled then
		return
	end
	system.stats.enabled = false
	if system.definition.critical then
		system.retryDelay = math.clamp(system.retryDelay * 2, FIRST_RETRY, LAST_RETRY)
		system.retryIn = system.retryDelay
	end
	self.systemDisabled:emit(system.definition.name, message)
end

-- Returns false after an error or when the step was abandoned meanwhile.
local function run(self: Scheduler, system: System, dt: number, frame: number): boolean
	local stats = system.stats
	local before = self._clock()
	local ok, err = Call.protected(system.definition.update, dt)
	if self._frame ~= frame then
		return false -- update yielded; already handled by abandonFrame
	end
	local elapsed = self._clock() - before
	stats.runs += 1
	stats.lastTime = elapsed
	stats.totalTime += elapsed
	stats.maxTime = math.max(stats.maxTime, elapsed)
	if system.budget > 0 and elapsed > system.budget then
		stats.overBudget += 1
	end
	if ok then
		system.consecutiveFailures = 0
		system.retryDelay = 0
		return true
	end
	stats.failures += 1
	system.consecutiveFailures += 1
	Call.report(self._onError, `system "{system.definition.name}" failed: {err}`)
	if system.consecutiveFailures >= self._maxFailures then
		disable(self, system, tostring(err))
	end
	return false
end

-- A new step() while the previous one has not returned: either a nested call (a bug, throws) or a system yielded.
local function abandonFrame(self: Scheduler)
	local thread = self._thread
	local status = if thread then coroutine.status(thread) else "running"
	assert(status == "suspended" or status == "dead", "Scheduler.step is not re-entrant")
	local system = self._current
	self._stepping = false
	self._current = nil
	self._frame += 1
	if system then
		local message = `system "{system.definition.name}" yielded inside update, which is not allowed`
		system.stats.failures += 1
		Call.report(self._onError, message)
		disable(self, system, message)
	end
end

local function isAsleep(system: System): boolean
	local thread = system.thread
	return thread ~= nil and coroutine.status(thread) ~= "dead"
end

-- Hands out the frame time and returns the system that may exceed the budget this frame.
local function beginFrame(systems: { System }, frame: number, dt: number, cut: number): System?
	local rescue: System? = nil
	for _, system in systems do
		local stats, period, retryIn = system.stats, system.period, system.retryIn
		if isAsleep(system) then
			continue -- never start a second update beside a sleeping one
		end
		if retryIn then
			system.retryIn = retryIn - dt
			if retryIn > dt then
				continue
			end
			system.retryIn = nil
			system.pending = 0
			system.starved = 0
			stats.enabled = true
		end
		if not stats.enabled then
			continue
		end
		system.frame = frame
		system.pending += dt
		if period then
			system.cutTime += cut
			local lost = math.floor(system.cutTime / period + STEP_EPSILON)
			stats.droppedSteps += lost
			system.cutTime -= lost * period
		end
		if system.starved >= STARVED_FRAMES and (not rescue or system.starved > rescue.starved) then
			rescue = system
		end
	end
	return rescue
end

function Scheduler.step(self: Scheduler, dt: number)
	if self._stepping then
		abandonFrame(self)
	end
	if not (dt >= 0 and dt < math.huge) then
		Call.report(self._onError, `ignored frame with invalid dt {dt}`)
		return
	end
	self._frame += 1
	self._stepping = true
	self._thread = coroutine.running()
	local frame, systems = self._frame, self._systems
	local frameStart = self._clock()
	local frameTime = math.min(dt, self._maxFrameTime)
	local rescue = beginFrame(systems, frame, frameTime, dt - frameTime)

	for _, system in systems do
		local stats, period = system.stats, system.period
		if system.removed or not stats.enabled or system.frame ~= frame then
			continue
		end
		local due = 1
		if period then
			due = math.floor(system.pending / period + STEP_EPSILON)
			local excess = due - system.maxCatchUp
			if excess > 0 then
				stats.droppedSteps += excess
				system.pending -= excess * period
				due = system.maxCatchUp
			end
		else
			system.pending = math.min(system.pending, self._maxFrameTime)
		end
		for index = 1, due do
			local overBudget = not system.definition.critical
				and self._clock() - frameStart + system.budget > self.frameBudget
			if overBudget and (system ~= rescue or index > 1) then
				stats.shed += 1
				if index == 1 then
					system.starved += 1
				end
				break
			end
			system.starved = 0
			local stepTime = period or system.pending
			system.pending -= stepTime
			self._current = system
			system.thread = self._thread
			local ok = run(self, system, stepTime, frame)
			system.thread = nil
			if self._frame ~= frame then
				return
			end
			self._current = nil
			if not ok or system.removed or not stats.enabled then
				break -- after an error the remaining steps wait for the next frame
			end
		end
	end

	self.lastFrameTime = self._clock() - frameStart
	if self.lastFrameTime > self.frameBudget then
		self.framesOverBudget += 1
	end
	self._stepping = false
	self._thread = nil
end

return Scheduler
