--!strict
--[[
	What the control room holds about one car: where, when, how it knew. A record only changes through a sighting or a
	report; in between it gets older and less certain.
]]
local EmergencyTypes = require("./EmergencyTypes")
local Streets = require("./Streets")

type Record = EmergencyTypes.Record
type Description = EmergencyTypes.Description

local Knowledge = {}

local TRUST: { [EmergencyTypes.Source]: number } = { unit = 1, camera = 0.9, witness = 0.5 }
local HALF_LIFE = 20 -- s
local GUESS = 4 -- s an officer trusts his guess that the car just drove on
local FASTEST = 70 -- m/s, nobody gets further from the last place in the time since

-- plate: what is known of this very car, read now or before under the same track
function Knowledge.fromSighting(
	streets: Streets.Streets,
	seen: EmergencyTypes.Sighting,
	last: Record?,
	plate: string?
): Record
	local look = seen.description
	local description = { body = look.body, colour = look.colour, plate = look.plate or plate }
	return {
		description = description,
		position = seen.position,
		heading = seen.heading,
		speed = seen.speed,
		spot = (Streets.locate(streets, seen.position, seen.heading, if last then last.spot else nil)),
		evidence = { source = "unit", observedAt = seen.time, unit = seen.unit },
		seenAt = seen.time,
	}
end

-- `last` stays what it is if it is newer. A call never moves `seenAt`: only eyes keep a search alive.
function Knowledge.fromReport(streets: Streets.Streets, report: EmergencyTypes.Report, last: Record?): Record
	if last and last.evidence.observedAt >= report.observedAt then
		return last
	end
	return {
		-- A plate on a photo of a car that only looks like his says nothing about him
		description = if last then last.description else table.clone(report.description),
		position = report.position,
		heading = report.heading,
		speed = report.speed,
		spot = (Streets.locate(streets, report.position, report.heading)),
		evidence = { source = report.source, observedAt = report.observedAt },
		seenAt = if last then last.seenAt else report.observedAt,
	}
end

-- 0..1
function Knowledge.confidence(record: Record, time: number): number
	local age = math.max(0, time - record.evidence.observedAt)
	return TRUST[record.evidence.source] * 0.5 ^ (age / HALF_LIFE)
end

-- "sure": the plate. "likely": looks like it and could have come this far.
function Knowledge.matches(
	record: Record,
	description: Description,
	position: vector,
	time: number
): "sure" | "likely" | "no"
	local known = record.description
	if known.plate and description.plate then
		return if known.plate == description.plate then "sure" else "no"
	end
	local age = math.abs(time - record.evidence.observedAt) -- calls are about earlier
	local near = vector.magnitude(position - record.position) < FASTEST * age + 60
	return if near and known.body == description.body and known.colour == description.colour then "likely" else "no"
end

-- Where he should be if he just drove on: along his street, at most to the next junction.
function Knowledge.guess(streets: Streets.Streets, record: Record, time: number): EmergencyTypes.Spot?
	local spot = record.spot
	if not spot then
		return nil
	end
	local age = math.clamp(time - record.evidence.observedAt, 0, GUESS)
	return { way = spot.way, along = math.min(spot.along + record.speed * age, streets.ways[spot.way].length) }
end

return table.freeze(Knowledge)
