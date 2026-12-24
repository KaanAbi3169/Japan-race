--!strict
--[[
	A homogeneous box whose principal inertia equals a given tensor (pure math, SI).
	  Ix = m/12 (h^2 + l^2), Iy = m/12 (w^2 + l^2), Iz = m/12 (w^2 + h^2)
	Roblox derives mass and inertia of an assembly from its non-massless parts, so ONE such box
	gives the assembly exactly the mass properties of the vehicle spec.
]]
local InertiaBox = {}

-- Returns size (x = width, y = height, z = length) in metres and density in kg/m^3.
function InertiaBox.solve(mass: number, inertia: vector): (vector, number)
	local k = 6 / mass
	local w2 = k * (inertia.y + inertia.z - inertia.x)
	local h2 = k * (inertia.x + inertia.z - inertia.y)
	local l2 = k * (inertia.x + inertia.y - inertia.z)
	if not (mass > 0) or not (w2 > 0 and h2 > 0 and l2 > 0) then
		error(`inertia {inertia} with mass {mass} violates the triangle inequality of a rigid body`, 2)
	end
	local size = vector.create(math.sqrt(w2), math.sqrt(h2), math.sqrt(l2))
	return size, mass / (size.x * size.y * size.z)
end

function InertiaBox.inertia(mass: number, size: vector): vector
	local x2, y2, z2 = size.x * size.x, size.y * size.y, size.z * size.z
	return vector.create(y2 + z2, x2 + z2, x2 + y2) * (mass / 12)
end

return table.freeze(InertiaBox)
