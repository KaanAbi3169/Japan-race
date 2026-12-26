--!strict
--[[
	The individual car: identity, life story, wear, set-up and value. A record is a plain
	JSON-compatible table; every function returns a new record and leaves its input untouched.
	The server owns records (economy, ownership) and supplies ids, serial numbers and time.
	Wear lives here; crash damage lives in src/damage and is stored next to the record.
]]
local Catalog = require("./Catalog")
local Manufacturers = require("./Manufacturers")
local SaveSchema = require("../core/SaveSchema")

export type Accident = { date: number, odometer: number, severity: number, cause: string }
export type Service = { date: number, odometer: number, kind: string, cost: number }
export type Repair = { date: number, odometer: number, component: string, cost: number }
export type TuningChange = { date: number, odometer: number, part: string, action: "install" | "remove", cost: number }
export type OwnerPeriod = { from: number, to: number, odometer: number } -- no player identity on purpose
export type LapRecord = { time: number, date: number }

export type Record = {
	id: string,
	vin: string,
	catalogId: string,
	makerId: string,
	model: string,
	year: number,
	odometer: number, -- km
	engineHours: number,
	purchase: { date: number, price: number }, -- unix seconds, yen
	previousOwnerCount: number,
	previousOwners: { OwnerPeriod },
	accidents: { Accident },
	services: { Service },
	repairs: { Repair },
	tuningHistory: { TuningChange },
	totals: { accidents: number, services: number, repairs: number, tuning: number }, -- lifetime, unbounded
	setup: { parts: { string }, settings: { [string]: number } }, -- input of Tuning.apply
	wear: { [string]: number }, -- 0 new .. 1 worn out, keys = WEAR_PARTS
	soundness: number, -- 1 = never crashed; every accident lowers it for good
	marketValue: number, -- yen
	races: number,
	wins: number,
	records: { [string]: LapRecord }, -- best lap in s per track id
}

local VehicleRecord = {}

VehicleRecord.MAX_HISTORY = 40 -- newest entries kept per list
VehicleRecord.MAX_RECORDS = 64
VehicleRecord.MAX_PARTS = 48
VehicleRecord.WEAR_PARTS = table.freeze({
	"engine",
	"turbo",
	"radiator",
	"gearbox",
	"clutch",
	"differential",
	"steering",
	"electronics",
	"battery",
	"brakeFront",
	"brakeRear",
	"damperFront",
	"damperRear",
	"tireFrontLeft",
	"tireFrontRight",
	"tireRearLeft",
	"tireRearRight",
})

-- VIN ------------------------------------------------------------------------------------------

-- Transliteration and weights of the common 17-character VIN check digit (position 9).
local VALUES: { [string]: number } = {}
for i = 0, 9 do
	VALUES[tostring(i)] = i
end
for letters, first in { ABCDEFGH = 1, JKLMN = 1, P = 7, R = 9, STUVWXYZ = 2 } :: { [string]: number } do
	for i = 1, #letters do
		VALUES[string.sub(letters, i, i)] = first + i - 1
	end
end
local WEIGHTS = { 8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2 }
local YEAR_CODES = "ABCDEFGHJKLMNPRSTVWXY123456789" -- 30-year cycle, 1980 = A
local PLANT_CODES = "ABCDEFGHJKLMNPRSTUVWXYZ"
VehicleRecord.MAX_SERIAL = #PLANT_CODES * 1000000 - 1

function VehicleRecord.checkDigit(vin: string): string?
	if #vin ~= 17 then
		return nil
	end
	local sum = 0
	for i = 1, 17 do
		local value = VALUES[string.sub(vin, i, i)]
		if not value and i ~= 9 then
			return nil
		end
		sum += (value or 0) * WEIGHTS[i]
	end
	local remainder = sum % 11
	return if remainder == 10 then "X" else tostring(remainder)
end

local function vinPrefix(entry: Catalog.Entry): string
	local maker = Manufacturers.get(entry.makerId)
	assert(maker, "every catalogue entry has a known maker")
	return maker.vinCode .. entry.modelCode
end

