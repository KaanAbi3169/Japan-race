--!strict
--[[
	Visual car (client side, local instances). All parts are anchored and moved together once per
	rendered frame, so visuals can never influence mass, contacts or replication.
	Shows the exported meshes when available, otherwise a clearly labelled DEV PLACEHOLDER.
]]
local ChassisBuilder = require("./ChassisBuilder")
local Cockpit = require("./Cockpit")
local Convert = require("./Convert")
local Localization = require("./Localization")
local Materials = require("./Materials")
local MeshCodec = require("./MeshCodec")
local MeshLoader = require("./MeshLoader")
local PhysicsTypes = require("../physics/Types")
local Units = require("../shared/Units")

local CarModel = {}
CarModel.__index = CarModel

export type WheelPose = {
	steer: number, -- rad, + right
	compression: number, -- m
	spin: number, -- rad, accumulated, + = rolling forward
	attached: boolean,
}

export type Piece = {
	part: BasePart,
	offset: CFrame,
	corner: number, -- 0 = body
	spins: boolean,
	material: string,
	transparency: number,
	index: number,
	template: MeshLoader.Template?, -- nil = placeholder box
	center: vector, -- as built, m in the body frame
	size: vector,
	home: { offset: CFrame, size: Vector3, color: Color3 }, -- the same for the engine, to restore it exactly
}

type Fields = {
	placeholder: boolean,
	placeholderReason: string?,
	built: number, -- grows with every new set of pieces
	wheels: { WheelPose },
	staticCompression: { number },
	_root: BasePart,
	_folder: Folder,
	_pieces: { Piece },
	_parts: { BasePart },
	_frames: { CFrame },
	_hubs: { vector },
	_room: MeshLoader.Room, -- limits what is drawn, not what is driven
	_meshOrigin: vector,
	_headlights: { SpotLight },
	_lights: boolean?,
	_braking: boolean?,
	eye: vector?, -- of the driver, m; nil until the meshes are there
	_cockpit: Cockpit.Cockpit, -- empty until the meshes are there
	_turns: { [number]: CFrame }, -- per piece index: a moving cockpit part, about its pivot in the body frame
	_resting: boolean,
	_destroyed: boolean,
}
export type CarModel = typeof(setmetatable({} :: Fields, CarModel))

local MIN_SIZE = 0.05 -- studs
local BARE = Color3.fromRGB(58, 52, 48) -- darker than paint, lighter than black plastic

