--!strict
--!native
--[[
	Height of the natural ground around a road network, as a grid (pure, metres, deterministic).

	Fixed points: a strip along every road, junction and lot lies a little below the pavement, the railway and the river
	bed with its banks have their own heights, and the border of the map has the heights given in the plan. Everything in
	between is a membrane stretched over these points (Laplace equation), so slopes always connect the hairpins of a
	pass without a step. Hills are added only away from roads.

	The strip is wide enough that no interpolated point below the pavement can touch it. Bridges leave the ground free.
]]
local Alignment = require("../roads/Alignment")
local RoadNetwork = require("../roads/RoadNetwork")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")

export type Border = { x: number, z: number, y: number }
export type Plan = {
	x0: number,
	z0: number,
	nx: number, -- grid points
	nz: number,
	border: { Border }, -- closed polygon around the map, heights in between are linear
	hills: number, -- m, height of the hills far from roads
	seed: number,
}
-- Kinds of ground on a finer grid, numbers of Land.COVER. Only the material depends on it, never the shape.
export type Cover = { x0: number, z0: number, step: number, nx: number, kinds: buffer }
export type Ground = {
	plan: Plan,
	x0: number,
	z0: number,
	nx: number,
	nz: number,
	step: number,
	heights: { number }, -- row by row along x
	water: { number }, -- height of the water surface, -math.huge where there is none
	cover: Cover?,
}

local Ground = {}

Ground.STEP = 4.48 -- m, four terrain voxels
-- m below the pavement. Terrain made of voxels follows a slope only roughly, hence more room outside the flat town.
Ground.MARGIN = { town = 0.35, open = 0.6 }
local STEP = Ground.STEP
local REACH = STEP * math.sqrt(2) + 0.1 -- every grid point that takes part in a height below the pavement
local SAMPLE = 1.5 -- m
local RIVER_DEPTH = 2.4
local BANK = 0.9 -- m above the water
local BED_EDGE = 5 -- m from the edge of the river to the full depth
local RAIL_HALF, RAIL_BELOW = 5, 0.5
local RAIL_TUNNEL = 90 -- m inside the map edge where the railway goes underground
local TOWN = { main = true, street = true, alley = true }

