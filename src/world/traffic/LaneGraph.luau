--!strict
--!native
--!optimize 2
--[[
	The road network prepared for vehicles on rails: lanes and links become numbered SEGMENTS (lanes keep their index,
	link i is segment laneCount + i) with length, speed profile, conflicts and pose. Built once, read-only afterwards.
]]
local Alignment = require("../roads/Alignment")
local Junctions = require("../roads/Junctions")
local RoadClasses = require("../roads/RoadClasses")
local RoadNetwork = require("../roads/RoadNetwork")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")

export type LinkData = {
	link: RoadTypes.Link,
	from: number, -- segments
	to: number,
	node: number,
	arcs: { number }, -- 17 distances from the start
	xs: { number },
	zs: { number },
	dx: number, -- direction of arrival at the node
	dz: number,
	normal: vector,
	speed: number, -- m/s, reference speed in this curve
	conflicts: { number }, -- segments that must not be used at the same time
	conflictsWith: { [number]: boolean },
	siblings: { number }, -- segments that start at the same lane ...
	shared: { number }, -- ... and the length of the common part
}
export type LaneData = {
	lane: RoadTypes.Lane,
	base: number, -- arc length on the road at the start of the lane
	surface: RoadSurface.Table,
	class: RoadClasses.ClassId,
	stop: number, -- distance from the start of the lane to the stop line
	node: number, -- at its end
	limit: number,
	profile: { number }, -- reference speed every PROFILE metres, braking for curves included
	next: { number }, -- link segments open to traffic
	opposite: number, -- the only lane of the other direction, or 0
	left: number, -- neighbour of the same direction, or 0
	right: number,
	used: boolean, -- false: lots and dead ends, no traffic
}
export type LaneGraph = {
	net: RoadTypes.Network,
	laneCount: number,
	count: number,
	length: { number },
	lanes: { LaneData },
	links: { LinkData }, -- by link index = segment - laneCount
}

local LaneGraph = {}

local PROFILE = 5 -- m
local LATERAL = 2.2 -- m/s2, reference lateral acceleration in curves
local SLOWING = 1.4 -- m/s2, deceleration towards a curve
local CONFLICT = 2.6 -- m; paths closer than this conflict. Opposing street lanes are 2.75 m apart and must not.
local SAMPLES = 16

LaneGraph.SLOWING = SLOWING

local function curveSpeed(curvature: number): number
	return math.sqrt(LATERAL / math.max(math.abs(curvature), 1e-4))
end

local function linkData(net: RoadTypes.Network, link: RoadTypes.Link): LinkData
	local arcs, xs, zs = { 0 }, { link.p0.x }, { link.p0.z }
	local last, length = link.p0, 0
	local lastHeading, tightest = nil :: number?, 0
	for i = 1, SAMPLES do
		local p = Junctions.linkPoint(link, i / SAMPLES)
		local d = p - last
		local step = vector.magnitude(d)
		length += step
		arcs[i + 1], xs[i + 1], zs[i + 1] = length, p.x, p.z
		local heading = Alignment.headingOf(d.x, d.z)
		if lastHeading then
			local turn = math.abs((heading - lastHeading + math.pi) % (2 * math.pi) - math.pi)
			tightest = math.max(tightest, turn / step)
		end
		lastHeading, last = heading, p
	end
	local arrive = vector.normalize(link.p1 - link.p0)
	local node = net.nodes[link.node]
	return {
		link = link,
		from = link.from,
		to = link.to,
		node = link.node,
		arcs = arcs,
		xs = xs,
		zs = zs,
		dx = arrive.x,
		dz = arrive.z,
		normal = vector.normalize(vector.create(-node.slopeX, 1, -node.slopeZ)),
		speed = math.min(curveSpeed(tightest), net.lanes[link.from].limit, net.lanes[link.to].limit),
		conflicts = {},
		conflictsWith = {},
		siblings = {},
		shared = {},
	}
end

-- Distance of a point to the path of a link, in plan.
local function pathDistance(data: LinkData, x: number, z: number): number
	local best = math.huge
	local xs, zs = data.xs, data.zs
	for i = 1, SAMPLES do
		local ax, az = xs[i], zs[i]
		local ex, ez = xs[i + 1] - ax, zs[i + 1] - az
		local t = math.clamp(((x - ax) * ex + (z - az) * ez) / (ex * ex + ez * ez), 0, 1)
		local dx, dz = ax + ex * t - x, az + ez * t - z
		best = math.min(best, dx * dx + dz * dz)
	end
	return math.sqrt(best)
end

