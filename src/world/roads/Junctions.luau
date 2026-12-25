--!strict
--[[
	Junction geometry in plan: how far the junction area reaches into every arm, its outline with rounded kerbs, and
	the driving paths through it. Everything lies on the plane of the node.
]]
local RoadTypes = require("./RoadTypes")

local Junctions = {}

export type ArmShape = {
	dx: number, -- unit direction away from the node
	dz: number,
	halfWidth: number,
	corner: number, -- kerb radius this road asks for
}

local STRAIGHT = math.rad(12) -- arms closer than this to a straight line have no corner between them
local ARC_POINTS = 6
local MIN_TRIM = 5 -- m; also covers the rails of a level crossing
local MARGIN = 1 -- m past the end of the kerb arc

-- Angle from arm a clockwise (seen from above, x right, z down) to arm b, 0..2 pi.
local function clockwise(a: ArmShape, b: ArmShape): number
	return (math.atan2(b.dz, b.dx) - math.atan2(a.dz, a.dx)) % (2 * math.pi)
end

export type Corner = {
	kind: "open" | "arc" | "outside",
	x: number, -- where the two kerb lines meet, relative to the node
	z: number,
	radius: number,
	reach: number, -- m along both arms to the end of the arc, from the kerb crossing
	alongA: number, -- m from the node along the arm to the kerb crossing
	alongB: number,
}

-- Corner between arm a and the next arm b clockwise.
local function corner(a: ArmShape, b: ArmShape): Corner
	local angle = clockwise(a, b)
	if math.abs(angle - math.pi) < STRAIGHT then
		return { kind = "open", x = 0, z = 0, radius = 0, reach = 0, alongA = 0, alongB = 0 }
	end
	-- Kerb of a on its clockwise side: node + na * wa + da * p, na = da turned clockwise; of b: node - nb * wb + db * q
	local sine, cosine = math.sin(angle), math.cos(angle)
	local alongA = (b.halfWidth + a.halfWidth * cosine) / sine
	local alongB = (a.halfWidth + b.halfWidth * cosine) / sine
	local x = -a.dz * a.halfWidth + a.dx * alongA
	local z = a.dx * a.halfWidth + a.dz * alongA
	if angle > math.pi then
		return { kind = "outside", x = x, z = z, radius = 0, reach = 0, alongA = alongA, alongB = alongB }
	end
	local radius = math.min(a.corner, b.corner)
	return {
		kind = "arc",
		x = x,
		z = z,
		radius = radius,
		reach = radius / math.tan(angle / 2),
		alongA = alongA,
		alongB = alongB,
	}
end

