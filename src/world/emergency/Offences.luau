--!strict
--[[
	What an officer can say after having watched a car: one `Watch` per track, fed with sightings only. Speed and side of
	the road have to last, so that one bad step or a car avoiding something is no offence. Whoever was struck is excused
	for some seconds, also when nobody reported it but his car jumped as no engine moves it; not from a speed he drove
	before. Whoever is pushed along is excused from the red light he is pushed over, never from his speed.
]]
local Config = require("./EmergencyConfig")
local EmergencyTypes = require("./EmergencyTypes")
local Signals = require("../traffic/Signals")
local Streets = require("./Streets")

export type Watch = {
	time: number,
	spot: EmergencyTypes.Spot?,
	speed: number,
	plate: string?, -- read at any time under this track
	speeding: number, -- s without a break
	reckless: number,
	wrongSide: number,
	excusedUntil: number,
	fast: boolean, -- was too fast of his own accord when he was struck: that goes on counting
}

local Offences = {}

local GAP = 0.6 -- s between two sightings that still belong together
local WRONG_SIDE = 2.4 -- m right of the kerb lane beyond all lanes of his direction
local OVER = 1 -- m past the stop line
local JOLT, ENGINE = 1.5, 12 -- m/s and m/s2: more speed gained than this comes from outside

function Offences.new(): Watch
	return {
		time = -math.huge,
		spot = nil,
		speed = 0,
		plate = nil,
		speeding = 0,
		reckless = 0,
		wrongSide = 0,
		excusedUntil = -math.huge,
		fast = false,
	}
end

-- Over the limit by more than the service cares about
function Offences.tooFast(limit: number, speed: number): boolean
	return speed > limit * Config.SPEEDING.factor + Config.SPEEDING.extra
end

function Offences.reckless(limit: number, speed: number): boolean
	return speed > limit * Config.RECKLESS.factor + Config.RECKLESS.extra
end

local function ranRed(
	streets: Streets.Streets,
	program: Signals.Program,
	before: EmergencyTypes.Spot,
	now: EmergencyTypes.Spot,
	time: number
): boolean
	local way = streets.ways[before.way]
	local line = way.stop + OVER
	if before.along > line or (now.way == before.way and now.along <= line) then
		return false
	end
	if now.way ~= before.way then
		local follows = false
		for _, exit in way.exits do
			follows = follows or exit.way == now.way
		end
		if not follows then
			return false
		end
	end
	local since = time - Config.RED_TIME
	return (
		Signals.aspect(program, way.node, way.group, time) == "red"
		and Signals.aspect(program, way.node, way.group, since) == "red"
	) or Signals.barrier(program, way.node, since) == "closed"
end

function Offences.watch(
	watch: Watch,
	streets: Streets.Streets,
	program: Signals.Program,
	seen: EmergencyTypes.Sighting
): EmergencyTypes.Offence?
	local dt = seen.time - watch.time
	if dt > GAP or dt < 0 then
		watch.spot, watch.speeding, watch.reckless, watch.wrongSide = nil, 0, 0, 0
		watch.speed, dt = seen.speed, 0
	end
	local before = watch.spot
	local spot, side = Streets.locate(streets, seen.position, seen.heading, before)
	if seen.struck or seen.speed - watch.speed > JOLT + ENGINE * dt then
		watch.fast = before ~= nil and Offences.tooFast(streets.ways[before.way].limit, watch.speed)
		-- One blow after the other is no free pass: a running excuse is not extended, and the next one needs a pause
		if seen.time >= watch.excusedUntil + Config.STRUCK_REST then
			watch.excusedUntil = seen.time + Config.STRUCK_TIME
		end
	end
	watch.time, watch.spot, watch.speed = seen.time, spot, seen.speed
	watch.plate = seen.description.plate or watch.plate
	if seen.permit then
		return nil
	end
	local excused = seen.time < watch.excusedUntil
	if seen.impact >= Config.COLLISION and not excused then
		return "collision"
	end
	if not spot or (excused and not watch.fast) then
		watch.speeding, watch.reckless, watch.wrongSide = 0, 0, 0
		return nil
	end
	local way = streets.ways[spot.way]
	local lanes = 0
	for _, lane in streets.graph.net.edges[way.edge].lanes do
		lanes += if streets.graph.net.lanes[lane].direction == streets.graph.net.lanes[way.lane].direction then 1 else 0
	end
	local width = streets.graph.net.lanes[way.lane].width
	local wrong = way.opposite ~= nil and side > (lanes - 1) * width + WRONG_SIDE and seen.speed > 8
	watch.speeding = if Offences.tooFast(way.limit, seen.speed) then watch.speeding + dt else 0
	watch.reckless = if Offences.reckless(way.limit, seen.speed) then watch.reckless + dt else 0
	watch.wrongSide = if wrong then watch.wrongSide + dt else 0
	if watch.reckless >= Config.RECKLESS_TIME or watch.wrongSide >= Config.RECKLESS_TIME then
		return "dangerous"
	elseif
		before
		and not (excused or seen.pushed)
		and seen.speed > Config.RED_SPEED
		and ranRed(streets, program, before, spot, seen.time)
	then
		return "red_light"
	elseif watch.speeding >= Config.SPEEDING_TIME then
		return "speeding"
	end
	return nil
end

return table.freeze(Offences)
