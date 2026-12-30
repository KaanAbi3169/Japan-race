--!strict
--[[
	How a part tells the simulation what it is made of.
	Attribute "Surface" (SurfaceId) wins over the material table; "WaterDepth" is mm of water;
	"SmoothId"/"SmoothHint" name the analytic surface the part approximates; "DamageMaterial"
	is the obstacle class of the damage model.
]]
local DamageTypes = require("../damage/Types")
local PhysicsTypes = require("../physics/Types")
local Surfaces = require("../physics/Surfaces")

local SurfaceTags = {}

SurfaceTags.SURFACE = "Surface"
SurfaceTags.WATER = "WaterDepth"
SurfaceTags.SMOOTH_ID = "SmoothId"
SurfaceTags.SMOOTH_HINT = "SmoothHint"
SurfaceTags.DAMAGE = "DamageMaterial"

local BY_MATERIAL: { [Enum.Material]: PhysicsTypes.SurfaceId } = {
	[Enum.Material.Asphalt] = "asphalt",
	[Enum.Material.Basalt] = "gravel",
	[Enum.Material.Concrete] = "concrete",
	[Enum.Material.Pavement] = "concrete",
	[Enum.Material.Cobblestone] = "concrete",
	[Enum.Material.Brick] = "concrete",
	[Enum.Material.DiamondPlate] = "concrete",
	[Enum.Material.Metal] = "concrete",
	[Enum.Material.Pebble] = "gravel",
	[Enum.Material.Ground] = "gravel",
	[Enum.Material.Sand] = "gravel",
	[Enum.Material.Mud] = "gravel",
	[Enum.Material.Rock] = "gravel",
	[Enum.Material.Slate] = "gravel", -- floor of the deep forest, see TerrainBuilder
	[Enum.Material.Grass] = "grass",
	[Enum.Material.LeafyGrass] = "grass",
	[Enum.Material.Snow] = "snow",
	[Enum.Material.Ice] = "ice",
	[Enum.Material.Glacier] = "ice",
}

export type Info = {
	surface: PhysicsTypes.SurfaceId,
	water: number,
	smoothId: string?,
	smoothHint: number,
	moving: boolean,
}

function SurfaceTags.fromMaterial(material: Enum.Material): PhysicsTypes.SurfaceId
	return BY_MATERIAL[material] or "asphalt"
end

function SurfaceTags.read(part: BasePart): Info
	local surface = part:GetAttribute(SurfaceTags.SURFACE)
	local water = part:GetAttribute(SurfaceTags.WATER)
	local smoothId = part:GetAttribute(SurfaceTags.SMOOTH_ID)
	local hint = part:GetAttribute(SurfaceTags.SMOOTH_HINT)
	return {
		surface = if type(surface) == "string" and (Surfaces :: any)[surface]
			then surface :: any
			else SurfaceTags.fromMaterial(part.Material),
		water = if type(water) == "number" then water else 0,
		smoothId = if type(smoothId) == "string" then smoothId else nil,
		smoothHint = if type(hint) == "number" then hint else 0,
		moving = not part.Anchored,
	}
end

function SurfaceTags.damageMaterial(part: BasePart): DamageTypes.Material
	local value = part:GetAttribute(SurfaceTags.DAMAGE)
	if type(value) == "string" then
		return value :: any
	end
	return if part.Anchored then "wall" else "prop"
end

return table.freeze(SurfaceTags)
