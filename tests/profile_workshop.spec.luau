--!strict
local Catalog = require("../src/vehicles/Catalog")
local DamageModel = require("../src/damage/DamageModel")
local DamageProfile = require("../src/damage/Profile")
local Profile = require("../src/profile/Profile")
local Repair = require("../src/damage/Repair")
local Settings = require("../src/damage/Settings")
local T = require("./support/T")
local Tuning = require("../src/vehicles/Tuning")
local VehicleRecord = require("../src/vehicles/VehicleRecord")
local Workshop = require("../src/profile/Workshop")

local DATE = 1_798_000_000 -- 2026
local RICH = 1_000_000_000
local CAR = "tsurugane_yoiyami_rs"

local function owner(catalogId: string, money: number?): Profile.Profile
	local p = Profile.new(DATE, money or RICH, 3)
	assert(Profile.buyCar(p, catalogId, 1, DATE))
	return p
end

local function crash(car: Profile.Car, speed: number)
	local entry = assert(Catalog.get(car.record.catalogId))
	DamageModel.apply(
		car.damage,
		DamageProfile.fromSpec(entry.spec),
		{
			position = vector.create(0.3, 0, -2),
			normal = vector.create(0, 0, 1),
			relativeVelocity = vector.create(0, 0, -speed),
			otherMass = math.huge,
			otherMaterial = "concrete",
			time = 0,
		} :: any,
		Settings.get("full")
	)
end

