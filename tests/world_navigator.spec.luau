--!strict
local Junctions = require("../src/world/roads/Junctions")
local Navigator = require("../src/world/Navigator")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local T = require("./support/T")
local World = require("../src/world/World")

local world = World.load("district")
local net = assert(world.network)

local function lanePlace(lane: any, along: number): (vector, number)
	return RoadNetwork.lanePoint(net, lane, along)
end

local FLAT = vector.create(1, 0, 1)
local function apart(a: vector, b: vector): number
	return vector.magnitude((a - b) * FLAT)
end

-- Shortest way in another manner: forward from the end of a lane over whole streets, node to node. Returns m to the
-- start of every street and direction ("edge:direction") and to every node.
local function search(lane: any, turnarounds: boolean): ({ [string]: number }, { [number]: number })
	local reached: { [string]: number }, nodes: { [number]: number } = {}, {}
	local open = { { edge = lane.edge, direction = lane.direction, at = 0 } }
	while #open > 0 do
		local best = 1
		for i, item in open do
			best = if item.at < open[best].at then i else best
		end
		local item = table.remove(open, best) :: any
		local edge = net.edges[item.edge]
		local node = if item.direction > 0 then edge.to else edge.from
		nodes[node] = math.min(nodes[node] or math.huge, item.at)
		for _, index in edge.lanes do
			if net.lanes[index].direction ~= item.direction then
				continue
			end
			for _, id in net.lanes[index].links do
				local link = net.links[id]
				local to = net.lanes[link.to]
				local key = `{to.edge}:{to.direction}`
				if not reached[key] and (turnarounds or link.movement ~= "turnaround") then
					reached[key] = item.at
					local length = net.edges[to.edge].s1 - net.edges[to.edge].s0
					table.insert(open, { edge = to.edge, direction = to.direction, at = item.at + length })
				end
			end
		end
	end
	return reached, nodes
end

T.test("the way is the shortest one, also compared with another search", function()
	local compared = 0
	for _, station in world.stations do
		local target, along = RoadNetwork.nearestLane(net, station.position, station.heading, 20)
		for _, lane in net.lanes do
			local length = RoadNetwork.laneLength(net, lane)
			local position, heading = lanePlace(lane, length / 2)
			local advice = assert(Navigator.new(net, station.position)):advise(position, heading)
			T.equal(advice.edges[1], lane.edge)
			for i = 2, #advice.edges do
				local a, b = net.edges[advice.edges[i - 1]], net.edges[advice.edges[i]]
				T.truthy(a.from == b.from or a.from == b.to or a.to == b.from or a.to == b.to)
			end
			if advice.turn == "turnaround" and advice.turnIn == 0 or target and target.edge == lane.edge then
				continue
			end
			local edge = net.edges[lane.edge]
			local rest = length / 2 + (if lane.direction > 0 then edge.trim1 else edge.trim0)
			local function best(turnarounds: boolean): number
				local reached, nodes = search(lane, turnarounds)
				if not target then
					local yard = net.nodeById.yard
					return rest + (nodes[yard.index] or math.huge) + apart(yard.position, station.position)
				end
				local goal = net.edges[target.edge]
				local whole = goal.s1 - goal.s0
				local s = along + (if target.direction > 0 then goal.trim0 else goal.trim1)
				local own = reached[`{target.edge}:{target.direction}`] or math.huge
				local other = reached[`{target.edge}:{-target.direction}`] or math.huge
				return rest + math.min(own + s, other + whole - s)
			end
			local name = `{station.id} from lane {lane.index}: {advice.remaining} m`
			T.truthy(advice.remaining <= best(false) + 1, `{name}, possible {best(false)} m`)
			T.truthy(advice.remaining >= best(true) - 1, `{name}, not possible, {best(true)} m`)
			compared += 1
		end
	end
	T.truthy(compared > 500, `{compared}`)
end)

