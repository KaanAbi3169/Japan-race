--!strict
local Catalog = require("../src/vehicles/Catalog")
local SpecJson = require("../src/vehicles/SpecJson")
local T = require("./support/T")
local VehicleRecord = require("../src/vehicles/VehicleRecord")

local NOW = 1790000000
local HERO = "tsurugane_yoiyami_rs"

local function new(id: string?): VehicleRecord.Record
	return VehicleRecord.create(id or HERO, { id = "car-0001", serial = 4711, date = NOW })
end

local function busy(): VehicleRecord.Record
	local r = new()
	r = VehicleRecord.addUse(r, 123.4, 7200, { tireRearLeft = 0.05, clutch = 0.01 })
	r = VehicleRecord.addAccident(r, NOW + 10, 0.4, "guardrail")
	r = VehicleRecord.addService(r, NOW + 20, "oil", 12000)
	r = VehicleRecord.addRepair(r, NOW + 30, "tireRearLeft", 23000)
	r = VehicleRecord.changePart(r, NOW + 40, "alignment_kit", "install", 48000)
	r = VehicleRecord.setSettings(r, { camberFront = -1.5 })
	r = VehicleRecord.addRace(r, NOW + 50, true, { track = "proving_oval", time = 61.234 })
	r = VehicleRecord.sell(r, NOW + 60, 3900000)
	return VehicleRecord.revalue(r, 2026, 48000)
end

T.test("check digit of the published textbook VINs", function()
	T.equal(VehicleRecord.checkDigit("1M8GDM9AXKP042788"), "X")
	T.equal(VehicleRecord.checkDigit("11111111111111111"), "1")
	T.truthy(VehicleRecord.vinIsValid("1M8GDM9AXKP042788"))
end)

