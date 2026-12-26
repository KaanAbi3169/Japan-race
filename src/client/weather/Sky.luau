--!strict
--[[
	Sun, ambient light, haze, clouds and wind of the engine. Written ten times a second: the sun moves less than 0.03
	degrees in between. Existing objects of the place are used; what is missing is created on this client.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Lighting = game:GetService("Lighting")
local Look = require("./Look")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")

local Sky = {}
Sky.__index = Sky

local INTERVAL = 0.1 -- s

type Fields = { _atmosphere: Atmosphere, _clouds: Clouds, _since: number }
export type Sky = typeof(setmetatable({} :: Fields, Sky))

local function color(c: { number }): Color3
	return Color3.new(c[1], c[2], c[3])
end

function Sky.new(): Sky
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if not atmosphere then
		local new = Instance.new("Atmosphere")
		new.Parent = Lighting
		atmosphere = new
	end
	local terrain = workspace.Terrain
	local clouds = terrain:FindFirstChildOfClass("Clouds")
	if not clouds then
		local new = Instance.new("Clouds")
		new.Parent = terrain -- clouds render only there
		clouds = new
	end
	return setmetatable(
		{ _atmosphere = atmosphere :: Atmosphere, _clouds = clouds :: Clouds, _since = INTERVAL } :: Fields,
		Sky
	)
end

function Sky.update(self: Sky, state: Weather.State, dt: number)
	self._since += dt
	if self._since < INTERVAL then
		return
	end
	self._since = 0
	local look = Look.sky(state)
	Lighting.ClockTime = look.clockTime
	Lighting.Brightness = look.brightness
	Lighting.ExposureCompensation = look.exposure
	Lighting.Ambient = color(look.ambient)
	Lighting.OutdoorAmbient = color(look.outdoorAmbient)
	local atmosphere = self._atmosphere
	atmosphere.Density = look.density
	atmosphere.Offset = look.offset
	atmosphere.Haze = look.haze
	atmosphere.Glare = look.glare
	atmosphere.Color = color(look.color)
	atmosphere.Decay = color(look.decay)
	local clouds = self._clouds
	clouds.Cover = look.cloudCover
	clouds.Density = look.cloudDensity
	clouds.Color = color(look.cloudColor)
	workspace.GlobalWind = Convert.studs(state.wind) -- grass and clouds
end

return table.freeze(Sky)