--[[
	0 | maker (2) | model code (5) | check | year | plant | serial (6).
	The leading 0 is not assigned to any country, so a game VIN cannot equal a real one.
]]
function VehicleRecord.makeVin(entry: Catalog.Entry, serial: number): string
	if not (serial >= 0 and serial <= VehicleRecord.MAX_SERIAL and serial % 1 == 0) then
		error(`VIN serial out of range: {serial}`, 2)
	end
	local yearIndex = (entry.year - 1980) % 30 + 1
	local plantIndex = serial // 1000000 + 1
	local head = "0" .. vinPrefix(entry)
	local tail = string.sub(YEAR_CODES, yearIndex, yearIndex)
		.. string.sub(PLANT_CODES, plantIndex, plantIndex)
		.. string.format("%06d", serial % 1000000)
	local digit = VehicleRecord.checkDigit(head .. "0" .. tail)
	assert(digit, "catalog codes contain characters that are not allowed in a VIN")
	return head .. digit .. tail
end

--[[
	Detects every single wrong character except letters/digits sharing a value (e.g. A, J and 1),
	which is a property of the public scheme.
]]
function VehicleRecord.vinIsValid(vin: any): boolean
	return type(vin) == "string" and #vin == 17 and VehicleRecord.checkDigit(vin) == string.sub(vin, 9, 9)
end

-- Validation -------------------------------------------------------------------------------------

local function isNumber(value: any, lo: number, hi: number): boolean
	return type(value) == "number" and value >= lo and value <= hi
end

local function isCount(value: any): boolean
	return isNumber(value, 0, 1e9) and value % 1 == 0
end

local function isText(value: any): boolean
	return type(value) == "string" and #value > 0 and #value <= 64
end

local MAX_ODOMETER = 1e7
local MAX_MONEY = 1e13
local MAX_DATE = 1e11

local function knownKeys(names: { string }): { [string]: boolean }
	local set: { [string]: boolean } = {}
	for _, name in names do
		set[name] = true
	end
	return set
end
local WEAR_SET = knownKeys(VehicleRecord.WEAR_PARTS)
-- A new field needs a new schema version; an unknown one would be carried along unchecked.
local FIELDS = knownKeys({
	"id",
	"vin",
	"catalogId",
	"makerId",
	"model",
	"year",
	"odometer",
	"engineHours",
	"purchase",
	"previousOwnerCount",
	"previousOwners",
	"accidents",
	"services",
	"repairs",
	"tuningHistory",
	"totals",
	"setup",
	"wear",
	"soundness",
	"marketValue",
	"races",
	"wins",
	"records",
})

local function isList(value: any, maxLength: number): boolean
	if type(value) ~= "table" or #value > maxLength then
		return false
	end
	local count = 0
	for _ in value do
		count += 1
	end
	return count == #value
end

local ENTRY_CHECKS: { [string]: { [string]: (any) -> boolean } } = {
	accidents = {
		severity = function(v)
			return isNumber(v, 0, 1)
		end,
		cause = isText,
	},
	services = { kind = isText },
	repairs = { component = isText },
	tuningHistory = {
		part = isText,
		action = function(v)
			return v == "install" or v == "remove"
		end,
	},
}

