--!strict
--[[
	Traffic signals and level crossings as things: poles and housings for the server, and records of everything that
	lights up or moves for the client (pure, metres, deterministic). Both sides call `generate(net)` and get the same.

	Placement as on Japanese roads: driving on the left, one head per approach BEYOND the junction, on a pole at the
	left-hand side, with an arm that brings the horizontal head (green, amber, red from left to right) over the lanes.
	Where no road goes straight on, the pole stands at the far kerb opposite the approach.
	Crossing: post on the left before the track with a crossed sign and two red lamps, and an arm over the lane.
]]
local Primitives = require("../Primitives")
local RoadTypes = require("../roads/RoadTypes")

type Primitive = Primitives.Primitive

-- Local axes as in Primitives: x = right, y = up, z = back. Everything here faces -back.
export type Frame = { position: vector, right: vector, up: vector, back: vector }
export type Head = {
	node: number,
	group: number, -- signal group, see Signals.aspect
	edge: number, -- the approach it is for
	stop: vector, -- middle of the lanes at the stop line
	pole: vector, -- foot of the pole, on the road plane
	frame: Frame, -- middle of the front face; seen by the driver, `right` is his LEFT
	-- Middles of the lenses, on the front face
	green: vector,
	amber: vector,
	red: vector,
}
export type Gate = {
	pivot: Frame, -- the closed arm runs from here along `right`; it opens by turning up around `back`
	length: number, -- m
}
export type Crossing = {
	node: number,
	position: vector,
	lamps: { { Frame } }, -- by approach: two, which flash in turn
	gates: { Gate },
}
export type Result = { primitives: { Primitive }, heads: { Head }, crossings: { Crossing } }
type Style = { color: { number }, material: string, damage: string?, transparency: number?, reflectance: number? }

local SignalParts = {}

SignalParts.LENS = 0.3 -- m, diameter
SignalParts.CLEARANCE = 4.7 -- m, free height above the lanes
SignalParts.CROSSING_LENS = 0.26

local HEAD = 5.35 -- m, middle of the housing above the road
local HOUSING = vector.create(1.3, 0.46, 0.18)
local LENS_SPACING = 0.41
local POLE_HEIGHT = 5.9
local POLE = 0.2 -- m, diameter
local BESIDE = 0.55 -- m from the paved edge to the middle of a pole
local FOOT = 0.8 -- m in the ground
local GATE_BEFORE = 5.2 -- m from the track to the post of a crossing: outside of the corridor, behind the stop line
local GATE_HEIGHT = 0.95
local POST_HEIGHT = 3.5

SignalParts.STYLES = {
	signal_pole = { color = { 196, 198, 194 }, material = "Metal", damage = "pole" },
	signal_arm = { color = { 196, 198, 194 }, material = "Metal" },
	signal_housing = { color = { 62, 66, 68 }, material = "SmoothPlastic" },
	crossing_post = { color = { 228, 190, 40 }, material = "Metal", damage = "pole" },
	crossing_yellow = { color = { 228, 190, 40 }, material = "SmoothPlastic" },
	crossing_black = { color = { 30, 30, 32 }, material = "SmoothPlastic" },
	crossing_machine = { color = { 206, 208, 204 }, material = "Metal", damage = "pole" },
} :: { [string]: Style }

local Y = vector.create(0, 1, 0)

local function flat(v: vector): vector
	return vector.normalize(vector.create(v.x, 0, v.z))
end
-- Right-hand side of somebody who looks along a level direction
local function rightOf(forward: vector): vector
	return vector.create(-forward.z, 0, forward.x)
end

local function post(out: { Primitive }, style: string, foot: vector, height: number, diameter: number)
	table.insert(
		out,
		{
			shape = "cylinder",
			group = "barrier",
			style = style,
			position = foot + Y * ((height - FOOT) / 2),
			right = Y,
			up = vector.create(1, 0, 0),
			back = vector.create(0, 0, -1),
			size = vector.create(height + FOOT, diameter, diameter),
		} :: Primitive
	)
end

local function onPlane(node: RoadTypes.Node, x: number, z: number): vector
	local dx, dz = x - node.position.x, z - node.position.z
	return vector.create(x, node.position.y + dx * node.slopeX + dz * node.slopeZ, z)
end

-- Distance from a point inside the junction area to its outline, along a level direction.
local function wayOut(node: RoadTypes.Node, from: vector, direction: vector): number
	local best = 0
	local n = #node.outline
	for i, a in node.outline do
		local b = node.outline[i % n + 1]
		local ex, ez = b.x - a.x, b.z - a.z
		local cross = direction.x * ez - direction.z * ex
		if math.abs(cross) > 1e-9 then
			local wx, wz = a.x - from.x, a.z - from.z
			local t = (wx * ez - wz * ex) / cross
			local share = (wx * direction.z - wz * direction.x) / cross
			if share >= 0 and share <= 1 then
				best = math.max(best, t)
			end
		end
	end
	return best
end

-- Middle of the lanes that arrive on an arm, metres left of the centre line; nil if none does.
local function arriving(net: RoadTypes.Network, arm: RoadTypes.Arm): number?
	local sum, count = 0, 0
	for _, index in net.edges[arm.edge].lanes do
		local lane = net.lanes[index]
		if (lane.direction < 0) == arm.atStart then
			sum -= lane.u * lane.direction
			count += 1
		end
	end
	return if count > 0 then sum / count else nil
end

