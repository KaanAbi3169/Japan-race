--!strict
--[[
	The plants of the district. The server only passes on where they stand; every device builds the squares around its
	camera from meshes it computes itself, a little per frame.

	  VegetationView.publish(planting, parent)      server, once
	  local view = VegetationView.new(parent, tier, world) client, yields until the data have arrived. `world`: folder
	                                                with the parts of the server
	  view:update(position)                         every frame, position of the camera (m)

	From near to far: trees with their undergrowth, trees, pieces of forest. Trunks are solid like those the server has
	built beside the roads, everything else lets cars through.
	Without EditableMesh (not enabled in a published place, no memory left) crowns are balls and small plants are missing.
]]
local Convert = require("./Convert")
local EncodingService = game:GetService("EncodingService")
local MeshCodec = require("./MeshCodec")
local MeshLoader = require("./MeshLoader")
local Shapes = require("../world/vegetation/Shapes")
local Species = require("../world/vegetation/Species")
local Vegetation = require("../world/vegetation/Vegetation")
local WorldBuilder = require("./WorldBuilder")

local VegetationView = {}
VegetationView.__index = VegetationView

VegetationView.FOLDER = "Vegetation"
VegetationView.COUNT = "Count" -- attribute: number of pieces
VegetationView.VISIBLE = "Plants" -- folder in the workspace

local PIECE = 190000 -- characters, a StringValue holds 200 000
local WORK = 0.0015 -- s per frame
local URGENT = 0.003 -- the same while a square closer than CLOSE is not finished
local CLOSE = 40 -- m
local AHEAD = Vegetation.CELL -- m, trunks of the server are seen this much farther than their crowns
local LATE = 10 -- m a square stays longer than it needs to, so that standing on a limit does not flicker
local MOVED = 5 -- m until distances are worked out again
local MOVED_FAR = 30 -- m, the same for large pieces of forest
local POOL = 400 -- parts kept per kind

type Stage = "forest" | "lone" | "ground" | "masses" | "bits"
local TRUNKS: { [string]: Stage } = {} -- by name of the part: the crowns that belong to it
for _, species in Species.KINDS do
	if species.bark then
		TRUNKS[species.bark] = species.stage
	end
end
local STAGES: { Stage } = { "forest", "lone", "ground", "masses", "bits" }
type Parts = { { part: BasePart, kind: string } }
type Square = {
	index: number,
	x: number, -- centre
	z: number,
	parts: { [Stage]: Parts? },
	served: { [BasePart]: Stage }, -- trunks of the server
	dark: { [Stage]: boolean? }, -- those of this stage are hidden
}
type Fields = {
	_planting: Vegetation.Planting,
	_ranges: Vegetation.Ranges,
	_folder: Folder,
	_squares: { [number]: Square }, -- by index of the planting
	_trunkRanges: { [Stage]: number }, -- m, how far the crowns of these trunks are seen
	_wanted: { [Stage]: boolean }, -- of the square in work
	_building: { square: Square, stage: Stage }?,
	_worker: thread?,
	_deadline: number,
	_urgent: boolean,
	_shownAt: vector?, -- where the camera was when trunks were last shown
	_nearAt: vector?, -- and where the near round began
	_position: vector,
	_templates: { [string]: BasePart },
	_free: { [string]: { BasePart } },
}
export type VegetationView = typeof(setmetatable({} :: Fields, VegetationView))

