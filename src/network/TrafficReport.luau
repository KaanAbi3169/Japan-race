--!strict
--[[
	A driver touched a traffic vehicle on his screen. The client sends the id and the pose it saw; the server decides
	whether that can be true. Pure.
]]
local Footprint = require("../shared/Footprint")

local TrafficReport = {}

export type Report = { id: number, position: vector, heading: number }
export type Body = { shape: Footprint.Footprint, velocity: vector }

local SIZE = 17
local DELAY = 0.6 -- s: what the screen shows is older than what the server knows, and the report travels
local SLACK = 1.5 -- m
local HEIGHT = 2.5 -- m
local TURN, RADIUS = 0.35, 6 -- rad; m, tightest bend a vehicle drives meanwhile
local BEND = 0.2 -- of the way it can have gone sideways, in a bend
local CLOSING = 0.5 -- m/s
local REACH = 0.4 -- m each side
local OVERLAP = 0.1 -- m each side that another car may stand in it, its place is not exact either
local FLAT = vector.create(1, 0, 1)

function TrafficReport.encode(report: Report): buffer
	local b = buffer.create(SIZE)
	buffer.writeu8(b, 0, report.id)
	buffer.writef32(b, 1, report.position.x)
	buffer.writef32(b, 5, report.position.y)
	buffer.writef32(b, 9, report.position.z)
	buffer.writef32(b, 13, report.heading)
	return b
end

function TrafficReport.decode(payload: unknown): Report?
	if type(payload) ~= "buffer" or buffer.len(payload :: buffer) ~= SIZE then
		return nil
	end
	local b = payload :: buffer
	local position = vector.create(buffer.readf32(b, 1), buffer.readf32(b, 5), buffer.readf32(b, 9))
	local heading = buffer.readf32(b, 13)
	if not (vector.dot(position, position) < 1e8) or not (math.abs(heading) < 100) then
		return nil
	end
	return { id = buffer.readu8(b, 0), position = position, heading = heading }
end

--[[
	vehicle: as the server knows it. car: the reporting one. others: the cars of the other drivers. Shapes are seen from
	above. The reported pose has to fit the vehicle, the car has to touch it there while one moves against the other, and
	nobody else may stand in it.
]]
function TrafficReport.isPlausible(report: Report, vehicle: Body, car: Body, others: { Footprint.Footprint }): boolean
	local was, now = vehicle.shape, report.position
	local speed = vector.magnitude(vehicle.velocity)
	local gap = now - was.position
	if math.abs(gap.y) > HEIGHT or vector.magnitude(gap * FLAT) > SLACK + speed * DELAY then
		return false
	end
	local _, side = Footprint.axes(was.heading)
	if math.abs(vector.dot(gap, side)) > SLACK + BEND * speed * DELAY then
		return false
	end
	local turned = (report.heading - was.heading + math.pi) % (2 * math.pi) - math.pi
	if math.abs(turned) > TURN + speed * DELAY / RADIUS then
		return false
	end
	if
		vector.magnitude(car.velocity - vehicle.velocity) < CLOSING
		or math.abs(car.shape.position.y - now.y) > HEIGHT
	then
		return false
	end
	local there: Footprint.Footprint =
		{ position = now, heading = report.heading, halfWidth = was.halfWidth, halfLength = was.halfLength }
	for _, other in others do
		if math.abs(other.position.y - now.y) < HEIGHT and Footprint.touching(there, other, -OVERLAP) then
			return false
		end
	end
	-- The car on the server is older than the report; after a hard stop it can be newer.
	local moving = table.clone(car.shape)
	for t = -0.2, DELAY, 0.05 do
		moving.position = car.shape.position + car.velocity * t
		if Footprint.touching(there, moving, REACH) then
			return true
		end
	end
	return false
end

return table.freeze(TrafficReport)
