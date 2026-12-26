--!strict
--[[
	SI vectors <-> Roblox. `Vector3` and the Luau `vector` are the same runtime type; the casts
	only satisfy the type checker. All factors come from shared/Units.
]]
local Units = require("../shared/Units")

local Convert = {}

function Convert.toVector3(v: vector): Vector3
	return v :: any
end

function Convert.toVector(v: Vector3): vector
	return v :: any
end

-- metres (or m/s) -> studs (studs/s)
function Convert.studs(v: vector): Vector3
	return (v * Units.STUDS_PER_METER) :: any
end

function Convert.meters(v: Vector3): vector
	return (v :: any) * Units.METERS_PER_STUD
end

-- N -> engine force, N*m -> engine torque
function Convert.force(v: vector): Vector3
	return (v * Units.ROWTONS_PER_NEWTON) :: any
end

function Convert.torque(v: vector): Vector3
	return (v * Units.ROWTON_STUDS_PER_NEWTON_METER) :: any
end

function Convert.frame(position: vector, right: vector, up: vector, back: vector): CFrame
	return CFrame.fromMatrix(Convert.studs(position), right :: any, up :: any, back :: any)
end

-- Level frame at a ground point, yaw 0 = -Z, positive = left.
function Convert.heading(position: vector, heading: number): CFrame
	return CFrame.new(Convert.studs(position)) * CFrame.Angles(0, heading, 0)
end

return table.freeze(Convert)
