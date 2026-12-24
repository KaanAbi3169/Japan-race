--!strict
--[[
	Client -> server claim "my car touched something". It carries geometry only: the server looks
	up mass and material of the obstacle itself, bounds the speed by what it observed, and alone
	computes damage. A false claim can therefore only damage the sender's own car.
	Under-reporting is covered by `SpeedWatch`: unexplained loss of speed becomes an impact too.
	Layout: position i16*3 (mm), normal i16*3, relative velocity i16*3 (cm/s) = 18 bytes, body frame.
]]
local ImpactReport = {}

export type Claim = { position: vector, normal: vector, relativeVelocity: vector }

ImpactReport.SIZE = 18

function ImpactReport.encode(claim: Claim): buffer
	local b = buffer.create(ImpactReport.SIZE)
	local function write(at: number, v: vector, scale: number)
		for i, x in { v.x, v.y, v.z } do
			local n = if x == x then math.clamp(math.round(x * scale), -32767, 32767) else 0
			buffer.writei16(b, at + (i - 1) * 2, n)
		end
	end
	write(0, claim.position, 1000)
	write(6, claim.normal, 32767)
	write(12, claim.relativeVelocity, 100)
	return b
end

function ImpactReport.decode(payload: unknown): Claim?
	if type(payload) ~= "buffer" then
		return nil
	end
	local b = payload :: buffer
	if buffer.len(b) ~= ImpactReport.SIZE then
		return nil
	end
	local function read(at: number, scale: number): vector
		return vector.create(buffer.readi16(b, at), buffer.readi16(b, at + 2), buffer.readi16(b, at + 4)) / scale
	end
	local normal = read(6, 32767)
	local length = vector.magnitude(normal)
	if length < 0.9 or length > 1.1 then
		return nil
	end
	return { position = read(0, 1000), normal = normal / length, relativeVelocity = read(12, 100) }
end

--[[
	Bounds a claim with server knowledge. nil = impossible (outside the body).
	maxSpeed: highest speed of this car (plus the obstacle's) the server saw recently.
]]
function ImpactReport.bound(claim: Claim, halfSize: vector, center: vector, maxSpeed: number): Claim?
	local d = claim.position - center
	local slack = 0.3
	if
		math.abs(d.x) > halfSize.x + slack
		or math.abs(d.y) > halfSize.y + slack
		or math.abs(d.z) > halfSize.z + slack
	then
		return nil
	end
	local speed = vector.magnitude(claim.relativeVelocity)
	local limit = maxSpeed + 3
	if speed > limit then
		return {
			position = claim.position,
			normal = claim.normal,
			relativeVelocity = claim.relativeVelocity * (limit / speed),
		}
	end
	return claim
end

-- Sliding comparison of observed speed loss with what tires and reported impacts can explain.
export type SpeedWatch = {
	reference: number,
	unexplained: number, -- s
	credit: number, -- m/s of loss explained by reports; report and speed arrive in any order
	creditLeft: number, -- s until the credit expires
}

local MAX_DECELERATION = 18 -- m/s^2: tires, drag and slope with a margin
local TRIGGER = 6 -- m/s; smaller cheats are not worth false positives

function ImpactReport.newWatch(): SpeedWatch
	return { reference = 0, unexplained = 0, credit = 0, creditLeft = 0 }
end

function ImpactReport.resetWatch(watch: SpeedWatch, speed: number)
	watch.reference, watch.unexplained = speed, 0
	watch.credit, watch.creditLeft = 0, 0
end

-- A verified report explains the loss of up to its closing speed.
function ImpactReport.explain(watch: SpeedWatch, claim: Claim)
	watch.credit += math.max(0, -vector.dot(claim.relativeVelocity, claim.normal))
	watch.creditLeft = 1.5
end

--[[
	Call with the replicated speed. `reference` falls no faster than the tires allow; a loss that
	stays unexplained for 0.3 s (time for the report to arrive) is returned in m/s, else nil.
]]
function ImpactReport.watch(watch: SpeedWatch, speed: number, dt: number): number?
	watch.reference = math.max(speed, watch.reference - MAX_DECELERATION * dt)
	watch.creditLeft -= dt
	if watch.creditLeft <= 0 then
		watch.credit = 0
	end
	local loss = watch.reference - speed
	if loss >= TRIGGER and watch.credit > 0 then
		local used = math.min(loss, watch.credit)
		watch.reference -= used
		watch.credit -= used
		loss -= used
	end
	if loss < TRIGGER then
		watch.unexplained = 0
		return nil
	end
	watch.unexplained += dt
	if watch.unexplained < 0.3 then
		return nil
	end
	-- the reference already decayed while waiting
	loss += MAX_DECELERATION * watch.unexplained
	ImpactReport.resetWatch(watch, speed)
	return loss
end

return table.freeze(ImpactReport)
