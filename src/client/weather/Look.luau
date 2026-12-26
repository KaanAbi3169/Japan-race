--!strict
--[[
	How a weather state looks, as plain numbers. No engine objects and no requires, so tests/world_weather.spec.luau
	can compare the shown water with the simulated water. Every curve is continuous: the picture never flashes.
]]
local Look = {}

type Rgb = { number }
-- The part of `Weather.State` that is visible.
export type Visible = {
	hour: number,
	sunElevation: number,
	daylight: number,
	cloudCover: number,
	fog: number,
	rain: number,
}
export type Sky = {
	clockTime: number,
	brightness: number,
	exposure: number,
	ambient: Rgb,
	outdoorAmbient: Rgb,
	density: number,
	offset: number,
	haze: number,
	glare: number,
	color: Rgb,
	decay: Rgb,
	cloudCover: number,
	cloudDensity: number,
	cloudColor: Rgb,
}

-- Wet road -----------------------------------------------------------------------------------------

Look.FILM_STEP = 0.05 -- mm between two looks of the road

-- Number of the look for a film (mm). Rounded up: a road that is wet for the tires never looks dry.
function Look.filmLevel(film: number): number
	return math.ceil(math.max(film, 0) / Look.FILM_STEP - 1e-9)
end

--[[
	Factor on the dry colour and added reflectance. Darkening comes first (a damp road is dark, not shiny), the shine
	needs a closed film. At 1.5 mm this is the wet test strip of the proving ground.
]]
function Look.road(level: number): (number, number)
	local film = level * Look.FILM_STEP
	return 1 - 0.45 * (1 - math.exp(-film / 0.25)), 0.27 * (1 - math.exp(-film * film / (film + 0.2) / 0.5))
end

-- Rain in the air: 0..1 of the particle budget. A shower is already clearly visible.
function Look.drops(rain: number): number
	return math.clamp(rain / 30, 0, 1) ^ 0.6
end

-- Sky ----------------------------------------------------------------------------------------------

local function mix(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function blend(a: Rgb, b: Rgb, t: number): Rgb
	return { mix(a[1], b[1], t), mix(a[2], b[2], t), mix(a[3], b[3], t) }
end

-- Day values: `Lighting` in default.project.json. Night: indigo #0F1C36 of ART_DIRECTION.md, never black.
local DAY_AMBIENT, NIGHT_AMBIENT = { 0.13, 0.14, 0.17 }, { 0.035, 0.05, 0.09 }
local DAY_OUTDOOR, NIGHT_OUTDOOR = { 0.36, 0.38, 0.43 }, { 0.06, 0.11, 0.21 }
local DAY_AIR, NIGHT_AIR, LOW_AIR = { 0.78, 0.8, 0.84 }, { 0.07, 0.11, 0.2 }, { 0.9, 0.62, 0.45 }
local DAY_DECAY, NIGHT_DECAY = { 0.55, 0.45, 0.4 }, { 0.05, 0.07, 0.13 }
local GREY = { 0.62, 0.65, 0.69 }
local DAY_CLOUD, RAIN_CLOUD, NIGHT_CLOUD = { 1, 1, 1 }, { 0.5, 0.52, 0.56 }, { 0.16, 0.19, 0.28 }

function Look.sky(state: Visible): Sky
	local day, cover, fog = state.daylight, state.cloudCover, state.fog
	local grey = cover * cover
	-- 1 while the sun stands at the horizon and nothing hides it
	local low = math.exp(-(math.deg(state.sunElevation) / 7) ^ 2) * (1 - grey)
	local air = blend(blend(NIGHT_AIR, DAY_AIR, day), GREY, 0.6 * grey * day)
	return {
		clockTime = state.hour,
		brightness = mix(0.7, 2.6, day) * (1 - 0.35 * grey),
		exposure = mix(0.25, 0.1, day),
		ambient = blend(NIGHT_AMBIENT, DAY_AMBIENT, day),
		outdoorAmbient = blend(NIGHT_OUTDOOR, DAY_OUTDOOR, day),
		density = mix(0.28, 0.52, fog),
		offset = 0.1 * (1 - fog),
		haze = mix(1.4, 4, math.max(fog, 0.4 * grey)),
		glare = 0.2 * (1 - grey) * (1 - fog),
		color = blend(air, LOW_AIR, 0.6 * low),
		decay = blend(NIGHT_DECAY, DAY_DECAY, day),
		cloudCover = mix(0.35, 0.95, cover),
		cloudDensity = mix(0.1, 0.75, grey),
		cloudColor = blend(NIGHT_CLOUD, blend(DAY_CLOUD, RAIN_CLOUD, grey), day),
	}
end

return table.freeze(Look)
