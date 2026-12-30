--!strict
-- Name above the car of an opponent of the server.
local Localization = require("@game/ReplicatedStorage/Redline/roblox/Localization")

local NameTag = {}

local ATTRIBUTE = "DriverName" -- localisation key, see src/server/Opponents.luau
local HEIGHT, REACH = 6, 260 -- studs above the middle of the car, studs from the camera

-- Goes with the car. Does nothing for cars of players.
function NameTag.add(model: Instance, root: BasePart, language: Localization.Language)
	local key = model:GetAttribute(ATTRIBUTE)
	if type(key) ~= "string" then
		return
	end
	local tag = Instance.new("BillboardGui")
	tag.Name = "NameTag"
	tag.Size = UDim2.fromOffset(140, 22)
	tag.StudsOffsetWorldSpace = Vector3.new(0, HEIGHT, 0)
	tag.MaxDistance = REACH
	tag.AlwaysOnTop = false
	tag.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.BuilderSansMedium
	label.TextSize = 16
	label.TextColor3 = Color3.fromRGB(240, 238, 230)
	label.TextStrokeTransparency = 0.5
	label.Text = Localization.text(key, language)
	label.Parent = tag
	tag.Parent = root
end

return table.freeze(NameTag)
