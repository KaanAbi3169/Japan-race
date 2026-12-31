--!strict
local DamageState = require("../src/damage/State")
local Profile = require("../src/profile/Profile")
local T = require("./support/T")

local CAR, OTHER = "tsurugane_yoiyami_rs", "kobune_tomari"

local function rich(): Profile.Profile
	local p = Profile.new(1000, 100_000_000, 3)
	assert(Profile.buyCar(p, CAR, 1, 1001))
	assert(Profile.buyCar(p, OTHER, 2, 1002))
	return p
end

local function balanced(p: Profile.Profile)
	T.equal(p.money, p.startMoney + p.earned - p.spent, "money is conserved")
end

T.test("a profile survives storing and loading, damage and unknown fields included", function()
	local p = rich()
	p.cars.car1.damage.parts[1] = 0.5
	p.progress.tutorial = true
	(p :: any).futureField = { x = 1 }
	(p.cars.car1 :: any).futureCarField = "kept"
	local stored = assert(Profile.pack(p))
	local loaded = assert(Profile.unpack(stored))
	T.equal(loaded.money, p.money)
	T.equal(loaded.activeCar, "car1")
	T.equal(loaded.cars.car1.record.vin, p.cars.car1.record.vin)
	T.near(loaded.cars.car1.damage.parts[1], 0.5, 0.01)
	T.equal(loaded.progress.tutorial, true)
	T.equal((loaded :: any).futureField.x, 1)
	T.equal((loaded.cars.car1 :: any).futureCarField, "kept")
	T.truthy(Profile.pack(loaded))
end)