local function addHead(out: Result, net: RoadTypes.Network, node: RoadTypes.Node, arm: RoadTypes.Arm)
	local lateral = arriving(net, arm)
	if not lateral then
		return
	end
	local forward = vector.create(-arm.dx, 0, -arm.dz)
	local left = -rightOf(forward)
	local center = node.position
	local stopAt = center - forward * arm.stopLine + left * lateral
	local stop = onPlane(node, stopAt.x, stopAt.z)

	local ahead: RoadTypes.Arm? = nil
	local straightest = math.cos(math.rad(35))
	for _, other in node.arms do
		local along = other.dx * forward.x + other.dz * forward.z
		if other ~= arm and along > straightest then
			ahead, straightest = other, along
		end
	end
	local poleAt, overAt = center, center
	if ahead then
		-- At the far left corner, beside the road that goes on
		local way = vector.create(ahead.dx, 0, ahead.dz)
		local side = -rightOf(way)
		local base = center + way * (ahead.trim + 0.4)
		poleAt = base + side * (ahead.halfWidth + BESIDE)
		overAt = base + side * math.min(lateral, ahead.halfWidth - 1)
	else
		-- Opposite the approach, at the far kerb of the crossing road
		local start = center + left * (lateral + 2)
		poleAt = start + forward * (wayOut(node, start, forward) + BESIDE)
		overAt = poleAt - left * 2
	end
	local pole = onPlane(node, poleAt.x, poleAt.z)
	local over = onPlane(node, overAt.x, overAt.z)
	post(out.primitives, "signal_pole", pole, POLE_HEIGHT, POLE)

	-- The head looks at the driver who waits first in line
	local back = flat(over - stop)
	local right = vector.cross(Y, back)
	local middle = over + Y * HEAD
	table.insert(
		out.primitives,
		{
			shape = "box",
			group = "prop",
			style = "signal_housing",
			position = middle,
			right = right,
			up = Y,
			back = back,
			size = HOUSING,
		} :: Primitive
	)
	-- The arm carries the housing from behind
	local from = pole + Y * HEAD
	local to = middle + back * (HOUSING.z / 2 + 0.05)
	local span = to - from
	table.insert(
		out.primitives,
		Primitives.newBox(
			"prop",
			"signal_arm",
			(from + to) / 2,
			vector.create(0.1, 0.1, vector.magnitude(span) + 0.1),
			vector.normalize(span),
			vector.normalize(Y - vector.normalize(span) * vector.dot(Y, vector.normalize(span)))
		)
	)
	local front = middle - back * (HOUSING.z / 2)
	-- `right` is the left of the driver: green there, red towards the middle of the road
	table.insert(out.heads, {
		node = node.index,
		group = arm.signalGroup,
		edge = arm.edge,
		stop = stop,
		pole = pole,
		frame = { position = front, right = right, up = Y, back = back },
		green = front + right * LENS_SPACING,
		amber = front,
		red = front - right * LENS_SPACING,
	})
end

local function addCrossing(out: Result, node: RoadTypes.Node)
	local crossing: Crossing = { node = node.index, position = node.position, lamps = {}, gates = {} }
	for _, arm in node.arms do
		local forward = vector.create(-arm.dx, 0, -arm.dz)
		local right = rightOf(forward)
		local at = node.position - forward * GATE_BEFORE - right * (arm.halfWidth + BESIDE)
		local foot = onPlane(node, at.x, at.z)
		post(out.primitives, "crossing_post", foot, POST_HEIGHT, 0.14)
		-- Towards the driver: -forward. Two crossed boards above, two lamps on a black board below
		local face = foot - forward * 0.12
		for _, tilt in { 1, -1 } do
			local along = vector.normalize(right + Y * tilt)
			table.insert(
				out.primitives,
				{
					shape = "box",
					group = "prop",
					style = if tilt > 0 then "crossing_yellow" else "crossing_black",
					position = face + Y * 3.1 - forward * (if tilt > 0 then 0.03 else 0),
					right = along,
					up = vector.cross(forward, along),
					back = forward,
					size = vector.create(1.1, 0.2, 0.03),
				} :: Primitive
			)
		end
		table.insert(
			out.primitives,
			Primitives.newBox("prop", "crossing_black", face + Y * 2.35, vector.create(0.95, 0.36, 0.06), -forward)
		)
		local lamps: { Frame } = {}
		for i, side in { -1, 1 } do
			lamps[i] = {
				position = face + Y * 2.35 + right * (side * 0.29) - forward * 0.03,
				right = -right,
				up = Y,
				back = forward,
			}
		end
		table.insert(crossing.lamps, lamps)
		-- Machine on the track side of the post, so that the arm swings clear of it
		local machine = foot + forward * 0.42
		table.insert(
			out.primitives,
			Primitives.newBox("barrier", "crossing_machine", machine + Y * 0.3, vector.create(0.36, 1.5, 0.36), forward)
		)
		table.insert(crossing.gates, {
			pivot = {
				position = machine + Y * GATE_HEIGHT + right * 0.24,
				right = right,
				up = Y,
				back = -forward,
			},
			length = arm.halfWidth + BESIDE - 0.24 - 0.3,
		})
	end
	table.insert(out.crossings, crossing)
end

function SignalParts.generate(net: RoadTypes.Network): Result
	local out: Result = { primitives = {}, heads = {}, crossings = {} }
	for _, node in net.nodes do
		if node.control == "signal" then
			for _, arm in node.arms do
				addHead(out, net, node, arm)
			end
		elseif node.control == "level_crossing" then
			addCrossing(out, node)
		end
	end
	return out
end

return table.freeze(SignalParts)
