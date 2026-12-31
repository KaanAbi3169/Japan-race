--!strict
--[[
	Road paint as data. Lines follow the road: at arc length s a line lies at the offset `offset` from its reference -
	the centre line or the paved edge on one side (which moves in widened curves). Lines and transverse marks end at
	the junction areas; a line stops at the stop line if the junction has a pedestrian crossing.

	Japanese practice: white broken centre line = overtaking allowed, yellow solid = do not cross to overtake,
	white solid edge lines, stop line across the approaching lanes only.
]]
local RoadTypes = require("./RoadTypes")

export type Line = {
	reference: "centre" | "left" | "right",
	offset: number, -- m, + = right of the reference in +s direction
	width: number,
	color: "white" | "yellow",
	dash: number, -- m painted, 0 = solid
	gap: number,
	from: number, -- arc length on the road
	to: number,
}
export type Bar = {
	kind: "stop_line" | "crosswalk",
	from: number, -- arc length range covered, along the road
	to: number,
	left: number, -- lateral range, u
	right: number,
}

local RoadMarkings = {}

local LINE = 0.15 -- m
local STOP = 0.45

function RoadMarkings.edge(net: RoadTypes.Network, edge: RoadTypes.Edge): ({ Line }, { Bar })
	local road = net.roads[edge.road]
	local class = road.class
	local from, to = edge.s0 + edge.trim0, edge.s1 - edge.trim1
	local lines: { Line } = {}
	local bars: { Bar } = {}
	local half = class.median / 2 + math.max(class.forward, class.backward) * class.laneWidth
	if class.backward == 0 then
		half = class.forward * class.laneWidth / 2
	end
	for _, atStart in { true, false } do
		local node = net.nodes[if atStart then edge.from else edge.to]
		local at = if atStart then from else to
		local sign = if atStart then 1 else -1
		if node.crosswalk then
			local a, b = at + sign * 0.8, at + sign * 3.8
			local w = half + class.shoulder
			local bar: Bar = { kind = "crosswalk", from = math.min(a, b), to = math.max(a, b), left = -w, right = w }
			table.insert(bars, bar)
		end
		-- Traffic towards this node drives on the left of its direction
		local arriving = if atStart then class.backward else class.forward
		local control = node.control
		local waits = control ~= "turnaround"
		if control == "priority" then
			for _, arm in node.arms do
				if arm.edge == edge.index and arm.atStart == atStart and arm.main then
					waits = false
				end
			end
		end
		if waits and arriving > 0 then
			local distance = if node.crosswalk then 5.5 else 1
			local s = at + sign * distance
			local inner = class.median / 2
			local left, right = -half, -inner
			if class.backward == 0 then
				right = half
			elseif atStart then
				left, right = inner, half
			end
			local bar: Bar = { kind = "stop_line", from = s - STOP / 2, to = s + STOP / 2, left = left, right = right }
			table.insert(bars, bar)
		end
		if node.crosswalk then
			if atStart then
				from += 5.5
			else
				to -= 5.5
			end
		end
	end
	local function line(reference: "centre" | "left" | "right", offset: number, yellow: boolean, dash: number)
		table.insert(lines, {
			reference = reference,
			offset = offset,
			width = LINE,
			color = if yellow then "yellow" :: "yellow" else "white" :: "white",
			dash = dash,
			gap = dash,
			from = from,
			to = to,
		})
	end
	if class.median > 0 then
		line("centre", -class.median / 2, false, 0)
		line("centre", class.median / 2, false, 0)
	elseif class.backward > 0 and class.id ~= "street" and class.id ~= "old_lane" then
		-- No overtaking on the pass and in the narrow main streets
		line("centre", 0, class.id ~= "arterial", if class.id == "arterial" then 5 else 0)
	end
	for i = 1, class.forward - 1 do
		line("centre", -(class.median / 2 + i * class.laneWidth), false, 5)
	end
	for i = 1, class.backward - 1 do
		line("centre", class.median / 2 + i * class.laneWidth, false, 5)
	end
	line("left", class.shoulder, false, 0)
	line("right", -class.shoulder, false, 0)
	return lines, bars
end

return table.freeze(RoadMarkings)