-- First problem of untrusted data, or nil.
function VehicleRecord.validate(data: any): string?
	if type(data) ~= "table" then
		return "record must be a table"
	end
	for _, key in { "id", "catalogId", "makerId", "model" } do
		if not isText(data[key]) then
			return `{key} must be a non-empty string`
		end
	end
	for key in data do
		if not FIELDS[key] then
			return `unknown field "{string.sub(tostring(key), 1, 64)}"`
		end
	end
	if not VehicleRecord.vinIsValid(data.vin) then
		return "vin has a wrong format or check digit"
	end
	-- Catalogue ids, maker codes and model codes are permanent: cars of players refer to them.
	local entry = Catalog.get(data.catalogId)
	if not entry then
		return `unknown vehicle "{data.catalogId}"`
	elseif data.makerId ~= entry.makerId or string.sub(data.vin, 2, 8) ~= vinPrefix(entry) then
		return "maker or vin belongs to another model"
	end
	if not (isCount(data.year) and data.year >= 1900 and data.year <= 2100) then
		return "year out of range"
	end
	if not isNumber(data.odometer, 0, MAX_ODOMETER) then
		return "odometer out of range"
	elseif not isNumber(data.engineHours, 0, 1e6) then
		return "engineHours out of range"
	elseif not isNumber(data.soundness, 0, 1) then
		return "soundness out of range"
	elseif not isNumber(data.marketValue, 0, MAX_MONEY) then
		return "marketValue out of range"
	end
	local purchase = data.purchase
	if
		type(purchase) ~= "table"
		or not isNumber(purchase.date, 0, MAX_DATE)
		or not isNumber(purchase.price, 0, MAX_MONEY)
	then
		return "purchase needs date and price"
	end
	for _, key in { "races", "wins", "previousOwnerCount" } do
		if not isCount(data[key]) then
			return `{key} must be a non-negative integer`
		end
	end
	if data.wins > data.races then
		return "more wins than races"
	end
	if type(data.totals) ~= "table" then
		return "totals missing"
	end
	for _, key in { "accidents", "services", "repairs", "tuning" } do
		if not isCount(data.totals[key]) then
			return `totals.{key} must be a non-negative integer`
		end
	end

	for name, fields in ENTRY_CHECKS do
		local list = data[name]
		if not isList(list, VehicleRecord.MAX_HISTORY) then
			return `{name} must be a list of at most {VehicleRecord.MAX_HISTORY} entries`
		end
		if data.totals[if name == "tuningHistory" then "tuning" else name] < #list then
			return `{name}: lifetime total is smaller than the list`
		end
		for i, item in list do
			if
				type(item) ~= "table"
				or not isNumber(item.date, 0, MAX_DATE)
				or not isNumber(item.odometer, 0, MAX_ODOMETER)
				or (name ~= "accidents" and not isNumber(item.cost, 0, MAX_MONEY))
			then
				return `{name}[{i}] is malformed`
			end
			for field, check in fields do
				if not check(item[field]) then
					return `{name}[{i}].{field} is invalid`
				end
			end
		end
	end
	if not isList(data.previousOwners, VehicleRecord.MAX_HISTORY) then
		return "previousOwners must be a bounded list"
	elseif data.previousOwnerCount < #data.previousOwners then
		return "fewer previous owners than listed"
	end
	for i, owner in data.previousOwners do
		if
			type(owner) ~= "table"
			or not isNumber(owner.from, 0, MAX_DATE)
			or not isNumber(owner.to, 0, MAX_DATE)
			or owner.to < owner.from
			or not isNumber(owner.odometer, 0, MAX_ODOMETER)
		then
			return `previousOwners[{i}] is malformed`
		end
	end

	if type(data.wear) ~= "table" then
		return "wear missing"
	end
	for key in data.wear do
		if not WEAR_SET[key] then
			return `unknown wear part "{tostring(key)}"`
		end
	end
	for _, key in VehicleRecord.WEAR_PARTS do
		if not isNumber(data.wear[key], 0, 1) then
			return `wear.{key} must be within 0..1`
		end
	end

	local setup = data.setup
	if type(setup) ~= "table" or type(setup.parts) ~= "table" or type(setup.settings) ~= "table" then
		return "setup needs parts and settings"
	end
	if not isList(setup.parts, VehicleRecord.MAX_PARTS) then
		return "setup.parts must be a bounded list"
	end
	for _, part in setup.parts do
		if not isText(part) then
			return "setup.parts must hold part ids"
		end
	end
	local settingCount = 0
	for key, value in setup.settings do
		settingCount += 1
		if not isText(key) or not isNumber(value, -1e6, 1e6) or settingCount > 64 then
			return "setup.settings must be a small map of numbers"
		end
	end

	if type(data.records) ~= "table" then
		return "records missing"
	end
	local recordCount = 0
	for track, lap in data.records do
		recordCount += 1
		if
			not isText(track)
			or type(lap) ~= "table"
			or not isNumber(lap.time, 0.001, 1e6)
			or not isNumber(lap.date, 0, MAX_DATE)
			or recordCount > VehicleRecord.MAX_RECORDS
		then
			return "records must be a bounded map of { time, date }"
		end
	end
	return nil
end

-- Version history of the stored form { version, data }. Append { migrate, validate } for v2.
VehicleRecord.schema = SaveSchema.new({ { validate = VehicleRecord.validate } })

