--!strict
--!native
--[[
	Generates a road network from a plan. Pure and deterministic, so server and clients build the same one.

	Interface for the other packages
	  WHEELS     RoadSurface.cast(net.field, hint, origin, direction, maxDistance), or RoadSurface.groundQuery(field).
	  BUILDER    `stations(road, from, to, tolerance)` gives arc lengths at which flat facets stay within `tolerance` of the
	             surface; `section(road, s)` the paved edges there. Skip the stretches inside `Edge.trim0/trim1` and
	             fill `Node.outline` with one flat polygon (a fan from the node centre works). Tag the parts as
	             smooth surface and let the wheel ray ask RoadSurface; 0.15 m is what GroundQuery accepts today.
	             Lots are flat polygons too (`lotOutline`). Paint comes from RoadMarkings.
	  TERRAIN    Must stay below the surface out to the paved edge and leave tunnels and the space below bridges free:
	             `Road.structures` (DECK in RoadClasses). River bed and railway are `corridors` with `corridorHeight`.
	  TRAFFIC    `lanes` and `links` form a directed graph; Link.rank and Link.signalGroup are the junction rules,
	             `conflicts` tells which links of a node must not be used at the same time.
	  RACES      world/roads/Routes.
]]
local Alignment = require("./Alignment")
local GradeLine = require("./GradeLine")
local Junctions = require("./Junctions")
local RoadClasses = require("./RoadClasses")
local RoadSurface = require("./RoadSurface")
local RoadTypes = require("./RoadTypes")

type Network = RoadTypes.Network
type Node = RoadTypes.Node
type Road = RoadTypes.Road
type Edge = RoadTypes.Edge
type Lane = RoadTypes.Lane

local RoadNetwork = {}

local STATION = 2 -- m between table stations
local TURN_RADIUS = 6.5 -- m, turning round on a lot
local BLEND = 14 -- m over which a road leaves the plane of a junction
local CLASS_ORDER = { "bypass", "arterial", "main", "pass", "street", "old_lane", "alley" }

local function planNode(plan: RoadTypes.Plan, id: string): RoadTypes.PlanNode
	local node = plan.nodes[id]
	assert(node, `unknown node {id}`)
	return node
end

local function nodeHeight(plan: RoadTypes.Plan, node: RoadTypes.PlanNode): number
	local g = plan.ground
	return node.y or g.y + g.slopeX * node.x + g.slopeZ * node.z
end

type Draft = {
	source: RoadTypes.PlanRoad,
	class: RoadClasses.RoadClass,
	alignment: Alignment.Alignment,
	nodes: { { id: string, s: number, before: number, after: number } },
}

