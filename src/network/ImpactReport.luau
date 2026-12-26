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

-- Is the claimed contact on the car at all? (0.3 m tolerance)
function ImpactReport.onBody(claim: Claim, halfSize: vector, center: vector): boolean
	local d = claim.position - center
	local slack = 0.3
	return math.abs(d.x) <= halfSize.x + slack
		and math.abs(d.y) <= halfSize.y + slack
		and math.abs(d.z) <= halfSize.z + slack
end

-- maxSpeed: highest speeds of this car and the obstacle the server saw recently, added up.
function ImpactReport.limitSpeed(claim: Claim, maxSpeed: number): Claim
	local speed = vector.magnitude(claim.relativeVelocity)
	local limit = maxSpeed + 3
	if speed <= limit then
		return claim
	end
	return {
		position = claim.position,
		normal = claim.normal,
		relativeVelocity = claim.relativeVelocity * (limit / speed),
	}
end

--[[
	Compares the observed loss of speed with what tires and applied impacts can explain (world
	frame). A sudden loss opens a case that is settled after WAIT seconds, when every honest report
	has arrived; whatever then remains is a collision the client did not report.
]]
export type SpeedWatch = {
	reference: number, -- m/s the car should still have
	velocity: vector, -- when it last had that speed
	loss: number, -- m/s, open case; 0 = none
	push: vector, -- direction of the change of velocity when the case was opened
	lowest: number, -- m/s, slowest speed since then
	waited: number, -- s
	credit: number, -- m/s explained by an applied impact; it may arrive before or after the loss
	creditNormal: vector,
	creditLeft: number, -- s until the credit expires
	inferred: number, -- m/s, last collision found without a report
	inferredLeft: number, -- s in which its late report is ignored
	frozenTime: number,
}

local MAX_DECELERATION = 18 -- m/s^2: tires, drag and slope with a margin
local TRIGGER = 6 -- m/s; smaller cheats are not worth false positives
local RECOVERY = 8 -- m/s gained while waiting: more than an engine can do, so nothing was lost
local WAIT = 0.4 -- s for the report to arrive and be merged
local MEMORY = 1.5 -- s
local MAX_FREEZE = 1.5 -- s of braking assumed behind a stalled connection

function ImpactReport.newWatch(): SpeedWatch
	return {
		reference = 0,
		velocity = vector.zero,
		loss = 0,
		push = vector.zero,
		lowest = 0,
		waited = 0,
		credit = 0,
		creditNormal = vector.zero,
		creditLeft = 0,
		inferred = 0,
		inferredLeft = 0,
		frozenTime = 0,
	}
end

local function restart(watch: SpeedWatch, velocity: vector)
	watch.reference, watch.velocity = vector.magnitude(velocity), velocity
	watch.loss, watch.waited, watch.frozenTime = 0, 0, 0
	watch.credit, watch.creditLeft = 0, 0
end

function ImpactReport.resetWatch(watch: SpeedWatch, velocity: vector)
	restart(watch, velocity)
	watch.inferred, watch.inferredLeft = 0, 0
end

--[[
	An impact that was APPLIED as damage explains a loss up to `speed`, provided the car is then
	pushed the way `normal` (world, measured by the server) points. Only the strongest one counts,
	so many small ones are worth no more than one. Never call this for a mere claim.
]]
function ImpactReport.explain(watch: SpeedWatch, speed: number, normal: vector)
	if speed > 0 and speed >= watch.credit then
		watch.credit, watch.creditNormal, watch.creditLeft = speed, normal, MEMORY
	end
end

-- The collision was already applied without its report, which arrives too late.
function ImpactReport.isLate(watch: SpeedWatch, closing: number): boolean
	return watch.inferredLeft > 0 and closing <= watch.inferred * 1.1 + 1
end

local function note(watch: SpeedWatch, velocity: vector)
	local speed = vector.magnitude(velocity)
	local loss = watch.reference - speed
	if watch.loss > 0 then
		watch.loss = math.max(watch.loss, loss)
		watch.lowest = math.min(watch.lowest, speed)
	elseif loss >= TRIGGER then
		-- Remember the direction now: later the car may have bounced back or spun.
		watch.loss, watch.lowest, watch.waited = loss, speed, 0
		watch.push = vector.normalize(velocity - watch.velocity)
	end
end

-- Settles the open case at once: unexplained loss of speed (0 = none) and direction of the push.
function ImpactReport.settle(watch: SpeedWatch, velocity: vector): (number, vector)
	note(watch, velocity)
	local loss, push = watch.loss, watch.push
	local credit = if vector.dot(push, watch.creditNormal) > 0.3 then watch.credit else 0
	restart(watch, velocity)
	if loss - credit < TRIGGER then
		return 0, push
	end
	-- Damage goes by energy: what the applied impact has not dissipated yet.
	local rest = math.sqrt(loss * loss - credit * credit)
	watch.inferred, watch.inferredLeft = rest, MEMORY -- its report may still arrive
	return rest, push
end

--[[
	Call every frame with the replicated velocity. frozen: position and velocity are bit-identical
	to the last frame; the car may be braking behind a stalled connection. Returns the closing
	speed and push direction of a collision that stayed unreported.
]]
function ImpactReport.watch(watch: SpeedWatch, velocity: vector, dt: number, frozen: boolean?): (number?, vector?)
	local speed = vector.magnitude(velocity)
	watch.creditLeft -= dt
	if watch.creditLeft <= 0 then
		watch.credit = 0
	end
	watch.inferredLeft -= dt
	if frozen then
		watch.frozenTime += dt
		if watch.frozenTime <= MAX_FREEZE then
			watch.reference = math.max(0, watch.reference - MAX_DECELERATION * dt)
		end
	else
		watch.frozenTime = 0
		watch.reference -= MAX_DECELERATION * dt
		if speed >= watch.reference then
			watch.reference = speed
			if watch.loss == 0 then
				watch.velocity = velocity
			end
		end
	end
	note(watch, velocity)
	if watch.loss == 0 then
		return nil, nil
	end
	if speed > watch.lowest + RECOVERY then
		watch.loss = 0 -- a glitch of replication
		return nil, nil
	end
	watch.waited += dt
	if watch.waited < WAIT then
		return nil, nil
	end
	local loss, push = ImpactReport.settle(watch, velocity)
	if loss <= 0 then
		return nil, nil
	end
	return loss, push
end

return table.freeze(ImpactReport)
