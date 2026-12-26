--!strict
--[[
	Everything of signals and railway that lights up or moves: lenses, crossing lamps, barrier arms and the train.
	Local parts, driven by nothing but the shared clock, so every client shows what the traffic of the server obeys.

	  local view = SignalView.new(net)
	  view:update(time, camera)      every frame: shared time (s), position of the camera (studs)

	Nothing here collides. Poles, posts and housings are built by the server from the same records (SignalParts).
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local RoadTypes = require("@game/ReplicatedStorage/Redline/world/roads/RoadTypes")
local SignalParts = require("@game/ReplicatedStorage/Redline/world/traffic/SignalParts")
local Signals = require("@game/ReplicatedStorage/Redline/world/traffic/Signals")
local Train = require("@game/ReplicatedStorage/Redline/world/traffic/Train")

local SignalView = {}
SignalView.__index = SignalView

local NEAR = 250 -- m, up to here signals and crossings are shown
local FAR_TRAIN = 700 -- m, the train crosses open fields
local FLASH = 0.5 -- s per lamp of a crossing: 1 Hz
local DEPTH = 0.05 -- m, how far a lens stands out
local ARM = vector.create(0, 0.13, 0.08) -- m, section of a barrier arm

local rgb = Color3.fromRGB
type Pair = { lit: Color3, dark: Color3 }
local LENS: { [string]: Pair } = {
	green = { lit = rgb(40, 235, 180), dark = rgb(16, 52, 44) },
	amber = { lit = rgb(255, 178, 40), dark = rgb(62, 46, 16) },
	red = { lit = rgb(255, 48, 36), dark = rgb(64, 18, 16) },
}
local TRAIN: { [Train.Role]: Color3 } = {
	body = rgb(226, 222, 206),
	window = rgb(34, 40, 46),
	stripe = rgb(178, 62, 44),
	roof = rgb(150, 152, 150),
	under = rgb(44, 44, 46),
	front = rgb(255, 246, 224),
	rear = rgb(255, 42, 30),
}

type Lamp = { part: Part, look: Pair, lit: boolean }
type Head = { group: number, lamps: { [string]: Lamp }, shown: string? }
type Arm = { pivot: CFrame, parts: { Part }, offsets: { CFrame } }
type Site = {
	node: number,
	position: vector,
	folder: Folder,
	shown: boolean,
	heads: { Head },
	flashers: { { Lamp } },
	arms: { Arm },
	lowered: number, -- as the arms stand now
}
type Fields = {
	_program: Signals.Program,
	_root: Folder,
	_sites: { Site },
	_trainFolder: Folder,
	_cars: { { parts: { Part }, offsets: { CFrame } } },
	_trainShown: boolean,
	_parts: { BasePart },
	_frames: { CFrame },
}
export type SignalView = typeof(setmetatable({} :: Fields, SignalView))

local function newPart(name: string, size: vector, color: Color3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = Convert.studs(size)
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = parent
	return part
end

-- A round lens on a face; the axis of a cylinder is its x axis.
local function newLamp(at: vector, face: SignalParts.Frame, diameter: number, look: Pair, parent: Instance): Lamp
	local part = newPart("Lens", vector.create(DEPTH, diameter, diameter), look.dark, parent)
	part.Shape = Enum.PartType.Cylinder
	part.CFrame = Convert.frame(at, face.back, face.up, -face.right)
	return { part = part, look = look, lit = false }
end

local function light(lamp: Lamp, on: boolean)
	if lamp.lit ~= on then
		lamp.lit = on
		lamp.part.Color = if on then lamp.look.lit else lamp.look.dark
		lamp.part.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
	end
end

local function siteFor(sites: { Site }, byNode: { [number]: Site }, net: RoadTypes.Network, node: number): Site
	local site = byNode[node]
	if not site then
		local folder = Instance.new("Folder")
		folder.Name = net.nodes[node].id
		site = {
			node = node,
			position = net.nodes[node].position,
			folder = folder,
			shown = false,
			heads = {},
			flashers = {},
			arms = {},
			lowered = -1,
		}
		byNode[node] = site
		table.insert(sites, site)
	end
	return site
end

local function newArm(gate: SignalParts.Gate, parent: Instance): Arm
	local pivot = gate.pivot
	local arm: Arm =
		{ pivot = Convert.frame(pivot.position, pivot.right, pivot.up, pivot.back), parts = {}, offsets = {} }
	local function add(from: number, to: number, grow: number, color: Color3)
		local size = vector.create(to - from, ARM.y + grow, ARM.z + grow)
		table.insert(arm.parts, newPart("BarrierArm", size, color, parent))
		table.insert(arm.offsets, CFrame.new(Convert.studs(vector.create((from + to) / 2, 0, 0))))
	end
	add(0, gate.length, 0, rgb(236, 196, 40))
	for i = 1, 3 do
		local at = gate.length * (i / 3 - 1 / 6)
		add(at - 0.25, at + 0.25, 0.01, rgb(30, 30, 32))
	end
	return arm
end

function SignalView.new(net: RoadTypes.Network): SignalView
	local root = Instance.new("Folder")
	root.Name = "Signals"
	root.Parent = workspace
	local records = SignalParts.generate(net)
	local sites: { Site }, byNode: { [number]: Site } = {}, {}
	for _, head in records.heads do
		local site = siteFor(sites, byNode, net, head.node)
		local lamps: { [string]: Lamp } = {}
		local lenses: { [string]: vector } = { green = head.green, amber = head.amber, red = head.red }
		for name, at in lenses do
			lamps[name] = newLamp(at, head.frame, SignalParts.LENS, LENS[name], site.folder)
		end
		table.insert(site.heads, { group = head.group, lamps = lamps })
	end
	for _, crossing in records.crossings do
		local site = siteFor(sites, byNode, net, crossing.node)
		for _, pair in crossing.lamps do
			local lamps: { Lamp } = {}
			for i, frame in pair do
				lamps[i] = newLamp(frame.position, frame, SignalParts.CROSSING_LENS, LENS.red, site.folder)
			end
			table.insert(site.flashers, lamps)
		end
		for _, gate in crossing.gates do
			table.insert(site.arms, newArm(gate, site.folder))
		end
	end

	local trainFolder = Instance.new("Folder")
	trainFolder.Name = "Train"
	local cars = {}
	for i, pieces in Train.PIECES do
		local parts: { Part }, offsets: { CFrame } = {}, {}
		for k, piece in pieces do
			local part = newPart("Train", piece.size, TRAIN[piece.role], trainFolder)
			part.CastShadow = piece.role == "body"
			if piece.role == "front" or piece.role == "rear" then
				part.Material = Enum.Material.Neon
			end
			parts[k], offsets[k] = part, CFrame.new(Convert.studs(piece.center))
		end
		cars[i] = { parts = parts, offsets = offsets }
	end
	return setmetatable(
		{
			_program = Signals.new(net),
			_root = root,
			_sites = sites,
			_trainFolder = trainFolder,
			_cars = cars,
			_trainShown = false,
			_parts = {},
			_frames = {},
		} :: Fields,
		SignalView
	)
end

local function updateSite(self: SignalView, site: Site, time: number)
	for _, head in site.heads do
		local aspect = Signals.aspect(self._program, site.node, head.group, time)
		if aspect ~= head.shown then
			head.shown = aspect
			for name, lamp in head.lamps do
				light(lamp, name == aspect)
			end
		end
	end
	if #site.arms == 0 then
		return
	end
	local ringing = Signals.barrier(self._program, site.node, time) ~= "open"
	local turn = 1 + time // FLASH % 2
	for _, lamps in site.flashers do
		for i, lamp in lamps do
			light(lamp, ringing and i == turn)
		end
	end
	local lowered = Signals.arm(self._program, site.node, time)
	if lowered ~= site.lowered then
		site.lowered = lowered
		local swing = CFrame.Angles(0, 0, (1 - lowered) * math.pi / 2)
		for _, arm in site.arms do
			local base = arm.pivot * swing
			for i, part in arm.parts do
				part.CFrame = base * arm.offsets[i]
			end
		end
	end
end

local function updateTrain(self: SignalView, time: number, camera: vector)
	local parts, frames = self._parts, self._frames
	table.clear(parts)
	table.clear(frames)
	local shown = false
	-- One track: at most one service is on the map
	for service = 1, #self._program.services do
		for i, car in self._cars do
			local at = Train.car(self._program, service, i, time)
			if at then
				shown = shown or vector.magnitude(at.position - camera) < FAR_TRAIN
				local base = Convert.frame(at.position, at.right, at.up, at.back)
				for k, part in car.parts do
					table.insert(parts, part)
					table.insert(frames, base * car.offsets[k])
				end
			end
		end
	end
	if shown ~= self._trainShown then
		self._trainShown = shown
		self._trainFolder.Parent = if shown then self._root else nil
	end
	if shown then
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function SignalView.update(self: SignalView, time: number, camera: Vector3)
	local eye = Convert.meters(camera)
	for _, site in self._sites do
		local near = vector.magnitude(site.position - eye) < NEAR
		if near then
			updateSite(self, site, time)
		end
		if near ~= site.shown then
			site.shown = near
			site.folder.Parent = if near then self._root else nil
		end
	end
	updateTrain(self, time, eye)
end

function SignalView.destroy(self: SignalView)
	for _, site in self._sites do
		site.folder:Destroy()
	end
	self._trainFolder:Destroy()
	self._root:Destroy()
end

return table.freeze(SignalView)