local function draftRoad(plan: RoadTypes.Plan, source: RoadTypes.PlanRoad): Draft
	local class = RoadClasses.CLASSES[source.class]
	local vertices: { Alignment.Vertex } = {}
	local names: { string } = {}
	for i, point in source.points do
		if type(point) == "string" then
			local node = planNode(plan, point)
			table.insert(names, point)
			if i == 1 or i == #source.points then
				table.insert(vertices, { x = node.x, z = node.z })
			end
		else
			local bank, widen = RoadClasses.curveShape(class, point.radius)
			table.insert(vertices, {
				x = point.x,
				z = point.z,
				radius = point.radius,
				transition = point.transition or RoadClasses.curveRule(class, point.radius).transition,
				bank = bank,
				widen = widen,
			})
		end
	end
	assert(
		type(source.points[1]) == "string" and type(source.points[#source.points]) == "string",
		`{source.id} must start and end at a node`
	)
	local alignment = Alignment.new(source.id, vertices)
	local nodes = {}
	local previous = -1
	for i, id in names do
		local node = plan.nodes[id]
		local s, off = Alignment.nearest(alignment, node.x, node.z)
		if i == 1 then
			s, off = 0, 0
		elseif i == #names then
			s, off = alignment.length, 0
		end
		assert(off < 0.02, `{source.id} passes {id} at a distance of {off} m; nodes must lie on a straight leg`)
		assert(s > previous, `{source.id}: node {id} is out of order`)
		previous = s
		table.insert(nodes, { id = id, s = s, before = 0, after = 0 })
	end
	return { source = source, class = class, alignment = alignment, nodes = nodes }
end

local function locateMark(draft: Draft, x: number, z: number, length: number): (number, number)
	local s, off = Alignment.nearest(draft.alignment, x, z)
	assert(off < 30, `{draft.source.id}: mark at {x}, {z} is {off} m beside the road`)
	return math.max(s - length / 2, 0), math.min(s + length / 2, draft.alignment.length)
end

-- Heights the centre line has to pass: the plane of every node beyond its junction area, and authored corners.
local function gradeLineOf(draft: Draft, nodes: { [string]: Node }): GradeLine.GradeLine
	local alignment = draft.alignment
	local points: { GradeLine.Point } = {}
	local rule = RoadClasses.rule(draft.class.design)
	-- The shortest vertical curve ends where the blend onto the junction plane begins: inside the blend both have the
	-- same height, so blending cannot bend the road any further.
	local room = rule.verticalLength / 2
	local approach = STATION + BLEND + room + 0.1
	local previous: { s: number, y: number, grade: number }? = nil
	for _, item in draft.nodes do
		local node = nodes[item.id]
		local dx, dz = Alignment.forward(Alignment.state(alignment, item.s).heading)
		local grade = node.slopeX * dx + node.slopeZ * dz
		local function height(s: number): number
			return node.position.y + grade * (s - item.s)
		end
		local before, after = item.s - item.before - approach, item.s + item.after + approach
		if previous then
			if previous.s < before then
				table.insert(points, { s = previous.s, y = previous.y, room = room })
				table.insert(points, { s = before, y = height(before), room = room })
			else
				-- Too close for vertical curves; fine if both junctions lie on one straight grade
				assert(
					math.abs(previous.y - height(previous.s)) < 1e-3 and math.abs(previous.grade - grade) < 1e-4,
					`{draft.source.id}: no room for a vertical curve before {item.id}`
				)
			end
		end
		if item.s == 0 or item.s == alignment.length then
			table.insert(points, { s = item.s, y = node.position.y })
		end
		previous = { s = after, y = height(after), grade = grade }
	end
	local vertex = 1
	for _, point in draft.source.points do
		if type(point) == "string" then
			continue
		end
		vertex += 1
		if point.y then
			for _, curve in alignment.curves do
				if curve.vertex == vertex then
					local s = (curve.from + curve.to) / 2
					if point.grade then
						local half = (curve.to - curve.from) / 2
						table.insert(points, { s = s - half, y = point.y - point.grade * half })
						table.insert(points, { s = s + half, y = point.y + point.grade * half })
					else
						table.insert(points, { s = s, y = point.y })
					end
				end
			end
		end
	end
	table.sort(points, function(a: GradeLine.Point, b: GradeLine.Point)
		return a.s < b.s
	end)
	return GradeLine.new(draft.source.id, points, alignment.length, rule)
end

-- Centre height, cross slope and crown with the junction planes blended in.
local function shapeAt(
	draft: Draft,
	line: GradeLine.GradeLine,
	nodes: { [string]: Node },
	s: number
): (number, number, number)
	local alignment = draft.alignment
	local state = Alignment.state(alignment, s)
	local height = (GradeLine.at(line, s))
	local bank, crown = 0, RoadClasses.CROWN
	local curve = state.curve
	if curve then
		local e = alignment.vertices[curve.vertex].bank or 0
		if e > 0 then
			bank = math.sign(curve.turn) * e * state.curveShare
			crown *= 1 - state.curveShare
		end
	end
	for _, item in draft.nodes do
		local d = s - item.s
		-- One station more, so that the last interval of the junction area is flat as well
		local flat = (if d < 0 then item.before else item.after) + STATION
		local away = math.abs(d) - flat
		if away < BLEND then
			local w = if away <= 0 then 1 else 1 - Alignment.ramp(away / BLEND)
			local node = nodes[item.id]
			local x, z = Alignment.point(alignment, s)
			local fx, fz = Alignment.forward(state.heading)
			local plane = node.position.y + (x - node.position.x) * node.slopeX + (z - node.position.z) * node.slopeZ
			local across = -fz * node.slopeX + fx * node.slopeZ
			height = height * (1 - w) + plane * w
			bank = bank * (1 - w) + across * w
			crown *= 1 - w
		end
	end
	return height, bank, crown
end

local function bake(draft: Draft, line: GradeLine.GradeLine, nodes: { [string]: Node }): RoadSurface.Table
	local alignment = draft.alignment
	local length = alignment.length
	local count = math.ceil(length / STATION)
	local step = length / count
	local base = RoadClasses.halfWidth(draft.class)
	local data: { number } = table.create((count + 1) * RoadSurface.STRIDE, 0)
	local n = 0
	for i = 0, count do
		local s = i * step
		local state = Alignment.state(alignment, s)
		local x, z = Alignment.point(alignment, s)
		local tx, tz = Alignment.forward(state.heading)
		local s0, s1 = math.max(s - 1e-3, 0), math.min(s + 1e-3, length)
		local y, b, c = shapeAt(draft, line, nodes, s)
		local y0, b0, c0 = shapeAt(draft, line, nodes, s0)
		local y1, b1, c1 = shapeAt(draft, line, nodes, s1)
		local span = s1 - s0
		local left, right = base, base
		local curve = state.curve
		if curve then
			local extra = (alignment.vertices[curve.vertex].widen or 0) * state.curveShare
			if curve.turn > 0 then
				left += extra
			else
				right += extra
			end
		end
		for _, value in
			{
				x,
				z,
				tx,
				tz,
				state.curvature,
				y,
				(y1 - y0) / span,
				b,
				(b1 - b0) / span,
				c,
				(c1 - c0) / span,
				left,
				right,
			}
		do
			n += 1
			data[n] = value
		end
	end
	return { step = step, count = count, length = length, data = data }
end

function RoadNetwork.lotOutline(lot: RoadTypes.PlanLot): { { number } }
	local fx, fz = Alignment.forward(lot.heading)
	local rx, rz = -fz, fx
	local w, d = lot.width / 2, lot.depth / 2
	return {
		{ lot.x + rx * -w + fx * d, lot.z + rz * -w + fz * d },
		{ lot.x + rx * w + fx * d, lot.z + rz * w + fz * d },
		{ lot.x + rx * w - fx * d, lot.z + rz * w - fz * d },
		{ lot.x + rx * -w - fx * d, lot.z + rz * -w - fz * d },
	}
end

-- Distance from a node inside a lot along an arm until the whole width of the road is outside.
local function lotExit(lot: RoadTypes.PlanLot, x: number, z: number, arm: Junctions.ArmShape): number
	local fx, fz = Alignment.forward(lot.heading)
	local distance = 0
	for _, side in { -arm.halfWidth, arm.halfWidth } do
		local px, pz = x - arm.dz * side - lot.x, z + arm.dx * side - lot.z
		local a, b = px * -fz + pz * fx, px * fx + pz * fz
		assert(math.abs(a) < lot.width / 2 and math.abs(b) < lot.depth / 2, `lot {lot.id} does not contain its node`)
		local da, db = arm.dx * -fz + arm.dz * fx, arm.dx * fx + arm.dz * fz
		local outA = if math.abs(da) > 1e-9 then (lot.width / 2 - a * math.sign(da)) / math.abs(da) else math.huge
		local outB = if math.abs(db) > 1e-9 then (lot.depth / 2 - b * math.sign(db)) / math.abs(db) else math.huge
		distance = math.max(distance, math.min(outA, outB))
	end
	return distance
end

local function laneOffset(class: RoadClasses.RoadClass, direction: number, order: number): number
	if class.backward == 0 then
		return (order - (class.forward + 1) / 2) * class.laneWidth
	end
	local lanes = if direction > 0 then class.forward else class.backward
	-- Left of the centre line for the own direction (left-hand traffic); u is positive to the right of +s.
	return -direction * (class.median / 2 + (lanes - order + 0.5) * class.laneWidth)
end

local function addLinks(net: Network, node: Node)
	local incoming: { { lane: Lane, arm: RoadTypes.Arm } } = {}
	local outgoing: { { lane: Lane, arm: RoadTypes.Arm } } = {}
	for _, arm in node.arms do
		for _, id in net.edges[arm.edge].lanes do
			local lane = net.lanes[id]
			local leaves = (lane.direction > 0) == arm.atStart
			table.insert(if leaves then outgoing else incoming, { lane = lane, arm = arm })
		end
	end
	local function placeOf(lane: Lane, arm: RoadTypes.Arm): vector
		local edge = net.edges[lane.edge]
		local s = if arm.atStart then edge.s0 + arm.trim else edge.s1 - arm.trim
		return (RoadSurface.at(net.roads[edge.road].surface, s, lane.u))
	end
	local function offers(arm: RoadTypes.Arm, wanted: RoadTypes.Movement): boolean
		for _, b in outgoing do
			if b.arm ~= arm and Junctions.movement(-arm.dx, -arm.dz, b.arm.dx, b.arm.dz) == wanted then
				return true
			end
		end
		return false
	end
	for _, a in incoming do
		local inCount = 0
		for _, other in incoming do
			inCount += if other.arm == a.arm then 1 else 0
		end
		for _, b in outgoing do
			if a.arm == b.arm and node.control ~= "turnaround" then
				continue
			end
			local ax, az = -a.arm.dx, -a.arm.dz
			local movement: RoadTypes.Movement = if a.arm == b.arm
				then "turnaround"
				else Junctions.movement(ax, az, b.arm.dx, b.arm.dz)
			if movement == "turnaround" and a.arm ~= b.arm then
				continue
			end
			local outCount = 0
			for _, other in outgoing do
				outCount += if other.arm == b.arm then 1 else 0
			end
			local fits
			if movement == "left" then
				fits = a.lane.order == 1 and b.lane.order == 1
			elseif movement == "straight" then
				local order = a.lane.order
				if inCount <= outCount then
					-- The innermost lane opens into all additional ones
					fits = b.lane.order == order or (order == inCount and b.lane.order > inCount)
				elseif offers(a.arm, "right") then
					-- Too many lanes: the inner ones only turn right ...
					fits = b.lane.order == order
				elseif offers(a.arm, "left") then
					-- ... or the outer ones only turn left
					fits = b.lane.order == order - (inCount - outCount)
				else
					fits = b.lane.order == math.min(order, outCount)
				end
			else
				fits = a.lane.order == inCount and b.lane.order == outCount
			end
			if not fits then
				continue
			end
			local p0: vector = placeOf(a.lane, a.arm)
			local p3: vector = placeOf(b.lane, b.arm)
			local c1: vector, c2: vector =
				Junctions.controls(p0, vector.create(ax, 0, az), p3, vector.create(b.arm.dx, 0, b.arm.dz))
			local function onPlane(p: vector): vector
				local d = p - node.position
				return vector.create(p.x, node.position.y + d.x * node.slopeX + d.z * node.slopeZ, p.z)
			end
			local p1, p2 = onPlane(c1), onPlane(c2)
			local path: { vector }? = nil
			if movement == "turnaround" then
				path = {}
				local gap = (p3.x - p0.x) * -az + (p3.z - p0.z) * ax
				for i, q in Junctions.loop(TURN_RADIUS, gap, 0.5) do
					path[i] = onPlane(p0 + vector.create(ax * q[1] - az * q[2], 0, az * q[1] + ax * q[2]))
				end
			end
			local link: RoadTypes.Link = {
				index = #net.links + 1,
				node = node.index,
				from = a.lane.index,
				to = b.lane.index,
				movement = movement,
				rank = Junctions.rank(node.control, a.arm.main, movement),
				signalGroup = a.arm.signalGroup,
				p0 = p0,
				p1 = p1,
				p2 = p2,
				p3 = p3,
				path = path,
				length = 0,
			}
			local last: vector = p0
			local pieces = if path then #path - 1 else 16
			for i = 1, pieces do
				local p = Junctions.linkPoint(link, i / pieces)
				link.length += vector.magnitude(p - last)
				last = p
			end
			table.insert(net.links, link)
			table.insert(node.links, link.index)
			table.insert(a.lane.links, link.index)
		end
	end
end

function RoadNetwork.build(plan: RoadTypes.Plan): Network
	local drafts: { Draft } = {}
	for i, source in plan.roads do
		drafts[i] = draftRoad(plan, source)
	end

	-- Arms of every node, in plan order so that indices are the same on every machine
	type ArmRef = { draft: number, item: number, sign: number, shape: Junctions.ArmShape }
	local armsOf: { [string]: { ArmRef } } = {}
	local nodeOrder: { string } = {}
	for i, draft in drafts do
		for k, item in draft.nodes do
			local list = armsOf[item.id]
			if not list then
				list = {}
				armsOf[item.id] = list
				table.insert(nodeOrder, item.id)
			end
			local dx, dz = Alignment.forward(Alignment.state(draft.alignment, item.s).heading)
			for _, sign in { -1, 1 } do
				if (sign < 0 and k > 1) or (sign > 0 and k < #draft.nodes) then
					table.insert(list, {
						draft = i,
						item = k,
						sign = sign,
						shape = {
							dx = dx * sign,
							dz = dz * sign,
							halfWidth = RoadClasses.halfWidth(draft.class),
							corner = draft.class.corner,
						},
					})
				end
			end
		end
	end
	for id in plan.nodes do
		assert(armsOf[id], `node {id} is not used by any road`)
	end

	local lotAt: { [string]: string } = {}
	for _, lot in plan.lots do
		lotAt[lot.node] = lot.id
	end
	local nodes: { Node } = {}
	local nodeById: { [string]: Node } = {}
	type Layout = { order: { number }, trims: { number }, refs: { ArmRef }, main: { [number]: boolean } }
	local layouts: { [string]: Layout } = {}
	for index, id in nodeOrder do
		local source = plan.nodes[id]
		local refs = armsOf[id]
		local shapes: { Junctions.ArmShape } = {}
		for i, ref in refs do
			shapes[i] = ref.shape
		end
		local order, trims, corners = Junctions.layout(shapes)
		for _, lot in plan.lots do
			if lot.node == id then
				-- Roads stay on the plane of the lot until they have left it
				for i, shape in shapes do
					trims[i] = math.max(trims[i], lotExit(lot, source.x, source.z, shape) + 1)
				end
			end
		end
		local position = vector.create(source.x, nodeHeight(plan, source), source.z)
		local slopeX = source.slopeX or (if source.y then 0 else plan.ground.slopeX)
		local slopeZ = source.slopeZ or (if source.y then 0 else plan.ground.slopeZ)
		local outline: { vector } = {}
		for _, p in Junctions.outline(shapes, order, trims, corners) do
			local corner =
				vector.create(position.x + p[1], position.y + p[1] * slopeX + p[2] * slopeZ, position.z + p[2])
			table.insert(outline, corner)
		end
		-- The main road: named, or the best class; a road passing through beats one that ends here.
		local main, best = 0, math.huge
		for _, ref in refs do
			local draft = drafts[ref.draft]
			local through = 0
			for _, other in refs do
				through += if other.draft == ref.draft then 1 else 0
			end
			local score = (table.find(CLASS_ORDER, draft.class.id) :: number) * 10 - through
			if source.main then
				score = if draft.source.id == source.main then 0 else 1
			end
			if score < best then
				main, best = ref.draft, score
			end
		end
		local mainArms: { [number]: boolean } = {}
		for i, ref in refs do
			mainArms[i] = ref.draft == main
			local item = drafts[ref.draft].nodes[ref.item]
			if ref.sign < 0 then
				item.before = trims[i]
			else
				item.after = trims[i]
			end
			-- The junction plane only fits a straight road
			local a = drafts[ref.draft].alignment
			local far = Alignment.state(a, item.s + ref.sign * (trims[i] + STATION))
			assert(
				math.abs(far.curvature) < 1e-9
					and math.abs(math.sin(far.heading - Alignment.state(a, item.s).heading)) < 1e-6,
				`{drafts[ref.draft].source.id} is curved inside junction {id} (area reaches {trims[i]} m)`
			)
		end
		local node: Node = {
			index = index,
			id = id,
			position = position,
			slopeX = slopeX,
			slopeZ = slopeZ,
			control = source.control,
			crosswalk = source.crosswalk == true,
			arms = {},
			outline = outline,
			links = {},
			lot = lotAt[id],
		}
		nodes[index], nodeById[id] = node, node
		layouts[id] = { order = order, trims = trims, refs = refs, main = mainArms }
	end

	local roads: { Road } = {}
	local roadById: { [string]: Road } = {}
	local edges: { Edge } = {}
	local lanes: { Lane } = {}
	local tables, surfaces, ranges = {}, {}, {}
	local edgeAfter: { { number } } = {} -- [road][item] = edge that starts at this node
	for i, draft in drafts do
		local line = gradeLineOf(draft, nodeById)
		local road: Road = {
			index = i,
			id = draft.source.id,
			class = draft.class,
			alignment = draft.alignment,
			grade = line,
			surface = bake(draft, line, nodeById),
			nodes = {},
			edges = {},
			structures = {},
		}
		roads[i], roadById[road.id] = road, road
		for _, mark in draft.source.structures or {} do
			local from, to = locateMark(draft, mark.x, mark.z, mark.length)
			table.insert(road.structures, { kind = mark.kind, from = from, to = to })
		end
		local list: { RoadSurface.SurfaceRange } = {}
		for _, mark in draft.source.surfaces or {} do
			local from, to = locateMark(draft, mark.x, mark.z, mark.length)
			table.insert(list, { from = from, to = to, surface = mark.surface })
		end
		tables[i], surfaces[i], ranges[i] = road.surface, draft.class.surface, list
		edgeAfter[i] = {}
		for k, item in draft.nodes do
			road.nodes[k] = { node = nodeById[item.id].index, s = item.s }
			local following = draft.nodes[k + 1]
			if not following then
				continue
			end
			local edge: Edge = {
				index = #edges + 1,
				road = i,
				from = nodeById[item.id].index,
				to = nodeById[following.id].index,
				s0 = item.s,
				s1 = following.s,
				trim0 = item.after,
				trim1 = following.before,
				lanes = {},
			}
			assert(
				edge.s1 - edge.s0 - edge.trim0 - edge.trim1 > 5,
				`{road.id}: junctions {item.id} and {following.id} are too close`
			)
			table.insert(edges, edge)
			table.insert(road.edges, edge.index)
			edgeAfter[i][k] = edge.index
			for _, direction in { 1, -1 } do
				for order = 1, if direction > 0 then draft.class.forward else draft.class.backward do
					local lane: Lane = {
						index = #lanes + 1,
						edge = edge.index,
						direction = direction,
						order = order,
						u = laneOffset(draft.class, direction, order),
						width = draft.class.laneWidth,
						limit = draft.class.limit / 3.6,
						links = {},
					}
					table.insert(lanes, lane)
					table.insert(edge.lanes, lane.index)
				end
			end
		end
	end

	local areas: { RoadSurface.Area } = {}
	local function addArea(node: Node, surface: RoadSurface.SurfaceRange | string, xs: { number }, zs: { number })
		table.insert(areas, {
			node = node.index,
			surface = surface :: any,
			xs = xs,
			zs = zs,
			x = node.position.x,
			y = node.position.y,
			z = node.position.z,
			slopeX = node.slopeX,
			slopeZ = node.slopeZ,
		})
	end
	for _, node in nodes do
		local layout = layouts[node.id]
		local crossing = node.control == "level_crossing"
		local surface: string = "concrete"
		for _, i in layout.order do
			local ref = layout.refs[i]
			local draft = drafts[ref.draft]
			if layout.main[i] then
				surface = draft.class.surface
			end
			table.insert(node.arms, {
				edge = edgeAfter[ref.draft][if ref.sign > 0 then ref.item else ref.item - 1],
				atStart = ref.sign > 0,
				dx = ref.shape.dx,
				dz = ref.shape.dz,
				halfWidth = ref.shape.halfWidth,
				trim = layout.trims[i],
				stopLine = layout.trims[i] + (if node.crosswalk then 5.5 else 1),
				main = layout.main[i],
				signalGroup = 1,
			})
		end
		if not crossing then
			for i, group in Junctions.signalGroups(node.arms) do
				node.arms[i].signalGroup = group
			end
		end
		local xs, zs = {}, {}
		for i, p in node.outline do
			xs[i], zs[i] = p.x, p.z
		end
		addArea(node, surface, xs, zs)
	end
	for _, lot in plan.lots do
		local xs, zs = {}, {}
		for i, p in RoadNetwork.lotOutline(lot) do
			xs[i], zs[i] = p[1], p[2]
		end
		addArea(nodeById[lot.node], lot.surface, xs, zs)
	end

	local corridors: { RoadTypes.Corridor } = {}
	for i, source in plan.corridors do
		corridors[i] = {
			id = source.id,
			kind = source.kind,
			halfWidth = source.halfWidth,
			alignment = Alignment.new(source.id, source.points),
			y0 = source.y0,
			y1 = source.y1,
		}
	end

	local net: Network = {
		plan = plan,
		roads = roads,
		nodes = nodes,
		edges = edges,
		lanes = lanes,
		links = {},
		corridors = corridors,
		field = RoadSurface.newField(tables, surfaces, ranges, areas),
		roadById = roadById,
		nodeById = nodeById,
		spawn = { position = vector.zero, heading = plan.spawn.heading },
	}
	for _, node in nodes do
		addLinks(net, node)
	end
	local height = RoadSurface.sample(net.field, plan.spawn.x, 1e6, plan.spawn.z, RoadSurface.newHint())
	assert(height, "the spawn point is not on a paved surface")
	net.spawn.position = vector.create(plan.spawn.x, height, plan.spawn.z)
	return net
end

-- Edge of a road at arc length s.
function RoadNetwork.edgeAt(net: Network, road: number, s: number): Edge
	local list = net.roads[road].edges
	for _, index in list do
		local edge = net.edges[index]
		if s <= edge.s1 then
			return edge
		end
	end
	return net.edges[list[#list]]
end

--[[
	Road position of a point seen from height y: edge, metres from the start node of the edge, lateral offset - or nil
	beside the road. `hint` as for RoadSurface.sample.
]]
function RoadNetwork.locate(net: Network, position: vector, hint: RoadSurface.Hint): (Edge?, number, number)
	local height = RoadSurface.sample(net.field, position.x, position.y, position.z, hint)
	if not height or hint.road == 0 or hint.area > 0 then
		return nil, 0, 0
	end
	local edge = RoadNetwork.edgeAt(net, hint.road, hint.s)
	return edge, hint.s - edge.s0, hint.u
end

--[[
	Nearest lane to a point on or near a road: lane, distance travelled from the start of the lane, lateral offset
	(+ = right of the lane centre, in driving direction). `heading` (optional) prefers lanes of that direction.
]]
function RoadNetwork.nearestLane(
	net: Network,
	position: vector,
	heading: number?,
	reach: number?
): (Lane?, number, number)
	-- Positions come from clients, too. Far out the loops below would not end: adding 1 changes nothing any more.
	if not (math.abs(position.x) < 1e6 and math.abs(position.z) < 1e6) then
		return nil, 0, 0
	end
	local best: Lane? = nil
	local bestScore, bestAlong, bestSide = math.huge, 0, 0
	local limit = reach or 20
	-- All roads with stations in the cells that the square around the point touches
	local seen: { [number]: number } = {}
	local field = net.field
	local size = RoadSurface.CELL
	for cx = (position.x - limit) // size, (position.x + limit) // size do
		for cz = (position.z - limit) // size, (position.z + limit) // size do
			local cell = RoadSurface.cellAt(field, cx * size, cz * size)
			for i = 1, #cell, 2 do
				local road, station = cell[i], cell[i + 1]
				local surface = net.roads[road].surface
				local bucket = road * 100000 + station // 8
				if seen[bucket] then
					continue
				end
				seen[bucket] = station
				local s, u, beyond, tx, tz =
					RoadSurface.project(surface, position.x, position.z, station * surface.step)
				if beyond > 0 then
					continue
				end
				local height = RoadSurface.relief(surface, s, u)
				local edge = RoadNetwork.edgeAt(net, road, s)
				for _, index in edge.lanes do
					local lane = net.lanes[index]
					local side = (u - lane.u) * lane.direction
					local score = math.abs(side) + 3 * math.abs(position.y - height)
					if heading then
						local fx, fz = Alignment.forward(heading)
						if (fx * tx + fz * tz) * lane.direction < 0 then
							score += 10
						end
					end
					if math.abs(side) <= limit and score < bestScore then
						bestScore, best, bestSide = score, lane, side
						bestAlong = if lane.direction > 0 then s - edge.s0 - edge.trim0 else edge.s1 - edge.trim1 - s
					end
				end
			end
		end
	end
	return best, bestAlong, bestSide
end

function RoadNetwork.laneLength(net: Network, lane: Lane): number
	local edge = net.edges[lane.edge]
	return edge.s1 - edge.s0 - edge.trim0 - edge.trim1
end

-- Centre of a lane at a distance from its start, and its heading.
function RoadNetwork.lanePoint(net: Network, lane: Lane, distance: number): (vector, number)
	local edge = net.edges[lane.edge]
	local road = net.roads[edge.road]
	local s = if lane.direction > 0 then edge.s0 + edge.trim0 + distance else edge.s1 - edge.trim1 - distance
	local heading = Alignment.state(road.alignment, s).heading
	return RoadSurface.at(road.surface, s, lane.u), if lane.direction > 0 then heading else heading + math.pi
end

-- Links of a node that cross, merge with or touch the given one (paths closer than 2 m), without those that only
-- share its starting lane.
function RoadNetwork.conflicts(net: Network, link: RoadTypes.Link): { number }
	local result: { number } = {}
	for _, index in net.nodes[link.node].links do
		local other = net.links[index]
		if other == link or other.from == link.from then
			continue
		end
		local touches = false
		for i = 0, 16 do
			local p = Junctions.linkPoint(link, i / 16)
			for k = 0, 16 do
				local q = Junctions.linkPoint(other, k / 16)
				if vector.magnitude(p - q) < 2 then
					touches = true
				end
			end
		end
		if touches then
			table.insert(result, index)
		end
	end
	return result
end

export type Section = {
	center: vector,
	left: vector, -- paved edge left of the +s direction
	right: vector,
	leftWidth: number,
	rightWidth: number,
	normal: vector, -- at the centre line
}

function RoadNetwork.section(road: Road, s: number): Section
	local left, right = RoadSurface.widths(road.surface, s)
	local center, normal = RoadSurface.at(road.surface, s, 0)
	return {
		center = center,
		left = (RoadSurface.at(road.surface, s, -left)),
		right = (RoadSurface.at(road.surface, s, right)),
		leftWidth = left,
		rightWidth = right,
		normal = normal,
	}
end

--[[
	Arc lengths from `from` to `to` for flat facets between neighbouring stations: halfway between two of them neither
	paved edge nor the centre is further than `tolerance` (m) from the straight connection.
]]
function RoadNetwork.stations(road: Road, from: number, to: number, tolerance: number, longest: number?): { number }
	local t = road.surface
	local function fits(a: number, b: number): boolean
		for _, side in { -1, 0, 1 } do
			local function place(s: number): vector
				local left, right = RoadSurface.widths(t, s)
				return (RoadSurface.at(t, s, if side < 0 then -left elseif side > 0 then right else 0))
			end
			local p, q = place(a), place(b)
			for _, share in { 0.25, 0.5, 0.75 } do
				local m = place(a + (b - a) * share)
				local d = q - p
				local along = math.clamp(vector.dot(m - p, d) / vector.dot(d, d), 0, 1)
				if vector.magnitude(m - (p + d * along)) > tolerance then
					return false
				end
			end
		end
		return true
	end
	local result = { from }
	local s = from
	local size = longest or 40
	while s < to - 1e-6 do
		size = math.min(size * 2, longest or 40)
		while size > 1 and not fits(s, math.min(s + size, to)) do
			size *= 0.8
		end
		s = math.min(s + size, to)
		-- Do not leave a sliver at the end
		if to - s < 1 then
			s = to
		end
		table.insert(result, s)
	end
	return result
end

function RoadNetwork.corridorHeight(corridor: RoadTypes.Corridor, s: number): number
	return corridor.y0 + (corridor.y1 - corridor.y0) * s / corridor.alignment.length
end

return table.freeze(RoadNetwork)
