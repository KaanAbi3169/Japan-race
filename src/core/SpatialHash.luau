--!strict
--[[
	2D grid (x, z) for "what is near this point". Items are circles; radius 0 = point.
	Every item lives in exactly one cell (its centre) and queries grow by the largest radius present, so
	results cannot contain duplicates. A few very large items make all queries slower: keep those in another grid.
]]
local SpatialHash = {}

export type SpatialHash<T> = {
	insert: (self: SpatialHash<T>, item: T, x: number, z: number, radius: number?) -> (),
	move: (self: SpatialHash<T>, item: T, x: number, z: number) -> (),
	remove: (self: SpatialHash<T>, item: T) -> boolean,
	-- Items whose circle touches the query circle (border included), in no particular order.
	-- Pass a table as `out` to reuse it; it is cleared first.
	queryRadius: (self: SpatialHash<T>, x: number, z: number, radius: number, out: { T }?) -> { T },
	count: (self: SpatialHash<T>) -> number,
}
type Entry = { item: any, x: number, z: number, radius: number, key: number, slot: number, index: number }
type Self = {
	_cellSize: number,
	_cells: { [number]: { Entry } },
	_spare: { { Entry } }, -- emptied cells for reuse
	_entries: { Entry }, -- dense list of everything
	_byItem: { [any]: Entry },
	_maxRadius: number,
	_maxCount: number, -- items that have exactly _maxRadius
}

local LIMIT = 2 ^ 25 -- cells per direction; keys stay exact integers below 2^53
local STRIDE = 2 ^ 26
local MAX_SPARE = 256

local methods = {}
local metatable = { __index = methods }

local function keyAt(self: Self, x: number, z: number): number
	local cx, cz = math.floor(x / self._cellSize), math.floor(z / self._cellSize)
	if not (math.abs(cx) < LIMIT and math.abs(cz) < LIMIT) then -- also catches NaN
		error(`position ({x}, {z}) is outside the grid`, 3)
	end
	return (cx + LIMIT) * STRIDE + cz + LIMIT
end

local function link(self: Self, entry: Entry, key: number)
	local cell = self._cells[key]
	if not cell then
		cell = table.remove(self._spare) or {}
		self._cells[key] = cell
	end
	table.insert(cell, entry)
	entry.key = key
	entry.slot = #cell
end

local function unlink(self: Self, entry: Entry)
	local cell = self._cells[entry.key]
	local last = table.remove(cell) :: Entry
	if last ~= entry then
		cell[entry.slot] = last
		last.slot = entry.slot
	end
	if #cell == 0 then
		self._cells[entry.key] = nil
		if #self._spare < MAX_SPARE then
			table.insert(self._spare, cell)
		end
	end
end

local function find(self: Self, item: any): Entry
	local entry = self._byItem[item]
	if not entry then
		error("item is not in the grid", 3)
	end
	return entry
end

function methods.insert(self: Self, item: any, x: number, z: number, radius: number?)
	local r = radius or 0
	assert(item ~= nil and item == item, "item must not be nil or NaN")
	assert(self._byItem[item] == nil, "item is already in the grid")
	assert(r >= 0 and r < math.huge, "radius must be finite and not negative")
	local key = keyAt(self, x, z)
	local entry: Entry = { item = item, x = x, z = z, radius = r, key = key, slot = 0, index = #self._entries + 1 }
	link(self, entry, key)
	self._entries[entry.index] = entry
	self._byItem[item] = entry
	if r > self._maxRadius then
		self._maxRadius, self._maxCount = r, 1
	elseif r == self._maxRadius then
		self._maxCount += 1
	end
end

function methods.move(self: Self, item: any, x: number, z: number)
	local entry = find(self, item)
	local key = keyAt(self, x, z)
	entry.x, entry.z = x, z
	if key ~= entry.key then
		unlink(self, entry)
		link(self, entry, key)
	end
end

function methods.remove(self: Self, item: any): boolean
	local entry = self._byItem[item]
	if not entry then
		return false
	end
	unlink(self, entry)
	self._byItem[item] = nil
	local last = table.remove(self._entries) :: Entry
	if last ~= entry then
		self._entries[entry.index] = last
		last.index = entry.index
	end
	if entry.radius == self._maxRadius then
		self._maxCount -= 1
		if self._maxCount == 0 then -- the last of the largest items is gone
			local largest, count = 0, 0
			for _, other in self._entries do
				if other.radius > largest then
					largest, count = other.radius, 1
				elseif other.radius == largest then
					count += 1
				end
			end
			self._maxRadius, self._maxCount = largest, count
		end
	end
	return true
end

local function collect(entries: { Entry }, x: number, z: number, radius: number, out: { any })
	for _, entry in entries do
		local dx, dz, reach = entry.x - x, entry.z - z, radius + entry.radius
		if dx * dx + dz * dz <= reach * reach then
			table.insert(out, entry.item)
		end
	end
end

function methods.queryRadius(self: Self, x: number, z: number, radius: number, out: { any }?): { any }
	assert(math.abs(x) < math.huge and math.abs(z) < math.huge and radius >= 0, "invalid query")
	local result = out or {}
	table.clear(result)
	local size, reach = self._cellSize, radius + self._maxRadius
	local x0, x1 = math.floor((x - reach) / size), math.floor((x + reach) / size)
	local z0, z1 = math.floor((z - reach) / size), math.floor((z + reach) / size)
	local inGrid = x0 > -LIMIT and x1 < LIMIT and z0 > -LIMIT and z1 < LIMIT
	-- Outside the grid cell indices lose precision and a loop over them may never end.
	if not inGrid or (x1 - x0 + 1) * (z1 - z0 + 1) >= #self._entries then
		collect(self._entries, x, z, radius, result) -- also cheaper than visiting mostly empty cells
		return result
	end
	for cx = x0, x1 do
		for cz = z0, z1 do
			local cell = self._cells[(cx + LIMIT) * STRIDE + cz + LIMIT]
			if cell then
				collect(cell, x, z, radius, result)
			end
		end
	end
	return result
end

function methods.count(self: Self): number
	return #self._entries
end

-- Good cell size: about the typical query radius.
function SpatialHash.new<T>(cellSize: number): SpatialHash<T>
	assert(cellSize > 0 and cellSize < math.huge, "cellSize must be positive")
	local self: Self =
		{ _cellSize = cellSize, _cells = {}, _spare = {}, _entries = {}, _byItem = {}, _maxRadius = 0, _maxCount = 0 }
	return setmetatable(self, metatable) :: any
end

return SpatialHash
