--!strict
--!native
--[[
	What a driver does about the cars around him: follow, pass on a free side, go round one that stands, make way for
	one that comes towards him, leave room, give way. Pure function of what he has seen, in ribbon coordinates (s along
	the road, d to the right).

	The same rule holds for both cars of a pair, so they agree without talking: whoever is beside the other keeps his
	side; whoever is behind lifts when the road gets too narrow for two.
]]
export type Seen = {
	id: any,
	s: number, -- m, on the same scale as the own distance
	d: number,
	line: number, -- d of the own line where it is
	v: number, -- m/s along the road, negative = towards him
	a: number, -- m/s2 along the road: brake lights, exhaust note
	drift: number, -- m/s to the right
	halfAcross: number, -- half the width it takes up across the road
	halfAlong: number,
}
export type Situation = {
	s: number,
	d: number,
	v: number,
	nose: number, -- sine of the angle of the nose to the road, + = to the right
	halfWidth: number,
	halfLength: number,
	pace: number, -- m/s the road ahead allows beside the own line
	sway: number, -- m he drives beside his own line at the moment
	low: number, -- range of d for the own centre, narrowest of the next moments
	high: number,
	brake: number, -- m/s2 he dares to use behind somebody
	reaction: number, -- s
	room: number, -- m
	side: number, -- of the pass under way: -1 left, 1 right, 0 none
	committed: boolean, -- he has just picked that side and does not change his mind yet
	patient: boolean, -- the last try led nowhere; he waits behind for a while
	bay: number?, -- after the finish: d where he will stop; he lines up behind whoever is there already
	starting: boolean, -- the grid is just getting away: who stands now is about to go
	backing: boolean, -- he is reversing to get room
}
export type Decision = {
	low: number, -- range left between the cars beside
	high: number,
	want: number?, -- d to go to; nil = own line
	cap: number, -- m/s
	side: number,
	beside: boolean,
	following: boolean,
	gaining: boolean, -- the pass under way is getting somewhere
	pressed: boolean, -- somebody at least as fast is close behind
	back: boolean, -- too close to a standing car to get round it: reverse first
	around: boolean, -- the car he passes stands or crawls
}

local Racecraft = {}

local OVERLAP = 1 -- m of gap that still count as beside
local STANDOFF = 2.5 -- m kept behind a car
local STANDING = 2 -- m/s, slower counts as standing
local STANDING_OFF = 6 -- m kept behind a standing car, enough to steer round it
local CREEP = 3.5 -- m/s round a standing car
local ASIDE = 8 -- m/s while he makes way for an oncoming car
local TURN = 6 -- m, radius of the rear axle at full lock with some reserve
local OVERHANG = 3.4 -- m from the rear axle to the front bumper
local CLOSING = 0.7 -- m/s faster than the car ahead before a pass is worth it
local PRESSED = 13 -- m
local LEAST_ROOM = 0.3 -- m
local TIGHT = 0.15 -- m, past a car that stands or comes towards him, slowly
local LEAN = 0.2 -- m aside per m along: how much closer he may be before and behind a standing car than right beside it
local KERB = 0.4 -- m
local ANSWER = 2.5 -- m he rolls until the car follows the wheel
local WARY = 0.6 -- m; with less room beside him he goes past slowly
local WARY_SPEED = 12 -- m/s faster than the other one

--[[
	How far ahead a car matters: he must be able to stop behind it. Everybody in a race is told about a car that stands
	on the course, so bends do not limit this.
]]
function Racecraft.sight(v: number, brake: number, reaction: number): number
	return 40 + v * (reaction + 1) + 1.15 * v * v / (2 * brake)
end

-- Speed from which one stops behind a car that brakes as hard as oneself, after the reaction time (Gipps 1981).
local function safeSpeed(gap: number, leader: number, brake: number, reaction: number, standoff: number?): number
	local off = standoff or STANDOFF
	local delay = brake * reaction
	local free = math.max(gap - off, 0)
	local v = math.sqrt(delay * delay + leader * leader + 2 * brake * free) - delay
	if gap < off then
		v = math.min(v, leader - (off - gap))
	end
	return math.max(v, 0)
end
Racecraft.safeSpeed = safeSpeed

-- Road the front needs at full lock until its corner is `lack` metres further aside
local function runToClear(lack: number): number
	return math.sqrt(OVERHANG * OVERHANG + 2 * TURN * math.max(lack, 0)) - OVERHANG
end

-- How far a car of this length gets aside between two standing cars, `spacing` from middle to middle
local function slalom(spacing: number, lengths: number): number
	local free = math.max(spacing - lengths, 0)
	return 0.07 * spacing + free * free / (4 * TURN)
end

