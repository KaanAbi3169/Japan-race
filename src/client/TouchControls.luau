--!strict
--[[
	On-screen controls. Left thumb: analog steering strip. Right thumb: two analog pedals close
	enough to roll from one to the other. Every pad follows the finger that started on it, even
	when it slides off, so quick movements never drop an input. The end of a touch can get lost, so
	a new finger always takes over and hiding the controls releases everything.
]]
local Input = require("./Input")
local Localization = require("@game/ReplicatedStorage/Redline/roblox/Localization")
local UserInputService = game:GetService("UserInputService")

local TouchControls = {}

local INK = Color3.fromRGB(12, 14, 18)
local PAPER = Color3.fromRGB(238, 240, 236)
local RED = Color3.fromRGB(232, 44, 48)

local function pad(parent: Instance, position: UDim2, size: UDim2, text: string): TextButton
	local button = Instance.new("TextButton")
	button.Position = position
	button.Size = size
	button.AutoButtonColor = false
	button.Selectable = false
	button.BackgroundColor3 = INK
	button.BackgroundTransparency = 0.5
	button.TextColor3 = PAPER
	button.Font = Enum.Font.BuilderSansMedium
	button.TextSize = 18
	button.Text = text
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = button
	button.Parent = parent
	return button
end

local function track(area: Frame, button: GuiButton, change: (x: number, y: number) -> (), release: () -> ())
	local finger: InputObject? = nil
	local function read(input: InputObject)
		local size, origin = button.AbsoluteSize, button.AbsolutePosition
		change(
			math.clamp((input.Position.X - origin.X) / math.max(size.X, 1), 0, 1),
			math.clamp((input.Position.Y - origin.Y) / math.max(size.Y, 1), 0, 1)
		)
	end
	local function drop()
		if finger then
			finger = nil
			button.BackgroundTransparency = 0.5
			release()
		end
	end
	button.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			finger = input
			button.BackgroundTransparency = 0.25
			read(input)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input == finger then
			read(input)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input == finger then
			drop()
		end
	end)
	-- Calls and app switches swallow the end of a touch.
	UserInputService.WindowFocusReleased:Connect(drop)
	area:GetPropertyChangedSignal("Visible"):Connect(drop)
end

function TouchControls.new(area: Frame, input: Input.Input, language: Localization.Language)
	local touch = input.touch
	local function t(key: string): string
		return Localization.text(key, language)
	end

	local strip = pad(area, UDim2.fromScale(0.01, 0.66), UDim2.fromScale(0.27, 0.32), "")
	local knob = Instance.new("Frame")
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.fromScale(0.5, 0.5)
	knob.Size = UDim2.new(0, 12, 0.7, 0)
	knob.BorderSizePixel = 0
	knob.BackgroundColor3 = RED
	knob.Parent = strip
	track(area, strip, function(x)
		touch.steer = math.clamp((x - 0.5) / 0.42, -1, 1)
		knob.Position = UDim2.fromScale(x, 0.5)
	end, function()
		touch.steer = 0
		knob.Position = UDim2.fromScale(0.5, 0.5)
	end)

	-- The upper third of a pedal is full pressure; lower down it gets lighter.
	local function pressure(y: number): number
		return math.clamp(1.25 - y, 0.25, 1)
	end
	track(area, pad(area, UDim2.fromScale(0.88, 0.5), UDim2.fromScale(0.11, 0.48), t("touch.gas")), function(_, y)
		touch.throttle = pressure(y)
	end, function()
		touch.throttle = 0
	end)
	track(area, pad(area, UDim2.fromScale(0.76, 0.6), UDim2.fromScale(0.11, 0.38), t("touch.brake")), function(_, y)
		touch.brake = pressure(y)
	end, function()
		touch.brake = 0
	end)
	track(area, pad(area, UDim2.fromScale(0.76, 0.42), UDim2.fromScale(0.11, 0.16), t("touch.handbrake")), function()
		touch.handbrake = true
	end, function()
		touch.handbrake = false
	end)

	local buttons = {
		{ "touch.menu", "Menu" },
		{ "touch.reset", "Reset" },
		{ "touch.station", "NextStation" },
		{ "touch.camera", "Camera" },
		{ "touch.panel", "Panel" },
		{ "touch.assists", "Assists" },
		{ "touch.lights", "Lights" },
	}
	for i, item in buttons do
		local button = pad(
			area,
			UDim2.fromScale(0.99 - (#buttons - i + 1) * 0.092, 0.02),
			UDim2.fromScale(0.086, 0.14),
			t(item[1])
		)
		button.Activated:Connect(function()
			input:trigger(item[2])
		end)
	end
end

return TouchControls