T.test("a driver who does as told arrives at the place itself, through every junction", function()
	for _, station in world.stations do
		for start = 1, #net.lanes, 7 do
			local navigator = assert(Navigator.new(net, station.position))
			local lane, along = net.lanes[start], 5
			local last, driven, arrived = math.huge, 0, false
			local from = lanePlace(lane, along)
			local first = navigator:advise(from, select(2, lanePlace(lane, along))).remaining
			local function told(position: vector, heading: number): any
				arrived = arrived or navigator:hasArrived(position)
				local advice = navigator:advise(position, heading)
				if not arrived then
					T.truthy(advice.remaining < last + 35, `{station.id}: {last} m, then {advice.remaining} m`)
				end
				last = advice.remaining
				return advice
			end
			while not arrived and driven < 9000 do
				local advice = told(lanePlace(lane, along))
				if advice.turn == "turnaround" and advice.turnIn == 0 then
					for _, other in net.edges[lane.edge].lanes do
						if net.lanes[other].direction ~= lane.direction then
							lane, along = net.lanes[other], RoadNetwork.laneLength(net, lane) - along
							break
						end
					end
					last = math.huge
				end
				along += 10
				driven += 10
				if along > RoadNetwork.laneLength(net, lane) and not arrived then
					advice = told(lanePlace(lane, RoadNetwork.laneLength(net, lane)))
					local onward: number? = nil
					for _, sibling in net.edges[lane.edge].lanes do
						if net.lanes[sibling].direction == lane.direction then
							for _, link in net.lanes[sibling].links do
								if net.lanes[net.links[link].to].edge == advice.edges[2] then
									onward = link
								end
							end
						end
					end
					if onward then
						local link = net.links[onward]
						for i = 1, 3 do
							local a, b = Junctions.linkPoint(link, i / 4), Junctions.linkPoint(link, i / 4 + 0.05)
							local inside = told(a, math.atan2(-(b.x - a.x), -(b.z - a.z)))
							if link.movement ~= "turnaround" and not arrived then
								T.equal(inside.turn == "turnaround" and inside.turnIn == 0, false, `link {link.index}`)
							end
						end
						lane, along = net.lanes[link.to], 0
					end
					driven += 20
				end
			end
			T.truthy(arrived, `{station.id} from lane {start}`)
			T.truthy(driven < first * 1.15 + 100, `{station.id} from lane {start}: {driven} m driven, {first} m told`)
		end
	end
end)

