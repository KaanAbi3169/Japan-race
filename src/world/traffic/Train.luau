--!strict
--[[
	The local train: where its three cars are and what they look like (pure, metres). Purely a picture of the timetable
	in Signals; an original, generic commuter train.
]]
local Alignment = require("../roads/Alignment")
local RoadNetwork = require("../roads/RoadNetwork")
local SignalParts = require("./SignalParts")
local Signals = require("./Signals")

export type Role = "body" | "window" | "stripe" | "roof" | "under" | "front" | "rear"
-- Frame of a car: origin between the rails under its middle, x right, y up, z back, -z in driving direction
export type Piece = { role: Role, center: vector, size: vector }

local Train = {}

Train.CARS = 3
Train.CAR_LENGTH = Signals.TRAIN_LENGTH / Train.CARS -- m, with the gap
Train.WIDTH = 2.8
Train.HEIGHT = 3.65
local GAP = 0.5
local BOGIE = 6.2 -- m from the middle of a car

local function box(role: Role, y0: number, y1: number, z0: number, z1: number, width: number): Piece
	return {
		role = role,
		center = vector.create(0, (y0 + y1) / 2, (z0 + z1) / 2),
		size = vector.create(width, y1 - y0, z1 - z0),
	}
end

local CARS: { { Piece } } = {}
for i = 1, Train.CARS do
	local half = (Train.CAR_LENGTH - GAP) / 2
	local pieces = {
		box("body", 0.95, 3.45, -half, half, Train.WIDTH),
		box("window", 1.95, 2.75, -half - 0.02, half + 0.02, Train.WIDTH + 0.04),
		box("stripe", 1.45, 1.65, -half - 0.02, half + 0.02, Train.WIDTH + 0.04),
		box("roof", 3.45, Train.HEIGHT, -half + 0.1, half - 0.1, Train.WIDTH - 0.3),
		box("under", 0.2, 0.95, -half + 1, half - 1, 2.2),
	}
	if i == 1 then
		table.insert(pieces, box("front", 1.12, 1.3, -half - 0.05, -half + 0.1, 2.1))
	elseif i == Train.CARS then
		table.insert(pieces, box("rear", 1.12, 1.3, half - 0.1, half + 0.05, 2.1))
	end
	CARS[i] = table.freeze(pieces)
end
Train.PIECES = table.freeze(CARS) -- by car, the first one leads

-- Frame of a car, or nil while it is off the map (its middle beyond the end of the line, inside the tunnel).
function Train.car(program: Signals.Program, service: number, car: number, time: number): SignalParts.Frame?
	local front, rail = Signals.train(program, service, time), program.rail
	if not front or not rail then
		return nil
	end
	local direction = program.services[service].direction
	local length = rail.alignment.length
	local s = front - direction * (car - 0.5) * Train.CAR_LENGTH
	if s < 0 or s > length then
		return nil
	end
	local function point(at: number): vector
		local on = math.clamp(at, 0, length)
		local x, z = Alignment.point(rail.alignment, on)
		-- Straight on beyond the end of the line
		local fx, fz = Alignment.forward(Alignment.state(rail.alignment, on).heading)
		return vector.create(x + fx * (at - on), RoadNetwork.corridorHeight(rail, at), z + fz * (at - on))
	end
	-- A car stands on its bogies
	local ahead, behind = point(s + direction * BOGIE), point(s - direction * BOGIE)
	local back = vector.normalize(behind - ahead)
	local right = vector.normalize(vector.cross(vector.create(0, 1, 0), back))
	return { position = (ahead + behind) / 2, right = right, up = vector.cross(back, right), back = back }
end

return table.freeze(Train)