T.test("a crash repair costs exactly the quote and leaves nothing to do", function()
	local p = owner(CAR)
	local car = p.cars.car1
	crash(car, 18)
	local offer = Workshop.repairQuote(car)
	T.truthy(offer.total > 0)
	local before = p.money
	T.equal(Workshop.repair(p, "car1", nil, DATE), nil)
	T.equal(before - p.money, offer.total)
	T.equal(#Repair.estimate(car.damage), 0)
	T.equal(Workshop.repair(p, "car1", nil, DATE), "nothing_to_do")
	T.equal(car.record.totals.services, 1)
	T.truthy(Profile.pack(p))
end)

T.test("single jobs add up to the full price", function()
	local p = owner(CAR)
	local car = p.cars.car1
	crash(car, 18)
	local full, sum = Workshop.repairQuote(car).total, 0
	for _, offer in Workshop.repairQuote(car).offers do
		local before = p.money
		T.equal(Workshop.repair(p, "car1", { offer.id }, DATE), nil, offer.id)
		T.equal(before - p.money, offer.price, offer.id)
		sum += offer.price
	end
	T.equal(sum, full)
	T.equal(#Repair.estimate(car.damage), 0)
end)

T.test("without money or with nonsense ids nothing changes", function()
	local entry = assert(Catalog.get(CAR))
	local p = owner(CAR, entry.basePrice + 10)
	local car = p.cars.car1
	crash(car, 18)
	local jobs, record = #Repair.estimate(car.damage), car.record
	T.equal(Workshop.repair(p, "car1", nil, DATE), "not_enough_money")
	for _, junk in { {}, { "x" }, { 0 / 0 }, "all", 5 } :: { any } do
		T.equal(Workshop.repair(p, "car1", junk, DATE), "nothing_to_do")
	end
	T.equal(Workshop.repair(p, "car9", nil, DATE), "unknown_car")
	T.equal(#Repair.estimate(car.damage), jobs)
	T.equal(car.record, record)
	T.equal(p.money, 10)
end)

T.test("maintenance renews exactly the ordered parts", function()
	local p = owner("kobune_hiyori_1600")
	local car = p.cars.car1
	local offer = Workshop.maintenanceQuote(car, { "clutch", "engine" })
	T.equal(#offer.offers, 2)
	local before = p.money
	T.equal(Workshop.maintain(p, "car1", { "clutch", "engine" }, DATE), nil)
	T.equal(before - p.money, offer.total)
	T.equal(p.cars.car1.record.wear.clutch, 0)
	T.truthy(p.cars.car1.record.wear.gearbox > 0)
	T.equal(Workshop.maintain(p, "car1", { "clutch" }, DATE), "nothing_to_do")
	for _, item in Workshop.maintenanceQuote(car).offers do
		T.truthy(item.id ~= "turbo", "a car without turbo needs no turbo")
	end
end)

T.test("parts: price, refund, compatibility and settings", function()
	local p = owner(CAR)
	local car = p.cars.car1
	local base = assert(Catalog.get(CAR)).spec
	local done, refused, withSettings = 0, 0, 0
	for _, part in Tuning.parts() do
		local before, record = p.money, car.record
		local problem = Workshop.installPart(p, "car1", part.id, DATE)
		if problem then
			refused += 1
			T.equal(p.money, before, part.id)
			T.equal(car.record, record, part.id)
		else
			done += 1
			T.equal(before - p.money, part.price)
			T.equal(Workshop.installPart(p, "car1", part.id, DATE), "already_installed")
			for _, key in part.unlocks do
				for _, setting in Tuning.settings() do
					if setting.key == key then
						T.equal(Workshop.setSettings(p, "car1", { [key] = setting.max }), nil, key)
						withSettings += 1
					end
				end
			end
			T.equal(Workshop.removePart(p, "car1", part.id, DATE), nil, part.id)
			T.equal(next(car.record.setup.settings), nil, "settings leave with their part")
			T.equal(before - p.money, part.price - math.floor(part.price * Workshop.PART_REFUND))
		end
		T.equal(Tuning.apply(base, car.record.setup :: Tuning.Setup).ok, true)
	end
	T.truthy(done > 15 and withSettings > 3, `{done} installed, {refused} refused, {withSettings} settings`)
	T.equal(Workshop.installPart(p, "car1", "nope", DATE), "unknown_part")
	T.equal(Workshop.removePart(p, "car1", Tuning.parts()[1].id, DATE), "not_installed")
	T.equal(Workshop.setSettings(p, "car1", { boost = 99 }) ~= nil, true)
	T.equal(Workshop.setSettings(p, "car1", nil :: any), "malformed")
	T.equal(Workshop.PART_REFUND, 0.4, "refund and appraisal must agree")
end)

T.test("no money machine: buying, restoring, tuning, crashing and selling a car without wins costs money", function()
	for _, entry in Catalog.list() do
		for variant = 1, 5 do
			local p = Profile.new(DATE, RICH, 3)
			assert(Profile.buyCar(p, "kobune_tomari", 9, DATE, 0)) -- the last car cannot be sold
			local start = p.money
			local id = assert(Profile.buyCar(p, entry.id, 1, DATE))
			local car = p.cars[id]
			if variant == 2 then
				Workshop.maintain(p, id, nil, DATE)
			elseif variant == 3 then
				for _, part in Tuning.parts() do
					Workshop.installPart(p, id, part.id, DATE)
				end
			elseif variant == 4 then
				crash(car, 25)
			elseif variant == 5 then
				-- only the job with the best ratio of value gained to price
				for _, offer in Workshop.maintenanceQuote(car).offers do
					local gain = Workshop.salePrice(car, DATE)
					local q = assert(Profile.unpack(Profile.pack(p)))
					Workshop.maintain(q, id, { offer.id }, DATE)
					gain = Workshop.salePrice(q.cars[id], DATE) - gain
					if gain > offer.price then
						Workshop.maintain(p, id, { offer.id }, DATE)
					end
				end
			end
			local sale = Workshop.salePrice(car, DATE)
			T.equal(Workshop.sell(p, id, DATE), nil)
			T.truthy(sale > 0)
			T.truthy(p.money < start, `{entry.id} variant {variant}: profit {p.money - start}`)
		end
	end
end)

T.test("servicing often is not cheaper than servicing once, and an old car sells for less", function()
	local p = owner(CAR)
	local record = p.cars.car1.record :: any
	local function cost(wear: number): number
		record = table.clone(record)
		record.wear = table.clone(record.wear)
		record.wear.engine = wear
		return Workshop.maintenanceQuote({ record = record, damage = p.cars.car1.damage }).total
	end
	T.truthy(2 * cost(0.25) > cost(0.5) * 1.1)
	local car = p.cars.car1
	T.truthy(Workshop.salePrice(car, DATE + 3 * 31556952) < Workshop.salePrice(car, DATE))
	T.near(Workshop.salePrice(car, DATE), 4600000 * Workshop.DEALER_SHARE, 1)
end)

T.test("a wreck is worth less than a sound car but never nothing", function()
	local p = owner(CAR)
	local car = p.cars.car1
	local sound = Workshop.salePrice(car, DATE)
	crash(car, 8)
	local damaged = Workshop.salePrice(car, DATE)
	for _ = 1, 4 do
		crash(car, 60)
	end
	local wreck = Workshop.salePrice(car, DATE)
	print(`    sound {sound}, 8 m/s crash {damaged}, wreck {wreck}`)
	T.truthy(sound > damaged and damaged > wreck and wreck > 0, `{sound} {damaged} {wreck}`)
end)

T.test("a set-up that this build cannot make any more is mended with a refund", function()
	local p = owner(CAR)
	T.equal(Workshop.installPart(p, "car1", "suspension_coilover", DATE), nil)
	T.equal(Workshop.setSettings(p, "car1", { springFront = 1.2 }), nil)
	local car = p.cars.car1
	Workshop.mend(p, DATE)
	T.equal(car.record.setup.settings.springFront, 1.2, "a working set-up stays as it is")

	-- A part that has been removed from the game
	car.record = VehicleRecord.changePart(car.record, DATE, "old_part", "install", 70000)
	local money = p.money
	Workshop.mend(p, DATE)
	T.equal(p.money, money + 70000)
	T.equal(table.concat(car.record.setup.parts, ","), "suspension_coilover")
	T.equal(car.record.setup.settings.springFront, 1.2)

	-- A setting outside of a new, narrower range
	car.record = VehicleRecord.setSettings(car.record, { springFront = 9 })
	Workshop.mend(p, DATE)
	T.equal(next(car.record.setup.settings), nil)
	T.equal(#car.record.setup.parts, 1)

	-- Parts that do not fit together any more
	car.record = VehicleRecord.changePart(car.record, DATE, "suspension_race", "install", 780000)
	Workshop.mend(p, DATE)
	T.equal(#car.record.setup.parts, 0)
	T.truthy(Profile.pack(p))
end)

T.test("a refund does not depend on the length of the history and is paid once", function()
	local p = owner(CAR)
	local car = p.cars.car1
	car.record = VehicleRecord.changePart(car.record, DATE, "old_part", "install", 70000)
	for i = 1, 60 do
		local action = if i % 2 == 1 then "install" else "remove"
		car.record = VehicleRecord.changePart(car.record, DATE, "clutch_sport", action :: any, 92000)
	end
	T.equal(#car.record.tuningHistory, VehicleRecord.MAX_HISTORY)
	local money = p.money
	Workshop.mend(p, DATE)
	T.equal(p.money, money + 70000)

	-- Damaged data: a part listed twice, and its purchase is not in the history
	car.record = table.clone(car.record)
	car.record.setup = { parts = { "clutch_sport", "clutch_sport" }, settings = {} }
	car.record.tuningHistory = {}
	money = p.money
	Workshop.mend(p, DATE)
	T.equal(p.money, money + 92000)
	T.equal(#car.record.setup.parts, 0)
end)

T.finish()
