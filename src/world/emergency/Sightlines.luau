--!strict
--!native
--[[
	Can one see from here to there? Upright boxes (buildings) in a grid, and the terrain by its height function. Data
	only, no engine rays: the same answer in tests and on the server.
]]
local Primitives = require("../Primitives")

export type Box = {
	x: number, -- centre
	z: number,
	rx: number, -- unit vector along its width
	rz: number,
	halfWidth: number,
	halfDepth: number,
	low: number, -- m, heights
	high: number,
}
export type Height = (x: number, z: number) -> number
export type Sightlines = { cells: { [number]: { Box } }, height: Height? }

local Sightlines = {}

local CELL = 32 -- m
local WALL = 1.8 -- m; whatever is lower or narrower hides no car
local GROUND_STEP, GROUND_NEAR = 12, 24 -- m between samples of the terrain; closer than this nobody is behind a hill
local GROUND_COVER = 0.3 -- m the ground has to rise above the line

local function key(cx: number, cz: number): number
	return (cx + 4096) * 8192 + cz + 4096
end

function Sightlines.new(boxes: { Box }, height: Height?): Sightlines
	local cells: { [number]: { Box } } = {}
	for _, box in boxes do
		local ex = math.abs(box.rx) * box.halfWidth + math.abs(box.rz) * box.halfDepth
		local ez = math.abs(box.rz) * box.halfWidth + math.abs(box.rx) * box.halfDepth
		for cx = (box.x - ex) // CELL, (box.x + ex) // CELL do
			for cz = (box.z - ez) // CELL, (box.z + ez) // CELL do
				local k = key(cx, cz)
				local cell = cells[k] or {}
				cells[k] = cell
				table.insert(cell, box)
			end
		end
	end
	return { cells = cells, height = height }
end

-- The walls among the parts of a town.
function Sightlines.boxes(primitives: { Primitives.Primitive }): { Box }
	local boxes: { Box } = {}
	for _, p in primitives do
		local size = p.size
		local solid = p.shape == "box" and p.up.y > 0.99 and (p.group == "prop" or p.group == "barrier")
		if solid and size.y >= WALL and math.max(size.x, size.z) >= WALL then
			table.insert(boxes, {
				x = p.position.x,
				z = p.position.z,
				rx = p.right.x,
				rz = p.right.z,
				halfWidth = size.x / 2,
				halfDepth = size.z / 2,
				low = p.position.y - size.y / 2,
				high = p.position.y + size.y / 2,
			})
		end
	end
	return boxes
end

local function hits(box: Box, a: vector, d: vector): boolean
	local px, pz = a.x - box.x, a.z - box.z
	local from, to = 0, 1
	local function slab(start: number, along: number, half: number)
		if math.abs(along) < 1e-9 then
			if math.abs(start) > half then
				to = -1
			end
			return
		end
		local t0, t1 = (-half - start) / along, (half - start) / along
		from, to = math.max(from, math.min(t0, t1)), math.min(to, math.max(t0, t1))
	end
	slab(px * box.rx + pz * box.rz, d.x * box.rx + d.z * box.rz, box.halfWidth)
	slab(px * -box.rz + pz * box.rx, d.x * -box.rz + d.z * box.rx, box.halfDepth)
	slab(a.y - (box.low + box.high) / 2, d.y, (box.high - box.low) / 2)
	return from <= to
end

function Sightlines.clear(lines: Sightlines, a: vector, b: vector): boolean
	local d = b - a
	local flat = math.sqrt(d.x * d.x + d.z * d.z)
	if not (flat < 5000) then
		return false
	end
	-- Every cell the line touches in plan
	local cx, cz = a.x // CELL, a.z // CELL
	local ex, ez = b.x // CELL, b.z // CELL
	local sx, sz = if d.x > 0 then 1 else -1, if d.z > 0 then 1 else -1
	local dtx = if d.x ~= 0 then CELL / math.abs(d.x) else math.huge
	local dtz = if d.z ~= 0 then CELL / math.abs(d.z) else math.huge
	local tx = if d.x ~= 0 then ((cx + (if sx > 0 then 1 else 0)) * CELL - a.x) / d.x else math.huge
	local tz = if d.z ~= 0 then ((cz + (if sz > 0 then 1 else 0)) * CELL - a.z) / d.z else math.huge
	for _ = 0, math.abs(ex - cx) + math.abs(ez - cz) do
		local cell = lines.cells[key(cx, cz)]
		if cell then
			for _, box in cell do
				if hits(box, a, d) then
					return false
				end
			end
		end
		if tx < tz then
			cx += sx
			tx += dtx
		else
			cz += sz
			tz += dtz
		end
	end
	local height = lines.height
	if height and flat > GROUND_NEAR then
		local count = math.ceil(flat / GROUND_STEP)
		for i = 1, count - 1 do
			local p = a + d * (i / count)
			if height(p.x, p.z) > p.y + GROUND_COVER then
				return false
			end
		end
	end
	return true
end

return table.freeze(Sightlines)
