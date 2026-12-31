--!strict
--[[
	Did two cars touch, and how fast were they before? The server gets poses a few times a second from machines that each
	see the other a little late, so the shapes alone say nothing: a contact needs both, shapes that are close AND a leap
	of a velocity that no brake explains. Pure.
]]
local Footprint = require("../shared/Footprint")

type Sample = { time: number, velocity: vector }
type Shove = { at: number, till: number, speed: number, fresh: number }
export type Watch = {
	samples: { [number]: { Sample } },
	quiet: { [string]: number },
	shoves: { [number]: Shove }, -- by car: somebody else moves it
	rests: { [number]: number }, -- by car: until then another blow excuses nothing
}
export type Body = { id: number, shape: Footprint.Footprint }
-- toward: normal of the contact, from a to b; own, other: velocities just before
export type Touch = { toward: vector, own: vector, other: vector }

local TouchWatch = {}

local WINDOW = 0.6 -- s
local LEAP = 2.5 -- m/s between two samples; the best brakes manage 1.3 in 0.1 s
local REACH = 0.35 -- m each side that the places may be wrong
local HEIGHT = 2.5 -- m
local PUSH = 1 -- m/s towards the other, slower nobody pushes
local FRESH = 0.3 -- s after a blow in which the car still takes up its speed
local ROLLS = 5 -- m/s2 at which it loses the speed of an earlier, harder push
local QUIET = 1 -- s in which the same two do not touch again

function TouchWatch.new(): Watch
	return { samples = {}, quiet = {}, shoves = {}, rests = {} }
end

function TouchWatch.note(watch: Watch, id: number, time: number, velocity: vector)
	local list = watch.samples[id] or {}
	watch.samples[id] = list
	table.insert(list, { time = time, velocity = velocity })
	while list[1].time < time - WINDOW do
		table.remove(list, 1)
	end
end

-- The server moved it: what follows is no collision.
function TouchWatch.forget(watch: Watch, id: number)
	watch.samples[id], watch.shoves[id], watch.rests[id] = nil, nil, nil
end

-- Who is not noted any more
function TouchWatch.sweep(watch: Watch, time: number)
	for id, list in watch.samples do
		if list[#list].time < time - WINDOW then
			watch.samples[id] = nil
		end
	end
	for id, shove in watch.shoves do
		if shove.till <= time or shove.fresh > time + WINDOW then
			watch.shoves[id] = nil
		end
	end
	for id, till in watch.rests do
		if till <= time then
			watch.rests[id] = nil
		end
	end
	for pair, till in watch.quiet do
		if till < time then
			watch.quiet[pair] = nil
		end
	end
end

--[[
	Velocity before the first leap against `line` (unit vector) in the last moment, and whether there was one. Without a
	leap the latest velocity.
]]
function TouchWatch.before(watch: Watch, id: number, line: vector): (vector, boolean)
	local list = watch.samples[id]
	if not list then
		return vector.zero, false
	end
	for i = 2, #list do
		if math.abs(vector.dot(list[i].velocity - list[i - 1].velocity, line)) > LEAP then
			return list[i - 1].velocity, true
		end
	end
	return list[#list].velocity, false
end

-- Side of `a` that `b` is at: the axis of the two rectangles on which they overlap least, from a to b.
function TouchWatch.normal(a: Footprint.Footprint, b: Footprint.Footprint): vector
	local af, ar = Footprint.axes(a.heading)
	local bf, br = Footprint.axes(b.heading)
	local d = b.position - a.position
	local best, least = af, math.huge
	for _, axis in { af, ar, bf, br } do
		local along = vector.dot(d, axis)
		local overlap = math.abs(vector.dot(af, axis)) * a.halfLength
			+ math.abs(vector.dot(ar, axis)) * a.halfWidth
			+ math.abs(vector.dot(bf, axis)) * b.halfLength
			+ math.abs(vector.dot(br, axis)) * b.halfWidth
			- math.abs(along)
		if overlap < least then
			best, least = if along < 0 then -axis else axis, overlap
		end
	end
	return best
end

-- Two cars nobody reports about: nil unless they touched a moment ago. Each touch is told once.
function TouchWatch.touch(watch: Watch, a: Body, b: Body, time: number): Touch?
	local d = b.shape.position - a.shape.position
	if math.abs(d.y) > HEIGHT or vector.magnitude(d) > 14 then
		return nil
	end
	local pair = `{a.id}/{b.id}`
	if (watch.quiet[pair] or -math.huge) >= time then
		return nil
	end
	local toward = TouchWatch.normal(a.shape, b.shape)
	local own, first = TouchWatch.before(watch, a.id, toward)
	local other, second = TouchWatch.before(watch, b.id, toward)
	if not (first or second) or not Footprint.touching(a.shape, b.shape, REACH) then
		return nil
	end
	watch.quiet[pair] = time + QUIET
	return { toward = toward, own = own, other = other }
end

--[[
	Does `a` push `b` along, or hold him against something? Steady pushing makes no leap. They have to touch, and `a` has to
	drive towards `b` at least as fast as that one moves away.
]]
function TouchWatch.pushes(a: Footprint.Footprint, from: vector, b: Footprint.Footprint, to: vector): boolean
	local d = b.position - a.position
	if math.abs(d.y) > HEIGHT or vector.magnitude(d) > 14 then
		return false
	end
	local toward = TouchWatch.normal(a, b)
	local speed = vector.dot(from, toward)
	return speed >= PUSH and speed >= vector.dot(to, toward) - PUSH and Footprint.touching(a, b, REACH)
end

-- For `seconds` the car `id` moves at up to `speed` because of somebody else.
function TouchWatch.shove(watch: Watch, id: number, time: number, speed: number, seconds: number)
	local known = watch.shoves[id]
	local on = known ~= nil and known.till > time
	watch.shoves[id] = {
		at = time,
		till = if on then math.max(known.till, time + seconds) else time + seconds,
		speed = if on then math.max(known.speed - ROLLS * (time - known.at), speed) else speed,
		fresh = time + FRESH,
	}
end

-- Struck: excused for `seconds`, then for `rest` no blow counts, or two friends would bump each other through the town.
function TouchWatch.strike(watch: Watch, id: number, time: number, seconds: number, rest: number)
	if (watch.rests[id] or -math.huge) <= time then
		watch.rests[id] = time + seconds + rest
		TouchWatch.shove(watch, id, time, 0, seconds)
	end
end

-- m/s that a push explains, nil if nobody pushed it lately. now: its speed
function TouchWatch.shoved(watch: Watch, id: number, time: number, now: number): number?
	local shove = watch.shoves[id]
	if not shove or shove.till <= time then
		return nil
	elseif time < shove.fresh then
		shove.speed = math.max(shove.speed, now)
	end
	return shove.speed
end

return table.freeze(TouchWatch)