function LaneGraph.new(net: RoadTypes.Network): LaneGraph
	local laneCount = #net.lanes
	local graph: LaneGraph = {
		net = net,
		laneCount = laneCount,
		count = laneCount + #net.links,
		length = {},
		lanes = {},
		links = {},
	}
	for i, lane in net.lanes do
		local edge = net.edges[lane.edge]
		local road = net.roads[edge.road]
		local length = RoadNetwork.laneLength(net, lane)
		graph.length[i] = length
		local node = if lane.direction > 0 then edge.to else edge.from
		local stop = length
		for _, arm in net.nodes[node].arms do
			if arm.edge == edge.index and arm.atStart == (lane.direction < 0) then
				stop = length - (arm.stopLine - arm.trim)
			end
		end
		local data: LaneData = {
			lane = lane,
			base = if lane.direction > 0 then edge.s0 + edge.trim0 else edge.s1 - edge.trim1,
			surface = road.surface,
			class = road.class.id,
			stop = stop,
			node = node,
			limit = lane.limit,
			profile = {},
			next = {},
			opposite = 0,
			left = 0,
			right = 0,
			used = net.nodes[edge.from].lot == nil and net.nodes[edge.to].lot == nil,
		}
		local count = math.ceil(length / PROFILE) + 1
		for k = count, 1, -1 do
			local s = data.base + lane.direction * math.min((k - 1) * PROFILE, length)
			local curvature = Alignment.state(road.alignment, s).curvature
			-- Radius of the lane itself, not of the centre line
			local own = curvature / math.max(1 + lane.u * curvature, 0.3)
			local speed = math.min(curveSpeed(own), lane.limit)
			if k < count then
				speed = math.min(speed, math.sqrt(data.profile[k + 1] ^ 2 + 2 * SLOWING * PROFILE))
			else
				data.profile = table.create(count, 0)
			end
			data.profile[k] = speed
		end
		local opposing, only = 0, 0
		for _, other in edge.lanes do
			local o = net.lanes[other]
			if o.direction ~= lane.direction then
				opposing += 1
				only = other
			elseif o.order == lane.order - 1 then
				data.left = other
			elseif o.order == lane.order + 1 then
				data.right = other
			end
		end
		data.opposite = if opposing == 1 then only else 0
		graph.lanes[i] = data
	end
	for i, link in net.links do
		graph.links[i] = linkData(net, link)
		graph.length[laneCount + i] = graph.links[i].arcs[SAMPLES + 1]
	end
	for i, a in graph.links do
		for _, k in net.nodes[a.node].links do
			if k <= i then
				continue
			end
			local b = graph.links[k]
			if a.from == b.from then
				-- Common part: up to the last sample that is still close to the other path
				local function common(p: LinkData, q: LinkData): number
					local reach = 0
					for n = 1, SAMPLES + 1 do
						if pathDistance(q, p.xs[n], p.zs[n]) < CONFLICT then
							reach = p.arcs[n]
						else
							break
						end
					end
					return reach
				end
				table.insert(a.siblings, laneCount + k)
				table.insert(a.shared, common(b, a))
				table.insert(b.siblings, laneCount + i)
				table.insert(b.shared, common(a, b))
				continue
			end
			for n = 1, SAMPLES + 1 do
				if pathDistance(b, a.xs[n], a.zs[n]) < CONFLICT or pathDistance(a, b.xs[n], b.zs[n]) < CONFLICT then
					table.insert(a.conflicts, laneCount + k)
					table.insert(b.conflicts, laneCount + i)
					a.conflictsWith[laneCount + k], b.conflictsWith[laneCount + i] = true, true
					break
				end
			end
		end
	end
	-- Traffic keeps out of lots and of every lane from which there is no way on
	local changed = true
	while changed do
		changed = false
		for _, lane in graph.lanes do
			local open = {}
			for _, k in lane.lane.links do
				if graph.lanes[graph.links[k].to].used and graph.links[k].link.movement ~= "turnaround" then
					table.insert(open, laneCount + k)
				end
			end
			lane.next = open
			if lane.used and #open == 0 then
				lane.used = false
				changed = true
			end
		end
	end
	return graph
end

-- Reference speed on a lane (m/s) at a distance from its start.
function LaneGraph.laneSpeed(lane: LaneData, s: number): number
	local profile = lane.profile
	local f = math.clamp(s / PROFILE, 0, #profile - 1.001)
	local i = f // 1
	return profile[i + 1] + (profile[i + 2] - profile[i + 1]) * (f - i)
end

--[[
	Point on the road surface at a distance from the start of a segment, `side` metres right of its centre in driving
	direction, and the surface normal there.
]]
function LaneGraph.point(graph: LaneGraph, segment: number, s: number, side: number): (vector, vector)
	if segment <= graph.laneCount then
		local lane = graph.lanes[segment]
		local direction = lane.lane.direction
		return RoadSurface.at(lane.surface, lane.base + direction * s, lane.lane.u + side * direction)
	end
	local data = graph.links[segment - graph.laneCount]
	local arcs = data.arcs
	s = math.clamp(s, 0, arcs[SAMPLES + 1])
	local i = 1
	while i < SAMPLES and arcs[i + 1] < s do
		i += 1
	end
	local t = (i - 1 + (s - arcs[i]) / (arcs[i + 1] - arcs[i])) / SAMPLES
	local link = data.link
	if link.path then
		return Junctions.linkPoint(link, t), data.normal -- turning round on a lot; not used by traffic
	end
	local r = 1 - t
	local p0, p1, p2, p3 = link.p0, link.p1, link.p2, link.p3
	local p = p0 * (r * r * r) + p1 * (3 * r * r * t) + p2 * (3 * r * t * t) + p3 * (t * t * t)
	if side ~= 0 then
		local d = (p1 - p0) * (r * r) + (p2 - p1) * (2 * r * t) + (p3 - p2) * (t * t)
		p += vector.normalize(vector.cross(d, data.normal)) * side
	end
	return p, data.normal
end

return table.freeze(LaneGraph)
