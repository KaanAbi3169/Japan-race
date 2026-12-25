--!strict
--[[
	Traffic signals and level crossings as a pure function of one shared clock (s). Server and clients build the same
	program from the same network and pass the same time (in Roblox: Workspace:GetServerTimeNow()), so nothing is sent.

	Junction: every signal group in turn: green, amber, all red. All junctions share CYCLE; the offset of a junction is the
	travel time along its main road, which gives a green wave in the direction of rising arc length.
	Crossing: open, warning (bell, barrier still up: only who cannot stop any more may pass), closed.
	Trains run by timetable on the rail corridor, one track per direction, on the left.
]]
local Alignment = require("../roads/Alignment")
local RoadTypes = require("../roads/RoadTypes")

export type Aspect = "green" | "amber" | "red"
export type Barrier = "open" | "warning" | "closed"
export type Junction = { node: number, offset: number, starts: { number }, greens: { number } }
export type Crossing = { node: number, s: number } -- arc length on the rail corridor
export type Service = { direction: number, period: number, offset: number } -- a train enters at offset + n * period
export type Program = {
	junctions: { [number]: Junction }, -- by node index
	crossings: { [number]: Crossing },
	services: { Service },
	rail: RoadTypes.Corridor?,
}

local Signals = {}

Signals.CYCLE = 60 -- s
Signals.AMBER = 3
Signals.ALL_RED = 2
Signals.TRAIN_SPEED = 22 -- m/s
Signals.TRAIN_LENGTH = 54 -- m, three cars
Signals.TRACK_OFFSET = 1.9 -- m left of the corridor axis, in driving direction
Signals.WARNING = 5 -- s from the first bell until the crossing counts as closed
Signals.CLOSE_BEFORE = 25 -- s from the first bell until the train arrives
Signals.OPEN_AFTER = 3 -- s after its last axle

local MAIN_SHARE = { bypass = 0.64 } :: { [string]: number }
local ZONE = 5 -- m, half length of track that belongs to a crossing

function Signals.new(net: RoadTypes.Network, services: { Service }?): Program
	local program: Program = {
		junctions = {},
		crossings = {},
		services = services or {
			{ direction = 1, period = 240, offset = 20 },
			{ direction = -1, period = 240, offset = 130 },
		},
		rail = nil,
	}
	for _, corridor in net.corridors do
		if corridor.kind == "rail" and not program.rail then
			program.rail = corridor
		end
	end
	local rail = program.rail
	for _, node in net.nodes do
		if node.control == "signal" then
			local groups, offset, share = 1, 0, 0.54
			for _, arm in node.arms do
				groups = math.max(groups, arm.signalGroup)
				if arm.main then
					local edge = net.edges[arm.edge]
					local road = net.roads[edge.road]
					offset = (if arm.atStart then edge.s0 else edge.s1) / (road.class.limit / 3.6)
					share = MAIN_SHARE[road.class.id] or 0.54
				end
			end
			-- Group 1 = main road; the others share what it leaves
			local change = Signals.AMBER + Signals.ALL_RED
			local green = Signals.CYCLE - groups * change
			local first = math.round(green * (if groups > 2 then share - 0.1 else share))
			local starts: { number }, greens: { number } = {}, {}
			local t = 0
			for group = 1, groups do
				starts[group] = t
				greens[group] = if group == 1 then first else (green - first) / (groups - 1)
				t += greens[group] + change
			end
			program.junctions[node.index] = {
				node = node.index,
				offset = offset % Signals.CYCLE,
				starts = starts,
				greens = greens,
			}
		elseif node.control == "level_crossing" and rail then
			local s = Alignment.nearest(rail.alignment, node.position.x, node.position.z)
			program.crossings[node.index] = { node = node.index, s = s }
		end
	end
	return program
end

-- Aspect of a signal group and the seconds until it changes. Nodes without signals are always green.
function Signals.aspect(program: Program, node: number, group: number, time: number): (Aspect, number)
	local junction = program.junctions[node]
	if not junction or #junction.greens < 2 then
		return "green", math.huge
	end
	local green = junction.greens[group]
	local into = (time - junction.offset - junction.starts[group]) % Signals.CYCLE
	if into < green then
		return "green", green - into
	elseif into < green + Signals.AMBER then
		return "amber", green + Signals.AMBER - into
	end
	return "red", Signals.CYCLE - into
end

function Signals.barrier(program: Program, node: number, time: number): Barrier
	local crossing, rail = program.crossings[node], program.rail
	if not crossing or not rail then
		return "open"
	end
	local result: Barrier = "open"
	for _, service in program.services do
		local distance = if service.direction > 0 then crossing.s else rail.alignment.length - crossing.s
		local arrival = service.offset + (distance - ZONE) / Signals.TRAIN_SPEED
		local since = (time - arrival + Signals.CLOSE_BEFORE) % service.period
		local passing = (2 * ZONE + Signals.TRAIN_LENGTH) / Signals.TRAIN_SPEED
		if since < Signals.CLOSE_BEFORE + passing + Signals.OPEN_AFTER then
			if since >= Signals.WARNING then
				return "closed"
			end
			result = "warning"
		end
	end
	return result
end

--[[
	Front of the train of a service: arc length on the rail corridor, or nil while none is on the map. The value may lie
	up to one train length beyond the corridor while the tail leaves. Rail height: RoadNetwork.corridorHeight.
]]
function Signals.train(program: Program, service: number, time: number): number?
	local rail, item = program.rail, program.services[service]
	if not rail or not item then
		return nil
	end
	local travelled = (time - item.offset) % item.period * Signals.TRAIN_SPEED
	if travelled > rail.alignment.length + Signals.TRAIN_LENGTH then
		return nil
	end
	return if item.direction > 0 then travelled else rail.alignment.length - travelled
end

return table.freeze(Signals)
