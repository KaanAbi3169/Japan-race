--!strict
--[[
	Turns the primitives of a world into parts (server). Drivable surfaces and barriers go into
	persistent models: raycast wheels must never outrun streaming. Markings, props and trunks stream.
]]
local CollectionService = game:GetService("CollectionService")
local Convert = require("./Convert")
local Localization = require("./Localization")
local Primitives = require("../world/Primitives")
local Protocol = require("../network/Protocol")
local SurfaceTags = require("./SurfaceTags")
local SignalParts = require("../world/traffic/SignalParts")
local Species = require("../world/vegetation/Species")
local Town = require("../world/buildings/Town")

local WorldBuilder = {}

local AREA = 500 -- m

type Style = { color: Color3, material: Enum.Material, transparency: number?, reflectance: number?, damage: string? }

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local STYLES: { [string]: Style } = {
	grass = { color = rgb(78, 96, 58), material = Enum.Material.Grass, damage = "ground" },
	asphalt = { color = rgb(66, 67, 70), material = Enum.Material.Asphalt, damage = "ground" },
	asphalt_new = { color = rgb(48, 49, 53), material = Enum.Material.Asphalt, damage = "ground" },
	asphalt_worn = { color = rgb(88, 86, 82), material = Enum.Material.Asphalt, damage = "ground" },
	asphalt_wet = { color = rgb(36, 40, 46), material = Enum.Material.Asphalt, reflectance = 0.25, damage = "ground" },
	concrete = { color = rgb(142, 140, 134), material = Enum.Material.Concrete, damage = "ground" },
	gravel = { color = rgb(132, 120, 100), material = Enum.Material.Pebble, damage = "ground" },
	snow = { color = rgb(232, 238, 244), material = Enum.Material.Snow, damage = "ground" },
	ice = { color = rgb(182, 214, 228), material = Enum.Material.Ice, reflectance = 0.1, damage = "ground" },
	ramp = { color = rgb(196, 150, 40), material = Enum.Material.DiamondPlate, damage = "ground" },
	kerb_red = { color = rgb(176, 42, 36), material = Enum.Material.Concrete, damage = "kerb" },
	kerb_white = { color = rgb(226, 224, 216), material = Enum.Material.Concrete, damage = "kerb" },
	embankment = { color = rgb(104, 100, 90), material = Enum.Material.Concrete, damage = "ground" },
	line_white = { color = rgb(232, 230, 222), material = Enum.Material.SmoothPlastic },
	line_yellow = { color = rgb(236, 184, 46), material = Enum.Material.SmoothPlastic },
	rail = { color = rgb(168, 172, 176), material = Enum.Material.Metal, damage = "guardrail" },
	rail_post = { color = rgb(120, 124, 128), material = Enum.Material.Metal, damage = "guardrail" },
	barrier_collider = {
		color = rgb(255, 0, 255),
		material = Enum.Material.SmoothPlastic,
		transparency = 1,
		damage = "guardrail",
	},
	sidewalk = { color = rgb(150, 147, 140), material = Enum.Material.Pavement, damage = "kerb" },
	verge = { color = rgb(86, 100, 58), material = Enum.Material.Grass, damage = "ground" },
	ballast = { color = rgb(104, 96, 86), material = Enum.Material.Pebble, damage = "ground" },
	tunnel = { color = rgb(8, 8, 9), material = Enum.Material.SmoothPlastic, damage = "wall" },
	concrete_wall = { color = rgb(128, 127, 122), material = Enum.Material.Concrete, damage = "wall" },
	crash_wall = { color = rgb(210, 196, 60), material = Enum.Material.Concrete, damage = "wall" },
	crash_pole = { color = rgb(210, 70, 40), material = Enum.Material.Metal, damage = "pole" },
	delineator = { color = rgb(236, 98, 28), material = Enum.Material.SmoothPlastic },
	sign = { color = rgb(22, 34, 58), material = Enum.Material.SmoothPlastic },
	pole = { color = rgb(120, 124, 128), material = Enum.Material.Metal },
	mast = { color = rgb(96, 100, 106), material = Enum.Material.Metal },
	lamp = { color = rgb(255, 238, 206), material = Enum.Material.Neon },
}
local function add(styles: { [string]: any })
	for name, style in styles do
		if STYLES[name] then
			continue -- shared with the roads: street lamps
		end
		local color = style.color
		STYLES[name] = {
			color = rgb(color[1], color[2], color[3]),
			material = (Enum.Material :: any)[style.material],
			transparency = style.transparency,
			reflectance = style.reflectance,
			damage = style.damage,
		}
	end
