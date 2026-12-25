--!strict
--[[
	Performance rating of a car with its set-up. Stock cars are measured in advance (Catalog); a tuned car is driven
	in the simulation once, spread over many frames, and remembered as long as the server runs.
	Every player has at most one car in the queue: a newer request replaces the older one, and a measurement nobody
	waits for any more is given up.
]]
local Catalog = require("@game/ReplicatedStorage/Redline/vehicles/Catalog")
local Performance = require("@game/ReplicatedStorage/Redline/vehicles/Performance")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local SetupCodec = require("@game/ReplicatedStorage/Redline/vehicles/SetupCodec")
local Tuning = require("@game/ReplicatedStorage/Redline/vehicles/Tuning")

local Ratings = {}
Ratings.__index = Ratings

local FRAME_BUDGET = 0.002 -- s of each server frame
local FRAME_STEPS = 60 -- at most, however fast the machine is
local MAX_REMEMBERED = 500
local ABANDONED = "abandoned"

export type Rated = {
	index: number,
	rating: Performance.Rating,
	quarterMile: number?, -- s, nil when the car never got that far
	topSpeed: number?, -- m/s, simulated on the level; nil when the measurement failed
}
type Job = { key: string, spec: PhysicsTypes.VehicleSpec, fallback: number, owners: { [Player]: boolean } }
type Fields = {
	_known: { [string]: Rated },
	_count: number,
	_queue: { Job },
	_running: boolean,
	_onMeasured: (key: string) -> (),
	_report: (message: string) -> (),
}
export type Ratings = typeof(setmetatable({} :: Fields, Ratings))

function Ratings.new(onMeasured: (key: string) -> (), report: (message: string) -> ()): Ratings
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

-- Equal for all set-ups that drive alike: looks and the order of the parts do not matter.
function Ratings.key(id: string, setup: string): string
	local decoded = SetupCodec.decode(setup)
	if not decoded then
		return `{id}|{setup}`
	end
	local parts: { string } = {}
	for _, partId in decoded.parts do
		local part = Tuning.getPart(partId)
		if not part or not part.cosmetic then
			table.insert(parts, partId)
		end
	end
	table.sort(parts)
	return `{id}|{SetupCodec.encode({ parts = parts, settings = decoded.settings })}`
end

local function rated(index: number, result: Performance.Result?): Rated
	return {
		index = math.round(index),
		rating = Performance.rating(index),
		quarterMile = if result then result.quarterMile else nil,
		topSpeed = if result then result.topSpeed else nil,
	}
end

local function measure(job: Job): Rated
	local frameStart, steps = os.clock(), 0
	local result = Performance.measure(job.spec, {
		onStep = function()
			steps += 1
			if steps >= FRAME_STEPS or os.clock() - frameStart > FRAME_BUDGET then
				task.wait()
				if not next(job.owners) then
					error(ABANDONED, 0)
				end
				frameStart, steps = os.clock(), 0
			end
		end,
	})
	return rated(Performance.index(result), result)
end

local function work(self: Ratings)
	while #self._queue > 0 do
		local job = self._queue[1]
		local ok, result = pcall(measure, job)
		table.remove(self._queue, assert(table.find(self._queue, job)))
		if not ok and (result :: any) == ABANDONED then
			continue
		elseif not ok then
			self._report(`{job.key}: {result}`)
		end
		if self._count >= MAX_REMEMBERED then
			table.clear(self._known)
			self._count = 0
		end
		self._known[job.key] = if ok then result :: Rated else rated(job.fallback)
		self._count += 1
		local told, problem = pcall(self._onMeasured, job.key)
		if not told then
			self._report(`{job.key}: {problem}`)
		end
	end
	self._running = false
end

-- The player has left or drives another car.
function Ratings.forget(self: Ratings, owner: Player)
	for i = #self._queue, 1, -1 do
		local job = self._queue[i]
		job.owners[owner] = nil
		if i > 1 and not next(job.owners) then -- the first one is being measured and ends by itself
			table.remove(self._queue, i)
		end
	end
end

-- nil while the car is being measured. spec has to belong to id and setup.
function Ratings.get(self: Ratings, owner: Player, id: string, setup: string, spec: PhysicsTypes.VehicleSpec): Rated?
	local stock = Catalog.performanceIndex(id)
	local key = Ratings.key(id, setup)
	if stock and key == `{id}|` then
		return rated(stock, Catalog.performance(id))
	end
	local known = self._known[key]
	if known then
		return known
	end
	for _, job in self._queue do
		if job.key == key and next(job.owners) then
			if not job.owners[owner] then
				Ratings.forget(self, owner)
				job.owners[owner] = true
			end
			return nil
		end
	end
	Ratings.forget(self, owner)
	table.insert(self._queue, { key = key, spec = spec, fallback = stock or 0, owners = { [owner] = true } })
	if not self._running then
		self._running = true
		task.spawn(work, self)
	end
	return nil
end

return table.freeze(Ratings)
