--!strict
--[[
	Shows the water film of the simulation on the ground parts of the world. Every part gets the look of
	film * exposure, the same product the tires feel. The look has steps of 0.05 mm; a change runs outwards from the
	camera with a fixed number of parts per frame, so that rain never costs a long frame.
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

type Entry = { part: BasePart, color: Color3, reflectance: number, exposure: number, shiny: boolean, level: number }
type Cell = { center: vector, entries: { Entry }, distance: number }
type Fields = {
	_cells: { [string]: Cell },
	_known: { [Instance]: boolean },
	_order: { Cell },
	_cell: number, -- place in the running sweep
	_entry: number,
	_exposure: (vector) -> number,
	_connections: { RBXScriptConnection },
	_done: number?, -- level of the last complete sweep
	_from: vector, -- camera at its start
}
export type WetRoad = typeof(setmetatable({} :: Fields, WetRoad))

local function add(self: WetRoad, item: Instance)
	if self._known[item] or not item:IsA("BasePart") then
		return
	end
	local kind = item:GetAttribute(SurfaceTags.DAMAGE)
	if type(kind) ~= "string" or not GROUND[kind] or item:GetAttribute(SurfaceTags.WATER) then
		return
	end
	self._known[item] = true
	local position = Convert.meters(item.Position)
	local x, z = position.x // CELL, position.z // CELL
	local key = `{x}:{z}`
	local cell = self._cells[key]
	if not cell then
		cell = { center = vector.create((x + 0.5) * CELL, 0, (z + 0.5) * CELL), entries = {}, distance = 0 }
		self._cells[key] = cell
	end
	table.insert(cell.entries, {
		part = item,
		color = item.Color,
		reflectance = item.Reflectance,
		exposure = self._exposure(position),
		shiny = SHINY[item.Material] == true,
		level = 0,
	})
	self._done = nil
end

-- `exposure`: share of the open sky at a place, `Weather.exposure`.
function WetRoad.new(world: Instance, exposure: (vector) -> number): WetRoad
	local self: WetRoad = setmetatable(
		{
			_cells = {},
			_known = setmetatable({}, { __mode = "k" }) :: any,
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
	if self._cell > #self._order then
		if self._done == level and vector.magnitude(flat(camera) - self._from) < CELL then
			return
		end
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
			local c = entry.color
			entry.part.Color = Color3.new(c.R * dark, c.G * dark, c.B * dark)
			if entry.shiny then
				entry.part.Reflectance = entry.reflectance + shine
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
