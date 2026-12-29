--!strict
local Navigator = require("../src/world/Navigator")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local T = require("./support/T")
local World = require("../src/world/World")

local world = World.load("district")
local net = assert(world.network)

local function lanePlace(lane: any, along: number): (vector, number)
	return RoadNetwork.lanePoint(net, lane, along)
end

T.test("from every lane to every station: the way hangs together and ends there", function()
	for _, station in world.stations do
		local navigator = assert(Navigator.new(net, station.position), station.id)
		for _, lane in net.lanes do
			local position, heading = lanePlace(lane, RoadNetwork.laneLength(net, lane) / 2)
			local fresh = assert(Navigator.new(net, station.position))
			local advice = assert(fresh:advise(position, heading), `{station.id} from lane {lane.index}`)
			local direct = vector.magnitude((position - station.position) * vector.create(1, 0, 1))
			T.truthy(advice.remaining >= direct - 220, `{station.id}: {advice.remaining} m, direct {direct} m`)
			T.equal(advice.edges[1], lane.edge)
			for i = 2, #advice.edges do
				local a, b = net.edges[advice.edges[i - 1]], net.edges[advice.edges[i]]
				T.truthy(a.from == b.from or a.from == b.to or a.to == b.from or a.to == b.to)
			end
			T.truthy(#advice.edges <= #net.edges)
		end
		T.truthy(navigator:advise(station.position, station.heading) ~= nil)
	end
end)

T.test("a driver who does as told arrives, and the distance only falls", function()
	for _, station in world.stations do
		for _, start in { 1, 20, 60, 100, 140 } do
			local navigator = assert(Navigator.new(net, station.position))
			local lane, along = net.lanes[start], 5
			local last, arrived = math.huge, false
			for _ = 1, 4000 do
				local position, heading = lanePlace(lane, along)
				local advice = assert(navigator:advise(position, heading))
				if advice.remaining < 15 then
					arrived = true
					break
				end
				if advice.turn == "turnaround" and advice.turnIn == 0 then
					for _, other in net.edges[lane.edge].lanes do
						if net.lanes[other].direction ~= lane.direction then
							lane, along = net.lanes[other], RoadNetwork.laneLength(net, lane) - along
							break
						end
					end
					last = math.huge
					continue
				end
				T.truthy(advice.remaining < last + 1, `{station.id}: {last} m, then {advice.remaining} m`)
				last = advice.remaining
				along += 10
				if along > RoadNetwork.laneLength(net, lane) then
					local nextEdge = advice.edges[2]
					local onward: number? = nil
					for _, sibling in net.edges[lane.edge].lanes do
						local from = net.lanes[sibling]
						if from.direction == lane.direction then
							for _, link in from.links do
								if net.lanes[net.links[link].to].edge == nextEdge then
									onward = net.links[link].to
								end
							end
						end
					end
					lane, along = net.lanes[assert(onward, `no link to edge {nextEdge}`)], 0
				end
			end
			T.truthy(arrived, `{station.id} from lane {start}`)
		end
	end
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