T.test("the yard of the garage: out by its own exits, from any heading", function()
	local yard = world.stations[1]
	for _, station in world.stations do
		if station.id == "garage" then
			continue
		end
		local navigator = assert(Navigator.new(net, station.position))
		for heading = 0, 6 do
			local advice = navigator:advise(yard.position, heading)
			local edge = net.edges[advice.edges[1]]
			local node = net.nodeById.yard.index
			T.truthy(edge.from == node or edge.to == node, `{station.id}: starts on edge {edge.index}`)
			T.equal(advice.turn == "turnaround" and advice.turnIn == 0, false)
		end
	end
	-- Every metre inside the yard counts, on the way and to the next turn
	local node = net.nodeById.yard
	local away = apart(yard.position, node.position)
	for _, station in world.stations do
		if station.id ~= "garage" then
			local navigator = assert(Navigator.new(net, station.position))
			local far, near = navigator:advise(yard.position, 0), navigator:advise(node.position, 0)
			T.near(far.remaining - near.remaining, away, 0.1, station.id)
			T.near(far.turnIn - near.turnIn, if near.turn then away else 0, 0.1, station.id)
		end
	end
	local home = assert(Navigator.new(net, yard.position))
	T.truthy(home:hasArrived(net.nodeById.yard.position), "in the yard")
	T.equal(#home:advise(net.nodeById.yard.position, 0).edges, 0)
	local shrine = world.stations[4]
	local there = assert(Navigator.new(net, shrine.position))
	T.truthy(there:hasArrived(shrine.position + vector.create(20, 0, 0)))
	T.equal(there:hasArrived(shrine.position + vector.create(30, 0, 0)), false)
end)

T.test("a car park up to 60 m beside a street still leads to that street", function()
	local shrine = assert(Navigator.new(net, world.stations[4].position))
	local count = 0
	for _, lane in net.lanes do
		local length = RoadNetwork.laneLength(net, lane)
		local on, heading = lanePlace(lane, length / 2)
		local place = on + vector.create(-math.cos(heading), 0, math.sin(heading)) * 45
		if length > 100 and RoadNetwork.nearestLane(net, place, heading, 40) == nil then
			T.truthy(#shrine:advise(place, heading).edges > 0, `lane {lane.index}`)
			count += 1
		end
	end
	T.truthy(count > 10, `{count}`)
end)

T.test("beside the streets: as the crow flies, and no old advice", function()
	local shrine = world.stations[4]
	local navigator = assert(Navigator.new(net, shrine.position))
	navigator:advise(world.stations[1].position, 0)
	local far = vector.create(-1150, 0, -1400)
	T.near(navigator:advise(far, 0).remaining, apart(far, shrine.position), 0.1)
	-- In the middle of a junction right after a question from far away
	for _, link in net.links do
		if link.movement == "turnaround" then
			continue
		end
		navigator:advise(far, 0)
		local a, b = Junctions.linkPoint(link, 0.5), Junctions.linkPoint(link, 0.55)
		local now = navigator:advise(a, math.atan2(-(b.x - a.x), -(b.z - a.z)))
		T.truthy(math.abs(now.remaining - apart(far, shrine.position)) > 1e-3, `link {link.index}`)
	end
end)

T.test("against a one-way street: turn round", function()
	local count = 0
	for _, edge in net.edges do
		if #edge.lanes == 1 then
			local lane = net.lanes[edge.lanes[1]]
			local position, heading = lanePlace(lane, RoadNetwork.laneLength(net, lane) / 2)
			for _, station in world.stations do
				local advice = assert(Navigator.new(net, station.position)):advise(position, heading + math.pi)
				T.equal(advice.turn, "turnaround")
				T.equal(advice.turnIn, 0)
			end
			local ahead = lanePlace(lane, 5)
			local advice = assert(Navigator.new(net, ahead)):advise(position, heading + math.pi)
			T.equal(advice.turn, "turnaround", "the place is close, but only from the other end")
			count += 1
		end
	end
	T.equal(count, 3)
end)

T.test("a turn is announced on its side with its distance", function()
	local seen = { left = 0, right = 0 }
	for _, link in net.links do
		if link.movement == "straight" or link.movement == "turnaround" then
			continue
		end
		local from, to = net.lanes[link.from], net.lanes[link.to]
		if RoadNetwork.laneLength(net, from) < 60 or RoadNetwork.laneLength(net, to) < 40 then
			continue
		end
		local goal = lanePlace(to, 10)
		local position, heading = lanePlace(from, RoadNetwork.laneLength(net, from) - 30)
		local advice = assert(assert(Navigator.new(net, goal)):advise(position, heading))
		if #advice.edges == 2 and advice.edges[2] == to.edge then
			T.equal(advice.turn, link.movement)
			T.near(advice.turnIn, 40, 25)
			if link.movement == "left" then
				seen.left += 1
			else
				seen.right += 1
			end
		end
	end
	T.truthy(seen.left > 20 and seen.right > 20, `{seen.left} left, {seen.right} right`)
end)

T.test("driving away from a place on the same street: turn round", function()
	for _, lane in net.lanes do
		local length = RoadNetwork.laneLength(net, lane)
		if length > 500 then
			local position, heading = lanePlace(lane, 300)
			local behind, onward = lanePlace(lane, 220), lanePlace(lane, 380)
			local back = assert(assert(Navigator.new(net, behind)):advise(position, heading))
			T.equal(back.turn, "turnaround")
			T.near(back.remaining, 80, 5)
			local on = assert(assert(Navigator.new(net, onward)):advise(position, heading))
			T.equal(on.turn, nil)
			T.near(on.remaining, 80, 5)
		end
	end
end)

T.finish()
