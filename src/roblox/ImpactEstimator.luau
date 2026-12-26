--!strict
--[[
	Reconstructs collisions from the change of motion the engine applied beyond our own wrench
	(pure math, SI, body frame, origin = centre of mass).

	Impulse J = m * dv and J's moment r x J = I * dw give the line of action; its entry point into
	the car's bounding box is the contact. This needs no contact manifold, works for any obstacle
	and only runs on the peer that simulates the car.
]]
local ImpactEstimator = {}

export type Contact = { position: vector, normal: vector, impulse: number }

function ImpactEstimator.estimate(
	mass: number,
	inertia: vector,
	halfSize: vector,
	center: vector, -- centre of the bounding box relative to the centre of mass
	deltaVelocity: vector,
	deltaSpin: vector
): Contact?
	local speed = vector.magnitude(deltaVelocity)
	if not (speed > 1e-6) or speed == math.huge then
		return nil
	end
	local normal = deltaVelocity / speed -- the obstacle pushes the car this way
	local impulse = mass * speed
	local moment = vector.create(inertia.x * deltaSpin.x, inertia.y * deltaSpin.y, inertia.z * deltaSpin.z)
	-- Point of the line of action closest to the centre of mass
	local point = vector.cross(normal, moment) / impulse
	-- Friction and multi-point contacts can push the line outside the body: clamp it.
	point = vector.clamp(point, center - halfSize, center + halfSize)
	-- Walk against the push direction until the box surface is reached.
	local distance = math.huge
	local function limit(p: number, n: number, low: number, high: number)
		if math.abs(n) > 1e-6 then
			distance = math.min(distance, if n > 0 then (p - low) / n else (p - high) / n)
		end
	end
	limit(point.x, normal.x, center.x - halfSize.x, center.x + halfSize.x)
	limit(point.y, normal.y, center.y - halfSize.y, center.y + halfSize.y)
	limit(point.z, normal.z, center.z - halfSize.z, center.z + halfSize.z)
	return { position = point - normal * math.max(distance, 0), normal = normal, impulse = impulse }
end

-- Velocity (world) and spin (body frame) after `dt` under a constant wrench, integrated like the
-- engine does (240 Hz, gyroscopic term included). Anything beyond this came from a contact.
function ImpactEstimator.predict(
	mass: number,
	inertia: vector,
	gravity: number,
	velocity: vector,
	spin: vector, -- body frame
	force: vector, -- world
	torque: vector, -- body frame
	dt: number
): (vector, vector)
	local steps = math.max(1, math.ceil(dt * 240 - 1e-6))
	local h = dt / steps
	local x, y, z = spin.x, spin.y, spin.z
	for _ = 1, steps do
		x += (torque.x - (inertia.z - inertia.y) * y * z) / inertia.x * h
		y += (torque.y - (inertia.x - inertia.z) * z * x) / inertia.y * h
		z += (torque.z - (inertia.y - inertia.x) * x * y) / inertia.z * h
	end
	return velocity + (force / mass - vector.create(0, gravity, 0)) * dt, vector.create(x, y, z)
end

return table.freeze(ImpactEstimator)
