--!strict
--[[
	Units: the only place where SI <-> Roblox conversions live.
	Source: https://create.roblox.com/docs/en-us/physics/units
	  1 stud = 0.28 m, 1 RMU = 21.952 kg (water density 1 g/cm^3 = 1 RMU/stud^3)
	Simulation code uses SI exclusively. Adapters convert at the boundary.
]]
local Units = {}

Units.METERS_PER_STUD = 0.28
Units.STUDS_PER_METER = 1 / 0.28
Units.KG_PER_RMU = 21.952
Units.GRAVITY = 9.80665
-- workspace.Gravity that yields real-world gravity at 0.28 m/stud
Units.ROBLOX_GRAVITY = Units.GRAVITY * Units.STUDS_PER_METER

-- N = kg*m/s^2 -> RMU*stud/s^2
Units.ROWTONS_PER_NEWTON = Units.STUDS_PER_METER / Units.KG_PER_RMU
-- N*m = kg*m^2/s^2 -> RMU*stud^2/s^2
Units.ROWTON_STUDS_PER_NEWTON_METER = Units.STUDS_PER_METER * Units.STUDS_PER_METER / Units.KG_PER_RMU

Units.KMH_PER_MS = 3.6
Units.RPM_PER_RADS = 60 / (2 * math.pi)
Units.RADS_PER_RPM = (2 * math.pi) / 60
Units.WATTS_PER_PS = 735.49875

function Units.metersToStuds(m: number): number
	return m * Units.STUDS_PER_METER
end

function Units.studsToMeters(s: number): number
	return s * Units.METERS_PER_STUD
end

function Units.kgToRmu(kg: number): number
	return kg / Units.KG_PER_RMU
end

return table.freeze(Units)
