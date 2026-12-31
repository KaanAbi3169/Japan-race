--!strict
--[[
	A course is a list of gates in driving order; the first one is the start line. On a circuit the first gate is also
	the finish, on a sprint the last one is. Gates are upright rectangles crossed in the direction of `forward`.
]]
local Track = require("../world/Track")

export type Gate = {
	center: vector, -- m, on the road surface
	forward: vector, -- unit, horizontal
	halfWidth: number,
	height: number, -- crossings between 3 m below and this far above the centre count
}
export type Course = { id: string, circuit: boolean, gates: { Gate }, distances: { number } } -- distances[i]: gate i to the next, straight line

local Course = {}

local BELOW = 3

function Course.new(id: string, circuit: boolean, gates: { Gate }): Course
	assert(#gates >= (if circuit then 3 else 2), "a circuit needs 3 gates to tell directions apart, a sprint 2")
	local distances: { number } = {}
	for i, gate in gates do
		assert(
			math.abs(vector.magnitude(gate.forward) - 1) < 1e-3 and gate.forward.y == 0,
			"forward must be horizontal"
		)
		assert(gate.halfWidth > 0 and gate.height > 0, "gate without size")
		local following = gates[i + 1] or (if circuit then gates[1] else nil)
		if following then
			table.insert(distances, vector.magnitude(following.center - gate.center))
		end
	end
	return { id = id, circuit = circuit, gates = gates, distances = distances }
end

-- Evenly spaced gates along a closed track, slightly wider than the road.
function Course.fromTrack(track: Track.Track, count: number, startAt: number?): Course
	local gates: { Gate } = {}
	for i = 0, count - 1 do
		local s = ((startAt or 0) + track.length * i / count) % track.length
		local heading = (Track.state(track, s))
		table.insert(gates, {
			center = Track.point(track, s, track.width / 2),
			forward = Track.forward(heading),
			halfWidth = track.width / 2 + 1,
			height = 8,
		})
	end
	return Course.new(track.id, true, gates)
end

--[[
	Fraction 0..1 of the way from `a` to `b` at which the gate is crossed forwards, or nil. The start point itself
	does not count, so consecutive movements cross a gate exactly once.
]]
function Course.crossing(gate: Gate, a: vector, b: vector): number?
	local before = vector.dot(a - gate.center, gate.forward)
	local after = vector.dot(b - gate.center, gate.forward)
	if not (before < 0 and after >= 0) then
		return nil
	end
	local fraction = before / (before - after)
	local offset = a + (b - a) * fraction - gate.center
	local side = vector.create(-gate.forward.z, 0, gate.forward.x)
	if math.abs(vector.dot(offset, side)) > gate.halfWidth or offset.y < -BELOW or offset.y > gate.height then
		return nil
	end
	return fraction
end

return table.freeze(Course)
