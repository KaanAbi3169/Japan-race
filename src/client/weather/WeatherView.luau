--!strict
--[[
	The picture of the weather on this client. It computes nothing of its own: `update` takes the very `Weather.State`
	that the caller has put into the environment of the car with `Weather.apply`.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Cover = require("./Cover")
local Lamps = require("./Lamps")
local Rain = require("./Rain")
local Sky = require("./Sky")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")
local WetRoad = require("./WetRoad")

local WeatherView = {}
WeatherView.__index = WeatherView

export type Viewer = {
	camera: CFrame,
	velocity: vector, -- m/s of the car
	reducedMotion: boolean,
	cockpit: boolean, -- the camera is inside the car
}
type Fields = { _sky: Sky.Sky, _road: WetRoad.WetRoad, _rain: Rain.Rain, _lamps: Lamps.Lamps, _cover: Cover.Cover }
export type WeatherView = typeof(setmetatable({} :: Fields, WeatherView))

-- world: folder of the built world; ignore: solid things that are no roof (the folder of the cars). Yields.
function WeatherView.new(world: Instance, shelter: Weather.Shelter, ignore: { Instance }): WeatherView
	local function exposure(position: vector): number
		return Weather.exposure(shelter, position)
	end
	local cover = Cover.new(world, shelter, ignore)
	return setmetatable(
		{
			_sky = Sky.new(),
			_road = WetRoad.new(world, exposure),
			_rain = Rain.new(cover),
			_lamps = Lamps.new(world, exposure),
			_cover = cover,
		} :: Fields,
		WeatherView
	)
end

-- Once per rendered frame, after the camera has moved.
function WeatherView.update(self: WeatherView, state: Weather.State, viewer: Viewer, dt: number)
	self._sky:update(state, dt)
	self._road:update(state.waterDepth, Convert.meters(viewer.camera.Position))
	self._rain:update(state, viewer.camera, viewer.velocity, viewer.reducedMotion, viewer.cockpit, dt)
	self._lamps:update(state.streetLamps, dt)
end

function WeatherView.destroy(self: WeatherView)
	self._road:destroy()
	self._rain:destroy()
	self._lamps:destroy()
	self._cover:destroy()
end

return table.freeze(WeatherView)
