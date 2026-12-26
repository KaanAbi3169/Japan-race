--!strict
-- Prints the simulated performance sheet of the calibration car plus the CPU cost of one car.
local ProvingGround = require("../src/vehicles/ProvingGround")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local a = ProvingGround.acceleration(spec)
local noTc = ProvingGround.acceleration(spec, { assists = { tractionControl = 0 } })
local b = ProvingGround.braking(spec, 100 / 3.6)
local s = ProvingGround.skidpad(spec, 50)
print(
	string.format(
		"0-100 %.2f s (no TC %.2f) | 100-200 %.2f s | 1/4 mile %.2f s | top %.0f km/h",
		a.to100 or 0,
		noTc.to100 or 0,
		a.from100to200 or 0,
		a.quarterMile or 0,
		a.topSpeed * 3.6
	)
)
print(
	string.format(
		"100-0 %.1f m | %.2f g lateral | understeer %.2f deg/g | roll %.1f deg",
		b.distance,
		s.lateralAccel / 9.80665,
		s.understeer,
		math.deg(s.rollAngle)
	)
)

local w = ProvingGround.new(spec, { speed = 25 })
w.controls.throttle, w.controls.steer = 0.6, 0.2
local start = os.clock()
ProvingGround.run(w, 100)
print(
	string.format(
		"cost per car and 60 Hz step: %.1f us (this machine, native codegen)",
		(os.clock() - start) / 6000 * 1e6
	)
)
