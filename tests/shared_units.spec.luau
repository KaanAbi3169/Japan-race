--!strict
-- Untyped: the plain type checker does not know Vector3.
local Convert = (require :: any)("../src/roblox/Convert")
local T = require("./support/T")
local Units = require("../src/shared/Units")

-- Published by Roblox: 1 stud = 0.28 m, 1 RMU = 21.952 kg.
T.test("factors match the published Roblox units", function()
	T.equal(Units.METERS_PER_STUD, 0.28)
	T.near(Units.studsToMeters(100), 28, 1e-9)
	T.near(Units.kgToRmu(21.952), 1, 1e-9)
	T.near(Units.kgToRmu(1310), 59.6757, 1e-3)
end)

T.test("lengths survive the way to studs and back", function()
	for _, value in { 0, 0.001, -1.5, 123.456, -9876.5, 2.5e5 } do
		T.near(Units.studsToMeters(Units.metersToStuds(value)), value, 1e-9 * math.max(1, math.abs(value)))
	end
end)

T.test("vectors survive the way to the engine and back", function()
	local position = vector.create(12.5, -0.75, -4321)
	local studs: any = Convert.studs(position)
	T.near(studs.x, 12.5 / 0.28, 1e-3)
	T.near(vector.magnitude(Convert.meters(studs) - position), 0, 1e-2)
end)

T.test("a force in studs accelerates a mass in RMU like its SI original", function()
	-- F = m*a must hold in both systems: 6550 N on 1310 kg = 5 m/s^2 = 17.857 studs/s^2
	local force: any = Convert.force(vector.create(6550, 0, 0))
	T.near(force.x / Units.kgToRmu(1310), 5 / 0.28, 1e-3)
end)

T.finish()
