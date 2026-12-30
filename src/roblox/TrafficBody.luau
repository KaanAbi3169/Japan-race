--!strict
--[[
	Parts of a civilian vehicle, for clients (moving traffic) and the server (wrecks).

	  local model = TrafficBody.new(kind, colour)              anchored, without parent
	  model:PivotTo(TrafficBody.frame(kind, item.position, item.heading, item.pitch, item.roll))
	  TrafficBody.set(model, item, dt, night, calm)            after moving: lamps, wheels; calm = reduced motion
	  TrafficBody.release(model, velocity)                     in workspace: from now on the engine simulates it

	The box "Body" (PrimaryPart) carries the whole mass and is the only part that collides. A released vehicle also
	stands on its tires. Its centre of mass is the middle of that box, which is higher than in a real car.
]]
local Beacon = require("../world/emergency/Beacon")
local Convert = require("./Convert")
local SurfaceTags = require("./SurfaceTags")
local TrafficView = require("../world/traffic/TrafficView")
local VehicleKinds = require("../world/traffic/VehicleKinds")
local VehicleShapes = require("../world/traffic/VehicleShapes")

local TrafficBody = {}

TrafficBody.BODY = "Body"
TrafficBody.ATTRIBUTE_KIND = "TrafficKind"

local BLINK = 1.4 -- Hz
local TURN = 2 * math.pi

local rgb = Color3.fromRGB
type Look = { color: Color3, material: Enum.Material, reflectance: number? }
local LOOKS: { [VehicleShapes.Role]: Look } = {
	body = { color = rgb(30, 36, 42), material = Enum.Material.SmoothPlastic, reflectance = 0.12 },
	glass = { color = rgb(30, 36, 42), material = Enum.Material.SmoothPlastic, reflectance = 0.12 },
	dark = { color = rgb(36, 37, 39), material = Enum.Material.SmoothPlastic },
	cargo = { color = rgb(206, 208, 204), material = Enum.Material.Metal },
	tire = { color = rgb(24, 24, 25), material = Enum.Material.Rubber },
	axle = { color = rgb(150, 152, 154), material = Enum.Material.Metal },
	front = { color = rgb(214, 220, 224), material = Enum.Material.SmoothPlastic, reflectance = 0.1 },
	rear = { color = rgb(104, 16, 16), material = Enum.Material.SmoothPlastic },
	left = { color = rgb(170, 98, 24), material = Enum.Material.SmoothPlastic },
	right = { color = rgb(170, 98, 24), material = Enum.Material.SmoothPlastic },
	sign = { color = rgb(236, 230, 210), material = Enum.Material.SmoothPlastic },
	band = { color = rgb(24, 92, 88), material = Enum.Material.SmoothPlastic },
	beacon_left = { color = rgb(92, 18, 20), material = Enum.Material.SmoothPlastic },
	beacon_right = { color = rgb(92, 18, 20), material = Enum.Material.SmoothPlastic },
}
local HEAD_LIT = rgb(255, 246, 224)
local TAIL_LIT = rgb(150, 20, 18)
local BRAKE_LIT = rgb(255, 42, 30)
local TURN_LIT = rgb(255, 150, 30)
local SIGN_LIT = rgb(255, 232, 170)
local BEACON_LIT = rgb(255, 44, 40)
local LIVERY = "POLICE 警察" -- the name of the service on the doors in both scripts, like a road sign; no crest, no real force

type Axle = { part: BasePart, offset: CFrame }
type State = {
	body: BasePart,
	painted: { BasePart },
	lamps: { [string]: BasePart },
	shown: { [string]: number }, -- 0 off, 1 lit, 2 brake
	axles: { Axle },
	radius: number,
	spin: number, -- rad
	blink: number, -- periods
}
local states: { [Model]: State } = {}

local function letter(part: Part)
	for _, face in { Enum.NormalId.Left, Enum.NormalId.Right } do
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 40
		gui.LightInfluence = 0.6
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextColor3 = rgb(240, 240, 236)
		label.Font = Enum.Font.BuilderSansBold
		label.TextScaled = true
		label.Text = LIVERY
		label.Parent = gui
		gui.Parent = part
	end
end

local function indexOf(kind: number): number
	return if VehicleKinds.KINDS[kind] then kind else 1
end

