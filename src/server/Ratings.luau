--!strict
--[[
	Performance rating of a car with its set-up. Stock cars are measured in advance (Catalog); a tuned car is driven
	in the simulation once, spread over many frames, and remembered as long as the server runs.
]]
local Catalog = require("@game/ReplicatedStorage/Redline/vehicles/Catalog")
local Performance = require("@game/ReplicatedStorage/Redline/vehicles/Performance")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")

local Ratings = {}
Ratings.__index = Ratings

local FRAME_BUDGET = 0.002 -- s of each server frame
local FRAME_STEPS = 60 -- at most, however fast the machine is
local MAX_REMEMBERED = 500

export type Rated = { index: number, rating: Performance.Rating }
type Fields = {
	_known: { [string]: Rated },
	_count: number,
	_queue: { { key: string, spec: PhysicsTypes.VehicleSpec, fallback: number } },
	_running: boolean,
	_onMeasured: (id: string, setup: string) -> (),
	_report: (message: string) -> (),
}
export type Ratings = typeof(setmetatable({} :: Fields, Ratings))

function Ratings.new(onMeasured: (id: string, setup: string) -> (), report: (message: string) -> ()): Ratings
	return setmetatable(
		{
			_known = {},
			_count = 0,
			_queue = {},
			_running = false,
			_onMeasured = onMeasured,
			_report = report,
		} :: Fields,
		Ratings
	)
end

local function rated(index: number): Rated
	return { index = math.round(index), rating = Performance.rating(index) }
end

local function measure(spec: PhysicsTypes.VehicleSpec): number
	local frameStart, steps = os.clock(), 0
	return Performance.index(Performance.measure(spec, {
		onStep = function()
			steps += 1
			if steps >= FRAME_STEPS or os.clock() - frameStart > FRAME_BUDGET then
				task.wait()
				frameStart, steps = os.clock(), 0
			end
		end,
	}))
end

local function work(self: Ratings)
	while #self._queue > 0 do
		local job = self._queue[1]
		local ok, result = pcall(measure, job.spec)
		if not ok then
			self._report(`{job.key}: {result}`)
		end
		if self._count >= MAX_REMEMBERED then
			table.clear(self._known)
			self._count = 0
		end
		self._known[job.key] = rated(if ok then result :: number else job.fallback)
		self._count += 1
		table.remove(self._queue, 1)
		local id, setup = string.match(job.key, "^(.-)|(.*)$")
		self._onMeasured(id :: string, setup :: string)
	end
	self._running = false
end

-- nil while the car is being measured. spec has to belong to id and setup.
function Ratings.get(self: Ratings, id: string, setup: string, spec: PhysicsTypes.VehicleSpec): Rated?
	local stock = Catalog.performanceIndex(id)
	if setup == "" and stock then
		return rated(stock)
	end
	local key = `{id}|{setup}`
	local known = self._known[key]
	if known then
		return known
	end
	for _, job in self._queue do
		if job.key == key then
			return nil
		end
	end
	table.insert(self._queue, { key = key, spec = spec, fallback = stock or 0 })
	if not self._running then
		self._running = true
		task.spawn(work, self)
	end
	return nil
end

return table.freeze(Ratings)
