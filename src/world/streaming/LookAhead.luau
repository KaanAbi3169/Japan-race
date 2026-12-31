--!strict
-- Where a car will be in a moment (pure): along its lane and straight on through junctions, beside the streets as the crow flies.
local RoadNetwork = require("../roads/RoadNetwork")
local RoadTypes = require("../roads/RoadTypes")

local LookAhead = {}

LookAhead.MARGIN = 3 -- s the ground has to be there in advance
LookAhead.INTERVAL = 0.5 -- s between two requests; at 90 m/s 45 m, so the areas of StreamingMinRadius (36 m) overlap
LookAhead.LONGEST = 2 -- s between two requests while the engine is still busy with the last one
LookAhead.SLOW = 25 -- m/s; below it the ground around the car (StreamingMinRadius) is enough
local REACH = 8 -- m to look for a lane
local FLAT = vector.create(1, 0, 1)

local function onward(net: RoadTypes.Network, lane: RoadTypes.Lane): RoadTypes.Link?
	local best: RoadTypes.Link? = nil
	for _, index in lane.links do
		local link = net.links[index]
		if link.movement == "straight" then
			return link
		elseif link.movement ~= "turnaround" then
			best = best or link
		end
	end
	return best
end

--[[
	How far ahead to ask, s. `interval`: s since the last request. Until the next one the car gets that much closer, and
	the ground takes a moment to arrive. On a slow connection the areas no longer overlap; between them only
	StreamingTargetRadius helps.
]]
function LookAhead.time(interval: number): number
	if interval > 2 * LookAhead.LONGEST then
		interval = LookAhead.INTERVAL -- the car was slow meanwhile, nothing was asked for
	end
	return LookAhead.MARGIN + 0.5 + math.clamp(interval, LookAhead.INTERVAL, LookAhead.LONGEST)
end

-- nil for a car that is slow, and for positions no car can have: they come from the driver's device.
function LookAhead.point(net: RoadTypes.Network?, position: vector, velocity: vector, time: number): vector?
	local speed = vector.magnitude(velocity)
	if not (speed >= LookAhead.SLOW and speed < 1000 and vector.dot(position, position) < 1e8) then
		return nil
	end
	local left = speed * time
	local straight = position + velocity * FLAT * time
	if not net then
		return straight
	end
	local heading = math.atan2(-velocity.x, -velocity.z)
	local lane, along = RoadNetwork.nearestLane(net, position, heading, REACH)
	if not lane then
		return straight
	end
	local _, direction = RoadNetwork.lanePoint(net, lane, math.clamp(along, 0, RoadNetwork.laneLength(net, lane)))
	if math.cos(direction - heading) < 0.7 then
		return straight -- crosses the street
	end
	left += along
	for _ = 1, 50 do
		local length = RoadNetwork.laneLength(net, lane)
		if left <= length then
			return (RoadNetwork.lanePoint(net, lane, math.max(left, 0)))
		end
		left -= length
		local link = onward(net, lane)
		if not link then
			return (RoadNetwork.lanePoint(net, lane, length))
		elseif left <= link.length then
			return link.p3
		end
		left -= link.length
		lane = net.lanes[link.to]
	end
	return straight
end

return table.freeze(LookAhead)
