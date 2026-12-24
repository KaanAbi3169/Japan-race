--!strict
--!native
--[[
	Visual dents: a pure displacement field evaluated per mesh vertex on the client.
	Each dent pushes along its direction with the C1 kernel (1 - (d/r)^2)^2, exactly zero from the
	radius outwards. Overlapping dents add up and saturate smoothly at MAX_DISPLACEMENT.
]]
local DamageTypes = require("./Types")

local Deformation = {}

Deformation.MAX_DISPLACEMENT = 0.9 -- m

-- `point` is in the body frame (see Profile.meshOrigin for mesh coordinates).
function Deformation.displace(point: vector, dents: { DamageTypes.Dent }): vector
	local px, py, pz = point.x, point.y, point.z
	local sx, sy, sz = 0, 0, 0
	for _, dent in dents do
		local x, y, z = px - dent.x, py - dent.y, pz - dent.z
		local radius = dent.radius
		local q = (x * x + y * y + z * z) / (radius * radius)
		if q < 1 then
			local weight = dent.depth * (1 - q) * (1 - q)
			sx += dent.dx * weight
			sy += dent.dy * weight
			sz += dent.dz * weight
		end
	end
	local magnitude = math.sqrt(sx * sx + sy * sy + sz * sz)
	if not (magnitude > 0) or magnitude == math.huge then
		return point
	end
	-- 8-norm saturation: < 0.2 % off below half the limit, never above it.
	local scale = 1 / (1 + (magnitude / Deformation.MAX_DISPLACEMENT) ^ 8) ^ 0.125
	return vector.create(px + sx * scale, py + sy * scale, pz + sz * scale)
end

return table.freeze(Deformation)
