--!strict
local DamageState = require("../src/damage/State")
local GarageDesk = require("../src/profile/GarageDesk")
local Profile = require("../src/profile/Profile")
local Repair = require("../src/damage/Repair")
local T = require("./support/T")
local Vehicle = require("../src/physics/Vehicle")

local DATE = 1_798_000_000

local function player(money: number?): Profile.Profile
	local p = GarageDesk.newProfile(DATE)
	T.equal(GarageDesk.welcome(p, 7, DATE), true)
	if money then
		assert(Profile.credit(p, money, "race", DATE) == nil)
	end
	return p
end

T.test("a new player gets exactly one car for nothing", function()
	local p = player()
	T.equal(p.money, GarageDesk.START_MONEY)
	T.equal(GarageDesk.welcome(p, 8, DATE), false)
	local view = GarageDesk.view(p, DATE, false)
	T.equal(#view.cars, 1)
	T.equal(view.active, view.cars[1].id)
	T.equal(view.cars[1].model, GarageDesk.STARTER)
	T.truthy(Profile.pack(p))
end)

T.test("buy, choose, tune, sell", function()
	local p = player(20000000)
	local function ask(action: unknown, subject: unknown, detail: unknown?): GarageDesk.Answer
		return GarageDesk.request(p, action, subject, detail, 9, DATE)
	end
	T.equal(ask("buy", "tsurugane_setsuna_rs").changed, false)
	local installed = ask("install", "car2", "suspension_coilover")
	T.equal(installed.code, nil)
	T.equal(installed.changed, false)
	local chosen = ask("select", "car2")
	T.equal(chosen.changed, true)
	T.equal(ask("select", "car2").changed, false)
	T.equal(ask("remove", "car2", "suspension_coilover").changed, true)
	T.equal(ask("install", "car2", "nonsense").code, "unknown_part")
	T.equal(ask("sell", "car2").changed, true)
	T.equal(p.activeCar, "car1")
	T.equal(ask("sell", "car1").code, "last_car")
	T.equal(ask("buy", "nonsense").code, "unknown_car")
end)

T.test("hostile requests give a code and change nothing", function()
	local p = player()
	local before = p.money
	for _, action in
		{ "buy", "select", "sell", "repair", "maintain", "emergency", "install", "remove", "x", 1, {}, false } :: { any }
	do
		for _, subject in { "", "car9", 0 / 0, {}, true, string.rep("a", 1000) } :: { any } do
			local answer = GarageDesk.request(p, action, subject, {}, 9, DATE)
			T.truthy(answer.code, `{action} {subject}`)
			T.equal(answer.changed, false)
		end
		if action ~= "maintain" then
			T.truthy(action == "select" or GarageDesk.request(p, action, "car1", {}, 9, DATE).code, `{action}`)
		end
	end
	T.equal(p.money, before)
	T.equal(GarageDesk.request(p, nil, nil, nil, 9, DATE).code, "malformed")
end)

T.test("a wreck without money drives again", function()
	local p = player()
	assert(Profile.debit(p, p.money, "test", DATE) == nil)
	local car = p.cars.car1
	T.equal(GarageDesk.request(p, "emergency", "car1", nil, 9, DATE).code, "nothing_to_do")
	for i in car.damage.health do
		car.damage.health[i] = 0
	end
	car.damage.wheels[1].attached, car.damage.wheels[1].toe, car.damage.wheels[2].leak = 0, -0.2, 0.5
	local wreck = DamageState.clone(car.damage)
	T.equal(GarageDesk.request(p, "repair", "car1", nil, 9, DATE).code, "not_enough_money")
	T.equal(GarageDesk.request(p, "emergency", "car1", nil, 9, DATE).changed, true)
	local condition = Vehicle.newCondition()
	DamageState.toCondition(car.damage, condition)
	T.truthy(condition.engine > 0.4 and condition.wheels[1].attached)
	T.equal(p.money, 0)
	-- It must not replace the workshop
	local full, rest = 0, 0
	for _, job in Repair.estimate(wreck) do
		full += job.costFactor
	end
	for _, job in Repair.estimate(car.damage) do
		rest += job.costFactor
	end
	T.truthy(rest > 0.8 * full, `{rest} of {full}`)
end)

T.finish()
