--!strict
-- The one table that decides how the mesh materials of the contract look in the engine.
local Materials = {}

export type Look = {
	color: Color3,
	material: Enum.Material,
	reflectance: number?,
	transparency: number?,
	shadow: boolean?,
}

local rgb = Color3.fromRGB

Materials.LOOKS = {
	paint = { color = rgb(158, 22, 34), material = Enum.Material.SmoothPlastic, reflectance = 0.12 },
	glass = { color = rgb(24, 30, 34), material = Enum.Material.Glass, transparency = 0.45, shadow = false },
	black_trim = { color = rgb(20, 20, 22), material = Enum.Material.SmoothPlastic },
	chrome = { color = rgb(210, 214, 220), material = Enum.Material.Metal, reflectance = 0.35 },
	rubber = { color = rgb(24, 24, 25), material = Enum.Material.Rubber },
	rim = { color = rgb(148, 142, 128), material = Enum.Material.Metal, reflectance = 0.08 },
	brake_disc = { color = rgb(122, 124, 128), material = Enum.Material.Metal },
	caliper = { color = rgb(206, 148, 28), material = Enum.Material.SmoothPlastic },
	light_front = { color = rgb(226, 232, 238), material = Enum.Material.Glass, reflectance = 0.1 },
	light_rear = { color = rgb(120, 12, 14), material = Enum.Material.Glass },
	light_indicator = { color = rgb(206, 112, 20), material = Enum.Material.Glass },
	interior_dark = { color = rgb(32, 32, 35), material = Enum.Material.SmoothPlastic },
	interior_accent = { color = rgb(120, 26, 30), material = Enum.Material.SmoothPlastic },
	seat_fabric = { color = rgb(46, 47, 52), material = Enum.Material.Fabric },
	metal_dark = { color = rgb(62, 63, 66), material = Enum.Material.Metal },
	plate = { color = rgb(236, 236, 228), material = Enum.Material.SmoothPlastic },
} :: { [string]: Look }

Materials.LIT = {
	light_front = { color = rgb(255, 246, 224), material = Enum.Material.Neon },
	light_rear = { color = rgb(150, 20, 18), material = Enum.Material.Neon }, -- tail light
	brake = { color = rgb(255, 42, 30), material = Enum.Material.Neon },
} :: { [string]: Look }

local MISSING: Look = { color = rgb(255, 0, 255), material = Enum.Material.SmoothPlastic }

function Materials.apply(part: BasePart, name: string, override: Look?)
	local look = override or Materials.LOOKS[name] or MISSING
	part.Color = look.color
	part.Material = look.material
	part.Reflectance = look.reflectance or 0
	part.Transparency = look.transparency or 0
	part.CastShadow = look.shadow ~= false
end

return table.freeze(Materials)