end
add(Town.STYLES)
add(SignalParts.STYLES)
add(Species.STYLES)
local UNKNOWN: Style = { color = rgb(255, 0, 255), material = Enum.Material.SmoothPlastic }

-- Dark letters on light signs
local function textColor(background: Color3): Color3
	local light = 0.3 * background.R + 0.59 * background.G + 0.11 * background.B
	return if light > 0.55 then rgb(24, 26, 32) else rgb(240, 242, 246)
end

local function addText(part: BasePart, text: string, oneSided: boolean?)
	local faces = if oneSided then { Enum.NormalId.Front } else { Enum.NormalId.Front, Enum.NormalId.Back }
	for _, face in faces do
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 40
		gui.LightInfluence = 0.4
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextColor3 = textColor(part.Color)
		label.Font = Enum.Font.Michroma
		label.TextScaled = true
		label.Text = Localization.text(text, "en")
		label:SetAttribute(Localization.KEY_ATTRIBUTE, text)
		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0.18, 0)
		padding.PaddingBottom = UDim.new(0.18, 0)
		padding.PaddingLeft = UDim.new(0.06, 0)
		padding.PaddingRight = UDim.new(0.06, 0)
		padding.Parent = label
		label.Parent = gui
		CollectionService:AddTag(label, Localization.TAG)
		gui.Parent = part
	end
end

function WorldBuilder.createPart(p: Primitives.Primitive): BasePart
	local style = STYLES[p.style] or UNKNOWN
	local part: BasePart
	if p.shape == "wedge" then
		part = Instance.new("WedgePart")
	else
		local plain = Instance.new("Part")
		if p.shape == "cylinder" then
			plain.Shape = Enum.PartType.Cylinder
		end
		part = plain
	end
	local solid = p.group == "surface" or p.group == "barrier"
	part.Name = p.style
	part.Anchored = true
	part.Size = Convert.studs(p.size)
	part.CFrame = Convert.frame(p.position, p.right, p.up, p.back)
	part.Color = style.color
	part.Material = style.material
	part.Transparency = style.transparency or 0
	part.Reflectance = style.reflectance or 0
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = solid
	part.CanQuery = solid
	part.CanTouch = false
	part.CastShadow = p.group ~= "marking" and p.group ~= "surface" and style.transparency ~= 1
	if p.surface then
		part:SetAttribute(SurfaceTags.SURFACE, p.surface)
	end
	if p.water then
		part:SetAttribute(SurfaceTags.WATER, p.water)
	end
	if p.smooth then
		part:SetAttribute(SurfaceTags.SMOOTH_ID, p.smooth.id)
		part:SetAttribute(SurfaceTags.SMOOTH_HINT, p.smooth.hint)
	end
	if solid and style.damage then
		part:SetAttribute(SurfaceTags.DAMAGE, style.damage)
	end
	if p.text then
		addText(part, p.text, p.oneSided)
	end
	if p.style == "lamp" then
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Bottom
		light.Angle = 120
		light.Range = 60
		light.Brightness = 3
		light.Color = style.color
		light.Shadows = false
		light.Parent = part
	end
	return part
end

-- Yields between batches so that a server start is not one long frame.
function WorldBuilder.build(primitives: { Primitives.Primitive }, parent: Instance): Instance
	local folder = Instance.new("Folder")
	folder.Name = Protocol.WORLD_FOLDER
	local solid = Instance.new("Folder")
	solid.Name = "Solid"
	solid.Parent = folder
	-- One model per area. All are persistent; if a phone runs out of memory, distant areas can be
	-- switched to another streaming mode one by one.
	local areas: { [string]: Model } = {}
	local function areaOf(position: vector): Model
		local name = `Area_{math.floor(position.x / AREA)}_{math.floor(position.z / AREA)}`
		local area = areas[name]
		if not area then
			area = Instance.new("Model")
			area.Name = name
			area.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
			area.Parent = solid
			areas[name] = area
		end
		return area
	end
	local detail = Instance.new("Folder")
	detail.Name = "Detail"
	detail.Parent = folder
	local solidCount = 0
	for i, p in primitives do
		local isSolid = (p.group == "surface" or p.group == "barrier") and not p.streams
		solidCount += if isSolid then 1 else 0
		WorldBuilder.createPart(p).Parent = if isSolid then areaOf(p.position) else detail
		if i % 500 == 0 then
			task.wait()
		end
	end
	-- Lets clients check that every persistent part has arrived before the car is released.
	folder:SetAttribute("SolidCount", solidCount)
	folder.Parent = parent
	return folder
end

return table.freeze(WorldBuilder)
