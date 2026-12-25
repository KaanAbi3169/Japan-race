--!strict
--[[
	Input Action System front end: creates the InputContexts from the binding tables, merges them
	with the touch controls and hands device-independent values to InputLogic.
]]
local Bindings = require("./Bindings")
local InputLogic = require("@game/ReplicatedStorage/Redline/roblox/InputLogic")
local UserInputService = game:GetService("UserInputService")

local Input = {}
Input.__index = Input

export type Device = "touch" | "keyboard" | "gamepad"
export type Touch = { throttle: number, brake: number, steer: number, handbrake: boolean }

type Fields = {
	touch: Touch,
	device: Device, -- what the player used last
	raw: InputLogic.Raw,
	_driving: InputContext,
	_actions: { [string]: InputAction },
	_listeners: { [string]: { () -> () } },
}
export type Input = typeof(setmetatable({} :: Fields, Input))

local ACTION_TYPES = {
	button = Enum.InputActionType.Bool,
	pedal = Enum.InputActionType.Direction1D,
	steer = Enum.InputActionType.Direction2D,
}

local function preferred(): Device
	local input = UserInputService.PreferredInput
	return if input == Enum.PreferredInput.Touch
		then "touch"
		elseif input == Enum.PreferredInput.Gamepad then "gamepad"
		else "keyboard"
end

local function fill(self: Input, context: InputContext, bindings: { [string]: Bindings.Action })
	for name, definition in bindings do
		local action = Instance.new("InputAction")
		action.Name = name
		action.Type = ACTION_TYPES[definition.kind]
		for _, item in definition.bindings do
			local binding = Instance.new("InputBinding")
			if item.key then
				binding.KeyCode = item.key
			end
			if item.left and item.right then
				binding.Left = item.left
				binding.Right = item.right
			end
			binding.Parent = action
		end
		if definition.kind == "button" then
			action.Pressed:Connect(function()
				self:trigger(name)
			end)
		end
		action.Parent = context
		self._actions[name] = action
	end
end

function Input.new(bindings: { [string]: Bindings.Action }?): Input
	local driving = Instance.new("InputContext")
	driving.Name = "RedlineDriving"
	driving.Priority = 3000
	driving.Sink = true
	local menu = Instance.new("InputContext")
	menu.Name = "RedlineMenu"
	menu.Priority = 3001
	local self = setmetatable(
		{
			touch = { throttle = 0, brake = 0, steer = 0, handbrake = false },
			device = preferred(),
			raw = {
				throttle = 0,
				brake = 0,
				steer = 0,
				digitalPedals = true,
				digitalSteer = true,
				handbrake = false,
				clutch = false,
			},
			_driving = driving,
			_actions = {},
			_listeners = {},
		} :: Fields,
		Input
	)
	fill(self, driving, bindings or Bindings.DEFAULT)
	fill(self, menu, Bindings.MENU)
	driving.Parent = game:GetService("ReplicatedStorage")
	menu.Parent = game:GetService("ReplicatedStorage")
	-- PreferredInput stays on a paired gamepad or keyboard although the player uses the screen, so
	-- the last real touch or key decides. Stick movement does not count: sticks drift.
	UserInputService.TouchStarted:Connect(function()
		self.device = "touch"
	end)
	UserInputService.InputBegan:Connect(function(item)
		if item.UserInputType == Enum.UserInputType.Keyboard then
			self.device = "keyboard"
		elseif string.sub(item.UserInputType.Name, 1, 7) == "Gamepad" then
			self.device = "gamepad"
		end
	end)
	return self
end

function Input.onPressed(self: Input, name: string, listener: () -> ())
	local list = self._listeners[name] or {}
	self._listeners[name] = list
	table.insert(list, listener)
end

-- Off while a menu is open: buttons of the pad then belong to the menu, and the car gets no input.
function Input.setDriving(self: Input, on: boolean)
	self._driving.Enabled = on
end

-- Also called by on-screen buttons.
function Input.trigger(self: Input, name: string)
	for _, listener in self._listeners[name] or {} do
		listener()
	end
end

function Input.isDown(self: Input, name: string): boolean
	local action = self._actions[name]
	return action ~= nil and action:GetState() == true
end

function Input.isTouch(self: Input): boolean
	return self.device == "touch"
end

function Input._pedal(self: Input, name: string, deadzone: number): number
	local action = self._actions[name]
	local value = if action then action:GetState() else 0
	return if type(value) == "number" then math.max(0, InputLogic.axis(value, deadzone, 1)) else 0
end

-- Reads all devices into `self.raw`. Call once per physics step.
function Input.sample(self: Input): InputLogic.Raw
	local raw, touch = self.raw, self.touch
	if not self._driving.Enabled then
		raw.throttle, raw.brake, raw.steer = 0, 0, 0
		raw.handbrake, raw.clutch = false, false
		return raw
	end
	if self:isTouch() then
		raw.throttle, raw.brake = touch.throttle, touch.brake
		raw.steer = InputLogic.axis(touch.steer, 0.03, Bindings.TOUCH_STEER_EXPONENT)
		raw.handbrake, raw.clutch = touch.handbrake, false
		raw.digitalPedals, raw.digitalSteer = false, false
		return raw
	end
	local keyboard = self.device == "keyboard"
	local deadzone = if keyboard then 0 else Bindings.TRIGGER_DEADZONE
	raw.throttle = self:_pedal("Throttle", deadzone)
	raw.brake = self:_pedal("Brake", deadzone)
	local steer = self._actions.Steer
	local stick: any = if steer then steer:GetState() else nil
	local x = if typeof(stick) == "Vector2" then stick.X else 0
	raw.steer = if keyboard then x else InputLogic.axis(x, Bindings.STICK_DEADZONE, Bindings.STICK_EXPONENT)
	raw.handbrake = self:isDown("Handbrake")
	raw.clutch = self:isDown("Clutch")
	raw.digitalPedals = keyboard
	raw.digitalSteer = keyboard
	return raw
end

return Input
