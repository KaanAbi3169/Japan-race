--!strict
--[[
	Key bindings as data. A rebinding menu only has to produce another table of this shape and
	pass it to Input.new; nothing else knows key codes.
]]
local Bindings = {}

export type Binding = {
	key: Enum.KeyCode?,
	left: Enum.KeyCode?, -- composite pair for steering
	right: Enum.KeyCode?,
}
export type Action = { kind: "button" | "pedal" | "steer", bindings: { Binding } }

local K = Enum.KeyCode

local function keys(kind: "button" | "pedal", ...: Enum.KeyCode): Action
	local bindings: { Binding } = {}
	for _, key in { ... } do
		table.insert(bindings, { key = key })
	end
	return { kind = kind, bindings = bindings }
end

Bindings.DEFAULT = {
	Throttle = keys("pedal", K.W, K.Up, K.ButtonR2),
	Brake = keys("pedal", K.S, K.Down, K.ButtonL2),
	Steer = {
		kind = "steer",
		bindings = { { left = K.A, right = K.D }, { left = K.Left, right = K.Right }, { key = K.Thumbstick1 } },
	},
	Handbrake = keys("button", K.Space, K.ButtonA),
	Clutch = keys("button", K.LeftShift, K.ButtonX),
	ShiftUp = keys("button", K.E, K.ButtonR1),
	ShiftDown = keys("button", K.Q, K.ButtonL1),
	Camera = keys("button", K.C, K.ButtonY),
	LookBack = keys("button", K.V, K.ButtonR3),
	Reset = keys("button", K.R, K.DPadDown),
	NextStation = keys("button", K.N, K.DPadRight),
	PreviousStation = keys("button", K.B, K.DPadLeft),
	Lights = keys("button", K.L, K.DPadUp),
	Gearbox = keys("button", K.M),
	Assists = keys("button", K.T),
} :: { [string]: Action }

-- Works everywhere, also while the menu is open and the driving controls are off
Bindings.MENU = {
	Menu = keys("button", K.G, K.ButtonSelect),
} :: { [string]: Action }

-- Analog response of sticks and triggers
Bindings.STICK_DEADZONE = 0.1
Bindings.STICK_EXPONENT = 1.6
Bindings.TRIGGER_DEADZONE = 0.04
Bindings.TOUCH_STEER_EXPONENT = 1.4

return Bindings
