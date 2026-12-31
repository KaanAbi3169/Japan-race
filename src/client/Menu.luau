--!strict
--[[
	Full-screen menu over the game: one row of tabs, one list. Rows are built anew when their content changes.
	Works with finger, mouse and gamepad; the car rolls on without input while the menu is open.
]]
local GuiService = game:GetService("GuiService")
local Localization = require("@game/ReplicatedStorage/Redline/roblox/Localization")
local MenuRows = require("./MenuRows")

local Menu = {}
Menu.__index = Menu

local HEIGHT = 430 -- offset units at which the design is drawn 1:1
local ROW_HEIGHT, TALL_ROW, ROW_GAP = 72, 92, 6 -- tall: the dealer's descriptions need three lines
local CONFIRM_TIME = 3 -- s

local rgb = Color3.fromRGB
local INK, PANEL = rgb(12, 14, 18), rgb(28, 31, 38)
local PAPER, DIM = rgb(238, 240, 236), rgb(176, 182, 190)
local OFF, RED = rgb(58, 62, 70), rgb(232, 44, 48)

local HEADLINE = Font.fromEnum(Enum.Font.Michroma)
local TEXT = Font.fromEnum(Enum.Font.BuilderSansMedium)

type Send = (remote: "garage" | "race" | "route", arguments: { string }) -> ()
type Fields = {
	open: boolean,
	state: MenuRows.State,
	_gui: ScreenGui,
	_scale: UIScale,
	_content: Frame,
	_money: TextLabel,
	_status: TextLabel,
	_list: ScrollingFrame,
	_tabs: { [string]: TextButton },
	_tab: MenuRows.Tab,
	_language: Localization.Language,
	_send: Send,
	_onToggle: (open: boolean) -> (),
}
export type Menu = typeof(setmetatable({} :: Fields, Menu))

local function label(
	parent: Instance,
	position: UDim2,
	size: UDim2,
	text: string,
	height: number,
	color: Color3
): TextLabel
	local item = Instance.new("TextLabel")
	item.Position = position
	item.Size = size
	item.BackgroundTransparency = 1
	item.FontFace = TEXT
	item.TextSize = height
	item.TextColor3 = color
	item.TextXAlignment = Enum.TextXAlignment.Left
	item.TextWrapped = true
	item.Text = text
	item.Parent = parent
	return item
end

local function button(parent: Instance, position: UDim2, size: UDim2, text: string, color: Color3): TextButton
	local item = Instance.new("TextButton")
	item.Position = position
	item.Size = size
	item.BorderSizePixel = 0
	item.BackgroundColor3 = color
	item.FontFace = TEXT
	item.TextSize = 18
	item.TextColor3 = PAPER
	item.TextWrapped = true
	item.Text = text
	item.Parent = parent
	return item
end

local function text(self: Menu): (key: string) -> string
	return function(key)
		return Localization.text(key, self._language)
	end
end

function Menu.new(
	parent: Instance,
	language: Localization.Language,
	state: MenuRows.State,
	send: Send,
	onToggle: (open: boolean) -> ()
): Menu
	local gui = Instance.new("ScreenGui")
	gui.Name = "RedlineMenu"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	gui.Enabled = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	-- Active: touches must not reach the controls below.
	local back = Instance.new("TextButton")
	back.Name = "Back"
	back.Size = UDim2.fromScale(1, 1)
	back.AutoButtonColor = false
	back.Selectable = false
	back.BorderSizePixel = 0
	back.BackgroundColor3 = INK
	back.BackgroundTransparency = 0.06
	back.Text = ""
	back.Parent = gui
	local content = Instance.new("Frame")
	content.Size = UDim2.fromScale(1, 1)
	content.BackgroundTransparency = 1
	content.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = content

	local list = Instance.new("ScrollingFrame")
	list.Name = "List"
	list.Position = UDim2.fromOffset(16, 104)
	list.Size = UDim2.new(1, -32, 1, -112)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 6
	list.ScrollBarImageColor3 = DIM
	list.Selectable = false
	list.Parent = content

	local self = setmetatable(
		{
			open = false,
			state = state,
			_gui = gui,
			_scale = scale,
			_content = content,
			_money = label(content, UDim2.new(1, -320, 0, 8), UDim2.fromOffset(240, 40), "", 20, PAPER),
			_status = label(content, UDim2.fromOffset(20, 66), UDim2.new(1, -40, 0, 32), "", 18, DIM),
			_list = list,
			_tabs = {} :: { [string]: TextButton },
			_tab = "races" :: MenuRows.Tab,
			_language = language,
			_send = send,
			_onToggle = onToggle,
		} :: Fields,
		Menu
	)
	self._money.FontFace = HEADLINE
	self._money.TextXAlignment = Enum.TextXAlignment.Right
	local tabs: { MenuRows.Tab } = {}
	for _, tab in MenuRows.TABS do
		if tab ~= "map" or state.places then
			table.insert(tabs, tab)
		end
	end
	local t = text(self)
	local close = button(content, UDim2.new(1, -66, 0, 8), UDim2.fromOffset(50, 44), "X", OFF)
	close.Name = "Close"
	close.Activated:Connect(function()
		self:toggle()
	end)
	for i, tab in tabs do
		local item =
			button(content, UDim2.fromOffset(16 + (i - 1) * 100, 8), UDim2.fromOffset(96, 44), t(`menu.tab_{tab}`), OFF)
		item.Name = `Tab_{tab}`
		item.Activated:Connect(function()
			self._tab = tab
			self._status.Text = ""
			self._list.CanvasPosition = Vector2.zero
			self:refresh()
		end)
		self._tabs[tab] = item
	end
	gui.Parent = parent
	return self
