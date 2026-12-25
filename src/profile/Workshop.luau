--!strict
--[[
	Workshop and dealer: turns damage, wear and tuning into prices, and carries the work out against a profile.
	The server calls these functions with ids from the client. Each one either charges exactly the quoted price and
	does the work, or returns a problem and changes nothing.
	Prices refer to the catalogue price, so an accident history does not make repairs cheaper.
]]
local Catalog = require("../vehicles/Catalog")
local DamageProfile = require("../damage/Profile")
local DamageState = require("../damage/State")
local Profile = require("./Profile")
local Repair = require("../damage/Repair")
local Tuning = require("../vehicles/Tuning")
local VehicleRecord = require("../vehicles/VehicleRecord")

export type Offer = { id: string, price: number, minutes: number, newParts: boolean }
export type Quote = { offers: { Offer }, total: number }

local Workshop = {}

Workshop.LABOUR_PER_MINUTE = 60 -- yen
Workshop.DEALER_SHARE = 0.85 -- of the market value
Workshop.SCRAP_SHARE = 0.05 -- of the catalogue price, whatever the condition
Workshop.PART_REFUND = 0.4 -- of the list price of a removed part, as in VehicleRecord.appraise
Workshop.MIN_WEAR = 0.02 -- less wear is not worth a job
local SECONDS_PER_YEAR = 31556952

-- Fraction of the catalogue price and labour minutes for renewing a completely worn part.
local WEAR_COST: { [string]: { number } } = {
	engine = { 0.18, 600 },
	turbo = { 0.04, 180 },
	radiator = { 0.012, 90 },
	gearbox = { 0.08, 420 },
	clutch = { 0.02, 300 },
	differential = { 0.03, 180 },
	steering = { 0.02, 150 },
	electronics = { 0.02, 180 },
	battery = { 0.004, 15 },
	brakeFront = { 0.012, 60 },
	brakeRear = { 0.009, 60 },
	damperFront = { 0.014, 90 },
	damperRear = { 0.012, 90 },
	tireFrontLeft = { 0.004, 15 },
	tireFrontRight = { 0.004, 15 },
	tireRearLeft = { 0.004, 15 },
	tireRearRight = { 0.004, 15 },
}

local function entryOf(car: Profile.Car): Catalog.Entry
	return assert(Catalog.get(car.record.catalogId), "car is not in the catalogue")
end

local function price(entry: Catalog.Entry, share: number, minutes: number): number
	return math.ceil(entry.basePrice * share + minutes * Workshop.LABOUR_PER_MINUTE)
end

local function quote(offers: { Offer }): Quote
	local total = 0
	for _, offer in offers do
		total += offer.price
	end
	return { offers = offers, total = total }
end

-- ids from a client: nil = everything, otherwise only offers named in the list.
local function select(offers: { Offer }, ids: { string }?): Quote
	if ids == nil then
		return quote(offers)
	end
	local chosen: { Offer } = {}
	if type(ids) == "table" then
		for _, offer in offers do
			if table.find(ids, offer.id) then
				table.insert(chosen, offer)
			end
		end
	end
	return quote(chosen)
end

-- Crash damage -----------------------------------------------------------------------------------

function Workshop.repairQuote(car: Profile.Car, ids: { string }?): Quote
	local entry = entryOf(car)
	local offers: { Offer } = {}
	for _, job in Repair.estimate(car.damage) do
		table.insert(offers, {
			id = job.id,
			price = price(entry, job.costFactor, job.labourMinutes),
			minutes = job.labourMinutes,
			newParts = job.replace,
		})
	end
	return select(offers, ids)
end

function Workshop.repair(profile: Profile.Profile, carId: string, ids: { string }?, date: number): string?
	local car = profile.cars[carId]
	if not car then
		return "unknown_car"
	end
	local day = Profile.date(date)
	if not day then
		return "invalid_date"
	end
	date = day
	local offer = Workshop.repairQuote(car, ids)
	if #offer.offers == 0 then
		return "nothing_to_do"
	end
	local jobs: { string } = {}
	for _, item in offer.offers do
		table.insert(jobs, item.id)
	end
	local damage = DamageState.clone(car.damage)
	Repair.apply(damage, DamageProfile.fromSpec(entryOf(car).spec), jobs)
	local record = VehicleRecord.addService(car.record, date, "crash_repair", offer.total)
	local problem = Profile.debit(profile, offer.total, "crash_repair", date)
	if not problem then
		car.damage, car.record = damage, record
	end
	return problem
end

-- Wear -------------------------------------------------------------------------------------------

function Workshop.maintenanceQuote(car: Profile.Car, ids: { string }?): Quote
	local entry = entryOf(car)
	local offers: { Offer } = {}
	for _, part in VehicleRecord.WEAR_PARTS do
		local wear = car.record.wear[part]
		if wear >= Workshop.MIN_WEAR and not (part == "turbo" and entry.spec.engine.aspiration ~= "turbo") then
			-- Concave like crash repairs: servicing often is not cheaper than servicing once.
			local effort = math.min(1, wear / 0.6) ^ 0.7
			local cost = WEAR_COST[part]
			table.insert(offers, {
				id = part,
				price = price(entry, cost[1] * effort, cost[2] * effort),
				minutes = cost[2] * effort,
				newParts = wear >= 0.6,
			})
		end
	end
	return select(offers, ids)
end

