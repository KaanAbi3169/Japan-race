--!strict
-- Rectangles seen from above, in the frame of the game: heading 0 = -Z, positive = left. Pure.
local Footprint = {}

export type Footprint = { position: vector, heading: number, halfWidth: number, halfLength: number }

function Footprint.axes(heading: number): (vector, vector) -- forward, right
	local s, c = math.sin(heading), math.cos(heading)
	return vector.create(-s, 0, -c), vector.create(c, 0, -s)
end

-- Do two rectangles overlap when each grows by `margin`? Heights are ignored.
function Footprint.touching(a: Footprint, b: Footprint, margin: number): boolean
	local af, ar = Footprint.axes(a.heading)
	local bf, br = Footprint.axes(b.heading)
	local d = b.position - a.position
	for _, axis in { af, ar, bf, br } do
		local reach = math.abs(vector.dot(af, axis)) * a.halfLength
			+ math.abs(vector.dot(ar, axis)) * a.halfWidth
			+ math.abs(vector.dot(bf, axis)) * b.halfLength
			+ math.abs(vector.dot(br, axis)) * b.halfWidth
			+ 2 * margin
		if math.abs(vector.dot(d, axis)) > reach then
			return false
		end
	end
	return true
end

return table.freeze(Footprint)
