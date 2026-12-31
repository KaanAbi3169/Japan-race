--!strict
--[[
	Writes the ground of a world into the terrain (server), a few chunks per frame, nearest to the players first.
	Terrain replicates and streams like everything else in the workspace.
]]
local Ground = require("../world/ground/Ground")
local Order = require("../world/streaming/Order")
local Units = require("../shared/Units")
local Voxels = require("../world/ground/Voxels")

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
	lawn = Enum.Material.LeafyGrass, -- Grass grows blades (Decoration), which would come up through a road
	paddy = Enum.Material.Mud,
	shingle = Enum.Material.Sand,
	canopy = Enum.Material.Slate, -- not used elsewhere: every material has one colour
}
local COLORS: { [Enum.Material]: Color3 } = {
	[Enum.Material.Grass] = Color3.fromRGB(94, 112, 58),
	[Enum.Material.LeafyGrass] = Color3.fromRGB(78, 94, 52),
	[Enum.Material.Rock] = Color3.fromRGB(104, 102, 96),
	[Enum.Material.Ground] = Color3.fromRGB(98, 88, 66),
	[Enum.Material.Mud] = Color3.fromRGB(88, 82, 70),
	[Enum.Material.Slate] = Color3.fromRGB(52, 70, 40), -- crowns of a forest from afar
	[Enum.Material.Sand] = Color3.fromRGB(148, 144, 130), -- shingle of the river
}

-- Yields. `places`: where ground is needed now (m), asked again for every chunk. Returns the number of chunks and the
-- seconds of work.
function TerrainBuilder.build(ground: Ground.Ground, places: () -> { vector }): (number, number)
	assert(math.abs(Voxels.SIZE * Units.STUDS_PER_METER - RESOLUTION) < 1e-9, "voxel size")
	local terrain = workspace.Terrain
	for material, color in COLORS do
		terrain:SetMaterialColor(material, color)
	end
	-- Blades on Enum.Material.Grass only (docs: Terrain.Decoration), short enough not to hide a car
	terrain.Decoration = true
	terrain.GrassLength = 0.2
	terrain.WaterColor = Color3.fromRGB(38, 66, 66)
	terrain.WaterTransparency = 0.35
	terrain.WaterWaveSize = 0.05
	terrain.WaterReflectance = 0.6

	local pieces: { Order.Piece } = {}
	local columns, rows = Voxels.count(ground)
	for i = 0, columns - 1 do
		for j = 0, rows - 1 do
			local cx, cz = Voxels.center(ground, i, j)
			table.insert(pieces, { i = i, j = j, x = cx, z = cz })
		end
	end
	local order = Order.new(pieces)
	local warned = false
	local busy, since = 0, os.clock()
	for _ = 1, #pieces do
		-- A mistake there must not leave the world without ground.
		local known, near = pcall(places)
		if not known and not warned then
			warned = true
			warn(`[world] terrain is written in any order: {near}`)
		end
		local at = order:take(if known then near else {})
		if not at then
			break
		end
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
	return #pieces, busy + os.clock() - since
end

return table.freeze(TerrainBuilder)