function VehicleRecord.load(stored: any): (Record?, string?)
	local result = VehicleRecord.schema:load(stored)
	if result.ok then
		return result.data :: any, nil
	end
	return nil, `{result.code}: {result.message}`
end

function VehicleRecord.pack(record: Record): (SaveSchema.Envelope?, string?)
	return VehicleRecord.schema:pack(record :: any)
end

-- Creation and updates ---------------------------------------------------------------------------

local function copy(record: Record): Record
	local result, problem = SaveSchema.copy(record)
	if problem then
		error(`corrupt vehicle record: {problem}`, 3)
	end
	return result
end

-- Every update ends here, so an update can never produce a record that will not load again.
local function finish(record: Record): Record
	local problem = VehicleRecord.validate(record)
	if problem then
		error(`invalid vehicle record update: {problem}`, 3)
	end
	return record
end

local function push(list: { any }, item: any)
	table.insert(list, item)
	if #list > VehicleRecord.MAX_HISTORY then
		table.remove(list, 1)
	end
end

-- The price paid for a part that is still in the car stays known, however often the others are changed.
local function pushTuning(record: Record, item: any)
	local list = record.tuningHistory
	table.insert(list, item)
	if #list <= VehicleRecord.MAX_HISTORY then
		return
	end
	local needed: { [string]: number } = {}
	for i, change in list do
		if change.action == "install" and table.find(record.setup.parts, change.part) then
			needed[change.part] = i
		end
	end
	for i, change in list do
		if needed[change.part] ~= i then
			table.remove(list, i)
			return
		end
	end
	table.remove(list, 1)
end

export type NewRecord = {
	id: string, -- unique, from the server
	serial: number, -- unique per model
	date: number, -- unix seconds
	price: number?, -- defaults to the catalog price
}

function VehicleRecord.create(catalogId: string, info: NewRecord): Record
	local entry = Catalog.get(catalogId)
	if not entry then
		error(`unknown vehicle "{catalogId}"`, 2)
	end
	local wear: { [string]: number } = {}
	for _, part in VehicleRecord.WEAR_PARTS do
		wear[part] = entry.initialWear
	end
	local price = info.price or entry.basePrice
	return finish({
		id = info.id,
		vin = VehicleRecord.makeVin(entry, info.serial),
		catalogId = entry.id,
		makerId = entry.makerId,
		model = entry.displayName,
		year = entry.year,
		odometer = entry.initialOdometer,
		-- Used cars averaged 45 km/h over their life.
		engineHours = math.round(entry.initialOdometer / 45),
		purchase = { date = info.date, price = price },
		previousOwnerCount = if entry.soldUsed then 1 else 0,
		previousOwners = {},
		accidents = {},
		services = {},
		repairs = {},
		tuningHistory = {},
		totals = { accidents = 0, services = 0, repairs = 0, tuning = 0 },
		setup = { parts = {}, settings = {} },
		wear = wear,
		soundness = 1,
		marketValue = price,
		races = 0,
		wins = 0,
		records = {},
	})
end

-- wear: increments per part for this drive, e.g. from tire energy or clutch heat.
function VehicleRecord.addUse(
	record: Record,
	distanceKm: number,
	engineSeconds: number,
	wear: { [string]: number }?
): Record
	assert(distanceKm >= 0 and engineSeconds >= 0, "a car cannot un-drive")
	local r = copy(record)
	r.odometer += distanceKm
	r.engineHours += engineSeconds / 3600
	for part, amount in wear or {} :: { [string]: number } do
		assert(WEAR_SET[part] and amount >= 0, `invalid wear entry "{part}"`)
		r.wear[part] = math.min(1, r.wear[part] + amount)
	end
	return finish(r)
end

function VehicleRecord.addAccident(record: Record, date: number, severity: number, cause: string): Record
	local r = copy(record)
	push(r.accidents, { date = date, odometer = r.odometer, severity = severity, cause = cause })
	r.totals.accidents += 1
	r.soundness *= 1 - 0.25 * severity
	return finish(r)
end

function VehicleRecord.addService(record: Record, date: number, kind: string, cost: number): Record
	local r = copy(record)
	push(r.services, { date = date, odometer = r.odometer, kind = kind, cost = cost })
	r.totals.services += 1
	return finish(r)
end

