--!strict
--!native
local Types = require("./Types")

local Aero = {}

--[[
	Returns drag force (world), front and rear vertical load change (N, positive = downforce).
	Ground effect: downforce grows as the ride height falls below the reference height.
]]
function Aero.evaluate(
	spec: Types.AeroSpec,
	health: number,
	density: number,
	airVelocity: vector, -- vehicle velocity relative to the air, world
	right: vector,
	forward: vector,
	rideHeightFront: number,
	rideHeightRear: number
): (vector, number, number)
	local vf = vector.dot(airVelocity, forward)
	local vr = vector.dot(airVelocity, right)
	local speed = vector.magnitude(airVelocity)
	if speed < 0.1 then
		return vector.zero, 0, 0
	end
	local q = 0.5 * density
	local dragArea = spec.dragArea * (1 + 0.35 * (1 - health))
	local drag = -forward * (q * dragArea * speed * vf) - right * (q * spec.sideArea * speed * vr)

	local qf = q * vf * math.abs(vf)
	if vf <= 0 then
		qf = 0 -- wings are stalled when travelling backwards
	end
	local function ground(height: number): number
		return 1 + spec.groundEffect * math.clamp(1 - height / spec.referenceHeight, -0.5, 1)
	end
	return drag,
		qf * spec.liftAreaFront * health * ground(rideHeightFront),
		qf * spec.liftAreaRear * health * ground(rideHeightRear)
end

return table.freeze(Aero)
