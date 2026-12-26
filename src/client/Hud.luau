--!strict
--[[
	Instrument display, laid out for a phone in landscape first: thumbs own the lower corners, so
	the cluster sits bottom centre and one information panel at a time is shown top left. Larger
	screens with other input show everything.
	Signature element: the "comb", a rising row of slanted teeth as tachometer. Everything is
	built once; per frame only changed properties are written.
]]
local DamageTypes = require("@game/ReplicatedStorage/Redline/damage/Types")
local Localization = require("@game/ReplicatedStorage/Redline/roblox/Localization")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local TestTimers = require("@game/ReplicatedStorage/Redline/world/TestTimers")

local Hud = {}
Hud.__index = Hud

local TEETH = 36
-- Screen height (offset units) at which the design is drawn 1:1
local HEIGHT_PHONE, HEIGHT_DESKTOP = 430, 760
local CAPTION = 18 -- smallest text; the phone layout is scaled down to 0.7

local rgb = Color3.fromRGB
local INK = rgb(12, 14, 18)
local PAPER = rgb(238, 240, 236)
local DIM = rgb(176, 182, 190)
local OFF = rgb(58, 62, 70)
local RED = rgb(232, 44, 48)
local AMBER = rgb(240, 172, 44)
local BLUE = rgb(74, 150, 230)
local GREEN = rgb(92, 190, 120)

local NUMERALS = Font.fromEnum(Enum.Font.Michroma)
local TEXT = Font.fromEnum(Enum.Font.BuilderSansMedium)

type Tire = { box: Frame, text: TextLabel, stroke: UIStroke }

type Fields = {
	gui: ScreenGui,
	language: Localization.Language,
	touchArea: Frame,
	content: Frame, -- parent for further instruments
	first: UDim2, -- place of the first panel
	hasMap: boolean, -- the first panel is the street map instead of the measured results
	panel: number, -- phone: 1 = measured results, 2 = vehicle, 3 = none
	_cluster: Frame,
	_vehicle: Frame,
	_results: Frame,
	_scale: UIScale,
	_teeth: { Frame },
	_toothColors: { Color3 },
	_speed: TextLabel,
	_gear: TextLabel,
	_mode: TextLabel,
	_boost: Frame,
	_lamps: { [string]: TextLabel },
	_tires: { Tire },
	_condition: { [string]: Frame },
	_timers: { [string]: TextLabel },
	_diagnostics: TextLabel,
	_boostRow: Frame,
	_race: TextLabel,
	_toast: TextLabel,
	_toastUntil: number,
	_sinceSlow: number,
	_spec: PhysicsTypes.VehicleSpec,
}
export type Hud = typeof(setmetatable({} :: Fields, Hud))

local px = UDim2.fromOffset

local function frame(parent: Instance, position: UDim2, size: UDim2, color: Color3?, transparency: number?): Frame
	local item = Instance.new("Frame")
	item.Position = position
	item.Size = size
	item.BorderSizePixel = 0
	item.BackgroundColor3 = color or INK
	item.BackgroundTransparency = if color then transparency or 0 else 1
	item.Parent = parent
	return item
end

local function label(
	parent: Instance,
	position: UDim2,
	size: UDim2,
	text: string,
	height: number,
	color: Color3?,
	align: Enum.TextXAlignment?
): TextLabel
	local item = Instance.new("TextLabel")
	item.Position = position
	item.Size = size
	item.BackgroundTransparency = 1
	item.FontFace = TEXT
	item.TextSize = height
	item.TextColor3 = color or PAPER
	item.TextXAlignment = align or Enum.TextXAlignment.Left
	item.Text = text
	-- Readable over bright scenery without a panel
	item.TextStrokeColor3 = INK
	item.TextStrokeTransparency = 0.6
	item.Parent = parent
	return item
end

