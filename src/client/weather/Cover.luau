--!strict
--[[
	"Does rain reach this place?" for the few columns of falling drops. Three cheap answers, no test per drop:
	galleries from the plan of the world, roofs of buildings from a grid (they are props and cannot be hit by rays), and
	one upward ray for solid things above, asked for one column at a time.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Units = require("@game/ReplicatedStorage/Redline/shared/Units")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")

local Cover = {}
Cover.__index = Cover

local CELL = 16 -- m
local LOOK_UP = 40 -- m
-- The ray starts this far above the place, otherwise it would hit the road itself where that climbs ahead of the car.
local START = Vector3.new(0, 4 * Units.STUDS_PER_METER, 0)
local UP = Vector3.new(0, LOOK_UP * Units.STUDS_PER_METER, 0)

type Fields = {
	_shelter: Weather.Shelter,
	_roofs: { [string]: { BasePart } },
	_cellsOf: { [Instance]: { string } },
	_params: RaycastParams,
	_connections: { RBXScriptConnection },
}
export type Cover = typeof(setmetatable({} :: Fields, Cover))

local function add(self: Cover, item: Instance)
	if self._cellsOf[item] or string.sub(item.Name, 1, 5) ~= "roof_" or not item:IsA("BasePart") then
		return
	end
	local center = item.Position * Units.METERS_PER_STUD
	local reach = item.Size.Magnitude / 2 * Units.METERS_PER_STUD
	local keys: { string } = {}
	for x = (center.X - reach) // CELL, (center.X + reach) // CELL do
		for z = (center.Z - reach) // CELL, (center.Z + reach) // CELL do
			local key = `{x}:{z}`
			local list = self._roofs[key] or {}
			self._roofs[key] = list
			table.insert(list, item)
			table.insert(keys, key)
		end
	end
	self._cellsOf[item] = keys
end

local function remove(self: Cover, item: Instance)
	for _, key in self._cellsOf[item] or {} do
		local list = self._roofs[key]
		local at = table.find(list, item :: BasePart)
		if at then
			table.remove(list, at)
		end
	end
	self._cellsOf[item] = nil
end

-- ignore: what is not a roof although it is solid (cars).
function Cover.new(world: Instance, shelter: Weather.Shelter, ignore: { Instance }): Cover
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	params.RespectCanCollide = true
	local self: Cover = setmetatable(
		{ _shelter = shelter, _roofs = {}, _cellsOf = {}, _params = params, _connections = {} } :: Fields,
		Cover
	)
	-- Props stream in and out.
	self._connections = {
		world.DescendantAdded:Connect(function(item)
			add(self, item)
		end),
		world.DescendantRemoving:Connect(function(item)
			remove(self, item)
		end),
	}
	for _, item in world:GetDescendants() do
		add(self, item)
	end
	return self
end

-- Position in metres, at the height of a car.
function Cover.isCovered(self: Cover, position: vector): boolean
	if Weather.exposure(self._shelter, position) < 0.5 then
		return true
	end
	local studs = Convert.studs(position)
	for _, roof in self._roofs[`{position.x // CELL}:{position.z // CELL}`] or {} do
		-- Straight up to the plane of the roof, then inside its outline?
		local frame, size = roof.CFrame, roof.Size
		local up = frame.UpVector
		if math.abs(up.Y) > 0.2 and roof.Parent then
			local rise = (frame.Position - studs):Dot(up) / up.Y
			local at = frame:PointToObjectSpace(studs + Vector3.new(0, rise, 0))
			if rise > 0 and math.abs(at.X) <= size.X / 2 and math.abs(at.Z) <= size.Z / 2 then
				return true
			end
		end
	end
	return workspace:Raycast(studs + START, UP, self._params) ~= nil
end

function Cover.destroy(self: Cover)
	for _, connection in self._connections do
		connection:Disconnect()
	end
end

return table.freeze(Cover)
