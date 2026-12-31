--!strict
--[[
	What the police say to this driver: one calm notice in the upper middle of the screen, below the line of the race and
	the toasts, clear of steering, pedals, map and buttons. A request to stop stays until the next message, everything else fades by itself.
]]
local MenuRows = require("./MenuRows")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")

type Fields = { _label: TextLabel, _until: number }

local PoliceNotice = {}
PoliceNotice.__index = PoliceNotice
export type PoliceNotice = typeof(setmetatable({} :: Fields, PoliceNotice))

local SHOWN = 6 -- s
local LONGEST = 45 -- s, longer than anybody is given to stop
local KEY, REASON = "^police%.[%w_%.]+$", "^[%l_]+$"

function PoliceNotice.new(parent: Instance, remote: RemoteEvent, text: (string) -> string): PoliceNotice
	local label = Instance.new("TextLabel")
	label.Name = "PoliceNotice"
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 0.34, 0)
	label.Size = UDim2.fromOffset(400, 34)
	label.BackgroundColor3 = Color3.fromRGB(12, 14, 18)
	label.BackgroundTransparency = 0.25
	label.BorderSizePixel = 0
	label.FontFace = Font.fromEnum(Enum.Font.BuilderSansMedium)
	label.TextSize = 20
	label.TextColor3 = Color3.fromRGB(238, 240, 236)
	label.TextWrapped = true
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.Visible = false
	label.Text = ""
	label.Parent = parent
	local self = setmetatable({ _label = label, _until = 0 } :: Fields, PoliceNotice)
	remote.OnClientEvent:Connect(function(message: Protocol.PoliceMessage)
		if not string.match(message.key, KEY) then
			return
		end
		local fine = message.fine
		local said = if fine then `{text(message.key)}: {MenuRows.yen(fine)}` else text(message.key)
		local reason = message.reason
		if reason and string.match(reason, REASON) then
			said ..= `\n{text(`police.reason.{reason}`)}`
		end
		label.Text = said
		label.Visible = true
		self._until = os.clock() + (if message.stays then LONGEST else SHOWN)
	end)
	return self
end

function PoliceNotice.update(self: PoliceNotice)
	if self._label.Visible and os.clock() >= self._until then
		self._label.Visible = false
	end
end

return table.freeze(PoliceNotice)
