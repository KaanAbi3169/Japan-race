--!strict
--[[
	The two red lamps on the roof of a unit. All units flash in step with the shared clock, so any number of them in the
	picture together stays far below three flashes a second (photosensitive players). With reduced motion the
	lamps glow evenly and darker. Pure.
]]
local Beacon = {}

Beacon.RATE = 1 -- turns a second: each lamp lights up once, together two flashes
Beacon.CALM = 0.45 -- brightness with reduced motion

-- Brightness 0 to 1 of the left and the right lamp
function Beacon.at(sharedTime: number, calm: boolean): (number, number)
	if calm then
		return Beacon.CALM, Beacon.CALM
	end
	local left = sharedTime * Beacon.RATE % 1 < 0.5
	return if left then 1 else 0, if left then 0 else 1
end

return table.freeze(Beacon)
