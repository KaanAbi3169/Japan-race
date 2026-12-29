--!strict
--[[
	Counts the ground that has arrived around a car the server has put somewhere and reports it; the server holds the car
	until that is enough (world/streaming/Release). Knows whether the driver has to be told that he waits.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Players = game:GetService("Players")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local Release = require("@game/ReplicatedStorage/Redline/world/streaming/Release")
local World = require("@game/ReplicatedStorage/Redline/world/World")

type Fields = {
	missing: boolean, -- the car stands because ground is missing here
	_world: World.World,
	_cast: Release.Cast,
	_report: (number: number, floor: number, terrain: number) -> (),
	_number: number?, -- placement that waits
	_frame: Release.Frame,
	_total: number, -- terrain there has to be
	_nextCheck: number,
	_told: Release.Count?,
}

local GroundWatch = {}
GroundWatch.__index = GroundWatch
export type GroundWatch = typeof(setmetatable({} :: Fields, GroundWatch))

function GroundWatch.new(
	world: World.World,
	report: (number: number, floor: number, terrain: number) -> ()
): GroundWatch
	local solid, ground = RaycastParams.new(), RaycastParams.new()
	solid.FilterType, ground.FilterType = Enum.RaycastFilterType.Include, Enum.RaycastFilterType.Include
	solid.FilterDescendantsInstances = { workspace:WaitForChild(Protocol.WORLD_FOLDER), workspace.Terrain }
	solid.RespectCanCollide = true
	ground.FilterDescendantsInstances = { workspace.Terrain }
	return setmetatable(
		{
			missing = false,
			_world = world,
			_cast = function(origin: vector, direction: vector, terrain: boolean): boolean
				local params = if terrain then ground else solid
				return workspace:Raycast(Convert.studs(origin), Convert.studs(direction), params) ~= nil
			end,
			_report = report,
			_number = nil,
			_frame = { position = vector.zero, right = vector.zero, up = vector.zero, back = vector.zero },
			_total = 0,
			_nextCheck = 0,
			_told = nil,
		} :: Fields,
		GroundWatch
	)
end

-- The server moved the car. Without a number it has just released it.
function GroundWatch.placed(self: GroundWatch, number: unknown, frame: CFrame)
	self._number = if type(number) == "number" then number else nil
	self._told, self._nextCheck, self.missing = nil, 0, false
	local position = Convert.meters(frame.Position)
	self._frame = {
		position = position,
		right = Convert.toVector(frame.RightVector),
		up = Convert.toVector(frame.UpVector),
		back = Convert.toVector(-frame.LookVector),
	}
	self._total = if self._world.network then #Release.around(position, self._world.low, self._world.high) else 0
end

function GroundWatch.update(self: GroundWatch, spec: PhysicsTypes.VehicleSpec, now: number)
	local number, world = self._number, self._world
	if not number or now < self._nextCheck then
		return
	end
	self._nextCheck = now + Release.INTERVAL
	local count = Release.count(self._cast, spec, self._frame, world.low, world.high, world.network ~= nil)
	if Players.LocalPlayer.GameplayPaused then
		count.terrain = 0 -- the engine says that this region has not arrived
	end
	self.missing = count.floor == 0 or count.terrain < self._total
	local told = self._told
	if not told or told.floor ~= count.floor or told.terrain ~= count.terrain then
		self._told = count
		self._report(number, count.floor, count.terrain)
	end
end

return table.freeze(GroundWatch)
