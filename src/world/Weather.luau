--!strict
--[[
	Time of day and weather as a pure function of the shared server time and one seed. No messages per frame: whoever
	knows both numbers computes the same state, no matter when he joined or how fast his device is.

	Day    One game day takes 36 minutes; the clock runs slower at dusk, at night and at dawn.
	Slot   20 minutes with one kind of weather. Five slots in a row (a block) hold every kind once, in random order.
	Film   Water on the road (mm, unit of `Environment.waterDepth`): rain fills it, drainage and evaporation empty it.
	       It is integrated on a fixed grid from the first drop of the slot. All rain ends early enough that every
	       slot begins and ends dry, so nothing before the slot can matter.

	Physics (`Weather.apply`) and the picture (`src/client/weather`) read the same `State`.
	Figures and reasons: docs/world-design/weather.md.
]]
local PhysicsTypes = require("../physics/Types")
local RoadSurface = require("./roads/RoadSurface")
local RoadTypes = require("./roads/RoadTypes")
local Rng = require("../core/Rng")

local Weather = {}

export type Kind = "clear" | "fair" | "overcast" | "mist" | "shower" | "rain"

export type State = {
	time: number, -- s, shared server time this state belongs to
	kind: Kind,
	hour: number, -- 0..24, `Lighting.ClockTime`
	sunElevation: number, -- rad above the horizon, negative at night
	daylight: number, -- 0 night .. 1 day, dimmed by clouds
	cloudCover: number, -- 0..1
	fog: number, -- 0..1
	rain: number, -- mm/h
	waterDepth: number, -- mm on a road under open sky
	airTemperature: number, -- degC
	roadTemperature: number, -- degC
	wind: vector, -- m/s, the way the air moves
	streetLamps: boolean,
	carLamps: boolean, -- a careful driver has them on
	rainIn: number, -- s until the next rain begins, 0 while it rains
	rainEnds: number, -- s until this rain ends, 0 while it is dry
}

type Slot = {
	index: number,
	kind: Kind,
	cover: number, -- 0..1 without rain clouds
	before: number, -- cover of the slot before
	peak: number, -- mm/h, 0 = no rain
	from: number, -- s since the start of the slot
	to: number,
	film: { number }, -- mm every STEP from `from` to the end of the slot; empty = not integrated yet
}
type Cell = { index: number, a: number, b: number }

export type Model = {
	seed: number,
	_root: Rng.Rng,
	_dayShift: number,
	_windFrom: number,
	_slots: { [number]: Slot },
	_noise: { [string]: Cell },
}

local LATITUDE = math.rad(35.4) -- as Lighting.GeographicLatitude

-- { clock hour at which the part begins, its length in seconds }
local DAY = { { 5, 300 }, { 7, 600 }, { 17, 300 }, { 19, 960 } } -- dawn, day, dusk, night
Weather.DAY_LENGTH = 2160 -- s

Weather.SLOT = 1200 -- s
local KINDS = 5 -- slots in a block
local BLEND = 240 -- s, clouds and fog come and go; also the warning before rain
local RAMP = 100 -- s from the first drop to full strength
local STEP = 4 -- s, grid of the film

-- Film at equilibrium = FILM * rain ^ POWER (Gallaway formula, see the document)
local FILM, POWER = 0.15, 0.59
local HASTE = 3 -- the water runs this much faster than in reality
local SPRAY = 0.0006 -- mm/s that tires throw off the road
local EVAPORATION = 0.0004 -- mm/s per kPa

local PORTAL = 8 -- m into a gallery until the road is dry
local GALLERY = 7 -- m above the road, higher than any gallery

