--!strict
local Types = require("./Types")

--[[
	Surface response. Values are engineering approximations inside commonly published
	ranges for passenger-car tires (dry asphalt ~1.0, gravel ~0.6, packed snow ~0.3, ice ~0.1);
	they are game-calibration data, not measurements.
]]
local Surfaces: { [Types.SurfaceId]: Types.Surface } = {
	asphalt = { grip = 1.0, rollingResistance = 1.0, peakSlipScale = 1.0, wetness = 1.0 },
	concrete = { grip = 0.95, rollingResistance = 1.0, peakSlipScale = 1.0, wetness = 1.0 },
	gravel = { grip = 0.60, rollingResistance = 2.6, peakSlipScale = 2.2, slideRatio = 0.93, wetness = 0.3 },
	grass = { grip = 0.45, rollingResistance = 3.5, peakSlipScale = 1.8, slideRatio = 0.9, wetness = 0.8 },
	snow = { grip = 0.30, rollingResistance = 2.2, peakSlipScale = 1.8, slideRatio = 0.92, wetness = 0.2 },
	ice = { grip = 0.11, rollingResistance = 0.9, peakSlipScale = 0.8, slideRatio = 0.75, wetness = 0.6 },
}

return Surfaces