-- Restores one wear part to `wearAfter` (0 = new part, higher for used or refurbished parts).
function VehicleRecord.addRepair(record: Record, date: number, part: string, cost: number, wearAfter: number?): Record
	assert(WEAR_SET[part], `unknown wear part "{part}"`)
	local r = copy(record)
	r.wear[part] = math.min(r.wear[part], wearAfter or 0)
	push(r.repairs, { date = date, odometer = r.odometer, component = part, cost = cost })
	r.totals.repairs += 1
	return finish(r)
end

-- Bookkeeping only: run Tuning.apply on the new part list first, it decides what is allowed.
function VehicleRecord.changePart(
	record: Record,
	date: number,
	part: string,
	action: "install" | "remove",
	cost: number
): Record
	local r = copy(record)
	local index = table.find(r.setup.parts, part)
	if action == "install" then
		assert(not index, `part "{part}" is already installed`)
		table.insert(r.setup.parts, part)
	else
		assert(index, `part "{part}" is not installed`)
		table.remove(r.setup.parts, index)
	end
	pushTuning(r, { date = date, odometer = r.odometer, part = part, action = action, cost = cost })
	r.totals.tuning += 1
	return finish(r)
end

function VehicleRecord.setSettings(record: Record, settings: { [string]: number }): Record
	local r = copy(record)
	r.setup.settings = table.clone(settings)
	return finish(r)
end

-- Keeps the best lap. When the map is full the oldest record makes room.
function VehicleRecord.addRace(
	record: Record,
	date: number,
	won: boolean,
	lap: { track: string, time: number }?
): Record
	local r = copy(record)
	r.races += 1
	r.wins += if won then 1 else 0
	if lap then
		local best = r.records[lap.track]
		if not best or lap.time < best.time then
			r.records[lap.track] = { time = lap.time, date = date }
		end
		local count, oldest = 0, nil :: string?
		for track, entry in r.records do
			count += 1
			if track ~= lap.track and (not oldest or entry.date < r.records[oldest].date) then
				oldest = track
			end
		end
		if count > VehicleRecord.MAX_RECORDS and oldest then
			r.records[oldest] = nil
		end
	end
	return finish(r)
end

function VehicleRecord.sell(record: Record, date: number, price: number): Record
	local r = copy(record)
	push(r.previousOwners, { from = r.purchase.date, to = math.max(date, r.purchase.date), odometer = r.odometer })
	r.previousOwnerCount += 1
	r.purchase = { date = date, price = price }
	return finish(r)
end

--[[
	Market value in yen. For new cars basePrice is the list price: 12 %/year depreciation down to
	25 %. Used-only cars are quoted at their current price, so only later changes count.
	partsValue: list price of the installed parts, of which 40 % survives.
]]
function VehicleRecord.appraise(record: Record, currentYear: number, partsValue: number?): number
	local entry = Catalog.get(record.catalogId)
	if not entry then
		error(`unknown vehicle "{record.catalogId}"`, 2)
	end
	local age = math.max(0, currentYear - record.year)
	local ageFactor = if entry.soldUsed then 1 else math.max(0.25, 0.88 ^ age)
	local distanceFactor = 0.35 + 0.65 * math.exp(-math.max(0, record.odometer - entry.initialOdometer) / 180000)
	local wearSum = 0
	for _, part in VehicleRecord.WEAR_PARTS do
		wearSum += record.wear[part] - entry.initialWear
	end
	local wearFactor = math.clamp(1 - 0.6 * wearSum / #VehicleRecord.WEAR_PARTS, 0.3, 1.4)
	local ownerFactor = math.max(0.85, 1 - 0.02 * math.max(0, record.previousOwnerCount - 1))
	local fame = 1 + 0.25 * (1 - math.exp(-record.wins / 40))
	local value = entry.basePrice
		* ageFactor
		* distanceFactor
		* wearFactor
		* math.max(record.soundness, 0.4)
		* ownerFactor
		* fame
	return math.round((value + 0.4 * (partsValue or 0)) / 1000) * 1000
end

function VehicleRecord.revalue(record: Record, currentYear: number, partsValue: number?): Record
	local r = copy(record)
	r.marketValue = VehicleRecord.appraise(r, currentYear, partsValue)
	return finish(r)
end

return table.freeze(VehicleRecord)
