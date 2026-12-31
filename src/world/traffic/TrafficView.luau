--!strict
--!native
--[[
	Client side of TrafficCodec: turns snapshots into smooth motion. The picture runs DELAY behind the shared clock, so
	normally two snapshots surround the shown moment and a single lost one goes unnoticed. Without newer data a vehicle
	rolls on for at most EXTRAPOLATE, then it stands.

	  local view = TrafficView.new()
	  TrafficView.push(view, TrafficCodec.decode(payload))      -- on arrival, any order
	  TrafficView.update(view, sharedTime)                      -- every frame
	  for id, item in view.items do ... item.position, item.heading ... end
	  view.removed                                              -- ids that vanished in this update

	A vehicle whose id returns with another kind or colour, or far away, is a new one: item.fresh is true once.
]]
local TrafficCodec = require("./TrafficCodec")

type State = TrafficCodec.State
export type Item = {
	id: number,
	kind: number,
	colour: number,
	position: vector,
	heading: number,
	pitch: number,
	roll: number,
	speed: number,
	brake: boolean,
	indicator: number,
	fresh: boolean, -- first shown in this update: create or repaint the model, do not interpolate towards it
}
export type View = {
	snapshots: { TrafficCodec.Snapshot }, -- ascending time
	items: { [number]: Item },
	removed: { number },
	shown: number, -- time of the last update
}

local TrafficView = {}

local DELAY = 0.2 -- s, two send intervals
local EXTRAPOLATE = 0.3 -- s
local KEEP = 6 -- snapshots
local JUMP = 25 -- m between two snapshots; more is another vehicle

TrafficView.DELAY = DELAY

function TrafficView.new(): View
	return { snapshots = {}, items = {}, removed = {}, shown = -math.huge }
end

-- Accepts nil (a malformed payload), duplicates and late arrivals.
function TrafficView.push(view: View, snapshot: TrafficCodec.Snapshot?)
	if not snapshot then
		return
	end
	local list = view.snapshots
	local at = #list + 1
	while at > 1 and list[at - 1].time >= snapshot.time do
		if list[at - 1].time == snapshot.time then
			return
		end
		at -= 1
	end
	if at == 1 and #list >= KEEP then
		return
	end
	table.insert(list, at, snapshot)
	if #list > KEEP then
		table.remove(list, 1)
	end
end

local function find(snapshot: TrafficCodec.Snapshot, id: number): State?
	for _, state in snapshot.vehicles do
		if state.id == id then
			return state
		end
	end
	return nil
end

local function angle(from: number, to: number): number
	return (to - from + math.pi) % (2 * math.pi) - math.pi
end

local function forward(state: State): vector
	local flat = math.cos(state.pitch)
	return vector.create(-math.sin(state.heading) * flat, math.sin(state.pitch), -math.cos(state.heading) * flat)
end

local function show(view: View, a: State, b: State?, t: number, span: number)
	local item = view.items[a.id]
	local position, heading, pitch, roll, speed
	if b then
		-- Hermite along the driven way: speeds and headings at both ends are known
		local share = t / span
		local s2 = share * share
		local s3 = s2 * share
		position = a.position * (2 * s3 - 3 * s2 + 1)
			+ b.position * (3 * s2 - 2 * s3)
			+ forward(a) * (a.speed * span * (s3 - 2 * s2 + share))
			+ forward(b) * (b.speed * span * (s3 - s2))
		heading = a.heading + angle(a.heading, b.heading) * share
		pitch = a.pitch + (b.pitch - a.pitch) * share
		roll = a.roll + (b.roll - a.roll) * share
		speed = a.speed + (b.speed - a.speed) * share
	else
		position = a.position + forward(a) * (a.speed * math.min(t, EXTRAPOLATE))
		heading, pitch, roll = a.heading, a.pitch, a.roll
		speed = if t < EXTRAPOLATE then a.speed else 0
	end
	local fresh = false
	if
		not item
		or item.kind ~= a.kind
		or item.colour ~= a.colour
		or vector.magnitude(item.position - position) > JUMP
	then
		fresh = true
		if not item then
			item = {} :: any
			view.items[a.id] = item
		end
	end
	item.id, item.kind, item.colour = a.id, a.kind, a.colour
	item.position, item.heading, item.pitch, item.roll = position, heading, pitch, roll
	item.speed, item.brake, item.indicator = speed, a.brake, a.indicator
	item.fresh = fresh
end

function TrafficView.update(view: View, time: number)
	table.clear(view.removed)
	local list = view.snapshots
	local at = time - DELAY
	view.shown = at
	-- Last snapshot not later than the shown moment
	local index = 0
	for i, snapshot in list do
		if snapshot.time <= at then
			index = i
		end
	end
	if index == 0 then
		return
	end
	local before, after = list[index], list[index + 1]
	for _, a in before.vehicles do
		local b: State? = if after then find(after, a.id) else nil
		if b and (b.kind ~= a.kind or b.colour ~= a.colour or vector.magnitude(b.position - a.position) > JUMP) then
			b = nil
		end
		show(view, a, b, at - before.time, if after then after.time - before.time else 1)
	end
	for id in view.items do
		if not find(before, id) then
			table.insert(view.removed, id)
		end
	end
	for _, id in view.removed do
		view.items[id] = nil
	end
end

return table.freeze(TrafficView)