local function smooth(from: number, to: number, x: number): number
	local t = math.clamp((x - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

-- `seed`: any integer from 0 to 2^53 - 1, chosen by the server.
function Weather.new(seed: number): Model
	local root = Rng.new(seed)
	return {
		seed = seed,
		_root = root,
		_dayShift = root:fork("day"):range(0, Weather.DAY_LENGTH),
		_windFrom = root:fork("wind"):range(0, 2 * math.pi),
		_slots = {},
		_noise = {},
	}
end

-- Smooth random curve in -1..1 with one random value per period. Keeps the last period only to save work.
local function noise(model: Model, channel: string, period: number, time: number): number
	local index = time // period
	local cell = model._noise[channel]
	if not cell or cell.index ~= index then
		cell = {
			index = index,
			a = model._root:fork(`{channel}:{index}`):range(-1, 1),
			b = model._root:fork(`{channel}:{index + 1}`):range(-1, 1),
		}
		model._noise[channel] = cell
	end
	return cell.a + (cell.b - cell.a) * smooth(0, 1, time / period - index)
end

local function hourAt(model: Model, time: number): number
	local rest = (time + model._dayShift) % Weather.DAY_LENGTH
	for i, part in DAY do
		local length = part[2]
		if rest < length or i == #DAY then
			local hours = (DAY[i % #DAY + 1][1] - part[1]) % 24
			return (part[1] + hours * math.min(rest / length, 1)) % 24
		end
		rest -= length
	end
	return 0
end

-- Sun at an equinox: up from 6 to 18 o'clock.
local function elevationAt(hour: number): number
	return math.asin(math.cos(LATITUDE) * math.cos((hour - 12) * math.pi / 12))
end

local function kindAt(model: Model, index: number): Kind
	local block = index // KINDS
	local rng = model._root:fork(`block:{block}`)
	local third: Kind = if rng:next() < 0.4 then "mist" else "overcast"
	local kinds: { Kind } = { "clear", "fair", third, "shower", "rain" }
	return rng:shuffle(kinds)[index - block * KINDS + 1]
end

local function coverOf(model: Model, index: number, kind: Kind): number
	local low = if kind == "clear" then 0.05 elseif kind == "fair" then 0.3 elseif kind == "overcast" then 0.75 else 0.5
	return low + 0.15 * model._root:fork(`cover:{index}`):next()
end

local function slotAt(model: Model, index: number): Slot
	local slot = model._slots[index]
	if slot then
		return slot
	end
	local rng = model._root:fork(`slot:{index}`)
	local kind = kindAt(model, index)
	local peak, length = 0, 0
	if kind == "shower" then
		peak, length = rng:range(2.5, 6), rng:range(240, 360)
	elseif kind == "rain" then
		peak, length = rng:range(10, 35), rng:range(360, 480)
	end
	local from = rng:range(270, 330)
	slot = {
		index = index,
		kind = kind,
		cover = coverOf(model, index, kind),
		before = coverOf(model, index - 1, kindAt(model, index - 1)),
		peak = peak,
		from = from,
		to = from + length,
		film = {},
	}
	-- A game asks for now; the forecast looks a few slots ahead.
	local count = 0
	for _ in model._slots do
		count += 1
	end
	if count > 16 then
		table.clear(model._slots)
	end
	model._slots[index] = slot
	return slot
end

local function rainAt(model: Model, slot: Slot, time: number): number
	local at = time - slot.index * Weather.SLOT
	if slot.peak == 0 or at <= slot.from or at >= slot.to then
		return 0
	end
	return slot.peak
		* smooth(slot.from, slot.from + RAMP, at)
		* (1 - smooth(slot.to - RAMP, slot.to, at))
		* (0.85 + 0.15 * noise(model, "strength", 60, time))
end

-- 0..1: rain clouds stand above the city. They arrive before the first drop and leave after the last.
local function frontAt(slot: Slot, at: number): number
	if slot.peak == 0 then
		return 0
	end
	return smooth(slot.from - BLEND, slot.from, at) * (1 - smooth(slot.to, slot.to + BLEND, at))
end

local function coverAt(slot: Slot, at: number): number
	local cover = slot.before + (slot.cover - slot.before) * smooth(0, BLEND, at)
	return cover + ((if slot.kind == "rain" then 1 else 0.85) - cover) * frontAt(slot, at)
end

-- Air and road temperature (degC) and wind speed without gusts (m/s).
local function climateAt(model: Model, slot: Slot, time: number, cover: number): (number, number, number)
	local hour = hourAt(model, time)
	local front = frontAt(slot, time - slot.index * Weather.SLOT)
	local air = 17
		+ 5 * math.cos((hour - 15) * math.pi / 12)
		+ 3 * noise(model, "temperature", 2700, time)
		- 2.5 * front
	-- The road follows the sun one hour late and gives its heat to a clear night sky.
	local sun = math.sin(elevationAt(hour - 1))
	local road = air + (if sun > 0 then 26 * sun * (1 - 0.75 * cover) * (1 - front) else 5 * sun * (1 - cover))
	local wind = 2.5 + 1.5 * noise(model, "breeze", 600, time) + 4 * front
	return air, road, wind
end

-- Saturation vapour pressure of water, kPa (Magnus formula)
local function vapour(celsius: number): number
	return 0.611 * math.exp(17.27 * celsius / (celsius + 237.3))
end

local function integrate(model: Model, slot: Slot)
	local start = slot.index * Weather.SLOT
	local depth = 0
	local film = { 0 }
	for i = 1, math.ceil((Weather.SLOT - slot.from) / STEP) do
		local time = start + slot.from + (i - 0.5) * STEP
		local rain = rainAt(model, slot, time)
		local cover = coverAt(slot, time - start)
		local air, road, wind = climateAt(model, slot, time, cover)
		local humidity = if rain > 0 then 1 else 0.55 + 0.3 * cover
		local dry = SPRAY + EVAPORATION * (0.5 + 0.1 * wind) * math.max(vapour(road) - humidity * vapour(air), 0)
		local drain = (depth / FILM) ^ (1 / POWER) -- mm/h, equals the rain at equilibrium
		depth = math.max(depth + (HASTE * (rain - drain) / 3600 - dry) * STEP, 0)
		film[i + 1] = depth
	end
	slot.film = film
end

local function filmAt(model: Model, slot: Slot, at: number): number
	if slot.peak == 0 or at <= slot.from then
		return 0
	end
	if #slot.film == 0 then
		integrate(model, slot)
	end
	local position = (at - slot.from) / STEP
	local i = math.floor(position)
	local a, b = slot.film[i + 1] or 0, slot.film[i + 2] or 0
	return a + (b - a) * (position - i)
end

-- Seconds until the next rain begins (0 = it rains) and until the present rain ends.
local function forecast(model: Model, slot: Slot, at: number): (number, number)
	if slot.peak > 0 and at < slot.to then
		return math.max(slot.from - at, 0), if at < slot.from then 0 else slot.to - at
	end
	-- Two of five slots in a block bring rain, so at most six dry slots follow each other.
	for ahead = 1, 2 * KINDS do
		local later = slotAt(model, slot.index + ahead)
		if later.peak > 0 then
			return ahead * Weather.SLOT + later.from - at, 0
		end
	end
	return math.huge, 0
end

--[[
	The weather at a shared time (`workspace:GetServerTimeNow()`). The result depends on seed and time only; what the
	model remembers saves work and changes nothing.
]]
function Weather.at(model: Model, time: number): State
	local slot = slotAt(model, time // Weather.SLOT)
	local at = time - slot.index * Weather.SLOT
	local hour = hourAt(model, time)
	local elevation = elevationAt(hour)
	local cover = coverAt(slot, at)
	local front = frontAt(slot, at)
	local rain = rainAt(model, slot, time)
	local air, road, breeze = climateAt(model, slot, time, cover)
	local fog = 0.3 * front
	if slot.kind == "mist" then
		fog = 0.85 * smooth(0, BLEND, at) * (1 - smooth(Weather.SLOT - BLEND, Weather.SLOT, at))
	end
	local speed = breeze * (1 + 0.15 * noise(model, "gust", 8, time))
	local direction = model._windFrom + 1.5 * noise(model, "direction", 900, time)
	local degrees = math.deg(elevation)
	local rainIn, rainEnds = forecast(model, slot, at)
	return {
		time = time,
		kind = slot.kind,
		hour = hour,
		sunElevation = elevation,
		daylight = smooth(-8, 12, degrees) * (1 - 0.45 * cover * cover),
		cloudCover = cover,
		fog = fog,
		rain = rain,
		waterDepth = filmAt(model, slot, at),
		airTemperature = air,
		roadTemperature = road,
		wind = vector.create(math.cos(direction) * speed, 0, math.sin(direction) * speed),
		streetLamps = degrees < 3 + 6 * cover * cover,
		carLamps = degrees < 10 + 70 * math.max(front, fog), -- one measure, so that two causes never alternate
		rainIn = rainIn,
		rainEnds = rainEnds,
	}
end

export type Notice = "rain_soon" | "rain_near" | "rain_ending"

-- What a driver should hear when the weather went from `before` to `now`; each once per rain.
function Weather.notice(before: State, now: State): Notice?
	local function passed(old: number, new: number, limit: number): boolean
		return old > limit and new <= limit and new > 0
	end
	return if passed(before.rainIn, now.rainIn, 60)
		then "rain_near"
		elseif passed(before.rainIn, now.rainIn, 240) then "rain_soon"
		elseif passed(before.rainEnds, now.rainEnds, 60) then "rain_ending"
		else nil
end

-- Shelter -----------------------------------------------------------------------------------------

type Gallery = { points: { vector }, halfWidth: number, length: number, center: vector, reach: number }
export type Shelter = { Gallery }

-- The roofed stretches of road, from the plan of the world. Nil = a world without roads.
function Weather.shelter(network: RoadTypes.Network?): Shelter
	local shelter: Shelter = {}
	for _, road in if network then network.roads else {} do
		for _, structure in road.structures do
			if structure.kind ~= "tunnel" then
				continue
			end
			local length = structure.to - structure.from
			local count = math.ceil(length / 5)
			local points: { vector } = {}
			local halfWidth = 0
			for i = 0, count do
				local s = structure.from + length * i / count
				points[i + 1] = (RoadSurface.at(road.surface, s, 0))
				halfWidth = math.max(halfWidth, RoadSurface.widths(road.surface, s))
			end
			local center = points[count // 2 + 1]
			table.insert(shelter, {
				points = points,
				halfWidth = halfWidth + 1, -- the roof stands out a little
				length = length,
				center = center,
				reach = length + halfWidth + GALLERY,
			})
		end
	end
	return shelter
end

-- Share of rain, water and wind that reaches a place on or near the road: 1 = open sky, 0 = inside a gallery.
function Weather.exposure(shelter: Shelter, position: vector): number
	for _, gallery in shelter do
		if vector.magnitude(position - gallery.center) > gallery.reach then
			continue
		end
		-- Nearest piece of the centre line
		local points = gallery.points
		local best, place, height = math.huge, 0, 0
		for i = 1, #points - 1 do
			local a = points[i]
			local along, offset = points[i + 1] - a, position - a
			local t = (offset.x * along.x + offset.z * along.z) / (along.x ^ 2 + along.z ^ 2)
			-- Open ends: a place in front of the portal lies outside.
			t = math.clamp(t, if i == 1 then -math.huge else 0, if i == #points - 1 then math.huge else 1)
			local away = offset - along * t
			local distance = away.x ^ 2 + away.z ^ 2
			if distance < best then
				best, place, height = distance, i - 1 + t, away.y
			end
		end
		local s = place / (#points - 1) * gallery.length
		if best <= gallery.halfWidth ^ 2 and height > -2 and height < GALLERY then
			return 1 - smooth(0, PORTAL, math.min(s, gallery.length - s))
		end
	end
	return 1
end

-- Physics ------------------------------------------------------------------------------------------

--[[
	Writes the weather into the environment of a car. `standing`: mm of water that belongs to the ground below the wheels
	(tag "WaterDepth"), under a roof too. Air density: dry air at sea level.
]]
function Weather.apply(state: State, exposure: number, standing: number, env: PhysicsTypes.Environment)
	env.waterDepth = math.max(state.waterDepth * exposure, standing)
	env.airTemperature = state.airTemperature
	env.trackTemperature = state.airTemperature + (state.roadTemperature - state.airTemperature) * exposure
	env.airDensity = 101325 / (287.05 * (state.airTemperature + 273.15))
	env.wind = state.wind * exposure
end

return table.freeze(Weather)