end

function Menu.toggle(self: Menu)
	self.open = not self.open
	self._gui.Enabled = self.open
	self._status.Text = ""
	self._onToggle(self.open)
	if self.open then
		self:refresh()
	end
	GuiService.SelectedObject = if self.open then self._tabs[self._tab] else nil
end

-- Answer of the server to the last request
function Menu.answer(self: Menu, action: string, code: string?)
	local t = text(self)
	self._status.Text = if code then MenuRows.refusal(code, t) else t(`answer.{action}`)
	self._status.TextColor3 = if code then RED else PAPER
end

local function act(self: Menu, item: TextButton, data: MenuRows.Button)
	local armed = false
	item.Activated:Connect(function()
		if data.confirm and not armed then
			armed = true
			item.Text = Localization.text("menu.confirm", self._language)
			item.BackgroundColor3 = RED
			task.delay(CONFIRM_TIME, function()
				if item.Parent then
					armed = false
					item.Text = data.text
					item.BackgroundColor3 = OFF
				end
			end)
			return
		end
		self._send(data.remote, data.arguments)
	end)
end

function Menu.refresh(self: Menu)
	if not self.open then
		return
	end
	local size = self._gui.AbsoluteSize
	local fit = math.clamp(math.min(size.Y / HEIGHT, size.X / 940), 0.6, 2)
	self._scale.Scale = fit
	self._content.Size = UDim2.fromScale(1 / fit, 1 / fit)

	for name, item in self._tabs do
		item.BackgroundColor3 = if name == self._tab then RED else OFF
	end
	local update = self.state.update
	self._money.Text = if update then MenuRows.yen(update.garage.money) else ""

	-- The pad's selection sits on a row that is about to be replaced.
	local selected = GuiService.SelectedObject
	local place = if selected and selected:IsDescendantOf(self._list) then selected.Name else nil
	for _, child in self._list:GetChildren() do
		child:Destroy()
	end
	local rows = MenuRows.list(self._tab, self.state, text(self))
	local height = if self._tab == "dealer" then TALL_ROW else ROW_HEIGHT
	for i, row in rows do
		local frame = Instance.new("Frame")
		frame.Name = `Row_{i}`
		frame.Position = UDim2.fromOffset(0, (i - 1) * (height + ROW_GAP))
		frame.Size = UDim2.new(1, -12, 0, height)
		frame.BorderSizePixel = 0
		frame.BackgroundColor3 = PANEL
		frame.Parent = self._list
		local mark = Instance.new("Frame")
		mark.Size = UDim2.new(0, 4, 1, 0)
		mark.BorderSizePixel = 0
		mark.BackgroundColor3 = if row.marked then RED else OFF
		mark.Parent = frame
		local buttons = #row.buttons * 148
		label(frame, UDim2.fromOffset(16, 4), UDim2.new(1, -buttons - 200, 0, 24), row.title, 20, PAPER)
		label(frame, UDim2.fromOffset(16, 28), UDim2.new(1, -buttons - 200, 0, height - 32), row.note, 16, DIM)
		local value = label(frame, UDim2.new(1, -buttons - 180, 0, 0), UDim2.new(0, 170, 1, 0), row.value, 18, PAPER)
		value.TextXAlignment = Enum.TextXAlignment.Right
		for k, data in row.buttons do
			local item = button(
				frame,
				UDim2.new(1, (k - 1 - #row.buttons) * 148 + 4, 0, 10),
				UDim2.new(0, 136, 1, -20),
				data.text,
				OFF
			)
			item.Name = `{i}_{k}`
			if data.enabled then
				act(self, item, data)
			else
				item.Active = false
				item.AutoButtonColor = false
				item.Selectable = false
				item.TextTransparency = 0.6
			end
			if item.Name == place then
				GuiService.SelectedObject = if data.enabled then item else self._tabs[self._tab]
			end
		end
	end
	if #rows == 0 then
		label(
			self._list,
			UDim2.fromOffset(4, 4),
			UDim2.new(1, -8, 0, 30),
			Localization.text("menu.waiting", self._language),
			18,
			DIM
		)
	end
	self._list.CanvasSize = UDim2.fromOffset(0, #rows * (height + ROW_GAP))
end

return Menu