function Hud.new(parent: Instance, spec: PhysicsTypes.VehicleSpec, language: Localization.Language): Hud
	local function t(key: string): string
		return Localization.text(key, language)
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "RedlineHud"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local touchArea = frame(gui, UDim2.new(), UDim2.fromScale(1, 1))
	touchArea.Name = "Touch"
	touchArea.Visible = false
	local content = frame(gui, UDim2.new(), UDim2.fromScale(1, 1))
	content.Name = "Instruments"
	local scale = Instance.new("UIScale")
	scale.Parent = content

	local cluster = frame(content, UDim2.new(), px(380, 164))
	local teeth: { Frame }, colors: { Color3 } = {}, {}
	for i = 1, TEETH do
		local share = i / TEETH
		local height = 14 + 46 * share ^ 1.6
		local tooth = frame(cluster, px((i - 1) * 10.4, 64 - height), px(6, height), OFF)
		tooth.Rotation = 9
		teeth[i] = tooth
		colors[i] = PAPER
	end
	local speed = label(cluster, px(86, 68), px(204, 62), "0", 58, nil, Enum.TextXAlignment.Right)
	speed.FontFace = NUMERALS
	local gear = label(cluster, px(4, 68), px(80, 62), "N", 58)
	gear.FontFace = NUMERALS
	label(cluster, px(300, 104), px(80, 20), t("hud.speed_unit"), 18)
	local mode = label(cluster, px(296, 80), px(84, 20), "", CAPTION, DIM)

	local boostRow = frame(cluster, px(0, 138), px(190, 18))
	label(boostRow, px(0, 0), px(112, 18), t("hud.boost"), CAPTION, DIM)
	local boostTrack = frame(boostRow, px(116, 7), px(72, 5), OFF)
	local boost = frame(boostTrack, UDim2.new(), UDim2.fromScale(0, 1), BLUE)
	local lamps: { [string]: TextLabel } = {}
	for i, name in { "ABS", "TC", "ESC", "P" } do
		lamps[name] = label(cluster, px(200 + (i - 1) * 46, 136), px(44, 20), name, CAPTION, OFF)
	end

	local vehicle = frame(content, UDim2.new(), px(260, 160))
	label(vehicle, px(0, 0), px(120, 18), t("hud.temp"), CAPTION, DIM)
	local tires: { Tire } = {}
	for i = 1, 4 do
		local x = if i % 2 == 1 then 0 else 56
		local y = if i <= 2 then 24 else 90
		local box = frame(vehicle, px(x, y), px(44, 56), INK, 0.35)
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = 2
		stroke.Color = GREEN
		stroke.Parent = box
		local text = label(box, UDim2.new(), UDim2.fromScale(1, 1), "", CAPTION, nil, Enum.TextXAlignment.Center)
		tires[i] = { box = box, text = text, stroke = stroke }
	end
	label(vehicle, px(126, 0), px(134, 18), t("hud.damage"), CAPTION, DIM)
	local condition: { [string]: Frame } = {}
	for i, name in { "engine", "radiator", "gearbox", "steering" } do
		local y = 22 + (i - 1) * 32
		label(vehicle, px(126, y), px(80, 20), t(`hud.{name}`), CAPTION)
		local track = frame(vehicle, px(126, y + 20), px(120, 5), OFF)
		condition[name] = frame(track, UDim2.new(), UDim2.fromScale(1, 1), GREEN)
	end

	local results = frame(content, px(16, 10), px(240, 160))
	label(results, px(0, 0), px(220, 18), t("timer.title"), CAPTION, DIM)
	local timers: { [string]: TextLabel } = {}
	for i, name in { "to100", "to200", "quarter", "brake", "lap", "best" } do
		local y = 20 + (i - 1) * 22
		label(results, px(0, y), px(150, 20), t(`timer.{name}`), CAPTION)
		timers[name] = label(results, px(150, y), px(90, 20), "–", CAPTION, nil, Enum.TextXAlignment.Right)
	end

	-- For reports from a phone, where no console is at hand
	local diagnostics = label(content, px(16, 176), px(560, 66), "", CAPTION, DIM)
	diagnostics.TextWrapped = true
	diagnostics.TextYAlignment = Enum.TextYAlignment.Top

	local toast = label(content, UDim2.new(0.5, -200, 0.26, 0), px(400, 28), "", 20, nil, Enum.TextXAlignment.Center)
	local race = label(content, UDim2.new(0.5, -300, 0.18, 0), px(600, 30), "", 22, AMBER, Enum.TextXAlignment.Center)
	gui.Parent = parent
	local self = setmetatable(
		{
			gui = gui,
			language = language,
			touchArea = touchArea,
			panel = 1,
			content = content,
			first = px(16, 10),
			hasMap = false,
			_cluster = cluster,
			_vehicle = vehicle,
			_results = results,
			_scale = scale,
			_teeth = teeth,
			_toothColors = colors,
			_speed = speed,
			_gear = gear,
			_mode = mode,
			_boost = boost,
			_lamps = lamps,
			_tires = tires,
			_condition = condition,
			_timers = timers,
			_diagnostics = diagnostics,
			_boostRow = boostRow,
			_race = race,
			_toast = toast,
			_toastUntil = 0,
			_sinceSlow = 1,
			_spec = spec,
		} :: Fields,
		Hud
	)
	self:setSpec(spec)
	return self
end

-- Another car: red line, limiter and turbo gauge differ.
function Hud.setSpec(self: Hud, spec: PhysicsTypes.VehicleSpec)
	self._spec = spec
	local redFrom = spec.engine.redlineRpm / spec.engine.limiterRpm
	for i = 1, TEETH do
		local share = i / TEETH
		self._toothColors[i] = if share > redFrom then RED elseif share > redFrom - 0.12 then AMBER else PAPER
	end
	self._boostRow.Visible = spec.engine.maxBoost > 0
end

function Hud.toast(self: Hud, text: string, duration: number?)
	self._toast.Text = text
	self._toastUntil = os.clock() + (duration or 2.5)
end

function Hud.nextPanel(self: Hud)
	self.panel = self.panel % 3 + 1
end

local function mix(a: Color3, b: Color3, share: number): Color3
	return a:Lerp(b, math.clamp(share, 0, 1))
end