-- Sorts the arms clockwise (returns the order) and gives the trim length of every arm.
function Junctions.layout(arms: { ArmShape }): ({ number }, { number }, { Corner })
	local order: { number } = {}
	for i in arms do
		table.insert(order, i)
	end
	table.sort(order, function(i, j)
		return math.atan2(arms[i].dz, arms[i].dx) < math.atan2(arms[j].dz, arms[j].dx)
	end)
	local trims: { number } = table.create(#arms, MIN_TRIM)
	local corners: { Corner } = {}
	if #arms > 1 then
		for k, i in order do
			local j = order[k % #order + 1]
			local c = corner(arms[i], arms[j])
			corners[k] = c
			if c.kind == "arc" then
				trims[i] = math.max(trims[i], c.alongA + c.reach + MARGIN)
				trims[j] = math.max(trims[j], c.alongB + c.reach + MARGIN)
			end
		end
	end
	return order, trims, corners
end

-- Outline relative to the node, clockwise.
function Junctions.outline(
	arms: { ArmShape },
	order: { number },
	trims: { number },
	corners: { Corner }
): { { number } }
	local points: { { number } } = {}
	for k, i in order do
		local a, trim = arms[i], trims[i]
		local nx, nz = -a.dz * a.halfWidth, a.dx * a.halfWidth
		table.insert(points, { a.dx * trim - nx, a.dz * trim - nz })
		table.insert(points, { a.dx * trim + nx, a.dz * trim + nz })
		local c = corners[k]
		if not c then
			table.insert(points, { nx, nz })
			table.insert(points, { -nx, -nz })
		elseif c.kind == "outside" then
			table.insert(points, { c.x, c.z })
		elseif c.kind == "arc" then
			local b = arms[order[k % #order + 1]]
			-- Centre of the kerb arc on the bisector of the block corner
			local bx, bz = a.dx + b.dx, a.dz + b.dz
			local size = math.sqrt(bx * bx + bz * bz)
			local distance = math.sqrt(c.radius * c.radius + c.reach * c.reach)
			local ox, oz = c.x + bx / size * distance, c.z + bz / size * distance
			local from = math.atan2(c.z + a.dz * c.reach - oz, c.x + a.dx * c.reach - ox)
			local to = math.atan2(c.z + b.dz * c.reach - oz, c.x + b.dx * c.reach - ox)
			local sweep = (to - from + math.pi) % (2 * math.pi) - math.pi
			for n = 0, ARC_POINTS do
				local angle = from + sweep * n / ARC_POINTS
				table.insert(points, { ox + c.radius * math.cos(angle), oz + c.radius * math.sin(angle) })
			end
		end
	end
	return points
end

-- Angle from direction a to direction b, + = left (counter-clockwise from above).
local function turnBetween(ax: number, az: number, bx: number, bz: number): number
	return math.atan2(az * bx - ax * bz, ax * bx + az * bz)
end

function Junctions.movement(ax: number, az: number, bx: number, bz: number): RoadTypes.Movement
	local turn = turnBetween(ax, az, bx, bz)
	if math.abs(turn) < math.rad(35) then
		return "straight"
	elseif math.abs(turn) > math.rad(165) then
		return "turnaround"
	end
	return if turn > 0 then "left" else "right"
end

-- Priority number of a movement, see RoadTypes.Control.
function Junctions.rank(control: RoadTypes.Control, main: boolean, movement: RoadTypes.Movement): number
	if control == "level_crossing" then
		return 1
	end
	local late = movement == "right" or movement == "turnaround"
	local base = if main or control == "equal" or control == "signal" then 1 else 3
	return base + (if late then 1 else 0)
end

function Junctions.bezier(p0: vector, p1: vector, p2: vector, p3: vector, t: number): vector
	local r = 1 - t
	return p0 * (r * r * r) + p1 * (3 * r * r * t) + p2 * (3 * r * t * t) + p3 * (t * t * t)
end

--[[
	Inner control points of a path that leaves p0 along direction a and arrives at p3 along direction b (horizontal
	unit vectors); heights are filled in by the caller.
]]
function Junctions.controls(p0: vector, a: vector, p3: vector, b: vector): (vector, vector)
	local d = p3 - p0
	local turn = turnBetween(a.x, a.z, b.x, b.z)
	local size = math.sqrt(d.x * d.x + d.z * d.z)
	if math.abs(turn) < math.rad(20) or math.abs(turn) > math.rad(150) then
		local handle = if math.abs(turn) > 2 then math.max(size, 6) * 0.9 else size / 3
		return p0 + a * handle, p3 - b * handle
	end
	-- Tangent lines meet at p0 + a * m = p3 - b * n
	local cross = a.x * b.z - a.z * b.x
	local m = (d.x * b.z - d.z * b.x) / cross
	local n = (a.x * d.z - a.z * d.x) / cross
	-- 0.55 would be a circular arc. Left turns swing wider, or the rear wheel would cut across the kerb.
	local share = if turn > 0 then 0.67 else 0.55
	return p0 + a * (math.max(m, 0.5) * share), p3 - b * (math.max(n, 0.5) * share)
end

return table.freeze(Junctions)
