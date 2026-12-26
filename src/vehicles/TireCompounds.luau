--!strict
--[[
	Tire compound library. A compound fixes everything that depends on rubber and construction;
	radius and width come from the fitment. Peak friction is quoted at `nominalLoad`, which grows
	with the contact footprint (width * radius): that is how a wider tire gains grip here.
	Values are game-calibration data inside commonly published ranges, not measurements.
]]
local Types = require("../physics/Types")

export type Compound = {
	peakMuLong: number,
	peakMuLat: number,
	loadSensitivity: number,
	peakSlipLong: number,
	peakSlipLat: number,
	slideRatio: number,
	rollingResistance: number,
	optimalTemperature: number,
	temperatureWindow: number,
	wearRate: number,
	wetGrip: number,
	treadDepth: number,
	camberThrust: number,
}

local TireCompounds = {}

-- N per m^2 of width * radius; 235 mm x 316 mm carries 3300 N at its rated friction.
local FOOTPRINT_LOAD = 3300 / (0.235 * 0.316)

local compounds: { [string]: Compound } = {
	economy = {
		peakMuLong = 0.92,
		peakMuLat = 0.88,
		loadSensitivity = 0.16,
		peakSlipLong = 0.13,
		peakSlipLat = 0.17,
		slideRatio = 0.84,
		rollingResistance = 0.0095,
		optimalTemperature = 55,
		temperatureWindow = 45,
		wearRate = 0.0009,
		wetGrip = 0.78,
		treadDepth = 8,
		camberThrust = 0.05,
	},
	touring = {
		peakMuLong = 1.02,
		peakMuLat = 0.98,
		loadSensitivity = 0.145,
		peakSlipLong = 0.115,
		peakSlipLat = 0.15,
		slideRatio = 0.82,
		rollingResistance = 0.0105,
		optimalTemperature = 65,
		temperatureWindow = 45,
		wearRate = 0.0012,
		wetGrip = 0.80,
		treadDepth = 8,
		camberThrust = 0.05,
	},
	sport = {
		peakMuLong = 1.12,
		peakMuLat = 1.08,
		loadSensitivity = 0.13,
		peakSlipLong = 0.10,
		peakSlipLat = 0.135,
		slideRatio = 0.80,
		rollingResistance = 0.012,
		optimalTemperature = 80,
		temperatureWindow = 45,
		wearRate = 0.0018,
		wetGrip = 0.74,
		treadDepth = 7,
		camberThrust = 0.05,
	},
	semi_slick = {
		peakMuLong = 1.34,
		peakMuLat = 1.30,
		loadSensitivity = 0.12,
		peakSlipLong = 0.095,
		peakSlipLat = 0.12,
		slideRatio = 0.77,
		rollingResistance = 0.0135,
		optimalTemperature = 85,
		temperatureWindow = 42,
		wearRate = 0.0045,
		wetGrip = 0.60,
		treadDepth = 4.5,
		camberThrust = 0.055,
	},
	slick = {
		peakMuLong = 1.60,
		peakMuLat = 1.55,
		loadSensitivity = 0.11,
		peakSlipLong = 0.09,
		peakSlipLat = 0.11,
		slideRatio = 0.75,
		rollingResistance = 0.015,
		optimalTemperature = 92,
		temperatureWindow = 38,
		wearRate = 0.009,
		wetGrip = 0.38,
		treadDepth = 0.5,
		camberThrust = 0.06,
	},
	rain = {
		peakMuLong = 1.02,
		peakMuLat = 0.98,
		loadSensitivity = 0.14,
		peakSlipLong = 0.12,
		peakSlipLat = 0.155,
		slideRatio = 0.84,
		rollingResistance = 0.0135,
		optimalTemperature = 45,
		temperatureWindow = 32,
		wearRate = 0.006,
		wetGrip = 0.95,
		treadDepth = 10,
		camberThrust = 0.05,
	},
}
TireCompounds.compounds = compounds

function TireCompounds.names(): { string }
	local names = {}
	for name in compounds do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

-- Rated load of a fitment, N.
function TireCompounds.nominalLoad(radius: number, width: number): number
	return math.round(FOOTPRINT_LOAD * radius * width / 10) * 10
end

function TireCompounds.fit(name: string, radius: number, width: number, pressure: number?): Types.TireSpec
	local c = compounds[name]
	if not c then
		error(`unknown tire compound "{name}"`, 2)
	end
	-- Carcass relaxation scales with tire size.
	local size = radius / 0.316
	return {
		compound = name,
		radius = radius,
		width = width,
		peakMuLong = c.peakMuLong,
		peakMuLat = c.peakMuLat,
		nominalLoad = TireCompounds.nominalLoad(radius, width),
		loadSensitivity = c.loadSensitivity,
		peakSlipLong = c.peakSlipLong,
		peakSlipLat = c.peakSlipLat,
		slideRatio = c.slideRatio,
		relaxationLong = 0.25 * size,
		relaxationLat = 0.45 * size,
		rollingResistance = c.rollingResistance,
		optimalTemperature = c.optimalTemperature,
		temperatureWindow = c.temperatureWindow,
		wearRate = c.wearRate,
		wetGrip = c.wetGrip,
		treadDepth = c.treadDepth,
		optimalPressure = pressure or 2.3,
		camberThrust = c.camberThrust,
	}
end

return table.freeze(TireCompounds)
