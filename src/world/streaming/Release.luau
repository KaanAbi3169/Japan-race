--!strict
--[[
	When a car that was put somewhere may drive (pure). Server and driver's device count the ground around the place with
	the same rays. The server has everything there will ever be, so its count is what the device has to reach.
	Floor = ground under the wheels, without it a car is never released. Terrain = ground a car could leave the road to.
]]
local PhysicsTypes = require("../../physics/Types")

export type Frame = { position: vector, right: vector, up: vector, back: vector } -- centre of mass of the car
-- Does a ray hit something solid? `terrain`: only terrain counts.
export type Cast = (origin: vector, direction: vector, terrain: boolean) -> boolean
export type Count = { floor: number, terrain: number }
export type Decision = "wait" | "go" | "late" | "lost"

local Release = {}

Release.LIMIT = 10 -- s after which missing terrain no longer keeps a car, and missing floor is given up
Release.INTERVAL = 0.2 -- s between two counts
Release.RADIUS = 30 -- m, inside of StreamingMinRadius (128 studs = 35.8 m)
local DIRECTIONS = 8
local REACH = 1 -- m above and below the contact point of a wheel
local ASIDE = 0.15 -- m; facets of a road may leave a hairline gap that a single ray falls through
local ENOUGH = 3 -- wheels

-- Points on the map, seen from above, below which there has to be terrain
function Release.around(position: vector, low: vector, high: vector): { vector }
	local points: { vector } = {}
	local function add(x: number, z: number)
		if x > low.x and x < high.x and z > low.z and z < high.z then
			table.insert(points, vector.create(x, high.y, z))
		end
	end
	add(position.x, position.z)
	for k = 1, DIRECTIONS do
		local angle = k * 2 * math.pi / DIRECTIONS
		add(position.x + Release.RADIUS * math.sin(angle), position.z + Release.RADIUS * math.cos(angle))
	end
	return points
end

function Release.count(
	cast: Cast,
	spec: PhysicsTypes.VehicleSpec,
	frame: Frame,
	low: vector,
	high: vector,
	hasTerrain: boolean
): Count
	local count: Count = { floor = 0, terrain = 0 }
	local down = frame.up * (-2 * REACH)
	local axles = {
		{ back = -spec.wheelbase * (1 - spec.frontWeight), track = spec.trackFront },
		{ back = spec.wheelbase * spec.frontWeight, track = spec.trackRear },
	}
	for _, axle in axles do
		for _, side in { -0.5, 0.5 } do
			local wheel = frame.position
				+ frame.right * (side * axle.track)
				+ frame.back * axle.back
				+ frame.up * (REACH - spec.cgHeight)
			if
				cast(wheel, down, false)
				or cast(wheel + (frame.right + frame.back) * ASIDE, down, false)
				or cast(wheel - (frame.right + frame.back) * ASIDE, down, false)
			then
				count.floor += 1
			end
		end
	end
	if hasTerrain then
		for _, point in Release.around(frame.position, low, high) do
			if cast(point, vector.create(0, low.y - high.y, 0), true) then
				count.terrain += 1
			end
		end
	end
	return count
end

-- Counts reported by a device; anything else than small whole numbers is nil.
function Release.parse(floor: unknown, terrain: unknown): Count?
	if type(floor) ~= "number" or type(terrain) ~= "number" then
		return nil
	end
	local a, b = floor :: number, terrain :: number
	if a % 1 ~= 0 or b % 1 ~= 0 or a < 0 or a > 4 or b < 0 or b > DIRECTIONS + 1 then
		return nil
	end
	return { floor = a, terrain = b }
end

--[[
	total: how much terrain there is once all is written. device: last report, nil = none yet. waited: s.
	"late": may go, but terrain is missing. "lost": there is no floor even on the server, the car needs another place.
]]
function Release.decide(server: Count, device: Count?, total: number, waited: number): Decision
	local late = waited >= Release.LIMIT
	if server.floor == 0 then
		return if late then "lost" else "wait"
	elseif not device then
		return "wait"
	elseif device.floor < (if late then math.min(server.floor, ENOUGH) else server.floor) then
		return "wait"
	elseif server.terrain < total or device.terrain < server.terrain then
		return if late then "late" else "wait"
	end
	return "go"
end

return table.freeze(Release)
