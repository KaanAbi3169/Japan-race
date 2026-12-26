--!strict
--[[
	Street lamps follow the state. Each has its own delay of up to eight seconds, so a street comes on lamp by lamp and
	never as one flash. Lamps in a gallery burn day and night.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")

local Lamps = {}
Lamps.__index = Lamps

local STYLE = "lamp" -- name of the part, see WorldBuilder
local SPREAD = 8 -- s
local OFF = Color3.fromRGB(150, 148, 140)

type Lamp = { part: BasePart, light: SpotLight, color: Color3, always: boolean, delay: number, on: boolean }
type Fields = {
	_lamps: { [Instance]: Lamp },
	_colors: { [Instance]: Color3 }, -- as built; a part that streams back in may still have the colour of "off"
	_exposure: (vector) -> number,
	_connections: { RBXScriptConnection },
	_wanted: boolean?,
	_since: number, -- s since the state changed
	_settled: boolean,
}
export type Lamps = typeof(setmetatable({} :: Fields, Lamps))

local function switch(lamp: Lamp, on: boolean)
	if lamp.on == on then
		return
	end
	lamp.on = on
	lamp.light.Enabled = on
	lamp.part.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
	lamp.part.Color = if on then lamp.color else OFF
end

local function add(self: Lamps, item: Instance)
	local part = item.Parent
	if not item:IsA("SpotLight") or self._lamps[item] or not part or part.Name ~= STYLE or not part:IsA("BasePart") then
		return
	end
	local position = Convert.meters(part.Position)
	local color = self._colors[part] or part.Color
	self._colors[part] = color
	local lamp: Lamp = {
		part = part,
		light = item,
		color = color,
		always = self._exposure(position) < 0.5,
		delay = (position.x * 0.37 + position.z * 0.73) % 1 * SPREAD,
		on = item.Enabled,
	}
	self._lamps[item] = lamp
	if self._wanted ~= nil then
		switch(lamp, self._wanted or lamp.always) -- streamed in: no delay
	end
end

function Lamps.new(world: Instance, exposure: (vector) -> number): Lamps
	local self: Lamps = setmetatable(
		{
			_lamps = {},
			_colors = setmetatable({}, { __mode = "k" }) :: any,
			_exposure = exposure,
			_connections = {},
			_wanted = nil,
			_since = 0,
			_settled = false,
		} :: Fields,
		Lamps
	)
	self._connections = {
		world.DescendantAdded:Connect(function(item)
			add(self, item)
		end),
		world.DescendantRemoving:Connect(function(item)
			self._lamps[item] = nil
		end),
	}
	for _, item in world:GetDescendants() do
		add(self, item)
	end
	return self
end

function Lamps.update(self: Lamps, wanted: boolean, dt: number)
	if self._wanted ~= wanted then
		-- After joining everything is right at once.
		self._since = if self._wanted == nil then SPREAD else 0
		self._wanted, self._settled = wanted, false
	end
	if self._settled then
		return
	end
	self._since += dt
	for _, lamp in self._lamps do
		if self._since >= lamp.delay then
			switch(lamp, wanted or lamp.always)
		end
	end
	self._settled = self._since > SPREAD
end

function Lamps.destroy(self: Lamps)
	for _, connection in self._connections do
		connection:Disconnect()
	end
end

return table.freeze(Lamps)