local function placeholderPart(name: string, size: vector, material: string, shape: Enum.PartType?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape or Enum.PartType.Block
	part.Size = Convert.studs(size)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	Materials.apply(part, material)
	return part
end

local function add(
	self: CarModel,
	part: BasePart,
	offset: CFrame,
	corner: number,
	spins: boolean,
	material: string,
	template: MeshLoader.Template?
)
	part.Parent = self._folder
	table.insert(self._pieces, {
		part = part,
		offset = offset,
		corner = corner,
		spins = spins,
		material = material,
		transparency = part.Transparency,
		index = #self._pieces + 1,
		template = template,
		center = Convert.meters(offset.Position),
		size = Convert.meters(part.Size),
		home = { offset = offset, size = part.Size, color = part.Color },
	})
	table.insert(self._parts, part)
	table.insert(self._frames, CFrame.identity)
end

local function clear(self: CarModel)
	for _, piece in self._pieces do
		piece.part:Destroy()
	end
	table.clear(self._pieces)
	table.clear(self._parts)
	table.clear(self._frames)
	table.clear(self._turns)
	self._resting = true
	self._lights, self._braking = nil, nil
	self.built += 1
end

function CarModel.body(self: CarModel): { Piece }
	local result = {}
	for _, piece in self._pieces do
		if piece.corner == 0 then
			table.insert(result, piece)
		end
	end
	return result
end

--[[
	Damage, visuals only: the chassis on the server keeps its boxes. part, center: another mesh for this piece and its
	middle in the body frame; nil = the original one, exactly as built.
]]
function CarModel.reshape(self: CarModel, piece: Piece, part: MeshPart?, center: vector?)
	local template = piece.template
	local fresh = part or (if template then template.part:Clone() else nil)
	if not fresh then
		return
	end
	fresh.CFrame = piece.part.CFrame
	fresh.Parent = self._folder
	piece.part:Destroy()
	piece.part = fresh
	piece.offset = if part and center then CFrame.new(Convert.studs(center)) else piece.home.offset
	self._parts[piece.index] = fresh
	self._lights, self._braking = nil, nil -- lamps are switched again
end

-- Without another mesh: the same part moved, resized and discoloured (hurt: 0..1). No arguments: as built.
function CarModel.dress(_self: CarModel, piece: Piece, center: vector?, size: vector?, hurt: number?)
	local home = piece.home
	piece.offset = if center then CFrame.new(Convert.studs(center)) else home.offset
	-- A needle is flat, thinner than the engine lets a script size a part: it is only moved.
	if math.min(home.size.X, home.size.Y, home.size.Z) >= MIN_SIZE then
		piece.part.Size = if size then Convert.studs(size) else home.size
	end
	if not Materials.LIT[piece.material] then
		piece.part.Color = home.color:Lerp(BARE, 0.6 * (hurt or 0))
	end
end

local function buildPlaceholder(self: CarModel, spec: PhysicsTypes.VehicleSpec)
	for _, box in ChassisBuilder.shell(spec) do
		local cabin = box.name == "Cabin"
		-- Nose and tail in three columns, so that dents show on the side that was hit
		local columns = if box.name == "Nose" or box.name == "Tail" then 3 else 1
		local size = vector.create(box.size.x / columns, box.size.y, box.size.z)
		local part
		for column = 1, columns do
			part = placeholderPart(box.name, size, if cabin then "glass" else "black_trim")
			local at = box.center + vector.create((column - (columns + 1) / 2) * size.x, 0, 0)
			add(self, part, CFrame.new(Convert.studs(at)), 0, false, "")
		end
		if cabin then
			local gui = Instance.new("BillboardGui")
			gui.Size = UDim2.fromOffset(220, 26)
			gui.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
			gui.MaxDistance = 200
			local label = Instance.new("TextLabel")
			label.Size = UDim2.fromScale(1, 1)
			label.BackgroundColor3 = Color3.fromRGB(236, 184, 46)
			label.TextColor3 = Color3.fromRGB(20, 20, 22)
			label.Font = Enum.Font.Michroma
			label.TextSize = 11
			label.Text = Localization.text("state.placeholder", "en")
			label:SetAttribute(Localization.KEY_ATTRIBUTE, "state.placeholder")
			label.Parent = gui
			gui.Parent = part
		end
	end
	local half = spec.length / 2
	local middle = self._meshOrigin.z
	for side = -1, 1, 2 do
		for _, lamp in { { -half, "light_front" }, { half, "light_rear" } } :: { { any } } do
			local at = vector.create(side * spec.width * 0.36, spec.height * 0.45 - spec.cgHeight, middle + lamp[1])
			local part = placeholderPart(lamp[2], vector.create(0.32, 0.1, 0.06), lamp[2])
			add(self, part, CFrame.new(Convert.studs(at)), 0, false, lamp[2])
		end
	end
	for corner = 1, 4 do
		local tire = if corner <= 2 then spec.frontTire else spec.rearTire
		local wheel = placeholderPart(
			"Wheel",
			vector.create(tire.width, tire.radius * 2, tire.radius * 2),
			"rubber",
			Enum.PartType.Cylinder
		)
		add(self, wheel, CFrame.identity, corner, true, "rubber")
		-- Off-centre marks make the rotation visible.
		for i = 0, 4 do
			local spoke = placeholderPart("Spoke", vector.create(tire.width + 0.01, tire.radius * 1.2, 0.05), "rim")
			add(self, spoke, CFrame.Angles(i * math.pi / 5, 0, 0), corner, true, "rim")
		end
	end
end

local function buildMeshes(self: CarModel, templates: { MeshLoader.Template })
	for _, template in templates do
		local role = template.role
		local origin = self._meshOrigin
		if not role then
			local offset = CFrame.new(Convert.studs(template.center + origin))
			add(self, template.part:Clone(), offset, 0, false, template.material, template)
		elseif role.corner > 0 then
			local offset = CFrame.new(Convert.studs(template.center + origin - self._hubs[role.corner]))
			add(self, template.part:Clone(), offset, role.corner, role.spins, template.material)
		else
			-- One wheel for all corners or for one axle: modelled around its own pivot with the outside at +X.
			local offset = CFrame.new(Convert.studs(template.center - template.pivot))
			local first, last = MeshCodec.corners(role)
			for corner = first, last do
				local turn = if corner % 2 == 1 then CFrame.Angles(0, math.pi, 0) else CFrame.identity
				add(self, template.part:Clone(), turn * offset, corner, role.spins, template.material)
			end
		end
	end
end

function CarModel.new(
	root: BasePart,
	spec: PhysicsTypes.VehicleSpec,
	vehicleId: string,
	onReady: ((placeholder: boolean, reason: string?) -> ())?
): CarModel
	local toFront = spec.wheelbase * (1 - spec.frontWeight)
	local toRear = spec.wheelbase * spec.frontWeight
	local folder = Instance.new("Folder")
	folder.Name = `Visual_{vehicleId}`
	folder.Parent = workspace

	local wheels: { WheelPose }, static: { number }, hubs: { vector } = {}, {}, {}
	for i = 1, 4 do
		local front = i <= 2
		local share = if front then spec.frontWeight else 1 - spec.frontWeight
		local rate = if front then spec.frontSuspension.springRate else spec.rearSuspension.springRate
		static[i] = spec.mass * Units.GRAVITY * share / 2 / rate
		wheels[i] = { steer = 0, compression = static[i], spin = 0, attached = true }
		local track = if front then spec.trackFront else spec.trackRear
		local radius = if front then spec.frontTire.radius else spec.rearTire.radius
		hubs[i] = vector.create(
			(if i % 2 == 1 then -1 else 1) * track / 2,
			radius - spec.cgHeight,
			if front then -toFront else toRear
		)
	end
	local self = setmetatable(
		{
			placeholder = true,
			placeholderReason = nil,
			built = 0,
			wheels = wheels,
			staticCompression = static,
			_root = root,
			_folder = folder,
			_pieces = {},
			_parts = {},
			_frames = {},
			_hubs = hubs,
			_room = {},
			-- Same definition as damage Profile.meshOrigin
			_meshOrigin = vector.create(0, -spec.cgHeight, (toRear - toFront) / 2),
			_headlights = {},
			_lights = nil,
			_braking = nil,
			_cockpit = Cockpit.new({}),
			_turns = {},
			_resting = true,
			_destroyed = false,
		} :: Fields,
		CarModel
	)
	buildPlaceholder(self, spec)

	-- Light sources sit on an attachment of the root and move with it.
	for side = -1, 1, 2 do
		local attachment = Instance.new("Attachment")
		attachment.Name = "Headlight"
		attachment.Position =
			Convert.studs(vector.create(side * spec.width * 0.36, 0.1, self._meshOrigin.z - spec.length / 2))
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Front
		light.Angle = 55
		light.Range = 60
		light.Brightness = 4
		light.Color = Materials.LIT.light_front.color
		light.Enabled = false
		light.Parent = attachment
		attachment.Parent = root
		table.insert(self._headlights, light)
	end

	task.spawn(function()
		local templates, reason = MeshLoader.load(vehicleId)
		if self._destroyed then
			return
		end
		if templates then
			clear(self)
			buildMeshes(self, templates)
			self._room = MeshLoader.wheelRoom(vehicleId)
			self._cockpit = Cockpit.new(MeshLoader.cockpit(vehicleId))
			self.eye = MeshLoader.eye(vehicleId)
			self.placeholder = false
		end
		self.placeholderReason = reason
		if onReady then
			onReady(self.placeholder, reason)
		end
	end)
	return self
end

function CarModel.setLights(self: CarModel, headlights: boolean, braking: boolean)
	if self._lights == headlights and self._braking == braking then
		return
	end
	self._lights, self._braking = headlights, braking
	for _, light in self._headlights do
		light.Enabled = headlights
	end
	for _, piece in self._pieces do
		if piece.material == "light_front" then
			Materials.apply(piece.part, "light_front", if headlights then Materials.LIT.light_front else nil)
		elseif piece.material == "light_rear" then
			local lit = if braking then Materials.LIT.brake elseif headlights then Materials.LIT.light_rear else nil
			Materials.apply(piece.part, "light_rear", lit)
		end
	end
end

--[[
	Steering wheel, needles and pedals of the own car in cockpit view. values: what the car does now (Cockpit.values);
	nil = everything at rest, which costs nothing from the second call on. Takes effect with the next update.
]]
function CarModel.setCockpit(self: CarModel, values: Cockpit.Values?, dt: number)
	if not values and self._resting then
		return
	end
	local cockpit = self._cockpit
	if not cockpit.entries[1] then
		return
	end
	cockpit:step(values, dt)
	self._resting = values == nil
	table.clear(self._turns)
	if not values then
		return
	end
	local byName: { [string]: number } = {}
	for i, entry in cockpit.entries do
		byName[entry.part] = i
	end
	for index, piece in self._pieces do
		local template = piece.template
		local at = template and byName[template.entry.name]
		if template and at then
			local axis = cockpit.entries[at].axis
			local pivot = CFrame.new(Convert.studs(template.pivot + self._meshOrigin))
			local turn = CFrame.fromAxisAngle(Vector3.new(axis[1], axis[2], axis[3]), cockpit.angles[at])
			self._turns[index] = pivot * turn * pivot:Inverse()
		end
	end
end

-- After a respawn or teleport: needles and pedals show the new values at once.
function CarModel.resetCockpit(self: CarModel)
	self._cockpit:reset()
end

-- Call once per rendered frame after writing `self.wheels`.
function CarModel.update(self: CarModel)
	local base = self._root.CFrame
	local steered: { CFrame }, rolling: { CFrame } = {}, {}
	for i, wheel in self.wheels do
		local room = if i <= 2 then self._room.front else self._room.rear
		local up = MeshCodec.wheelLift(room, wheel.steer, wheel.compression - self.staticCompression[i])
		local lift = vector.create(0, up, 0)
		steered[i] = base * CFrame.new(Convert.studs(self._hubs[i] + lift)) * CFrame.Angles(0, -wheel.steer, 0)
		rolling[i] = steered[i] * CFrame.Angles(-(wheel.spin % (2 * math.pi)), 0, 0)
	end
	for i, piece in self._pieces do
		local corner = piece.corner
		if corner == 0 then
			local turn = self._turns[i]
			self._frames[i] = if turn then base * turn * piece.offset else base * piece.offset
		else
			self._frames[i] = (if piece.spins then rolling[corner] else steered[corner]) * piece.offset
			piece.part.Transparency = if self.wheels[corner].attached then piece.transparency else 1
		end
	end
	workspace:BulkMoveTo(self._parts, self._frames, Enum.BulkMoveMode.FireCFrameChanged)
end

function CarModel.destroy(self: CarModel)
	self._destroyed = true
	for _, light in self._headlights do
		if light.Parent then
			light.Parent:Destroy()
		end
	end
	self._folder:Destroy()
end

return CarModel
