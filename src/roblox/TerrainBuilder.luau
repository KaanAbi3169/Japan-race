--!strict
--[[
	Writes the ground of a world into the terrain (server), a few chunks per frame, nearest to a place first.
	Terrain replicates and streams like everything else in the workspace.
]]
local Ground = require("../world/ground/Ground")
local Units = require("../shared/Units")
local Voxels = require("../world/ground/Voxels")

type Place = { i: number, j: number, distance: number }

local TerrainBuilder = {}

local RESOLUTION = 4 -- studs, the only one Roblox supports
local BUDGET = 0.006 -- s of work per frame

local PALETTE: Voxels.Palette<Enum.Material> = {
	air = Enum.Material.Air,
	grass = Enum.Material.Grass,
	forest = Enum.Material.LeafyGrass,
	rock = Enum.Material.Rock,
	earth = Enum.Material.Ground,
	bed = Enum.Material.Mud,
}
local COLORS: { [Enum.Material]: Color3 } = {
	[Enum.Material.Grass] = Color3.fromRGB(86, 100, 58),
	[Enum.Material.LeafyGrass] = Color3.fromRGB(62, 82, 48),
	[Enum.Material.Rock] = Color3.fromRGB(104, 102, 96),
	[Enum.Material.Ground] = Color3.fromRGB(98, 88, 66),
	[Enum.Material.Mud] = Color3.fromRGB(88, 82, 70),
}

-- Yields. Returns the number of chunks and the seconds of work.
function TerrainBuilder.build(ground: Ground.Ground, x: number, z: number): (number, number)
	assert(math.abs(Voxels.SIZE * Units.STUDS_PER_METER - RESOLUTION) < 1e-9, "voxel size")
	local terrain = workspace.Terrain
	for material, color in COLORS do
		terrain:SetMaterialColor(material, color)
	end
	terrain.WaterColor = Color3.fromRGB(38, 66, 66)
	terrain.WaterTransparency = 0.35
	terrain.WaterWaveSize = 0.05
	terrain.WaterReflectance = 0.6

	local order: { Place } = {}
	local columns, rows = Voxels.count(ground)
	for i = 0, columns - 1 do
		for j = 0, rows - 1 do
			local cx, cz = Voxels.center(ground, i, j)
			table.insert(order, { i = i, j = j, distance = (cx - x) ^ 2 + (cz - z) ^ 2 })
		end
	end
	table.sort(order, function(a: Place, b: Place): boolean
		return a.distance < b.distance
	end)
	local busy, since = 0, os.clock()
	for _, at in order do
		local chunk = Voxels.chunk(ground, at.i, at.j, PALETTE)
		local low = Vector3.new(chunk.x, chunk.y, chunk.z) * RESOLUTION
		local size = Vector3.new(Voxels.CHUNK, chunk.ny, Voxels.CHUNK) * RESOLUTION
		local channels: { [string]: any } = { SolidMaterial = chunk.material, SolidOccupancy = chunk.solid }
		if chunk.liquid then
			channels.LiquidOccupancy = chunk.liquid
		end
		terrain:WriteVoxelChannels(Region3.new(low, low + size), RESOLUTION, channels)
		local spent = os.clock() - since
		if spent > BUDGET then
			busy += spent
			task.wait()
			since = os.clock()
		end
	end
	return #order, busy + os.clock() - since
end

return table.freeze(TerrainBuilder)
