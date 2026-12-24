--!strict
local T = require("./support/T")
local Drivetrain = require("../src/physics/Drivetrain")
local Engine = require("../src/physics/Engine")
local Units = require("../src/shared/Units")
local base = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local DT = 1 / 960

local function setup(layout: "fwd" | "rwd" | "awd", share: number?)
	local spec = table.clone(base)
	spec.drivetrain = table.clone(base.drivetrain)
	spec.drivetrain.layout = layout
	spec.drivetrain.frontTorqueShare = share or 0.4
	local open = { preload = 0, powerLock = 0, coastLock = 0 }
	spec.drivetrain.front, spec.drivetrain.rear, spec.drivetrain.center = open, open, open
	spec.gearbox = table.clone(base.gearbox)
	spec.gearbox.efficiency = 1
	local state = Drivetrain.newState(spec)
	state.engagement = 1
	return spec, state, Engine.newState(spec.engine, 80)
end

T.test("units: N -> rowtons and torque match the Roblox documentation", function()
	T.near(Units.ROWTONS_PER_NEWTON, 0.163, 0.0005)
	T.near(Units.ROWTON_STUDS_PER_NEWTON_METER, 0.581, 0.0005)
	T.near(Units.ROBLOX_GRAVITY, 35, 0.05)
end)

T.test("engine: hand-computed full load torque and power", function()
	-- 4500 rpm: 194 Nm * (1 + 0.78*0.9) = 330.2 Nm -> 155.6 kW
	local torque = Engine.fullLoadTorque(base.engine, 4500, 0.9)
	T.near(torque, 330.188, 0.01)
	T.near(torque * 4500 * Units.RADS_PER_RPM / 1000, 155.6, 0.1)
end)

T.test("engine: idles by itself near idle rpm", function()
	local e = Engine.newState(base.engine, 85)
	e.omega = 1400 * Units.RADS_PER_RPM
	for _ = 1, 960 * 5 do
		e.omega += Engine.torque(base.engine, e, 1, 0) / base.engine.inertia * DT
	end
	T.between(e.omega * Units.RPM_PER_RADS, base.engine.idleRpm * 0.85, base.engine.idleRpm * 1.25)
end)

T.test("engine: limiter bounds free revving", function()
	local e = Engine.newState(base.engine, 85)
	local peak = 0
	for i = 1, 960 * 4 do
		if i % 4 == 0 then
			Engine.updateIntake(base.engine, e, 1, 1, 4 * DT)
		end
		e.omega += Engine.torque(base.engine, e, 1, 0) / base.engine.inertia * DT
		peak = math.max(peak, e.omega * Units.RPM_PER_RADS)
	end
	T.between(peak, base.engine.limiterRpm, base.engine.limiterRpm + 120)
end)

T.test("turbo: boost lags the pedal and needs revs", function()
	local e = Engine.newState(base.engine, 85)
	local function hold(rpm: number, seconds: number): number
		for _ = 1, seconds * 240 do
			e.omega = rpm * Units.RADS_PER_RPM
			Engine.updateIntake(base.engine, e, 1, 1, 1 / 240)
		end
		return e.boost
	end
	T.truthy(hold(1000, 3) < 0.1 * base.engine.maxBoost, "no boost at 1000 rpm")
	T.truthy(hold(4000, 0.1) < 0.5 * base.engine.maxBoost, "lag after 0.1 s")
	T.near(hold(4000, 3), base.engine.maxBoost, 0.02)
end)

T.test("locked clutch conserves angular momentum about the crank", function()
	local spec, state, engine = setup("rwd")
	local ratio = Drivetrain.totalRatio(spec, 1)
	local omega = { 0, 0, 10, 10 }
	engine.omega = 400
	-- equivalent inertia of both wheels seen from the crank
	local wheels = 2 * spec.wheelInertiaRear / ratio ^ 2
	local before = spec.engine.inertia * engine.omega + wheels * (10 * ratio)
	for _ = 1, 3000 do
		Drivetrain.substep(spec, state, engine, 0, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, DT)
	end
	T.near(engine.omega, omega[3] * ratio, 0.05, "speeds synchronised")
	T.near(spec.engine.inertia * engine.omega + wheels * omega[3] * ratio, before, before * 1e-3)
end)

T.test("clutch slips above its capacity", function()
	local spec, state, engine = setup("rwd")
	spec.gearbox.clutchCapacity = 100
	engine.omega = 300
	local omega = { 0, 0, 0, 0 }
	Drivetrain.substep(spec, state, engine, 300, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, DT)
	-- wheels receive exactly capacity * ratio
	T.near((omega[3] + omega[4]) * spec.wheelInertiaRear / DT, 100 * Drivetrain.totalRatio(spec, 1), 0.5)
	T.truthy(state.clutchHeat > 0)
end)

T.test("awd open centre splits torque by the configured share", function()
	local spec, state, engine = setup("awd", 0.4)
	spec.gearbox.clutchCapacity = 100
	engine.omega = 300
	local omega = { 0, 0, 0, 0 }
	Drivetrain.substep(spec, state, engine, 300, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, DT)
	local front = (omega[1] + omega[2]) * spec.wheelInertiaFront
	local rear = (omega[3] + omega[4]) * spec.wheelInertiaRear
	T.near(front / (front + rear), 0.4, 1e-6)
end)

T.test("limited slip transfers torque from the spinning to the gripping wheel", function()
	local spec, state, engine = setup("rwd")
	spec.drivetrain.rear = { preload = 80, powerLock = 0, coastLock = 0 }
	state.gear = 0
	local omega = { 0, 0, 60, 20 }
	Drivetrain.substep(spec, state, engine, 0, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, DT)
	T.near(omega[3], 60 - 80 * DT / spec.wheelInertiaRear, 1e-6)
	T.near(omega[4], 20 + 80 * DT / spec.wheelInertiaRear, 1e-6)
end)

T.test("reverse gear turns the wheels backwards", function()
	local spec, state, engine = setup("rwd")
	state.gear = -1
	engine.omega = 200
	local omega = { 0, 0, 0, 0 }
	for _ = 1, 100 do
		Drivetrain.substep(spec, state, engine, 100, 1, omega, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, DT)
	end
	T.truthy(omega[3] < -1 and omega[1] == 0)
end)

T.test("brakes stop a wheel without reversing it", function()
	local spec, state, engine = setup("rwd")
	state.gear = 0
	local omega = { 5, -5, 5, 5 }
	for _ = 1, 200 do
		Drivetrain.substep(spec, state, engine, 0, 1, omega, { 0, 0, 0, 0 }, { 900, 900, 900, 900 }, DT)
	end
	for i = 1, 4 do
		T.equal(omega[i], 0)
	end
end)

T.finish()
