--!strict
--!native
--[[
	What a driver knows about the cars around him: pictures taken ten times a second, used one reaction time later and
	carried on in his head until then. In ribbon coordinates: s along the road on the scale of his own distance, d to
	the right.
]]
local Racecraft = require("./Racecraft")
local Ribbon = require("./Ribbon")

-- Any car in the race, the own one included. The host refreshes the record.
export type Car = {
	id: (number | string)?, -- the same for the whole race; without it the record itself stands for the car
	position: vector,
	velocity: vector,
	back: vector,
	halfWidth: number,
	halfLength: number,
}
type Picture = { time: number, seen: { Racecraft.Seen } }
export type Sight = {
	pictures: { Picture },
	stations: { [any]: number }, -- where each car was last, start of the search on the ribbon
}

local Sight = {}

local BEHIND = 250 -- m
local AHEAD = 600
local BESIDE = 12 -- m from the middle of the road, further out nobody is in the way

function Sight.new(): Sight
	return { pictures = {}, stations = {} }
end

local function finite(v: vector): boolean
	return vector.magnitude(v) < 1e6 -- false for NaN
end
Sight.finite = finite

function Sight.isSelf(car: Car, me: Car): boolean
	return car == me or (car.id ~= nil and car.id == me.id)
end

function Sight.look(
	sight: Sight,
	ribbon: Ribbon.Ribbon,
	line: { number }, -- d of his own line at every station
	now: number,
	cars: { Car },
	me: Car,
	station: number,
	distance: number
)
	local seen: { Racecraft.Seen } = {}
	local last = sight.pictures[#sight.pictures]
	local _, own = Ribbon.locate(ribbon, me.position.x, me.position.z, station)
	for _, car in cars do
		local p, v3, back = car.position, car.velocity, car.back
		if Sight.isSelf(car, me) or not (finite(p) and finite(v3) and finite(back)) then
			continue
		end
		local id: any = car.id or car
		local known = sight.stations[id]
		if not known and vector.magnitude(p - me.position) < 80 then
			known = station
		end
		local i, f, d = Ribbon.locate(ribbon, p.x, p.z, known)
		if math.abs(d) > BESIDE or math.abs(p.y - ribbon.ys[i]) > 6 then
			-- Far off the road, or moved by the host: search anew next time
			sight.stations[id] = nil
			continue
		end
		sight.stations[id] = i
		local steps = i - station
		if ribbon.closed then
			steps = (steps + ribbon.count / 2) % ribbon.count - ribbon.count / 2
		end
		local s = distance + (steps + f - own) * ribbon.step
		if s < distance - BEHIND or s > distance + AHEAD then
			continue
		end
		local tx, tz = ribbon.tx[i], ribbon.tz[i]
		-- Extent across and along the road of a car that may stand at any angle
		local along = math.min(math.abs(back.x * tx + back.z * tz), 1)
		local across = math.sqrt(1 - along * along)
		local v = v3.x * tx + v3.z * tz
		local a = 0
		if last and now > last.time then
			for _, before in last.seen do
				if before.id == id then
					a = before.a + (math.clamp((v - before.v) / (now - last.time), -11, 6) - before.a) * 0.6
				end
			end
		end
		table.insert(seen, {
			id = id,
			s = s,
			d = d,
			line = line[i],
			v = v,
			a = a,
			drift = v3.z * tx - v3.x * tz,
			halfAcross = car.halfWidth * along + car.halfLength * across,
			halfAlong = car.halfLength * along + car.halfWidth * across,
		})
	end
	table.insert(sight.pictures, { time = now, seen = seen })
end

-- The newest picture older than the reaction time, carried on. Empty until there is one.
function Sight.recall(sight: Sight, now: number, reaction: number): { Racecraft.Seen }
	local list = sight.pictures
	while #list > 1 and list[2].time <= now - reaction do
		table.remove(list, 1)
	end
	local first = list[1]
	local out: { Racecraft.Seen } = {}
	if not first or first.time > now - reaction + 1e-6 then
		return out
	end
	local since = now - first.time
	for _, item in first.seen do
		local copy = table.clone(item)
		if item.v > 0 then
			copy.v = math.max(item.v + item.a * since, 0)
		end
		copy.s += (item.v + copy.v) / 2 * since
		table.insert(out, copy)
	end
	return out
end

-- For slow manoeuvres: seconds until the next car from behind is here (one nearly beside counts as here), and the gaps
-- to the next car behind and ahead on his own track.
function Sight.around(
	seen: { Racecraft.Seen },
	distance: number,
	d: number,
	halfWidth: number,
	halfLength: number
): (number, number, number)
	local soonest, behind, ahead = math.huge, math.huge, math.huge
	for _, item in seen do
		local back = distance - item.s
		if back > -5 and item.v > 3 then
			soonest = math.min(soonest, math.max(back - 5, 0) / item.v)
		end
		if math.abs(d - item.d) < halfWidth + item.halfAcross + 0.2 then
			local gap = math.abs(back) - halfLength - item.halfAlong
			if back > 0 then
				behind = math.min(behind, gap)
			else
				ahead = math.min(ahead, gap)
			end
		end
	end
	return soonest, behind, ahead
end

return table.freeze(Sight)
