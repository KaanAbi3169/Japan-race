--!strict
--!native
-- Small scalar / rotation helpers shared by the physics package.
local Mathx = {}

function Mathx.finite(x: number): boolean
	return x == x and x ~= math.huge and x ~= -math.huge
end

function Mathx.finiteVector(v: vector): boolean
	return Mathx.finite(v.x) and Mathx.finite(v.y) and Mathx.finite(v.z)
end

function Mathx.approach(current: number, target: number, maxDelta: number): number
	local d = target - current
	if d > maxDelta then
		return current + maxDelta
	elseif d < -maxDelta then
		return current - maxDelta
	end
	return target
end

-- Exact first-order lag; stable for any dt and frame-rate independent.
function Mathx.damp(current: number, target: number, rate: number, dt: number): number
	return target + (current - target) * math.exp(-rate * dt)
end

function Mathx.smoothstep(lo: number, hi: number, x: number): number
	local t = math.clamp((x - lo) / (hi - lo), 0, 1)
	return t * t * (3 - 2 * t)
end

-- Piecewise linear lookup in an ascending { {x, y}, ... } table, clamped at both ends.
function Mathx.lookup(curve: { { number } }, x: number): number
	local n = #curve
	if x <= curve[1][1] then
		return curve[1][2]
	end
	for i = 2, n do
		local b = curve[i]
		if x <= b[1] then
			local a = curve[i - 1]
			return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1])
		end
	end
	return curve[n][2]
end

function Mathx.rotate(v: vector, unitAxis: vector, angle: number): vector
	local c, s = math.cos(angle), math.sin(angle)
	return v * c + vector.cross(unitAxis, v) * s + unitAxis * (vector.dot(unitAxis, v) * (1 - c))
end

-- Advances an orthonormal basis by a world angular velocity and re-orthonormalises it.
function Mathx.integrateBasis(right: vector, up: vector, omega: vector, dt: number): (vector, vector, vector)
	local speed = vector.magnitude(omega)
	if speed > 1e-9 then
		local axis = omega / speed
		right = Mathx.rotate(right, axis, speed * dt)
		up = Mathx.rotate(up, axis, speed * dt)
	end
	up = vector.normalize(up)
	right = vector.normalize(right - up * vector.dot(right, up))
	return right, up, vector.cross(right, up)
end

-- Euler's equations for one step: world angular velocity after `torque`, including the gyroscopic term.
-- inertia: principal moments about right, up and back.
function Mathx.integrateSpin(
	spin: vector,
	torque: vector,
	inertia: vector,
	right: vector,
	up: vector,
	back: vector,
	dt: number
): vector
	local ox, oy, oz = vector.dot(spin, right), vector.dot(spin, up), vector.dot(spin, back)
	ox += (vector.dot(torque, right) - (inertia.z - inertia.y) * oy * oz) / inertia.x * dt
	oy += (vector.dot(torque, up) - (inertia.x - inertia.z) * oz * ox) / inertia.y * dt
	oz += (vector.dot(torque, back) - (inertia.y - inertia.x) * ox * oy) / inertia.z * dt
	return right * ox + up * oy + back * oz
end

return table.freeze(Mathx)
