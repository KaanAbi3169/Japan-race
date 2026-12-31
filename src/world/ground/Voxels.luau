--!strict
--!native
--[[
	Terrain voxels of a ground, chunk by chunk (pure). Only a shell below the surface is filled, enough that neighbouring
	columns always overlap. Heights become the occupancy of the topmost voxel.

	Arrays are ordered [x][y][z] as `Terrain:WriteVoxelChannels` expects them.
]]
local Ground = require("./Ground")

-- `lawn` and the rest are for grounds with a cover (Land.COVER); without them their place is taken by grass or earth.
export type Palette<T> = {
	air: T,
	grass: T,
	forest: T,
	rock: T,
	earth: T,
	bed: T,
	lawn: T?,
	paddy: T?,
	shingle: T?,
	canopy: T?,
}
export type Chunk<T> = {
	-- lowest corner in voxels, world position = voxel * SIZE
	x: number,
	y: number,
	z: number,
	ny: number,
	material: { { { T } } },
	solid: { { { number } } },
	liquid: { { { number } } }?,
}

local Voxels = {}

Voxels.SIZE = 1.12 -- m = 4 studs
Voxels.CHUNK = 64 -- voxels along x and z
local SIZE = Voxels.SIZE
local CHUNK = Voxels.CHUNK
local PER_STEP = 4 -- voxels per grid step
local SHELL = 3 -- voxels below the lowest neighbour
local OUT_OF_SIGHT = -math.huge

function Voxels.count(ground: Ground.Ground): (number, number)
	return ((ground.nx - 1) * PER_STEP) // CHUNK, ((ground.nz - 1) * PER_STEP) // CHUNK
end

-- Centre of a chunk in metres
function Voxels.center(ground: Ground.Ground, i: number, j: number): (number, number)
	return ground.x0 + (i + 0.5) * CHUNK * SIZE, ground.z0 + (j + 0.5) * CHUNK * SIZE
end

-- i, j from 0. The origin of the ground has to lie on the voxel grid.
function Voxels.chunk<T>(ground: Ground.Ground, i: number, j: number, palette: Palette<T>): Chunk<T>
	local nx, heights, water, cover = ground.nx, ground.heights, ground.water, ground.cover
	local kinds: { T } = {} -- by number of Land.COVER
	local canopy = (palette.canopy or palette.forest) :: T
	if cover then
		kinds = {
			palette.grass, -- meadow
			(palette.lawn or palette.grass) :: T,
			palette.forest, -- broad-leaved forest
			palette.earth, -- cedars: needles
			palette.earth, -- bamboo: dry leaves
			palette.grass, -- clearing
			(palette.paddy or palette.earth) :: T,
			palette.earth, -- vegetable field
			(palette.shingle or palette.earth) :: T,
			canopy,
		}
	end
	local cells = CHUNK // PER_STEP
	local gi, gj = i * cells, j * cells
	-- Heights of the columns with a border of one, in voxels
	local w = CHUNK + 2
	local top: { number } = table.create(w * w, 0)
	for z = 0, w - 1 do
		local fz = math.clamp(gj + (z - 0.5) / PER_STEP, 0, ground.nz - 1)
		local row = math.min(fz // 1, ground.nz - 2)
		local tz = fz - row
		for x = 0, w - 1 do
			local fx = math.clamp(gi + (x - 0.5) / PER_STEP, 0, nx - 1)
			local column = math.min(fx // 1, nx - 2)
			local tx = fx - column
			local a = row * nx + column + 1
			local h = (heights[a] * (1 - tx) + heights[a + 1] * tx) * (1 - tz)
				+ (heights[a + nx] * (1 - tx) + heights[a + nx + 1] * tx) * tz
			top[z * w + x + 1] = h / SIZE
		end
	end
	local low, high = math.huge, -math.huge
	for _, h in top do
		low, high = math.min(low, h), math.max(high, h)
	end
	local levels: { number } = table.create(CHUNK * CHUNK, OUT_OF_SIGHT)
	local wet = false
	for z = 0, CHUNK - 1 do
		local row = gj + (z + 0.5) // PER_STEP
		for x = 0, CHUNK - 1 do
			local a = row * nx + gi + (x + 0.5) // PER_STEP + 1
			local level = math.max(water[a], water[a + 1], water[a + nx], water[a + nx + 1]) / SIZE
			if level > top[(z + 1) * w + x + 2] then
				levels[z * CHUNK + x + 1] = level
				high = math.max(high, level)
				wet = true
			end
		end
	end
	local y0 = low // 1 - SHELL
	local ny = high // 1 - y0 + 2

	local material: { { { T } } } = {}
	local solid: { { { number } } } = {}
	local liquid: { { { number } } } = {}
	for x = 1, CHUNK do
		local materialX: { { T } } = {}
		local solidX: { { number } } = {}
		local liquidX: { { number } } = {}
		for y = 1, ny do
			materialX[y] = table.create(CHUNK, palette.air)
			solidX[y] = table.create(CHUNK, 0)
			if wet then
				liquidX[y] = table.create(CHUNK, 0)
			end
		end
		for z = 1, CHUNK do
			local index = z * w + x + 1
			local h = top[index]
			local west, east, north, south = top[index - 1], top[index + 1], top[index - w], top[index + w]
			local dx, dz = (east - west) / 2, (south - north) / 2
			local steep = dx * dx + dz * dz
			local level = levels[(z - 1) * CHUNK + x]
			local kind: T
			if level > OUT_OF_SIGHT then
				kind = palette.bed
			elseif steep > 0.9 then
				kind = palette.rock
			elseif steep > 0.42 and not cover then
				kind = palette.earth
			elseif cover then
				local ci = ((i * CHUNK + x - 0.5) * SIZE) // cover.step
				local cj = ((j * CHUNK + z - 0.5) * SIZE) // cover.step
				kind = kinds[buffer.readu8(cover.kinds, cj * cover.nx + ci)]
				if steep > 0.42 and kind ~= canopy then
					kind = palette.earth
				end
			else
				local wx = ground.x0 + (i * CHUNK + x) * SIZE
				local wz = ground.z0 + (j * CHUNK + z) * SIZE
				kind = if steep > 0.03 and math.noise(wx / 90, 3.3, wz / 90) > -0.15
					then palette.forest
					else palette.grass
			end
			local bottom = math.min(h, west, east, north, south) // 1 - SHELL - y0 + 1
			local last = h // 1 - y0 + 1 -- voxel that contains the surface
			for y = math.max(bottom, 1), last - 1 do
				materialX[y][z], solidX[y][z] = kind, 1
			end
			local part = h - h // 1
			if part > 0.004 then
				materialX[last][z], solidX[last][z] = kind, part
			end
			if level > OUT_OF_SIGHT then
				local surface = level // 1 - y0 + 1
				for y = last, surface do
					liquidX[y][z] = if y < surface then 1 else level - level // 1
				end
			end
		end
		material[x], solid[x], liquid[x] = materialX, solidX, liquidX
	end
	return {
		x = math.round(ground.x0 / SIZE) + i * CHUNK,
		y = y0,
		z = math.round(ground.z0 / SIZE) + j * CHUNK,
		ny = ny,
		material = material,
		solid = solid,
		liquid = if wet then liquid else nil,
	}
end

return table.freeze(Voxels)