local function paintOf(colour: number): Color3
	local entry = VehicleKinds.COLOURS[colour] or VehicleKinds.COLOURS[1]
	local value = entry.rgb
	return rgb(value // 65536, value // 256 % 256, value % 256)
end

function TrafficBody.new(kind: number, colour: number): Model
	kind = indexOf(kind)
	local shape, data = VehicleShapes.SHAPES[kind], VehicleKinds.KINDS[kind]
	local model = Instance.new("Model")
	model.Name = `Traffic_{data.id}`
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic -- a wreck arrives whole
	model:SetAttribute(TrafficBody.ATTRIBUTE_KIND, kind)
	local painted: { BasePart }, lamps: { [string]: BasePart }, axles: { Axle } = {}, {}, {}
	local paint = paintOf(colour)
	local first: Part? = nil
	local radius = 0.3
	for _, piece in shape do
		local part = Instance.new("Part")
		local isBody = piece.role == "body"
		part.Name = piece.name
		if piece.cylinder then
			part.Shape = Enum.PartType.Cylinder
		end
		part.Size = Convert.studs(piece.size)
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Anchored = true
		part.CanCollide = isBody
		part.CanQuery = isBody
		part.CanTouch = false
		part.EnableFluidForces = false
		local look = LOOKS[piece.role]
		if look then
			part.Color, part.Material, part.Reflectance = look.color, look.material, look.reflectance or 0
		else
			part.Color, part.Material, part.Reflectance = paint, Enum.Material.SmoothPlastic, 0.06
			table.insert(painted, part)
		end
		part.Transparency = if piece.hidden then 1 else 0
		-- One large shadow is enough
		part.CastShadow = piece.role == "paint" or piece.role == "cargo" or (isBody and not piece.hidden)
		if isBody then
			-- kg/m3 -> density relative to water, the unit of the engine
			local volume = piece.size.x * piece.size.y * piece.size.z
			part.CustomPhysicalProperties = PhysicalProperties.new(data.mass / volume / 1000, 0.3, 0.05, 1, 1)
			part:SetAttribute(SurfaceTags.DAMAGE, "vehicle")
			first = part
			part.CFrame = CFrame.identity
			model.PrimaryPart = part
		else
			part.Massless = true
			part.CFrame = CFrame.new(Convert.studs(piece.center - shape[1].center))
		end
		if piece.role == "axle" then
			table.insert(axles, { part = part, offset = part.CFrame })
		elseif piece.role == "tire" then
			radius = piece.size.y / 2
			part.CustomPhysicalProperties = PhysicalProperties.new(0.01, 0.8, 0.05, 100, 1)
		elseif
			piece.role == "front"
			or piece.role == "rear"
			or piece.role == "left"
			or piece.role == "right"
			or piece.role == "beacon_left"
			or piece.role == "beacon_right"
		then
			lamps[piece.role] = part
		elseif piece.role == "sign" then
			lamps.sign = part
		elseif piece.role == "band" then
			letter(part)
		end
		part.Parent = model
	end
	model.PrimaryPart = first
	states[model] = {
		body = first :: Part,
		painted = painted,
		lamps = lamps,
		shown = {},
		axles = axles,
		radius = radius,
		spin = 0,
		blink = 0,
	}
	model.Destroying:Connect(function()
		states[model] = nil
	end)
	return model
end

function TrafficBody.repaint(model: Model, colour: number)
	local state = states[model]
	if state then
		local paint = paintOf(colour)
		for _, part in state.painted do
			part.Color = paint
		end
	end
end

function TrafficBody.frame(kind: number, position: vector, heading: number, pitch: number, roll: number): CFrame
	local right, up, back = VehicleShapes.basis(heading, pitch, roll)
	return Convert.frame(position + up * VehicleShapes.SHAPES[indexOf(kind)][1].center.y, right, up, back)
end

local function lamp(state: State, name: string, value: number, color: Color3?)
	local part = state.lamps[name]
	if not part or (state.shown[name] or 0) == value then
		return
	end
	state.shown[name] = value
	local off = LOOKS[name :: any]
	part.Color = color or off.color
	part.Material = if color then Enum.Material.Neon else off.material
end

-- For a unit the field of the indicator says what is switched on: 0 nothing, 1 the lamps on the roof, 2 also the siren.
local function beacons(state: State, signal: number, calm: boolean)
	local left, right = 0, 0
	if signal > 0 then
		left, right = Beacon.at(workspace:GetServerTimeNow(), calm)
	end
	for name, value in { beacon_left = left, beacon_right = right } :: { [string]: number } do
		lamp(state, name, value, if value > 0 then LOOKS[name :: any].color:Lerp(BEACON_LIT, value) else nil)
	end
end

function TrafficBody.set(model: Model, item: TrafficView.Item, dt: number, night: boolean, calm: boolean?)
	local state = states[model]
	if not state then
		return
	end
	lamp(state, "front", if night then 1 else 0, if night then HEAD_LIT else nil)
	lamp(state, "sign", if night then 1 else 0, if night then SIGN_LIT else nil)
	if item.brake then
		lamp(state, "rear", 2, BRAKE_LIT)
	else
		lamp(state, "rear", if night then 1 else 0, if night then TAIL_LIT else nil)
	end
	local indicator = item.indicator
	if state.lamps.beacon_left then
		beacons(state, indicator, calm == true)
		indicator = 0
	end
	if indicator == 0 then
		state.blink = 0
	else
		state.blink = (state.blink + math.min(dt, 0.25) * BLINK) % 1
	end
	local on = indicator ~= 0 and state.blink < 0.5
	for i, name in { "left", "right" } do
		local lit = on and indicator == i
		lamp(state, name, if lit then 1 else 0, if lit then TURN_LIT else nil)
	end
	if item.speed > 0.05 and dt > 0 then
		state.spin = (state.spin + item.speed * dt / state.radius) % TURN
		local base = state.body.CFrame
		for _, axle in state.axles do
			axle.part.CFrame = base * axle.offset * CFrame.Angles(-state.spin, 0, 0)
		end
	end
end

function TrafficBody.release(model: Model, velocity: vector)
	local body = model.PrimaryPart
	assert(body and model:IsDescendantOf(workspace), "a wreck must stand in the workspace")
	local parts: { BasePart } = {}
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") and part ~= body then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = body
			weld.Part1 = part
			weld.Parent = part
			part.CanCollide = part.Name == "Tire"
			table.insert(parts, part)
		end
	end
	for _, part in parts do
		part.Anchored = false
	end
	body.Anchored = false
	body.AssemblyLinearVelocity = Convert.studs(velocity)
	states[model] = nil -- lamps and wheels stay as they are
end

return table.freeze(TrafficBody)
