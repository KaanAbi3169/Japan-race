--!strict
--[[
	Landscape around the first district: mountains in the north behind the pass, lower hills at the other sides, open
	only where river and railway leave the map. The steep rim is also the end of the drivable world.
]]
local Ground = require("./Ground")

local plan: Ground.Plan = {
	x0 = -1146.88,
	z0 = -1702.4,
	nx = 513,
	nz = 593,
	hills = 26,
	seed = 4.7,
	border = {
		{ x = -1146.88, z = -1702.4, y = 330 },
		{ x = -300, z = -1702.4, y = 345 },
		{ x = 500, z = -1702.4, y = 290 },
		{ x = 1146.88, z = -1702.4, y = 260 },
		{ x = 1146.88, z = -900, y = 170 },
		{ x = 1146.88, z = -335, y = 85 },
		{ x = 1146.88, z = 60, y = 48 },
		{ x = 1146.88, z = 330, y = 30 },
		{ x = 1146.88, z = 949.76, y = 75 },
		{ x = 200, z = 949.76, y = 62 },
		{ x = -600, z = 949.76, y = 70 },
		{ x = -1146.88, z = 949.76, y = 60 },
		{ x = -1146.88, z = 640, y = 28 },
		{ x = -1146.88, z = 100, y = 46 },
		{ x = -1146.88, z = -335, y = 95 },
		{ x = -1146.88, z = -900, y = 210 },
	},
}

return plan