function Workshop.maintain(profile: Profile.Profile, carId: string, ids: { string }?, date: number): string?
	local car = profile.cars[carId]
	if not car then
		return "unknown_car"
	end
	local day = Profile.date(date)
	if not day then
		return "invalid_date"
	end
	date = day
	local offer = Workshop.maintenanceQuote(car, ids)
	if #offer.offers == 0 then
		return "nothing_to_do"
	end
	local record = car.record
	for _, item in offer.offers do
		record = VehicleRecord.addRepair(record, date, item.id, item.price)
	end
	local problem = Profile.debit(profile, offer.total, "maintenance", date)
	if not problem then
		car.record = record
	end
	return problem
end

-- Tuning -----------------------------------------------------------------------------------------

-- Settings only stay while an installed part makes them adjustable.
local function usableSettings(parts: { string }, settings: { [string]: number }): { [string]: number }
	local kept: { [string]: number } = {}
	for _, id in parts do
		local part = Tuning.getPart(id)
		for _, key in if part then part.unlocks else {} do
			kept[key] = settings[key]
		end
	end
	return kept
end

local function tune(
	profile: Profile.Profile,
	carId: string,
	partId: string,
	action: "install" | "remove",
	date: number
): string?
	local car = profile.cars[carId]
	local part = if type(partId) == "string" then Tuning.getPart(partId) else nil
	if not car then
		return "unknown_car"
	elseif not part then
		return "unknown_part"
	end
	local day = Profile.date(date)
	if not day then
		return "invalid_date"
	end
	date = day
	if (table.find(car.record.setup.parts, partId) ~= nil) == (action == "install") then
		return if action == "install" then "already_installed" else "not_installed"
	end
	local amount = if action == "install" then part.price else math.floor(part.price * Workshop.PART_REFUND)
	local record = VehicleRecord.changePart(car.record, date, partId, action, amount)
	record = VehicleRecord.setSettings(record, usableSettings(record.setup.parts, record.setup.settings))
	local result = Tuning.apply(entryOf(car).spec, record.setup :: Tuning.Setup)
	if not result.ok then
		return result.errors[1].code
	end
	local problem = if action == "install"
		then Profile.debit(profile, amount, "tuning", date)
		else Profile.credit(profile, amount, "part_sale", date)
	if not problem then
		car.record = record
	end
	return problem
end

function Workshop.installPart(profile: Profile.Profile, carId: string, partId: string, date: number): string?
	return tune(profile, carId, partId, "install", date)
end

function Workshop.removePart(profile: Profile.Profile, carId: string, partId: string, date: number): string?
	return tune(profile, carId, partId, "remove", date)
end

-- Adjusting is free: the parts were paid for.
function Workshop.setSettings(profile: Profile.Profile, carId: string, settings: { [string]: number }): string?
	local car = profile.cars[carId]
	if not car then
		return "unknown_car"
	end
	if type(settings) ~= "table" then
		return "malformed"
	end
	local result = Tuning.apply(entryOf(car).spec, { parts = car.record.setup.parts, settings = settings })
	if not result.ok then
		return result.errors[1].code
	end
	car.record = VehicleRecord.setSettings(car.record, settings)
	return nil
end

--[[
	A new build may rename parts or change what fits together. A car whose set-up it cannot build any more would be
	unusable, so parts it no longer knows go back at the price paid; if the rest still does not work, the settings
	are reset and finally all parts are bought back. Called after every load.
]]
function Workshop.mend(profile: Profile.Profile, date: number)
	for _, car in profile.cars do
		local spec = entryOf(car).spec
		local function works(): boolean
			return Tuning.apply(spec, car.record.setup :: Tuning.Setup).ok
		end
		local function buyBack(partId: string)
			if not table.find(car.record.setup.parts, partId) then
				return
			end
			local known = Tuning.getPart(partId)
			local paid = if known then known.price else 0 -- when the purchase is not in the history
			for _, change in car.record.tuningHistory do
				if change.part == partId and change.action == "install" then
					paid = change.cost
				end
			end
			if Profile.credit(profile, math.floor(paid), "part_recall", date) == nil then
				-- Damaged data may list a part twice; it was paid for once.
				while table.find(car.record.setup.parts, partId) do
					car.record = VehicleRecord.changePart(car.record, date, partId, "remove", paid)
					paid = 0
				end
			end
		end
		if works() then
			continue
		end
		for _, id in table.clone(car.record.setup.parts) do
			if not Tuning.getPart(id) then
				buyBack(id)
			end
		end
		if not works() then
			car.record = VehicleRecord.setSettings(car.record, {})
		end
		if not works() then
			for _, id in table.clone(car.record.setup.parts) do
				buyBack(id)
			end
		end
	end
end

-- Dealer -----------------------------------------------------------------------------------------

-- What the dealer pays today: market value minus open repairs, never below scrap value.
function Workshop.salePrice(car: Profile.Car, date: number): number
	local entry = entryOf(car)
	local partsValue = 0
	for _, id in car.record.setup.parts do
		local part = Tuning.getPart(id)
		partsValue += if part then part.price else 0
	end
	-- Age counts from the purchase: the catalogue sells old models as new cars at list price.
	local year = car.record.year + math.max(0, date - car.record.purchase.date) // SECONDS_PER_YEAR
	local value = VehicleRecord.appraise(car.record, year, partsValue) * Workshop.DEALER_SHARE
	local scrap = entry.basePrice * Workshop.SCRAP_SHARE
	return math.floor(math.max(value - Workshop.repairQuote(car).total, scrap))
end

function Workshop.sell(profile: Profile.Profile, carId: string, date: number): string?
	local car = profile.cars[carId]
	if not car then
		return "unknown_car"
	end
	return Profile.sellCar(profile, carId, Workshop.salePrice(car, date), date)
end

return table.freeze(Workshop)
