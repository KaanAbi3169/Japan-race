--!strict
-- Protection against NaN, infinity and simulations that stopped making progress.
local Guard = {}

function Guard.isFinite(value: any): boolean
	return type(value) == "number" and value > -math.huge and value < math.huge
end

function Guard.isFiniteVector(value: vector): boolean
	return Guard.isFinite(value.x) and Guard.isFinite(value.y) and Guard.isFinite(value.z)
end

function Guard.finiteOr(value: any, fallback: number): number
	return if Guard.isFinite(value) then value else fallback
end

-- Clamp for untrusted input: infinities go to the bounds, NaN and non-numbers become `fallback`.
function Guard.clamp(value: any, min: number, max: number, fallback: number): number
	if type(value) ~= "number" or value ~= value then
		return fallback
	end
	return math.clamp(value, min, max)
end

function Guard.expectFinite(value: any, name: string): number
	if not Guard.isFinite(value) then
		error(`{name} must be a finite number, got {tostring(value)}`, 2)
	end
	return value
end

export type Health = "ok" | "stuck" | "invalid"
type WatchdogFields = { _stuckAfter: number, _minProgress: number, _anchor: number?, _waited: number }

local Watchdog = {}
Watchdog.__index = Watchdog
export type Watchdog = typeof(setmetatable({} :: WatchdogFields, Watchdog))

-- Watches one progress number, e.g. distance along the route of an AI car.
-- "stuck": it moved less than `minProgress` within `stuckAfter` seconds. Slow but steady movement is fine.
function Guard.watchdog(stuckAfter: number, minProgress: number): Watchdog
	assert(stuckAfter > 0 and minProgress > 0, "watchdog limits must be positive")
	local fields: WatchdogFields = { _stuckAfter = stuckAfter, _minProgress = minProgress, _anchor = nil, _waited = 0 }
	return setmetatable(fields, Watchdog)
end

-- `active` = false while standing still is expected (parked, red light, countdown).
function Watchdog.check(self: Watchdog, dt: number, progress: number, active: boolean): Health
	if not Guard.isFinite(progress) or not Guard.isFinite(dt) then
		return "invalid"
	end
	local anchor = self._anchor
	if not active or not anchor or math.abs(progress - anchor) >= self._minProgress then
		self._anchor = progress
		self._waited = 0
		return "ok"
	end
	self._waited += dt
	return if self._waited >= self._stuckAfter then "stuck" else "ok"
end

-- Call after a respawn or teleport.
function Watchdog.reset(self: Watchdog)
	self._anchor = nil
	self._waited = 0
end

return Guard