function VegetationView.publish(planting: Vegetation.Planting, parent: Instance)
	local text = Vegetation.text(Vegetation.write(planting))
	local folder = Instance.new("Folder")
	folder.Name = VegetationView.FOLDER
	local count = math.ceil(#text / PIECE)
	for i = 1, count do
		local value = Instance.new("StringValue")
		value.Name = tostring(i)
		value.Value = string.sub(text, (i - 1) * PIECE + 1, i * PIECE)
		value.Parent = folder
	end
	folder:SetAttribute(VegetationView.COUNT, count)
	folder.Parent = parent
end

local function receive(folder: Instance): Vegetation.Planting
	local pieces: { string } = {}
	for i = 1, folder:GetAttribute(VegetationView.COUNT) :: number do
		pieces[i] = (folder:WaitForChild(tostring(i)) :: StringValue).Value
	end
	local text = table.concat(pieces)
	local ok, data = pcall(function()
		return EncodingService:Base64Decode(buffer.fromstring(text))
	end)
	return Vegetation.read(if ok then data else MeshCodec.base64(text))
end

local function geometry(shape: Shapes.Shape): MeshCodec.Geometry
	local center = (shape.low + shape.high) / 2
	local positions, uvs, indices = {}, {}, {}
	for i, p in shape.positions do
		positions[i] = p - center
		uvs[i] = vector.zero
	end
	for i = 1, #positions // 3 do
		indices[i] = { 3 * i - 2, 3 * i - 1, 3 * i }
	end
	return { positions = positions, normals = shape.normals, uvs = uvs, indices = indices, center = center }
end

-- A ball in place of a crown
local function ball(name: string): BasePart
	local part = Instance.new("Part")
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = part
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	return part
end

local SMALL: { [string]: boolean } = {}
for _, species in Species.KINDS do
	if species.stage == "ground" then
		SMALL[species.mesh] = true
	end
end

-- Yields. The meshes have 20 to 160 triangles each.
local function makeTemplates(): { [string]: BasePart }
	local templates: { [string]: BasePart } = {}
	local failed = false
	for name, shape in Shapes.MESHES do
		local part: BasePart? = nil
		if not failed then
			local entry = { name = name, material = "plant", pivot = {}, vertices = 0, triangles = 0, chunks = {} }
			local source = { entry = entry, material = "plant" } :: any
			local mesh, reason = MeshLoader.variant(source, geometry(shape), function() end)
			part = mesh
			if not mesh then
				failed = true
				warn(`[plants] PLACEHOLDER crowns: {reason}`)
			end
		end
		if not part and not SMALL[name] then
			part = ball(name)
		end
		if part then
			part.Material = Enum.Material.SmoothPlastic
			part.CastShadow = not SMALL[name] and string.sub(name, 1, 4) ~= "far_"
			templates[name] = part
		end
	end
	return templates
end

local function take(self: VegetationView, name: string): BasePart?
	local free = self._free[name]
	if free and #free > 0 then
		return table.remove(free)
	end
	local source = self._templates[name]
	return if source then source:Clone() else nil
end

local function rest(self: VegetationView)
	if os.clock() > self._deadline + (if self._urgent then URGENT - WORK else 0) then
		coroutine.yield()
	end
end

local function add(
	self: VegetationView,
	list: Parts,
	name: string,
	foot: vector,
	right: vector,
	up: vector,
	back: vector,
	scale: vector,
	tint: { number }
)
	local part = take(self, name)
	if part then
		table.insert(list, { part = part, kind = name })
		local shape = Shapes.MESHES[name]
		local center = (shape.low + shape.high) / 2 * scale
		part.Size = Convert.studs((shape.high - shape.low) * scale)
		part.CFrame = Convert.frame(foot + right * center.x + up * center.y + back * center.z, right, up, back)
		part.Color = Color3.fromRGB(tint[1], tint[2], tint[3])
		part.Parent = self._folder
	end
	rest(self)
end

local function addTrunks(self: VegetationView, list: Parts, plant: Vegetation.Plant)
	for _, trunk in Vegetation.trunks(plant) do
		local free = self._free[trunk.style]
		local part = if free and #free > 0 then table.remove(free) :: BasePart else WorldBuilder.createPart(trunk)
		table.insert(list, { part = part, kind = trunk.style })
		part.Size = Convert.studs(trunk.size)
		part.CFrame = Convert.frame(trunk.position, trunk.right, trunk.up, trunk.back)
		part.Parent = self._folder
		rest(self)
	end
end

local UP = vector.create(0, 1, 0)

local function fill(self: VegetationView, square: Square, stage: Stage, list: Parts)
	local cell = Vegetation.decode(self._planting, square.index)
	if not cell then
		return
	end
	if stage == "masses" or stage == "bits" then
		for _, mass in cell.masses do
			if Vegetation.isBit(mass) ~= (stage == "bits") then
				continue
			end
			local right, back = Vegetation.axes(mass.up)
			add(self, list, mass.mesh, mass.position, right, mass.up, back, mass.size, mass.tint)
		end
		return
	end
	local plants = if stage == "forest" then cell.forest elseif stage == "lone" then cell.lone else cell.ground
	for i, plant in plants do
		if stage == "ground" and i % self._ranges.thin ~= 0 then
			continue
		end
		local species, foot = Species.KINDS[plant.species], plant.position
		local scale, turn, tint = Species.look(species, plant.byte, foot.x, foot.z)
		local c, s = math.cos(turn), math.sin(turn)
		add(
			self,
			list,
			Species.meshOf(species, plant.byte),
			foot,
			vector.create(c, 0, -s),
			UP,
			vector.create(s, 0, c),
			vector.one * scale,
			tint
		)
		if plant.edge and not plant.served then
			addTrunks(self, list, plant)
		end
	end
	if stage == "ground" then
		-- Inside of the forest trunks are seen from close by only.
		for _, plant in cell.forest do
			if not plant.edge and not plant.served then
				addTrunks(self, list, plant)
			end
		end
	end
end

-- At once: a solid trunk must never be invisible where a car may come.
local function showTrunks(square: Square, stage: Stage)
	square.dark[stage] = nil
	for part, of in square.served do
		if of == stage then
			part.Transparency = 0
		end
	end
end

-- Takes its time; `showTrunks` may come in between.
local function hideTrunks(self: VegetationView, square: Square, stage: Stage)
	square.dark[stage] = true
	local parts: { BasePart } = {}
	for part, of in square.served do
		if of == stage then
			table.insert(parts, part)
		end
	end
	for _, part in parts do
		if not square.dark[stage] then
			return
		elseif square.served[part] then
			part.Transparency = 1
		end
		rest(self)
	end
end

local function build(self: VegetationView, square: Square, stage: Stage)
	-- The list belongs to the square before the first part is in it: `update` finds everything after an error.
	local list: Parts = {}
	square.parts[stage] = list
	self._building = { square = square, stage = stage }
	fill(self, square, stage, list)
	self._building = nil
end

local function clear(self: VegetationView, square: Square, stage: Stage)
	local parts = square.parts[stage]
	square.parts[stage] = nil
	for _, item in parts or {} do
		local free = self._free[item.kind] or {}
		self._free[item.kind] = free
		if #free < POOL then
			item.part.Parent = nil
			table.insert(free, item.part)
		else
			item.part:Destroy()
		end
		rest(self)
	end
end

local function distanceTo(square: Square, position: vector): number
	local half = Vegetation.CELL / 2
	local dx = math.max(math.abs(square.x - position.x) - half, 0)
	local dz = math.max(math.abs(square.z - position.z) - half, 0)
	return math.sqrt(dx * dx + dz * dz)
end

local function within(square: Square, stage: Stage, distance: number, limit: number): boolean
	return distance < (if square.parts[stage] then limit + LATE else limit)
end

-- Brings one square to what the camera needs now. New things first, then the old ones go: a forest never vanishes for a
-- moment.
local function visit(self: VegetationView, square: Square)
	local ranges = self._ranges
	local distance = distanceTo(square, self._position)
	local parts, wanted = square.parts, self._wanted
	wanted.forest = within(square, "forest", distance, ranges.forest)
	wanted.lone = within(square, "lone", distance, ranges.lone)
	wanted.ground = within(square, "ground", distance, ranges.ground)
	wanted.masses = not wanted.forest and within(square, "masses", distance, ranges.masses)
	wanted.bits = not wanted.forest and within(square, "bits", distance, ranges.bits)
	for _, stage in STAGES do
		if wanted[stage] and not parts[stage] then
			self._urgent = distance < CLOSE
			build(self, square, stage)
			self._urgent = false
		end
	end
	for _, stage in STAGES do
		if not wanted[stage] and parts[stage] then
			clear(self, square, stage)
		end
	end
	for stage, range in self._trunkRanges do
		if not square.dark[stage] and next(square.served) and distance >= range + AHEAD + LATE then
			hideTrunks(self, square, stage)
		end
	end
end

-- Not left to the worker, which may be busy with crowns for many frames.
local function showNear(self: VegetationView, position: vector)
	local planting, cell = self._planting, Vegetation.CELL
	local reach = math.ceil((math.max(self._ranges.forest, self._ranges.lone) + AHEAD) / cell)
	local column, row = (position.x - planting.x0) // cell, (position.z - planting.z0) // cell
	for r = math.max(row - reach, 0), math.min(row + reach, planting.rows - 1) do
		for c = math.max(column - reach, 0), math.min(column + reach, planting.columns - 1) do
			local square = self._squares[r * planting.columns + c]
			if square and next(square.dark) then
				local distance = distanceTo(square, position)
				for stage, range in self._trunkRanges do
					if square.dark[stage] and distance < range + AHEAD then
						showTrunks(square, stage)
					end
				end
			end
		end
	end
end

local function hasMoved(self: VegetationView): boolean
	local from = self._nearAt
	return not from or vector.magnitude(self._position - from) > MOVED
end

-- The squares on ring `k` around a place, 0 is the square itself. False: the camera has moved, what is close comes first.
local function ring(self: VegetationView, column: number, row: number, k: number): boolean
	local planting, squares = self._planting, self._squares
	for r = math.max(row - k, 0), math.min(row + k, planting.rows - 1) do
		local step = if math.abs(r - row) == k then 1 else math.max(2 * k, 1)
		for c = column - k, column + k, step do
			local square = if c >= 0 and c < planting.columns then squares[r * planting.columns + c] else nil
			if square then
				visit(self, square)
				rest(self)
				if hasMoved(self) then
					return false
				end
			end
		end
	end
	return true
end

--[[
	Runs as a coroutine that `update` resumes, therefore nothing below may call an engine function that yields.
	Two rounds over the squares, both from the camera outwards and both within the time of the frame:
	  near   everything that changes close to the camera, again after every few metres
	  far    all squares, for the large pieces of forest and for what a jump left behind; goes on where it was interrupted
]]
local function work(self: VegetationView)
	local planting, cell = self._planting, Vegetation.CELL
	local ranges = self._ranges
	local near = math.ceil((math.max(ranges.lone, ranges.bits, ranges.forest) + LATE) / cell) + 1
	local last = math.max(planting.columns, planting.rows)
	local function place(at: vector): (number, number)
		return math.clamp((at.x - planting.x0) // cell, 0, planting.columns - 1),
			math.clamp((at.z - planting.z0) // cell, 0, planting.rows - 1)
	end
	local farAt: vector? = nil
	local k, column, row = 0, 0, 0
	local farK, farColumn, farRow = last + 1, 0, 0
	while true do
		local position = self._position
		if hasMoved(self) then
			self._nearAt, k = position, 0
			column, row = place(position)
		end
		if farK > last and (not farAt or vector.magnitude(position - farAt) > MOVED_FAR) then
			farAt, farK = position, 0
			farColumn, farRow = place(position)
		end
		if k <= near then
			k += if ring(self, column, row, k) then 1 else 0
		elseif farK <= last then
			farK += if ring(self, farColumn, farRow, farK) then 1 else 0
		else
			coroutine.yield()
		end
	end
end

-- Trunks of the server arrive up to the streaming radius and may stay beyond it, farther than devices show crowns. Out
-- there they are hidden, by distance only: whether the crowns are finished does not matter.
local function watchTrunks(self: VegetationView, world: Instance)
	local planting = self._planting
	local function squareOf(part: BasePart): Square?
		local at = Convert.meters(part.Position)
		local column, row = (at.x - planting.x0) // Vegetation.CELL, (at.z - planting.z0) // Vegetation.CELL
		return self._squares[row * planting.columns + column]
	end
	local function arrived(part: Instance)
		local stage = TRUNKS[part.Name]
		if not stage or not part:IsA("BasePart") then
			return
		end
		local square = squareOf(part)
		if square then
			square.served[part] = stage
			local far = distanceTo(square, self._position) >= self._trunkRanges[stage] + AHEAD
			if far then
				square.dark[stage] = true
			end
			part.Transparency = if far or square.dark[stage] then 1 else 0
		end
	end
	world.DescendantAdded:Connect(arrived)
	world.DescendantRemoving:Connect(function(part: Instance)
		if TRUNKS[part.Name] and part:IsA("BasePart") then
			local square = squareOf(part)
			if square then
				square.served[part] = nil
			end
		end
	end)
	for _, part in world:GetDescendants() do
		arrived(part)
	end
end

-- A telephone or tablet, also with a gamepad; a laptop with a touch screen has a mouse.
function VegetationView.tier(touch: boolean, mouse: boolean): Vegetation.Tier
	return if touch and not mouse then "low" else "high"
end

function VegetationView.new(parent: Instance, tier: Vegetation.Tier, world: Instance): VegetationView
	local planting = receive(parent:WaitForChild(VegetationView.FOLDER))
	local ranges = Vegetation.TIERS[tier]
	local folder = Instance.new("Folder")
	folder.Name = VegetationView.VISIBLE
	folder.Parent = workspace
	local squares: { [number]: Square } = {}
	for index in planting.cells do
		squares[index] = {
			index = index,
			x = planting.x0 + (index % planting.columns + 0.5) * Vegetation.CELL,
			z = planting.z0 + (index // planting.columns + 0.5) * Vegetation.CELL,
			parts = {},
			served = {},
			dark = {},
		}
	end
	local self = setmetatable(
		{
			_planting = planting,
			_ranges = ranges,
			_trunkRanges = { forest = ranges.forest, lone = ranges.lone } :: { [Stage]: number },
			_urgent = false,
			_folder = folder,
			_squares = squares,
			_wanted = {} :: any,
			_position = vector.zero,
			_deadline = 0,
			_templates = makeTemplates(),
			_free = {},
		} :: Fields,
		VegetationView
	)
	watchTrunks(self, world)
	return self
end

function VegetationView.update(self: VegetationView, position: vector)
	self._position = position
	local shownAt = self._shownAt
	if not shownAt or vector.magnitude(position - shownAt) > MOVED then
		self._shownAt = position
		showNear(self, position)
	end
	self._deadline = os.clock() + WORK
	local worker = self._worker
	if not worker then
		worker = coroutine.create(work)
		self._worker = worker
	end
	local ok, problem = coroutine.resume(worker :: thread, self)
	if not ok then
		self._worker = nil
		self._nearAt = nil
		self._urgent = false
		warn(`[plants] {problem}`)
		-- Nothing half built stays, and the square stays without this stage until it is far away.
		local broken = self._building
		self._building = nil
		if broken then
			for _, item in broken.square.parts[broken.stage] or {} do
				item.part:Destroy()
			end
			broken.square.parts[broken.stage] = {}
			showTrunks(broken.square, broken.stage)
		end
	end
end

return table.freeze(VegetationView)