local function tireColor(temperature: number): Color3
	return if temperature < 80
		then mix(BLUE, GREEN, (temperature - 30) / 50)
		else mix(GREEN, RED, (temperature - 95) / 35)
end

local function seconds(value: number?): string
	return if value then string.format("%.2f s", value) else "–"
end

local function lap(value: number?): string
	return if value then string.format("%d:%05.2f", value // 60, value % 60) else "–"
end

export type View = {
	telemetry: PhysicsTypes.Telemetry,
	automatic: boolean,
	handbrake: boolean,
	results: TestTimers.Results,
	damage: DamageTypes.DamageState?,
	touch: boolean,
	menu: boolean, -- open: the touch controls are out of reach
	race: string, -- "" = no race
	diagnostics: () -> string, -- only called while it is shown
}

local function arrange(self: Hud, touch: boolean, menu: boolean)
	local size = self.gui.AbsoluteSize
	local fit = if touch
		then math.clamp(math.min(size.Y / HEIGHT_PHONE, size.X / 900), 0.7, 1.7)
		else math.clamp(size.Y / HEIGHT_DESKTOP, 0.7, 2)
	if self._scale.Scale ~= fit then
		self._scale.Scale = fit
		self.content.Size = UDim2.fromScale(1 / fit, 1 / fit) -- keeps edge anchoring exact
	end
	self.touchArea.Visible = touch and not menu
	self._cluster.Position = if touch then UDim2.new(0.5, -205, 1, -168) else UDim2.new(1, -404, 1, -180)
	self._vehicle.Position = if touch then px(16, 10) else UDim2.new(0, 20, 1, -180)
	self._results.Visible = not self.hasMap and (not touch or self.panel == 1)
	self._vehicle.Visible = not touch or self.panel == 2
	self._diagnostics.Visible = self.panel == 2
end

function Hud.update(self: Hud, view: View, dt: number)
	local telemetry, engine = view.telemetry, self._spec.engine
	local lit = math.floor(math.clamp(telemetry.rpm / engine.limiterRpm, 0, 1) * TEETH + 0.5)
	local flash = telemetry.limiter and os.clock() * 12 % 1 < 0.5
	for i, tooth in self._teeth do
		local color = if i <= lit and not flash then self._toothColors[i] else OFF
		if tooth.BackgroundColor3 ~= color then
			tooth.BackgroundColor3 = color
		end
	end
	self._speed.Text = tostring(math.floor(math.abs(telemetry.speed) * 3.6 + 0.5))
	self._gear.Text = if telemetry.gear < 0 then "R" elseif telemetry.gear == 0 then "N" else tostring(telemetry.gear)
	self._gear.TextColor3 = if telemetry.shifting then DIM else PAPER
	self._boost.Size = UDim2.fromScale(math.clamp(telemetry.boost / math.max(engine.maxBoost, 0.01), 0, 1), 1)

	local abs = false
	for _, wheel in telemetry.wheels do
		abs = abs or wheel.absActive
	end
	self._lamps.ABS.TextColor3 = if abs then AMBER else OFF
	self._lamps.TC.TextColor3 = if telemetry.tractionControlActive then AMBER else OFF
	self._lamps.ESC.TextColor3 = if telemetry.stabilityControlActive then AMBER else OFF
	self._lamps.P.TextColor3 = if view.handbrake then RED else OFF
	self._toast.Visible = os.clock() < self._toastUntil
	if self._race.Text ~= view.race then
		self._race.Text = view.race
	end

	-- Slow information at 10 Hz
	self._sinceSlow += dt
	if self._sinceSlow < 0.1 then
		return
	end
	self._sinceSlow = 0
	arrange(self, view.touch, view.menu)
	if self._diagnostics.Visible then
		self._diagnostics.Text = view.diagnostics()
	end
	self._mode.Text = Localization.text(if view.automatic then "hud.automatic" else "hud.manual", self.language)
	for i, tire in self._tires do
		local wheel = telemetry.wheels[i]
		tire.text.Text = if wheel.grounded then tostring(math.floor(wheel.temperature + 0.5)) else "–"
		tire.stroke.Color = tireColor(wheel.temperature)
		local slip = math.max(math.abs(wheel.slipLong), math.abs(wheel.slipLat)) / 0.2
		tire.box.BackgroundColor3 = mix(INK, RED, slip - 0.6)
	end
	local damage = view.damage
	for name, bar in self._condition do
		local health = if damage then damage.health[DamageTypes.Component[name]] or 1 else 1
		bar.Size = UDim2.fromScale(math.clamp(health, 0, 1), 1)
		bar.BackgroundColor3 = if health > 0.7 then GREEN elseif health > 0.35 then AMBER else RED
	end
	local r = view.results
	self._timers.to100.Text = seconds(r.to100)
	self._timers.to200.Text = seconds(r.from100to200)
	self._timers.quarter.Text = seconds(r.quarterMile)
	self._timers.brake.Text = if r.brakeDistance then string.format("%.1f m", r.brakeDistance) else "–"
	self._timers.lap.Text = lap(r.lastLap)
	self._timers.best.Text = lap(r.bestLap)
end

return Hud