T.test("packing does not share tables with the live profile", function()
	local p = rich()
	local stored = assert(Profile.pack(p)) :: any
	Profile.credit(p, 5, "race", 1)
	T.equal(#stored.data.ledger, 2)
	T.equal(type(p.cars.car1.damage), "table", "the live profile keeps its runtime form")
end)

T.test("credit and debit conserve money and refuse invalid amounts", function()
	local p = Profile.new(0, 1000, 1)
	T.equal(Profile.credit(p, 500, "race", 1), nil)
	T.equal(Profile.debit(p, 1500, "parts", 2), nil)
	T.equal(p.money, 0)
	T.equal(Profile.debit(p, 1, "parts", 3), "not_enough_money")
	for _, bad in { -1, 0.5, 0 / 0, math.huge, "5" :: any } do
		T.equal(Profile.credit(p, bad, "x", 1), "invalid_amount")
		T.equal(Profile.debit(p, bad, "x", 1), "invalid_amount")
	end
	T.equal(#p.ledger, 2)
	balanced(p)
end)

T.test("the ledger is bounded and keeps the newest entries", function()
	local p = Profile.new(0, 0, 1)
	for i = 1, Profile.MAX_LEDGER + 5 do
		Profile.credit(p, i, "race", i)
	end
	T.equal(#p.ledger, Profile.MAX_LEDGER)
	T.equal(p.ledger[1].amount, 6)
	balanced(p)
	T.truthy(Profile.pack(p))
end)

T.test("a refused purchase changes nothing", function()
	local p = Profile.new(0, 1000, 1)
	local before = p.nextCarNumber
	T.equal(select(2, Profile.buyCar(p, CAR, 1, 1)), "not_enough_money")
	T.equal(select(2, Profile.buyCar(p, "nope", 1, 1)), "unknown_car")
	T.throws(function()
		Profile.buyCar(p, CAR, -1, 1, 10) -- invalid serial number
	end)
	T.equal(p.money, 1000)
	T.equal(next(p.cars), nil)
	T.equal(p.nextCarNumber, before)
	T.equal(Profile.buyCar(p, CAR, 1, 1, 0), "car1")
	T.equal(select(2, Profile.buyCar(p, CAR, 2, 1, 0)), "garage_full")
end)

T.test("selling pays, moves the active car and never takes the last car", function()
	local p = rich()
	local money = p.money
	T.equal(Profile.sellCar(p, "car1", 700, 5), nil)
	T.equal(p.money, money + 700)
	T.equal(p.activeCar, "car2")
	T.equal(Profile.sellCar(p, "car1", 700, 5), "unknown_car")
	T.equal(Profile.sellCar(p, "car2", 700, 5), "last_car")
	T.equal(Profile.buyCar(p, OTHER, 3, 6, 0), "car3", "ids are not reused")
	balanced(p)
end)

T.test("a receipt is granted once, also after a reload", function()
	local p = rich()
	T.equal(Profile.claimReceipt(p, "r1"), true)
	local loaded = assert(Profile.unpack(Profile.pack(p)))
	T.equal(Profile.claimReceipt(loaded, "r1"), false)
	T.equal(Profile.claimReceipt(loaded, "r2"), true)
end)

T.test("invalid settings are refused and cannot block saving", function()
	local p = rich()
	T.equal(Profile.setSetting(p, "language", "de"), nil)
	for _, bad in { 0 / 0, math.huge, "\255", string.rep("x", 201), {} } :: { any } do
		T.truthy(Profile.setSetting(p, "bad", bad))
	end
	T.truthy(Profile.setSetting(p, "\255", true))
	T.equal(p.settings.language, "de")
	T.equal(p.settings.bad, nil)
	T.truthy(Profile.pack(p))
end)

T.test("tampered or damaged saves are refused with a reason", function()
	local changes: { (any) -> () } = {
		function(d)
			d.money += 1
		end,
		function(d)
			d.money = -1
		end,
		function(d)
			d.activeCar = "car9"
		end,
		function(d)
			d.cars.car7 = d.cars.car1
		end,
		function(d)
			d.nextCarNumber = 2
		end,
		function(d)
			d.garageSlots = 1
		end,
		function(d)
			d.cars.car1.damage = "zz"
		end,
		function(d)
			d.cars.car1.damage = ""
		end,
		function(d)
			d.cars.car1.record.data.vin = "x"
		end,
		function(d)
			d.cars.car1.record.version = 99
		end,
		function(d)
			d.ledger = nil
		end,
	}
	for i, change in changes do
		local stored = assert(Profile.pack(rich())) :: any
		change(stored.data)
		local loaded, problem = Profile.unpack(stored)
		T.equal(loaded, nil, `change {i}`)
		T.truthy(problem)
	end
	for _, junk in { 5, "x", {}, { version = 99, data = {} } } :: { any } do
		T.equal(Profile.unpack(junk), nil)
	end
end)

T.test("a full garage stays far below the 4 MB limit of a data store entry", function()
	local p = Profile.new(0, 0, Profile.MAX_GARAGE)
	for i = 1, Profile.MAX_GARAGE do
		assert(Profile.buyCar(p, CAR, i, 1, 0))
	end
	local size = 0
	local function measure(v: any)
		if type(v) == "table" then
			for k, child in v do
				size += #tostring(k) + 4
				measure(child)
			end
		else
			size += #tostring(v) + 3
		end
	end
	measure(Profile.pack(p))
	print(`    about {size // 1024} KiB for {Profile.MAX_GARAGE} cars`)
	T.truthy(size < 1_000_000)
	T.equal(#DamageState.new().parts > 0, true)
end)

T.test("nothing that the save format refuses gets into a profile", function()
	local day = 1_798_000_000
	local p = Profile.new(day, 1_000_000_000, 3)
	T.equal(Profile.credit(p, 500, "race", day + 0.37), nil, "server clocks return fractions")
	T.equal(p.ledger[1].date, day)
	T.truthy(Profile.buyCar(p, "kobune_tomari", 1, day + 0.5))
	T.truthy(Profile.pack(p))
	local money, entries = p.money, #p.ledger
	for _, date in { 0 / 0, math.huge, -5, "x", false } :: { any } do
		T.equal(Profile.credit(p, 1, "race", date), "invalid_date")
		T.equal(Profile.debit(p, 1, "race", date), "invalid_date")
		T.equal(select(2, Profile.buyCar(p, "kobune_tomari", 2, date)), "invalid_date")
	end
	for _, reason in { "", string.rep("x", 65), "\xff", 5 } :: { any } do
		T.equal(Profile.credit(p, 1, reason, day), "invalid_reason")
	end
	for _, id in { "", string.rep("x", 129), 5 } :: { any } do
		T.equal(pcall(Profile.claimReceipt, p, id), false)
	end
	for _, key in { 0 / 0, 5, {} } :: { any } do
		T.truthy(Profile.setSetting(p, key, true))
	end
	T.truthy(Profile.setSetting(p, nil :: any, true))
	T.equal(p.money, money)
	T.equal(#p.ledger, entries)
	T.truthy(Profile.pack(p))
end)

T.test("money and receipts stay within their limits", function()
	local p = Profile.new(0, 0, 1)
	T.equal(Profile.credit(p, Profile.MAX_MONEY, "gift", 0), nil)
	T.equal(Profile.credit(p, 1, "gift", 0), "limit")
	for i = 1, Profile.MAX_RECEIPTS + 10 do
		T.equal(Profile.claimReceipt(p, `r{i}`), true)
	end
	T.equal(#p.receipts, Profile.MAX_RECEIPTS)
	T.equal(Profile.claimReceipt(p, `r{Profile.MAX_RECEIPTS + 10}`), false)
	T.truthy(Profile.pack(p))
end)

T.finish()
