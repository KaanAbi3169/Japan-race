--!strict
--[[
	Street map in the information panel, driving direction up. Amber = streets of the race, blue = way to a chosen place, dots = places and players;
	what lies beyond the edge stays visible at the rim.
]]
local CollectionService = game:GetService("CollectionService")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local MapView = require("@game/ReplicatedStorage/Redline/world/MapView")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RoadTypes = require("@game/ReplicatedStorage/Redline/world/roads/RoadTypes")

type Fields = {
	_map: MapView.Map,
	_garage: vector,
	_starts: { vector },
	_field: Frame,
	_pieces: { MapView.Piece },
	_lines: { Frame },
	_dots: { Frame },
	_arrow: Frame,
	_since: number,
}

local Minimap = {}
Minimap.__index = Minimap
export type Minimap = typeof(setmetatable({} :: Fields, Minimap))

local INTERVAL = 1 / 30 -- s
local LIMIT, DOTS = 96, 24
local NEAR, FAR, FAR_SPEED = 160, 340, 50 -- m of radius when standing and at m/s: fast drivers look further ahead
local AHEAD = 0.3 -- share of the radius the centre lies in front of the car

local rgb = Color3.fromRGB
local COLORS = { road = rgb(214, 218, 222), rail = rgb(120, 104, 92), river = rgb(74, 130, 176) }
local AMBER, RED, GREEN, WHITE = rgb(240, 172, 44), rgb(232, 44, 48), rgb(92, 190, 120), rgb(238, 240, 236)
local BLUE = rgb(80, 190, 255)

local function box(parent: Instance, color: Color3, order: number): Frame
	local item = Instance.new("Frame")
	item.AnchorPoint = Vector2.new(0.5, 0.5)
	item.BorderSizePixel = 0
	item.BackgroundColor3 = color
	item.ZIndex = order
	item.Visible = false
	item.Parent = parent
	return item
end

local function round(item: Frame)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = item
end

-- garage: its position, starts: start lines of the races. size: diameter in offset units of the instruments
function Minimap.new(
	parent: Instance,
	net: RoadTypes.Network,
	garage: vector,
	starts: { vector },
	size: number
): Minimap
	local field = box(parent, rgb(12, 14, 18), 1)
	field.Name = "Map"
	field.AnchorPoint = Vector2.zero
	field.Size = UDim2.fromOffset(size, size)
	field.BackgroundTransparency = 0.35
	field.Visible = true
	round(field)
	local lines: { Frame }, dots: { Frame } = {}, {}
	for i = 1, LIMIT do
		lines[i] = box(field, COLORS.road, 2)
	end
	for i = 1, DOTS do
		dots[i] = box(field, WHITE, 4)
		dots[i].Size = UDim2.fromOffset(9, 9)
		round(dots[i])
	end
	-- The own car: a tooth of the tachometer comb
	local arrow = box(field, RED, 5)
	arrow.Size = UDim2.fromOffset(7, 16)
	arrow.Position = UDim2.fromScale(0.5, 0.5 + AHEAD / 2)
	arrow.Visible = true
	return setmetatable(
		{
			_map = MapView.new(net),
			_garage = garage,
			_starts = starts,
			_field = field,
			_pieces = {},
			_lines = lines,
			_dots = dots,
			_arrow = arrow,
			_since = INTERVAL,
		} :: Fields,
		Minimap
	)
end

function Minimap.place(self: Minimap, position: UDim2, visible: boolean)
	self._field.Position = position
	self._field.Visible = visible
end

-- root: own car. edges: streets of the race or of the way (led), target: the next gate or the place.
function Minimap.update(self: Minimap, root: BasePart, edges: { number }?, target: vector?, led: boolean, dt: number)
	self._since += dt
	if self._since < INTERVAL or not self._field.Visible then
		return
	end
	self._since = 0
	local forward = root.CFrame.LookVector
	local flat = math.sqrt(forward.X ^ 2 + forward.Z ^ 2)
	if flat < 0.05 then
		return -- standing on its nose: keep the last picture
	end
	local heading = math.atan2(-forward.X, -forward.Z)
	local speed = vector.magnitude(Convert.meters(root.AssemblyLinearVelocity))
	local radius = NEAR + (FAR - NEAR) * math.clamp(speed / FAR_SPEED, 0, 1)
	local ahead = vector.create(forward.X / flat, 0, forward.Z / flat)
	local center = Convert.meters(root.Position) + ahead * (radius * AHEAD)

	local size = self._field.Size.X.Offset
	local tint = if led then BLUE else AMBER
	local count = MapView.cut(self._map, center, heading, radius, LIMIT, self._pieces)
	for i, line in self._lines do
		local piece = if i <= count then self._pieces[i] else nil
		line.Visible = piece ~= nil
		if piece then
			local wide = math.max(2, piece.width * size / 2)
			local marked = edges ~= nil and table.find(edges, piece.edge) ~= nil
			line.Position = UDim2.fromScale(0.5 + piece.x / 2, 0.5 + piece.y / 2)
			line.Size = UDim2.fromOffset(piece.length * size / 2 + 1, if marked then wide + 1 else wide)
			line.Rotation = piece.angle
			line.BackgroundColor3 = if marked then tint else COLORS[piece.kind]
			line.ZIndex = if marked then 3 else 2
		end
	end

	local used = 0
	local function dot(place: vector, color: Color3, rim: boolean)
		local x, y, distance = MapView.point(center, heading, radius, place)
		if used >= DOTS or (distance > 1 and not rim) then
			return
		end
		used += 1
		local pull = if distance > 0.95 then 0.95 / distance else 1
		local item = self._dots[used]
		item.Position = UDim2.fromScale(0.5 + x * pull / 2, 0.5 + y * pull / 2)
		item.BackgroundColor3 = color
		item.Visible = true
	end
	if target then
		dot(target, tint, true)
	end
	if led or not target then
		dot(self._garage, GREEN, true)
		for _, place in self._starts do
			dot(place, AMBER, false)
		end
	end
	for _, car in CollectionService:GetTagged(Protocol.CAR_TAG) do
		local other = if car:IsA("Model") then car.PrimaryPart else nil
		if other and other ~= root and car:IsDescendantOf(workspace) then
			dot(Convert.meters(other.Position), WHITE, false)
		end
	end
	for i = used + 1, DOTS do
		self._dots[i].Visible = false
	end
end

return table.freeze(Minimap)
