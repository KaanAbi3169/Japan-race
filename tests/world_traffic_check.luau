--!strict
--!native
--[[
	Independent observer for the traffic specs: looks only at poses, the network and the shared clock, and counts what must
	never happen. Stop lines come from the network, not from the lane graph the traffic uses.
]]
local Alignment = require("../src/world/roads/Alignment")
local RoadTypes = require("../src/world/roads/RoadTypes")
local Signals = require("../src/world/traffic/Signals")
local Traffic = require("../src/world/traffic/Traffic")

export type Pose = { position: vector, heading: number, width: number, length: number }
type Memory = { vehicle: Traffic.Vehicle, position: vector, speed: number, segment: number, s: number }
export type Report = {
	steps: number,
	vehicleSeconds: number,
	metres: number,
	overlaps: number, -- pairs of vehicles touching each other
	redLines: number, -- stop line crossed at red or behind a closed barrier
	onTracks: number, -- vehicle on a crossing while a train passes
	jumps: number,
	brakes: number, -- harder than the vehicle can
	broken: number, -- NaN or infinite output
	longestStop: number, -- s
	crossed: number, -- stop lines crossed in total
	red: number, -- vehicles seen waiting at a red signal
	first: string, -- description of the first violation
}

local Check = {}

function Check.new(): Report
	return {
		steps = 0,
		vehicleSeconds = 0,
		metres = 0,
		overlaps = 0,
		redLines = 0,
		onTracks = 0,
		jumps = 0,
		brakes = 0,
		broken = 0,
		longestStop = 0,
		crossed = 0,
		red = 0,
		first = "",
	}
end

function Check.pose(v: Traffic.Vehicle): Pose
	return { position = v.position, heading = v.heading, width = v.body.width, length = v.body.length }
end

function Check.overlap(a: Pose, b: Pose): boolean
	local d = b.position - a.position
	if math.abs(d.y) > 3 or d.x * d.x + d.z * d.z > (a.length + b.length) ^ 2 then
		return false
	end
	-- A line between two boxes exists exactly if it is parallel to one of their sides
	for _, heading in { a.heading, a.heading + math.pi / 2, b.heading, b.heading + math.pi / 2 } do
		local x, z = Alignment.forward(heading)
		local function reach(p: Pose): number
			local fx, fz = Alignment.forward(p.heading)
			return math.abs(fx * x + fz * z) * p.length / 2 + math.abs(fz * x - fx * z) * p.width / 2
		end
		if math.abs(d.x * x + d.z * z) >= reach(a) + reach(b) then
			return false
		end
	end
	return true
end

local function lineAt(net: RoadTypes.Network, lane: RoadTypes.Lane): (number, RoadTypes.Node, number)
	local edge = net.edges[lane.edge]
	local node = net.nodes[if lane.direction > 0 then edge.to else edge.from]
	for _, arm in node.arms do
		if arm.edge == lane.edge and arm.atStart == (lane.direction < 0) then
			return edge.s1 - edge.s0 - edge.trim0 - edge.trim1 - (arm.stopLine - arm.trim), node, arm.signalGroup
		end
	end
	error("lane without arm")
end

function Check.step(
	r: Report,
	world: Traffic.World,
	time: number,
	dt: number,
	viewers: { vector },
	obstacles: { Traffic.Obstacle }
)
	local net = world.graph.net
	local before: { [number]: Memory } = {}
	for _, v in world.vehicles do
		before[v.id] = { vehicle = v, position = v.position, speed = v.speed, segment = v.path[v.at], s = v.s }
	end
	Traffic.step(world, time, dt, viewers, obstacles)
	r.steps += 1
	local function note(what: string, v: Traffic.Vehicle)
		if r.first == "" then
			r.first =
				`{what} at t={time}: {v.body.id} {v.id}, segment {v.path[v.at]} s={v.s} v={v.speed} at {v.position}`
		end
	end
	for i, v in world.vehicles do
		r.vehicleSeconds += dt
		r.metres += v.speed * dt
		r.longestStop = math.max(r.longestStop, v.still)
		local sum = v.position.x + v.position.y + v.position.z + v.heading + v.pitch + v.roll + v.speed
		if sum ~= sum or math.abs(sum) == math.huge then
			r.broken += 1
			note("broken output", v)
		end
		local old = before[v.id]
		if old and old.vehicle == v then
			if v.speed < old.speed - v.body.brake * dt - 1e-6 then
				r.brakes += 1
				note("braked too hard", v)
			end
			if vector.magnitude(v.position - old.position) > math.max(v.speed, old.speed) * dt * 1.25 + 0.2 then
				r.jumps += 1
				note("jump", v)
			end
			if old.segment <= #net.lanes and v.oldLane == 0 then
				local line, node, group = lineAt(net, net.lanes[old.segment])
				local segment = v.path[v.at]
				local after = if segment == old.segment then v.s else if segment > #net.lanes then math.huge else v.s
				if old.s <= line and after > line then
					r.crossed += 1
					if
						Signals.aspect(world.program, node.index, group, time) == "red"
						or Signals.barrier(world.program, node.index, time) == "closed"
					then
						r.redLines += 1
						note("red line crossed", v)
					end
				elseif v.speed == 0 and v.waiting == "signal" then
					r.red += 1
				end
			end
		end
		for k = i + 1, #world.vehicles do
			local other = world.vehicles[k]
			local dx, dz = other.position.x - v.position.x, other.position.z - v.position.z
			if dx * dx + dz * dz < 81 and Check.overlap(Check.pose(v), Check.pose(other)) then
				r.overlaps += 1
				note(`overlap with {other.body.id} {other.id} s={other.s}`, v)
			end
		end
	end
	for index, crossing in world.program.crossings do
		for service, item in world.program.services do
			local front = Signals.train(world.program, service, time)
			if front then
				local ahead = (front - crossing.s) * item.direction
				if ahead > -3 and ahead < Signals.TRAIN_LENGTH + 3 then
					for _, v in world.vehicles do
						local d = v.position - net.nodes[index].position
						-- 1.9 m to the track, 1.5 m half a train, half a vehicle
						if vector.magnitude(d) < 3.4 + v.body.length / 2 then
							r.onTracks += 1
							note("on the tracks", v)
						end
					end
				end
			end
		end
	end
end

return table.freeze(Check)