function Racecraft.decide(me: Situation, seen: { Seen }): Decision
	local out: Decision = {
		low = me.low,
		high = me.high,
		want = nil,
		cap = math.huge,
		side = 0,
		beside = false,
		following = false,
		gaining = false,
		pressed = false,
		back = false,
		around = false,
	}
	local leader: Seen? = nil
	local leaderGap = math.huge
	local sight = Racecraft.sight(me.v, me.brake, me.reaction)
	local slow = me.v < 6
	local parking = me.bay ~= nil
	-- The same range if he squeezes slowly past the standing cars
	local tightLow, tightHigh = me.low, me.high
	local movingLow, movingHigh = me.low, me.high -- and without the standing ones
	for _, other in seen do
		local ahead = other.s - me.s
		local gap = math.abs(ahead) - me.halfLength - other.halfAlong
		local across = me.halfWidth + other.halfAcross
		local body = math.abs(me.d - other.d)
		local aside = body
		if slow and ahead > 0 then
			-- Turned away already: what counts is the corner of the nose
			local turned = me.halfLength * me.nose * (if me.d < other.d then -1 else 1)
			aside = math.max(aside, math.min(aside + turned, across + 0.3))
		end
		-- Still turning out behind one who stands: not beside him until the whole car is clear
		local stuck = slow and ahead > 0 and gap > -2 and other.v < STANDING and body < across + 0.05
		if gap < OVERLAP and aside > across - 0.35 and not stuck then
			out.beside = true
			local right = me.d > other.d
			-- Where the other one is moving to
			local place = if right
				then math.max(other.d, other.d + other.drift * 0.5)
				else math.min(other.d, other.d + other.drift * 0.5)
			-- Both get their room if the road allows it, otherwise what there is
			local free = if right then me.high - place - across else place - across - me.low
			local keep = math.clamp(free, LEAST_ROOM, me.room)
			if right then
				out.low = math.max(out.low, place + across + keep)
			else
				out.high = math.min(out.high, place - across - keep)
			end
			local still = slow and math.abs(other.v) < STANDING
			if still then
				-- Past its middle he turns for where he will be next
				local from = if ahead < 0 then ANSWER - ahead else ahead
				keep = TIGHT - LEAN * math.max(from - other.halfAlong, 0)
			end
			if right then
				tightLow = math.max(tightLow, place + across + keep)
				movingLow = if still then movingLow else tightLow
			else
				tightHigh = math.min(tightHigh, place - across - keep)
				movingHigh = if still then movingHigh else tightHigh
			end
			-- No road left for two: he lifts unless he is clearly ahead
			if free < LEAST_ROOM and ahead > -0.5 * me.halfLength and other.v > STANDING then
				out.cap = math.min(out.cap, math.max(other.v - 3, 0))
			end
		elseif ahead < 0 then
			if gap < PRESSED and other.v > me.v - 1 then
				out.pressed = true
			end
		elseif gap < sight then
			local oncoming = other.v < -1
			local plan = me.bay or other.line + me.sway
			-- Lines swing from kerb to kerb, so somewhere he crosses the way of an oncoming car
			local planned = math.abs(plan - other.d)
			local inPath = oncoming or planned < across + 0.25
			-- His own line leads to it, even if he is beside that place now
			local leads = inPath and (parking or me.side == 0 and gap > 12 and other.v < 0.5 * me.v)
			local behind = aside < across + 0.15 or leads
			-- Both use up the road between them: he may count on his share only
			local mine = if oncoming then gap * me.v / math.max(me.v - other.v, 1) else gap
			local speed = math.max(other.v, 0)
			if behind then
				local standoff = if speed < CREEP and not me.starting and not parking then STANDING_OFF else STANDOFF
				out.cap = math.min(out.cap, safeSpeed(mine, speed, me.brake, me.reaction, standoff))
				out.following = true
			elseif not me.starting then
				-- Little room beside him: the less, the slower
				local room = math.min(aside, planned) - across
				if room < 2 * WARY then
					local faster = WARY_SPEED * (if room > WARY then 2 * room / WARY - 1 else 1)
					if other.v < STANDING then
						faster = math.max(WARY_SPEED * math.max(room / WARY, 2 * room / WARY - 1), CREEP)
					end
					out.cap = math.min(out.cap, safeSpeed(mine, speed + faster, me.brake, me.reaction, 0))
				end
			end
			if (inPath or behind) and gap < leaderGap then
				leader, leaderGap = other, gap
			end
		end
	end

	if leader and not parking and out.low <= out.high then
		local closing = me.v - leader.v
		local stands = leader.v < STANDING
		local worth = me.pace > leader.v + CLOSING and not me.patient or stands and not me.starting
		-- No swerving out of the line into a bend he is too fast for
		local oncoming = leader.v < -1
		local able = me.side ~= 0 or me.pace > me.v - 1 or oncoming
		local early = if oncoming then 3.5 elseif stands then 2.5 else 1.5 -- s before he is there
		if worth and able and leaderGap < 12 + 0.6 * me.v + early * math.max(closing, 0) then
			out.gaining = closing > 0.4 or stands
			local across = me.halfWidth + leader.halfAcross
			-- Where the other one will be a second later
			local drift = if math.abs(leader.drift) > 0.4 then math.clamp(leader.drift, -1.2, 1.2) else 0
			local place = leader.d + drift
			-- More room the faster he goes past
			local room = me.room + 0.04 * math.max(closing, 0)
			local best, bestCost = 0, math.huge
			for side = -1, 1, 2 do
				if me.committed and side ~= me.side then
					continue
				end
				local d = place + side * (across + room)
				if side == me.side or oncoming and side * (me.d - leader.d) > 0 then
					-- The other one may come back to his line: do not close the gap before he is passed
					d = if side > 0 then math.max(d, me.d) else math.min(d, me.d)
				end
				local least = place + side * (across + (if stands then TIGHT else LEAST_ROOM))
				-- Close to the kerb he settles for less room
				local low = if stands and slow then movingLow else out.low
				local high = if stands and slow then movingHigh else out.high
				d = if side > 0 then math.max(math.min(d, high), least) else math.min(math.max(d, low), least)
				-- Once he goes past one that stands he uses the road up to the kerb rather than change sides
				local edge = if stands and side == me.side then KERB else 1e-6
				local fits = d >= low - edge and d <= high + edge
				if not fits and side == me.side and not stands then
					-- The gap closes for now: stay on this side as far as there is road
					d = math.clamp(d, out.low, out.high)
					fits = side * (d - leader.d) > 0.5 * across
				end
				if fits then
					local blocked = false
					local first = nil :: number?
					for _, other in seen do
						local ahead = other.s - me.s
						local lengths = me.halfLength + other.halfAlong
						local reach = me.halfWidth + other.halfAcross
						if other == leader or ahead < -(lengths + 2) then
							continue
						end
						if stands and math.abs(other.v) < STANDING then
							-- Both stand: past this one on either side if he gets across between the two
							local spacing = math.abs(leader.s - other.s)
							local toRight = math.max(other.d + reach + TIGHT - d, 0)
							local toLeft = math.max(d - other.d + reach + TIGHT, 0)
							if other.d + reach + TIGHT > me.high or ahead < lengths and me.d < other.d then
								toRight = math.huge
							end
							if other.d - reach - TIGHT < me.low or ahead < lengths and me.d > other.d then
								toLeft = math.huge
							end
							local shift = math.min(toRight, toLeft)
							if shift > 0 then
								-- Closer past the first one leaves less to do before the second
								local spare = if (toRight < toLeft) == (side < 0) then math.abs(d - least) else 0
								local moved = math.min(spare, shift)
								if
									shift - moved
									> slalom(spacing, leader.halfAlong + other.halfAlong + 2 * me.halfLength)
								then
									blocked = true
									break
								end
								if other.s < leader.s then
									-- This one comes first. Beside it `tightLow` and `tightHigh` say when he may turn.
									first = if ahead < 0 then nil elseif toRight < toLeft then d + shift else d - shift
								elseif spacing < 25 then
									d -= side * moved
								end
							end
						elseif
							ahead < leader.s - me.s + leader.halfAlong + me.halfLength + 6
							and math.abs(d - other.d) < reach + LEAST_ROOM - 0.1
						then
							blocked = true
							break
						end
					end
					local cost = math.abs(d - me.d)
						+ 0.4 * math.abs(d - leader.line - me.sway)
						- (if side == me.side then 2.5 else 0)
					if not blocked and cost < bestCost then
						best, bestCost = side, cost
						out.want = first or d
					end
				end
			end
			out.side = best
			if best ~= 0 and stands and slow then
				local want = out.want :: number
				if tightLow <= tightHigh then
					want = math.clamp(want, tightLow, tightHigh)
				end
				out.want = want
				out.low, out.high = math.min(out.low, want), math.max(out.high, want)
			end
			out.around = stands and not oncoming
			if best ~= 0 and oncoming then
				-- Whoever stands cannot make way
				out.cap = math.max(out.cap, ASIDE)
			end
			if best ~= 0 and out.around and slow then
				-- The last metres: creep round it, or back off first if there is no room to steer
				local lack = across + 0.2 - best * (me.d - leader.d) - best * me.nose * me.halfLength
				local run = runToClear(lack)
				if lack > 0 and leaderGap < run + (if me.backing then 2 else 0.3) then
					out.back = me.v < 1
				else
					out.cap = math.max(out.cap, CREEP)
				end
			end
		end
	end
	if out.low > out.high then
		-- Squeezed: the side with a car counts less than the kerb
		local middle = math.clamp((out.low + out.high) / 2, me.low, me.high)
		out.low, out.high = middle, middle
	end
	return out
end

return table.freeze(Racecraft)
