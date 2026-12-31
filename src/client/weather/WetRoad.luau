--!strict
--[[
	Shows the water film of the simulation on the ground parts of the world. Every part gets the look of
	film * exposure, the same product the tires feel. A part has one look, so the wettest place on it counts: a road that
	is wet for the tires never looks dry. The look has steps of 0.05 mm; a change runs outwards from the camera with a
	fixed number of parts per frame, so that rain never costs a long frame.
	Parts with their own water (attribute WaterDepth) already look wet and are left alone.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Look = require("./Look")
local SurfaceTags = require("@game/ReplicatedStorage/Redline/roblox/SurfaceTags")

local WetRoad = {}
WetRoad.__index = WetRoad

local CELL = 64 -- m
local RANGE = 600 -- m around the camera that is kept up to date
local WRITES, READS = 80, 600 -- parts per frame: changed, looked at
local GROUND = { ground = true, kerb = true } -- values of the attribute DamageMaterial
local SHINY = {
	[Enum.Material.Asphalt] = true,
	[Enum.Material.Concrete] = true,
	[Enum.Material.Pavement] = true,
	[Enum.Material.DiamondPlate] = true,
} :: { [Enum.Material]: boolean }

type Dry = { color: Color3, reflectance: number }
type Entry = { part: BasePart, dry: Dry, exposure: number, shiny: boolean, level: number } -- level -1 = unknown
type Cell = { center: vector, entries: { Entry }, distance: number }
type Fields = {
	_cells: { [string]: Cell },
	_known: { [Instance]: Entry },
	_dry: { [Instance]: Dry }, -- as built; a part that streams back in may still have its wet look
	_order: { Cell },
	_cell: number, -- place in the running sweep
	_entry: number,
	_exposure: (vector) -> number,
	_connections: { RBXScriptConnection },
	_done: number?, -- level of the last complete sweep
	_from: vector, -- camera at the start of the last sweep
}
export type WetRoad = typeof(setmetatable({} :: Fields, WetRoad))

-- Highest exposure on the top of a part. A road facet ends across the road, so its wettest place is a corner.
local function wettest(part: BasePart, exposure: (vector) -> number): number
	local frame, half = part.CFrame, part.Size / 2
	local highest = 0
	for _, x in { -half.X, half.X } do
		for _, z in { -half.Z, half.Z } do
			highest = math.max(highest, exposure(Convert.meters(frame * Vector3.new(x, half.Y, z))))
		end
	end
	return highest
end

local function add(self: WetRoad, item: Instance)
	if not item:IsA("BasePart") then
		return
	end
	local known = self._known[item]
	if known then
		-- Back before a sweep missed it: write its look again.
		known.level = -1
		self._done = nil
		return
	end
	local kind = item:GetAttribute(SurfaceTags.DAMAGE)
	if type(kind) ~= "string" or not GROUND[kind] or item:GetAttribute(SurfaceTags.WATER) then
		return
	end
	local seen = self._dry[item]
	local dry = seen or { color = item.Color, reflectance = item.Reflectance }
	self._dry[item] = dry
	local position = Convert.meters(item.Position)
	local x, z = position.x // CELL, position.z // CELL
	local key = `{x}:{z}`
	local cell = self._cells[key]
	if not cell then
		cell = { center = vector.create((x + 0.5) * CELL, 0, (z + 0.5) * CELL), entries = {}, distance = 0 }
		self._cells[key] = cell
	end
	local entry: Entry = {
		part = item,
		dry = dry,
		exposure = wettest(item, self._exposure),
		shiny = SHINY[item.Material] == true,
		level = if seen then -1 else 0,
	}
	self._known[item] = entry
	table.insert(cell.entries, entry)
	self._done = nil
end

-- `exposure`: share of the open sky at a place, `Weather.exposure`.
function WetRoad.new(world: Instance, exposure: (vector) -> number): WetRoad
	local self: WetRoad = setmetatable(
		{
			_cells = {},
			_known = {},
			_dry = setmetatable({}, { __mode = "k" }) :: any,
			_order = {},
			_cell = 1,
			_entry = 1,
			_exposure = exposure,
			_connections = {},
			_done = nil,
			_from = vector.zero,
		} :: Fields,
		WetRoad
	)
	table.insert(
		self._connections,
		world.DescendantAdded:Connect(function(item)
			add(self, item)
		end)
	)
	for i, item in world:GetDescendants() do
		add(self, item)
		if i % 2000 == 0 then
			task.wait()
		end
	end
	return self
end

local function flat(v: vector): vector
	return vector.create(v.x, 0, v.z)
end

local function sweepFrom(self: WetRoad, camera: vector)
	self._from = camera
	self._cell, self._entry = 1, 1
	table.clear(self._order)
	for _, cell in self._cells do
		cell.distance = vector.magnitude(cell.center - camera)
		if cell.distance < RANGE then
			table.insert(self._order, cell)
		end
	end
	table.sort(self._order, function(a: Cell, b: Cell): boolean
		return a.distance < b.distance
	end)
end

-- film: mm under open sky; camera in metres. Call once per frame.
function WetRoad.update(self: WetRoad, film: number, camera: vector)
	local level = Look.filmLevel(film)
	-- A camera that has moved on (or jumped) is served first, even if a sweep around the old place is running.
	local moved = vector.magnitude(flat(camera) - self._from) >= CELL
	local complete = self._cell > #self._order
	if complete and not moved and self._done == level then
		return
	elseif complete or moved then
		sweepFrom(self, flat(camera))
		self._done = level
	end
	local reads, writes = 0, 0
	while reads < READS and writes < WRITES do
		local cell = self._order[self._cell]
		if not cell then
			break
		end
		local entry = cell.entries[self._entry]
		if not entry then
			self._cell += 1
			self._entry = 1
			continue
		end
		reads += 1
		local wanted = Look.filmLevel(film * entry.exposure)
		if entry.part.Parent == nil then
			-- Streamed out: the last entry takes the place.
			self._known[entry.part] = nil
			cell.entries[self._entry] = cell.entries[#cell.entries]
			table.remove(cell.entries)
			continue
		elseif entry.level ~= wanted then
			writes += 1
			entry.level = wanted
			local dark, shine = Look.road(wanted)
			local c = entry.dry.color
			entry.part.Color = Color3.new(c.R * dark, c.G * dark, c.B * dark)
			if entry.shiny then
				entry.part.Reflectance = entry.dry.reflectance + shine
			end
		end
		self._entry += 1
	end
end

function WetRoad.destroy(self: WetRoad)
	for _, connection in self._connections do
		connection:Disconnect()
	end
end

return table.freeze(WetRoad)
