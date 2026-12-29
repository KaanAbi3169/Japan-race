--!strict
-- Order in which the ground is written (pure): always the piece that is nearest to somebody.
export type Piece = { i: number, j: number, x: number, z: number } -- centre in m
type Fields = { _open: { Piece } }

local Order = {}
Order.__index = Order
export type Order = typeof(setmetatable({} :: Fields, Order))

function Order.new(pieces: { Piece }): Order
	return setmetatable({ _open = table.clone(pieces) } :: Fields, Order)
end

-- Takes the next piece out, nil when all are done.
function Order.take(self: Order, places: { vector }): Piece?
	local open = self._open
	local best, bestDistance = #open, math.huge
	for index, piece in open do
		for _, place in places do
			local dx, dz = piece.x - place.x, piece.z - place.z
			local distance = dx * dx + dz * dz
			if distance < bestDistance then
				best, bestDistance = index, distance
			end
		end
	end
	local piece = open[best]
	open[best] = open[#open]
	open[#open] = nil
	return piece
end

return table.freeze(Order)