T.test("VIN of every car: valid, 17 characters, unique, no real country code", function()
	local seen: { [string]: boolean } = {}
	for _, entry in Catalog.list() do
		for _, serial in { 0, 1, 4711, VehicleRecord.MAX_SERIAL } do
			local vin = VehicleRecord.makeVin(entry, serial)
			T.equal(#vin, 17)
			T.truthy(VehicleRecord.vinIsValid(vin), vin)
			T.equal(string.sub(vin, 1, 1), "0")
			T.truthy(not string.find(vin, "[IOQ]"), vin)
			T.truthy(not seen[vin], `duplicate {vin}`)
			seen[vin] = true
		end
		for _, bad in { -1, 0.5, VehicleRecord.MAX_SERIAL + 1, 0 / 0 } do
			T.throws(function()
				VehicleRecord.makeVin(entry, bad)
			end, "serial")
		end
	end
end)

T.test("check digit detects every wrong digit and every swap of unequal neighbours in the serial", function()
	local vin = VehicleRecord.makeVin(Catalog.get(HERO) :: Catalog.Entry, 482913)
	local tested = 0
	for i = 1, 17 do
		local original = string.sub(vin, i, i)
		if tonumber(original) then
			for digit = 0, 9 do
				local replacement = tostring(digit)
				if replacement ~= original then
					local wrong = string.sub(vin, 1, i - 1) .. replacement .. string.sub(vin, i + 1)
					T.truthy(not VehicleRecord.vinIsValid(wrong), `{wrong} accepted`)
					tested += 1
				end
			end
		end
	end
	T.truthy(tested >= 80, `only {tested} cases`)
	for i = 12, 16 do
		local a, b = string.sub(vin, i, i), string.sub(vin, i + 1, i + 1)
		if a ~= b then
			local swapped = string.sub(vin, 1, i - 1) .. b .. a .. string.sub(vin, i + 2)
			T.truthy(not VehicleRecord.vinIsValid(swapped), `{swapped} accepted`)
		end
	end
	for _, bad in { "", "ABC", string.rep("O", 17), 17, false, vin .. "1" } :: { any } do
		T.equal(VehicleRecord.vinIsValid(bad), false)
	end
end)

T.test("a new car starts clean, a used car starts with its history", function()
	local r = new()
	T.equal(r.purchase.price, 4600000)
	T.equal(r.wear.engine, 0)
	T.equal(r.previousOwnerCount, 0)
	local used = new("kobune_hiyori_1600")
	T.equal(used.odometer, 187400)
	T.equal(used.wear.clutch, 0.45)
	T.equal(used.previousOwnerCount, 1)
	T.throws(function()
		new("nope")
	end, "unknown vehicle")
end)

T.test("updates do not modify their input", function()
	local r = new()
	local before = SpecJson.encode(r)
	VehicleRecord.addUse(r, 10, 60, { engine = 0.1 })
	VehicleRecord.addAccident(r, NOW, 1, "wall")
	VehicleRecord.changePart(r, NOW, "clutch_sport", "install", 1)
	VehicleRecord.addRace(r, NOW, true, { track = "a", time = 60 })
	VehicleRecord.sell(r, NOW + 1, 5)
	T.equal(SpecJson.encode(r), before)
end)

T.test("bookkeeping", function()
	local r = busy()
	T.near(r.odometer, 8 + 123.4, 1e-9)
	T.near(r.engineHours, 2, 1e-9)
	T.equal(r.wear.tireRearLeft, 0, "replaced tire")
	T.near(r.wear.clutch, 0.01, 1e-12)
	T.equal(r.totals.accidents, 1)
	T.equal(r.totals.services, 1)
	T.equal(r.totals.repairs, 1)
	T.equal(r.totals.tuning, 1)
	T.equal(r.setup.parts[1], "alignment_kit")
	T.equal(r.wins, 1)
	T.equal(r.previousOwnerCount, 1)
	T.equal(r.purchase.price, 3900000)
	T.near(r.previousOwners[1].odometer, 131.4, 1e-9)
	T.equal(#VehicleRecord.changePart(r, NOW, "alignment_kit", "remove", 0).setup.parts, 0)
end)

T.test("JSON round trip through the versioned schema", function()
	for _, r in { new(), new("kobune_hiyori_1600"), busy() } do
		local packed, problem = VehicleRecord.pack(r)
		T.equal(problem, nil)
		T.equal((packed :: any).version, 1)
		local loaded, loadProblem = VehicleRecord.load(SpecJson.decode(SpecJson.encode(packed)))
		T.equal(loadProblem, nil)
		T.equal(SpecJson.encode(loaded), SpecJson.encode(r))
	end
end)

T.test("histories are bounded, lifetime totals are not", function()
	local r = new()
	for i = 1, 100 do
		r = VehicleRecord.addService(r, NOW + i, "oil", i)
		r = VehicleRecord.addRace(r, NOW + i, false, { track = `track_{i}`, time = 60 + i })
	end
	T.equal(#r.services, VehicleRecord.MAX_HISTORY)
	T.equal(r.services[VehicleRecord.MAX_HISTORY].cost, 100, "newest kept")
	T.equal(r.totals.services, 100)
	T.equal(r.races, 100)
	local count = 0
	for _ in r.records do
		count += 1
	end
	T.equal(count, VehicleRecord.MAX_RECORDS)
	T.truthy(r.records.track_100 and not r.records.track_1, "oldest record must go first")
	-- A DataStore value holds 4 MB, so 200 well-used cars must fit into one player profile.
	T.truthy(#SpecJson.encode(r) < 20000, `{#SpecJson.encode(r)} bytes`)
end)

T.test("only faster laps replace a record", function()
	local r = VehicleRecord.addRace(new(), NOW, false, { track = "a", time = 60 })
	r = VehicleRecord.addRace(r, NOW + 5, false, { track = "a", time = 61 })
	T.equal(r.records.a.time, 60)
	r = VehicleRecord.addRace(r, NOW + 9, true, { track = "a", time = 59.5 })
	T.equal(r.records.a.time, 59.5)
	T.equal(r.records.a.date, NOW + 9)
end)

T.test("damaged or manipulated data is rejected with a reason", function()
	local cases: { [string]: (any) -> () } = {
		vin = function(d)
			d.vin = string.sub(d.vin, 1, 16) .. (if string.sub(d.vin, 17) == "1" then "2" else "1")
		end,
		odometer = function(d)
			d.odometer = -5
		end,
		marketValue = function(d)
			d.marketValue = 0 / 0
		end,
		wins = function(d)
			d.wins = 99
		end,
		wear = function(d)
			d.wear.engine = 1.5
		end,
		unknownWearPart = function(d)
			d.wear.flux_capacitor = 0
		end,
		costType = function(d)
			d.services[1].cost = "free"
		end,
		oversizedHistory = function(d)
			d.services = table.create(500, d.services[1])
		end,
		tuningAction = function(d)
			d.tuningHistory[1].action = "steal"
		end,
		partType = function(d)
			d.setup.parts = { 1 }
		end,
		recordTime = function(d)
			d.records.x = { time = 0, date = 1 }
		end,
		purchase = function(d)
			d.purchase = nil
		end,
		unknownCar = function(d)
			d.catalogId = "gone"
		end,
		otherCar = function(d)
			d.catalogId = "kobune_tomari"
		end,
		partsAsMap = function(d)
			d.setup.parts = { a = "tires_slick" }
		end,
		unknownField = function(d)
			d.extra = string.rep("x", 100)
		end,
		ownerCount = function(d)
			d.previousOwnerCount = 0
		end,
		soundness = function(d)
			d.soundness = 1.5
		end,
		ownerDates = function(d)
			d.previousOwners[1].to = 0
		end,
	}
	for name, change in cases do
		local packed: any = VehicleRecord.pack(busy())
		change(packed.data)
		local loaded, problem = VehicleRecord.load(packed)
		T.equal(loaded, nil, `{name} accepted`)
		T.truthy(problem and #problem > 0, `{name}: no reason`)
	end
	for _, junk in { 1, "x", {}, { version = 1 }, { version = 99, data = {} } } :: { any } do
		local loaded, problem = VehicleRecord.load(junk)
		T.equal(loaded, nil)
		T.truthy(problem)
	end
end)

T.test("invalid updates fail loudly instead of poisoning the record", function()
	T.throws(function()
		VehicleRecord.addUse(new(), -1, 0)
	end)
	T.throws(function()
		VehicleRecord.addAccident(new(), NOW, 3, "wall")
	end)
	T.throws(function()
		VehicleRecord.addRepair(new(), NOW, "spoiler", 1)
	end)
	T.throws(function()
		VehicleRecord.changePart(new(), NOW, "clutch_sport", "remove", 1)
	end)
end)

T.test("small scratches do not wash out an old crash", function()
	local r = VehicleRecord.addAccident(new(), NOW, 1, "wall")
	local crashed = VehicleRecord.appraise(r, 2003)
	for _ = 1, VehicleRecord.MAX_HISTORY + 5 do
		r = VehicleRecord.addAccident(r, NOW, 0, "scratch")
	end
	T.equal(VehicleRecord.appraise(r, 2003), crashed)
	T.truthy(crashed < VehicleRecord.appraise(new(), 2003))
end)

T.test("market value follows age, distance, wear, accidents and fame", function()
	local r = new() -- built 2002, 4.6 M yen
	T.equal(VehicleRecord.appraise(r, 2002), 4600000)
	T.equal(VehicleRecord.appraise(r, 2003), 4048000, "12 % per year")
	T.equal(VehicleRecord.appraise(r, 2090), 1150000, "floor at 25 %")
	local base = VehicleRecord.appraise(r, 2003)
	T.truthy(VehicleRecord.appraise(VehicleRecord.addUse(r, 50000, 0), 2003) < base)
	T.truthy(VehicleRecord.appraise(VehicleRecord.addUse(r, 0, 0, { engine = 1 }), 2003) < base)
	T.truthy(VehicleRecord.appraise(VehicleRecord.addAccident(r, NOW, 0.8, "wall"), 2003) < base * 0.85)
	T.truthy(VehicleRecord.appraise(VehicleRecord.addRace(r, NOW, true), 2003) > base)
	T.equal(VehicleRecord.appraise(r, 2003, 100000), base + 40000, "40 % of the parts price")
	T.equal(VehicleRecord.appraise(new("kobune_hiyori_1600"), 2026), 240000)
end)

T.finish()
