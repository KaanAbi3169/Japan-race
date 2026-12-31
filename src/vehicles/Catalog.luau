--!strict
--[[
	Index of every drivable car: commercial data here, physics in catalog/<id>.luau, simulated
	figures in PerformanceData.luau (generated). Adding a car = one spec file, one entry, one
	run of tools/export_vehicle_data.sh.
]]
local Manufacturers = require("./Manufacturers")
local Performance = require("./Performance")
local PerformanceData = require("./PerformanceData")
local SpecAnalysis = require("./SpecAnalysis")
local Types = require("../physics/Types")

export type CarClass = "starter" | "city" | "sport" | "muscle" | "performance_sedan" | "exotic" | "track"

export type Entry = {
	id: string,
	makerId: string,
	family: string, -- must exist in the maker's model families
	displayName: string, -- proper noun, not translated
	descriptionKey: string, -- localisation key
	class: CarClass,
	year: number,
	basePrice: number, -- yen; new price, or market price for cars only sold used
	modelCode: string, -- 5 characters, used in the fictional VIN
	soldUsed: boolean,
	initialOdometer: number, -- km on a freshly bought car
	initialWear: number, -- 0..1, applied to every wear part of a used car
	spec: Types.VehicleSpec,
}

type Commercial = {
	maker: string,
	family: string,
	name: string,
	class: CarClass,
	year: number,
	price: number,
	code: string,
	used: { odometer: number, wear: number }?,
}

local Catalog = {}

local function entry(spec: Types.VehicleSpec, c: Commercial): Entry
	return {
		id = spec.id,
		makerId = c.maker,
		family = c.family,
		displayName = c.name,
		descriptionKey = `vehicle.{spec.id}.description`,
		class = c.class,
		year = c.year,
		basePrice = c.price,
		modelCode = c.code,
		soldUsed = c.used ~= nil,
		initialOdometer = if c.used then c.used.odometer else 8,
		initialWear = if c.used then c.used.wear else 0,
		spec = spec,
	}
end

local list: { Entry } = {
	entry(require("./catalog/kobune_hiyori_1600"), {
		maker = "kobune",
		family = "Hiyori",
		name = "Kobune Hiyori 1600",
		class = "starter",
		year = 1988,
		price = 240000,
		code = "SN16R",
		used = { odometer = 187400, wear = 0.45 },
	}),
	entry(require("./catalog/kobune_tomari"), {
		maker = "kobune",
		family = "Tomari",
		name = "Kobune Tomari 1.2",
		class = "city",
		year = 2019,
		price = 1480000,
		code = "PK12F",
	}),
	entry(require("./catalog/tsurugane_yoiyami_rs"), {
		maker = "tsurugane",
		family = "Yoiyami",
		name = "Tsurugane Yoiyami RS",
		class = "sport",
		year = 2002,
		price = 4600000,
		code = "ST20R",
	}),
	entry(require("./catalog/ridgemark_saltpan_70"), {
		maker = "ridgemark",
		family = "Saltpan",
		name = "Ridgemark Saltpan 7.0",
		class = "muscle",
		year = 2016,
		price = 8900000,
		code = "DR70R",
	}),
	entry(require("./catalog/shiranami_isoshigi"), {
		maker = "shiranami",
		family = "Isoshigi",
		name = "Shiranami Isoshigi",
		class = "track",
		year = 2018,
		price = 9800000,
		code = "SG20M",
	}),
	entry(require("./catalog/kaltenrode_markgraf_v8"), {
		maker = "kaltenrode",
		family = "Markgraf",
		name = "Kaltenrode Markgraf V8",
		class = "performance_sedan",
		year = 2021,
		price = 18900000,
		code = "MG44A",
	}),
	entry(require("./catalog/veltrani_falcetta"), {
		maker = "veltrani",
		family = "Falcetta",
		name = "Veltrani Falcetta",
		class = "exotic",
		year = 2020,
		price = 34500000,
		code = "FA54M",
	}),
}

local byId: { [string]: Entry } = {}
for _, item in list do
	byId[item.id] = item
end

function Catalog.list(): { Entry }
	return table.clone(list)
end

function Catalog.get(id: string): Entry?
	return byId[id]
end

local function where(key: "class" | "makerId", value: string): { Entry }
	local found: { Entry } = {}
	for _, item in list do
		if (item :: any)[key] == value then
			table.insert(found, item)
		end
	end
	return found
end

function Catalog.byClass(class: string): { Entry }
	return where("class", class)
end

function Catalog.byMaker(makerId: string): { Entry }
	return where("makerId", makerId)
end

-- Precomputed simulation results of the stock car (source = "simulated").
function Catalog.performance(id: string): Performance.Result?
	local record = PerformanceData[id]
	return if record then record.result else nil
end

function Catalog.performanceIndex(id: string): number?
	local result = Catalog.performance(id)
	return if result then Performance.index(result) else nil
end

-- Problems of one entry; empty = valid. Checks commercial data and physics plausibility.
function Catalog.validateEntry(item: Entry): { string }
	local problems: { string } = {}
	local function check(condition: boolean, message: string)
		if not condition then
			table.insert(problems, `{item.id}: {message}`)
		end
	end
	check(string.match(item.id, "^[a-z][a-z0-9_]*$") ~= nil, "id must be snake_case")
	check(item.spec.id == item.id, "spec id differs from the entry id")
	check(#item.displayName > 0 and #item.displayName <= 40, "display name length")
	-- I, O and Q are not allowed in VINs
	check(string.match(item.modelCode, "^[A-HJ-NPR-Z0-9]+$") ~= nil and #item.modelCode == 5, "model code format")
	check(item.year >= 1950 and item.year <= 2035 and item.year % 1 == 0, "implausible year")
	check(item.basePrice > 0 and item.basePrice % 1 == 0, "price must be a positive integer")
	check(item.initialWear >= 0 and item.initialWear < 1, "initial wear must be in 0..1")
	local maker = Manufacturers.get(item.makerId)
	if maker then
		local known = false
		for _, family in maker.families do
			known = known or (family.name == item.family and family.status == "available")
		end
		check(known, `family "{item.family}" is not an available family of {item.makerId}`)
		check(table.find(maker.classes, item.class) ~= nil, `class "{item.class}" is not built by {item.makerId}`)
		check(item.year >= maker.founded, "car is older than its maker")
		check(
			item.soldUsed or (item.basePrice >= maker.priceRange[1] and item.basePrice <= maker.priceRange[2]),
			"price outside the maker's range"
		)
	else
		check(false, `unknown maker "{item.makerId}"`)
	end
	for _, finding in SpecAnalysis.check(item.spec).errors do
		check(false, finding.message)
	end
	return problems
end

function Catalog.validate(): { string }
	local problems: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, item in list do
		for _, key in { item.id, `code:{item.makerId}:{item.modelCode}` } do
			if seen[key] then
				table.insert(problems, `duplicate {key}`)
			end
			seen[key] = true
		end
		for _, problem in Catalog.validateEntry(item) do
			table.insert(problems, problem)
		end
		local data = PerformanceData[item.id]
		if not data then
			table.insert(problems, `{item.id}: no simulated figures, run tools/export_vehicle_data.sh`)
		elseif not data.result.lateralLimitReached then
			table.insert(problems, `{item.id}: the skidpad run never reached the grip limit`)
		end
	end
	return problems
end

return table.freeze(Catalog)
