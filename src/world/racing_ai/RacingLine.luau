--!strict
--!native
--[[
	The line a good driver takes through a ribbon: least curvature between the edges (sum of the squared second
	differences of the path, solved by relaxation from coarse to fine). It depends on the road and on the room a car
	needs beside its centre, not on the car's power, so all opponents of a race share it.
]]
local Ribbon = require("./Ribbon")

export type Line = {
	offset: { number }, -- m right of the reference point
	curvature: { number }, -- 1/m, + = left
	grade: { number }, -- dy/ds along the line, + = uphill
	crest: { number }, -- d2y/ds2, + = sag, - = crest
	bank: { number }, -- slope across the road, + = the right side is high
	length: { number }, -- m from this station to the next, measured on the line
	low: { number }, -- range of offsets for the centre of a car
	high: { number },
}

local RacingLine = {}

RacingLine.HALF_WIDTH = 1 -- m, widest catalogue car 1.95 m
RacingLine.CLEARANCE = 0.5 -- m between the side of the car and the kerb
local LEVELS = { 8, 4, 2, 1 } -- stations per node
local SWEEPS = { 300, 160, 80, 40 }
local OVER_RELAXATION = 1.6

local function relax(
	ribbon: Ribbon.Ribbon,
	offset: { number },
	low: { number },
	high: { number },
	every: number,
	sweeps: number
)
	local xs, zs, tx, tz = ribbon.xs, ribbon.zs, ribbon.tx, ribbon.tz
	local closed = ribbon.closed
	local nodes: { number } = {}
	for i = 1, ribbon.count, every do
		table.insert(nodes, i)
	end
	local n = #nodes
	-- On a circuit the last gap may be shorter than the others; without an even spacing the kink would count as a bend.
	if closed and every > 1 and ribbon.count % every ~= 0 and ribbon.count % every < every / 2 then
		table.remove(nodes)
		n -= 1
	end
	local px, pz = table.create(n, 0), table.create(n, 0)
	for k, i in nodes do
		px[k], pz[k] = xs[i] - tz[i] * offset[i], zs[i] + tx[i] * offset[i]
	end
	local first, last = if closed then 1 else 3, if closed then n else n - 2
	for _ = 1, sweeps do
		for k = first, last do
			local a, b, c, d
			if closed then
				a, b, c, d = (k - 3) % n + 1, (k - 2) % n + 1, k % n + 1, (k + 1) % n + 1
			else
				a, b, c, d = k - 2, k - 1, k + 1, k + 2
			end
			local gx = px[a] - 4 * px[b] + 6 * px[k] - 4 * px[c] + px[d]
			local gz = pz[a] - 4 * pz[b] + 6 * pz[k] - 4 * pz[c] + pz[d]
			local i = nodes[k]
			local nx, nz = -tz[i], tx[i]
			local value = math.clamp(offset[i] - OVER_RELAXATION * (gx * nx + gz * nz) / 6, low[i], high[i])
			offset[i] = value
			px[k], pz[k] = xs[i] + nx * value, zs[i] + nz * value
		end
	end
	if not closed then
		-- The ends carry on like their neighbours
		for _, pair in { { 2, 3 }, { 1, 3 }, { n - 1, n - 2 }, { n, n - 2 } } do
			local i = nodes[pair[1]]
			offset[i] = math.clamp(offset[nodes[pair[2]]], low[i], high[i])
		end
	end
	-- Stations between the nodes
	for k, i in nodes do
		local j = if k < n then nodes[k + 1] elseif closed then nodes[1] + ribbon.count else ribbon.count + 1
		local from = offset[i]
		local to = if k < n then offset[nodes[k + 1]] elseif closed then offset[nodes[1]] else from
		for m = i + 1, j - 1 do
			offset[m] = math.clamp(from + (to - from) * (m - i) / (j - i), low[m], high[m])
		end
	end
end

-- Everything about a path given by its offsets.
function RacingLine.describe(ribbon: Ribbon.Ribbon, offset: { number }, low: { number }, high: { number }): Line
	local count = ribbon.count
	local at = Ribbon.at
	local line: Line = {
		offset = offset,
		curvature = table.create(count, 0),
		grade = table.create(count, 0),
		crest = table.create(count, 0),
		bank = ribbon.bank,
		length = table.create(count, 0),
		low = low,
		high = high,
	}
	local function place(i: number): (number, number, number)
		local d = offset[i]
		return ribbon.xs[i] - ribbon.tz[i] * d, ribbon.ys[i] + ribbon.bank[i] * d, ribbon.zs[i] + ribbon.tx[i] * d
	end
	for i = 1, count do
		local bx, by, bz = place(i)
		local ax, _, az = place(at(ribbon, i - 2))
		local cx, _, cz = place(at(ribbon, i + 2))
		local ux, uz, vx, vz = bx - ax, bz - az, cx - bx, cz - bz
		local lu, lv = math.sqrt(ux * ux + uz * uz), math.sqrt(vx * vx + vz * vz)
		if lu > 0.1 and lv > 0.1 then
			line.curvature[i] = math.atan2(uz * vx - ux * vz, ux * vx + uz * vz) / ((lu + lv) / 2)
		end
		local nx, _, nz = place(at(ribbon, i + 1))
		line.length[i] = math.max(math.sqrt((nx - bx) ^ 2 + (nz - bz) ^ 2), 0.05)
		-- Heights over 16 m: shorter waves are taken by the springs
		local px, py, pz = place(at(ribbon, i - 4))
		local qx, qy, qz = place(at(ribbon, i + 4))
		local lp = math.sqrt((bx - px) ^ 2 + (bz - pz) ^ 2)
		local lq = math.sqrt((qx - bx) ^ 2 + (qz - bz) ^ 2)
		line.grade[i] = (qy - py) / math.max(lp + lq, 1)
		if lp > 1 and lq > 1 then
			line.crest[i] = ((qy - by) / lq - (by - py) / lp) / ((lp + lq) / 2)
		end
	end
	return line
end

--[[
	halfWidth, clearance: half the car and the room kept to the edge, which also covers the wider strip the body of a
	turning car sweeps.
]]
function RacingLine.limits(ribbon: Ribbon.Ribbon, halfWidth: number?, clearance: number?): ({ number }, { number })
	local room = (halfWidth or RacingLine.HALF_WIDTH) + (clearance or RacingLine.CLEARANCE)
	local low, high = table.create(ribbon.count, 0), table.create(ribbon.count, 0)
	for i = 1, ribbon.count do
		-- 2.3 m to the bumper: the front corner swings outwards, the rear wheels cut inwards
		local sweep = 2.6 * math.abs(ribbon.curvature[i])
		local l, r = ribbon.left[i] - room - sweep, ribbon.right[i] - room - sweep
		if l + r < 0 then
			local middle = (r - l) / 2
			l, r = -middle, middle
		end
		low[i], high[i] = -l, r
	end
	return low, high
end

function RacingLine.build(ribbon: Ribbon.Ribbon): Line
	local low, high = RacingLine.limits(ribbon)
	local offset = table.create(ribbon.count, 0)
	for i = 1, ribbon.count do
		offset[i] = math.clamp(0, low[i], high[i])
	end
	if not ribbon.ownLanes then
		for level, every in LEVELS do
			relax(ribbon, offset, low, high, every, SWEEPS[level])
		end
	end
	return RacingLine.describe(ribbon, offset, low, high)
end

return table.freeze(RacingLine)
