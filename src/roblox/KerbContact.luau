--!strict
--[[
	A collision is reconstructed as ONE contact point, but a kerb is met by wheels: hit squarely by
	both front wheels, that point lies between them and damages neither. This finds the wheels that
	meet the kerb and gives each its own contact (pure, SI, body frame).
]]
local DamageProfile = require("../damage/Profile")

local KerbContact = {}

local AXLE = 0.5 -- m; wheels this close to the first one meet the kerb at the same time

-- normal: points into the car. inLane(wheel): is there a kerb in the path of this wheel?
-- Returns one contact point per wheel, keyed by its index; empty when no wheel is involved.
function KerbContact.perWheel(
	profile: DamageProfile.Profile,
	position: vector,
	normal: vector,
	inLane: (wheel: number) -> boolean
): { [number]: vector }
	local contacts: { [number]: vector } = {}
	local flat = vector.create(normal.x, 0, normal.z)
	if vector.magnitude(flat) < 0.3 then
		return contacts -- lies on the kerb instead of driving against it
	end
	flat = vector.normalize(flat)
	local found: { [number]: number } = {}
	local first = math.huge
	for i, wheel in profile.wheels do
		if inLane(i) then
			local gap = vector.dot(wheel.center - position, flat)
			found[i] = gap
			first = math.min(first, gap)
		end
	end
	for i, gap in found do
		if gap <= first + AXLE then
			local wheel = profile.wheels[i]
			local edge = wheel.center - flat * vector.dot(wheel.half, vector.abs(flat))
			contacts[i] = vector.create(edge.x, position.y, edge.z)
		end
	end
	return contacts
end

return table.freeze(KerbContact)
