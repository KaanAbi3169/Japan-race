--!strict
--[[
	A driver touched a traffic vehicle on his screen. The client sends the id and the pose it saw; the server decides
	whether that can be true. Pure.
]]
local TrafficReport = {}

export type Report = { id: number, position: vector, heading: number }

local SIZE = 17
local DELAY = 0.6 -- s: what the screen shows is older than what the server knows, and the report travels
local SLACK = 3 -- m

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
	vehicle, speed, length: the traffic vehicle as the server knows it. car, carSpeed: the reporting car.
	Both have to be able to have met at the reported place.
]]
function TrafficReport.isPlausible(
	report: Report,
	vehicle: vector,
	speed: number,
	length: number,
	car: vector,
	carSpeed: number
): boolean
	if vector.magnitude(report.position - vehicle) > SLACK + speed * DELAY then
		return false
	end
	return vector.magnitude(report.position - car) <= SLACK + length / 2 + 2.5 + carSpeed * DELAY
end

return table.freeze(TrafficReport)
