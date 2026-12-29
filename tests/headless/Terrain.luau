--!nonstrict
--!native
--[[
	Headless stand-in, NOT Roblox: terrain as the height of the topmost voxel of every column, bilinear in between.
	Real terrain is a smoothed voxel surface that can differ by a fraction of a voxel. Only wheel rays and other
	raycasts see it; bodies do not touch it. Clients read the server's data without delay unless `Network.streaming` is set (Streaming.luau).
]]
local Terrain = {}

local CHUNK = 64
local SIZE = 4 -- studs
local LIMIT = 4194304 -- voxels per call

function Terrain.new(): any
	return { chunks = {}, written = 0 }
end

local function key(x: number, z: number): number
	return (x // CHUNK) * 65536 + z // CHUNK
end

function Terrain.write(self: any, low: vector, size: vector, channels: any, enums: any)
	for _, v in { low.x, low.y, low.z, size.x, size.y, size.z } do
		if v % SIZE ~= 0 then
			error("WriteVoxelChannels: the region is not aligned to the voxel grid", 4)
		end
	end
	local nx, ny, nz = size.x / SIZE, size.y / SIZE, size.z / SIZE
	if nx * ny * nz > LIMIT then
		error("WriteVoxelChannels: region is too large", 4)
	end
	local material, solid = channels.SolidMaterial, channels.SolidOccupancy
	for name, data in channels do
		if not table.find({ "SolidMaterial", "SolidOccupancy", "LiquidOccupancy" }, name) then
			error(`WriteVoxelChannels: unknown channel {name}`, 4)
		end
		local fits = #data == nx
		for _, slice in data do
			fits = fits and #slice == ny
			for _, row in slice do
				fits = fits and #row == nz
			end
		end
		if not fits then
			error(`WriteVoxelChannels: {name} does not have {nx} x {ny} x {nz} entries`, 4)
		end
	end
	if not material or not solid then
		error("stand-in: terrain without solid channels is not modelled", 4)
	end
	local touched = {}
	local vx, vy, vz = low.x / SIZE, low.y / SIZE, low.z / SIZE
	for x = 1, nx do
		for z = 1, nz do
			local height, kind = -math.huge, nil
			for y = ny, 1, -1 do
				local share = solid[x][y][z]
				if share > 0 then
					kind = material[x][y][z]
					if share > 1 or kind == enums.Material.Air or kind == enums.Material.Water then
						error("WriteVoxelChannels: solid occupancy needs a solid material and at most 1", 4)
					end
					height = (vy + y - 1 + share) * SIZE
					break
				end
			end
			local cx, cz = vx + x - 1, vz + z - 1
			local chunk = self.chunks[key(cx, cz)]
			if not chunk then
				chunk = { heights = table.create(CHUNK * CHUNK, -math.huge), materials = {}, version = 0 }
				self.chunks[key(cx, cz)] = chunk
			end
			local index = (cz % CHUNK) * CHUNK + cx % CHUNK + 1
			chunk.heights[index], chunk.materials[index] = height, kind
			touched[chunk] = true
		end
	end
	for chunk in touched do
		chunk.version += 1
	end
	self.written += nx * ny * nz
end

local function column(self: any, x: number, z: number): (number, any)
	local chunk = self.chunks[key(x, z)]
	if not chunk then
		return -math.huge, nil
	end
	local index = (z % CHUNK) * CHUNK + x % CHUNK + 1
	return chunk.heights[index], chunk.materials[index]
end

-- Height in studs, -inf without terrain
function Terrain.height(self: any, x: number, z: number): number
	local fx, fz = x / SIZE - 0.5, z / SIZE - 0.5
	local i, j = fx // 1, fz // 1
	local tx, tz = fx - i, fz - j
	local a, b = column(self, i, j), column(self, i + 1, j)
	local c, d = column(self, i, j + 1), column(self, i + 1, j + 1)
	if math.min(a, b, c, d) == -math.huge then
		return math.max((column(self, x // SIZE, z // SIZE)))
	end
	return (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz
end

-- Fraction of `direction`, normal, material. Rays from below see nothing.
function Terrain.ray(self: any, origin: vector, direction: vector): (number?, vector?, any)
	if next(self.chunks) == nil then
		return nil
	end
	local function above(t: number): number
		return origin.y + direction.y * t - Terrain.height(self, origin.x + direction.x * t, origin.z + direction.z * t)
	end
	if not (above(0) > 0) then
		return nil
	end
	local flat = math.sqrt(direction.x ^ 2 + direction.z ^ 2)
	local steps = math.ceil(flat / 2) + 1
	local last = 0
	for k = 1, steps do
		local t = k / steps
		if above(t) <= 0 then
			local low, high = last, t
			for _ = 1, 24 do
				local middle = (low + high) / 2
				if above(middle) > 0 then
					low = middle
				else
					high = middle
				end
			end
			local x, z = origin.x + direction.x * high, origin.z + direction.z * high
			local dx = Terrain.height(self, x + 1, z) - Terrain.height(self, x - 1, z)
			local dz = Terrain.height(self, x, z + 1) - Terrain.height(self, x, z - 1)
			local _, material = column(self, x // SIZE, z // SIZE)
			return high, vector.normalize(vector.create(-dx / 2, 1, -dz / 2)), material
		end
		last = t
	end
	return nil
end

return Terrain