local function borderHeight(border: { Border }, x: number, z: number): number
	local best, height = math.huge, 0
	for i, a in border do
		local b = border[i % #border + 1]
		local dx, dz = b.x - a.x, b.z - a.z
		local t = math.clamp(((x - a.x) * dx + (z - a.z) * dz) / (dx * dx + dz * dz), 0, 1)
		local ex, ez = a.x + dx * t - x, a.z + dz * t - z
		local d = ex * ex + ez * ez
		if d < best then
			best, height = d, a.y + (b.y - a.y) * t
		end
	end
	return height
end

--[[
	One membrane per resolution, from coarse to fine: the coarse ones carry the large shapes, so a few sweeps per
	level are enough. fixed[i] = height or false.
]]
local function stretch(fixed: { number | false }, nx: number, nz: number): { number }
	local h: { number }
	if nx > 12 and nz > 12 then
		local cx, cz = (nx + 1) // 2, (nz + 1) // 2
		local coarse: { number | false } = table.create(cx * cz, false)
		for j = 0, cz - 1 do
			for i = 0, cx - 1 do
				local sum, count = 0, 0
				for dj = 0, 1 do
					for di = 0, 1 do
						local x, z = i * 2 + di, j * 2 + dj
						local value = if x < nx and z < nz then fixed[z * nx + x + 1] else false
						if value then
							sum += value :: number
							count += 1
						end
					end
				end
				coarse[j * cx + i + 1] = if count > 0 then sum / count else false
			end
		end
		local low = stretch(coarse, cx, cz)
		h = table.create(nx * nz, 0)
		for z = 0, nz - 1 do
			-- coarse point i lies at 2 i + 0.5 on the fine grid
			local fz = math.clamp((z - 0.5) / 2, 0, cz - 1)
			local j = math.min(fz // 1, cz - 2)
			local tz = fz - j
			for x = 0, nx - 1 do
				local fx = math.clamp((x - 0.5) / 2, 0, cx - 1)
				local i = math.min(fx // 1, cx - 2)
				local tx = fx - i
				local a = j * cx + i + 1
				h[z * nx + x + 1] = (low[a] * (1 - tx) + low[a + 1] * tx) * (1 - tz)
					+ (low[a + cx] * (1 - tx) + low[a + cx + 1] * tx) * tz
			end
		end
	else
		local sum, count = 0, 0
		for _, value in fixed do
			if value then
				sum += value
				count += 1
			end
		end
		h = table.create(nx * nz, sum / math.max(count, 1))
	end
	for i, value in fixed do
		if value then
			h[i] = value
		end
	end
	local sweeps = if nx > 200 then 12 elseif nx > 40 then 40 else 200
	for _ = 1, sweeps do
		for z = 1, nz - 2 do
			local row = z * nx
			for i = row + 2, row + nx - 1 do
				if not fixed[i] then
					local mean = (h[i - 1] + h[i + 1] + h[i - nx] + h[i + nx]) * 0.25
					h[i] += (mean - h[i]) * 1.5
				end
			end
		end
	end
	return h
end

-- The railway leaves the map to the west and east through tunnels.
function Ground.isTunnel(plan: Plan, x: number): boolean
	return x < plan.x0 + RAIL_TUNNEL or x > plan.x0 + (plan.nx - 1) * STEP - RAIL_TUNNEL
end

function Ground.build(net: RoadTypes.Network, plan: Plan): Ground
	local nx, nz, x0, z0 = plan.nx, plan.nz, plan.x0, plan.z0
	local count = nx * nz
	local fixed: { number | false } = table.create(count, false)
	local water = table.create(count, -math.huge)

	local function around(x: number, z: number, reach: number, visit: (index: number, distance: number) -> ())
		local i0 = math.max(0, math.ceil((x - reach - x0) / STEP))
		local i1 = math.min(nx - 1, (x + reach - x0) // STEP)
		local j0 = math.max(0, math.ceil((z - reach - z0) / STEP))
		local j1 = math.min(nz - 1, (z + reach - z0) // STEP)
		for j = j0, j1 do
			for i = i0, i1 do
				local dx, dz = x0 + i * STEP - x, z0 + j * STEP - z
				local d = dx * dx + dz * dz
				if d <= reach * reach then
					visit(j * nx + i + 1, math.sqrt(d))
				end
			end
		end
	end
	local function below(x: number, y: number, z: number, margin: number)
		around(x, z, REACH, function(index)
			local old = fixed[index]
			fixed[index] = if old then math.min(old, y - margin) else y - margin
		end)
	end

	for _, road in net.roads do
		local length = road.surface.length
		local margin = if TOWN[road.class.id] then Ground.MARGIN.town else Ground.MARGIN.open
		for i = 0, math.ceil(length / SAMPLE) do
			local s = math.min(i * SAMPLE, length)
			local free = false
			for _, structure in road.structures do
				free = free or (structure.kind == "bridge" and s > structure.from and s < structure.to)
			end
			if not free then
				local left, right = RoadSurface.widths(road.surface, s)
				local n = math.ceil((left + right) / SAMPLE)
				for k = 0, n do
					local point = RoadSurface.at(road.surface, s, -left + (left + right) * k / n)
					below(point.x, point.y, point.z, margin)
				end
			end
		end
	end
	for _, area in net.field.areas do
		local ax, az = math.min(table.unpack(area.xs)), math.min(table.unpack(area.zs))
		local bx, bz = math.max(table.unpack(area.xs)), math.max(table.unpack(area.zs))
		for x = ax, bx, SAMPLE do
			for z = az, bz, SAMPLE do
				local inside = false
				local j = #area.xs
				for i = 1, #area.xs do
					local xi, zi, xj, zj = area.xs[i], area.zs[i], area.xs[j], area.zs[j]
					if (zi > z) ~= (zj > z) and x < (xj - xi) * (z - zi) / (zj - zi) + xi then
						inside = not inside
					end
					j = i
				end
				if inside then
					below(x, area.y + (x - area.x) * area.slopeX + (z - area.z) * area.slopeZ, z, Ground.MARGIN.town)
				end
			end
		end
	end

	for _, corridor in net.corridors do
		local length = corridor.alignment.length
		local river = corridor.kind == "river"
		local reach = if river then corridor.halfWidth + STEP * 1.6 else RAIL_HALF
		local nearest: { [number]: number } = {}
		local level: { [number]: number } = {}
		for i = 0, math.ceil(length / 2) do
			local s = math.min(i * 2, length)
			local x, z = Alignment.point(corridor.alignment, s)
			local y = RoadNetwork.corridorHeight(corridor, s)
			if not river and Ground.isTunnel(plan, x) then
				continue
			end
			around(x, z, reach, function(index, distance)
				if distance < (nearest[index] or math.huge) then
					nearest[index], level[index] = distance, y
				end
			end)
		end
		for index, distance in nearest do
			local y = level[index]
			local height
			if river then
				if distance < corridor.halfWidth + STEP then
					water[index] = y
				end
				local t = math.clamp((corridor.halfWidth - distance) / BED_EDGE, 0, 1)
				height = if distance < corridor.halfWidth then y - RIVER_DEPTH * t else y + BANK
			else
				height = y - RAIL_BELOW
			end
			local old = fixed[index]
			fixed[index] = if old then math.min(old, height) else height
		end
	end

	-- Distance to the next fixed point in grid steps (two passes), for the hills
	local far = table.create(count, 1e6)
	for i, value in fixed do
		if value then
			far[i] = 0
		end
	end
	for z = 0, nz - 1 do
		for i = z * nx + 1, z * nx + nx do
			local d = far[i]
			if i > z * nx + 1 then
				d = math.min(d, far[i - 1] + 1)
			end
			if z > 0 then
				d = math.min(d, far[i - nx] + 1)
			end
			far[i] = d
		end
	end
	for z = nz - 1, 0, -1 do
		for i = z * nx + nx, z * nx + 1, -1 do
			local d = far[i]
			if i < z * nx + nx then
				d = math.min(d, far[i + 1] + 1)
			end
			if z < nz - 1 then
				d = math.min(d, far[i + nx] + 1)
			end
			far[i] = d
		end
	end
	for z = 0, nz - 1 do
		for x = 0, nx - 1 do
			local index = z * nx + x + 1
			if (x == 0 or z == 0 or x == nx - 1 or z == nz - 1) and not fixed[index] then
				fixed[index] = borderHeight(plan.border, x0 + x * STEP, z0 + z * STEP)
			end
		end
	end
	local heights = stretch(fixed, nx, nz)
	for z = 1, nz - 2 do
		for x = 1, nx - 2 do
			local index = z * nx + x + 1
			local away = math.clamp((far[index] * STEP - 20) / 160, 0, 1)
			if away > 0 then
				local wx, wz = x0 + x * STEP, z0 + z * STEP
				local bump = math.noise(wx / 260, plan.seed, wz / 260)
					+ 0.35 * math.noise(wx / 110, plan.seed + 7.3, wz / 110)
					+ 0.08 * math.noise(wx / 45, plan.seed + 3.1, wz / 45)
				heights[index] += plan.hills * away * away * (3 - 2 * away) * (bump + 0.25)
			end
		end
	end
	return { plan = plan, x0 = x0, z0 = z0, nx = nx, nz = nz, step = STEP, heights = heights, water = water }
end

-- Between the grid points: bilinear, exactly as the terrain is filled.
function Ground.height(ground: Ground, x: number, z: number): number
	local fx = math.clamp((x - ground.x0) / STEP, 0, ground.nx - 1)
	local fz = math.clamp((z - ground.z0) / STEP, 0, ground.nz - 1)
	local i, j = math.min(fx // 1, ground.nx - 2), math.min(fz // 1, ground.nz - 2)
	local tx, tz = fx - i, fz - j
	local a = j * ground.nx + i + 1
	local h = ground.heights
	return (h[a] * (1 - tx) + h[a + 1] * tx) * (1 - tz) + (h[a + ground.nx] * (1 - tx) + h[a + ground.nx + 1] * tx) * tz
end

return table.freeze(Ground)
