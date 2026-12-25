--!strict
--[[
	Everything a player owns. Only the server changes a profile. A change either happens completely or returns a
	problem and leaves the profile untouched. Money only moves through `credit` and `debit`, and
	money = startMoney + earned - spent is checked on every load and save.
	Stored cars keep their own version number, so vehicle records migrate independently of the profile.
]]
local Catalog = require("../vehicles/Catalog")
local Codec = require("../damage/Codec")
local DamageState = require("../damage/State")
local DamageTypes = require("../damage/Types")
local SaveSchema = require("../core/SaveSchema")
local VehicleRecord = require("../vehicles/VehicleRecord")

export type Car = { record: VehicleRecord.Record, damage: DamageTypes.DamageState }
export type LedgerEntry = { date: number, amount: number, reason: string }
export type Setting = boolean | number | string
export type Profile = {
	createdAt: number, -- unix seconds
	startMoney: number,
	money: number, -- yen, whole numbers
	earned: number,
	spent: number,
	ledger: { LedgerEntry }, -- newest MAX_LEDGER entries
	garageSlots: number,
	nextCarNumber: number, -- car ids are never reused
	activeCar: string?,
	cars: { [string]: Car },
	receipts: { string }, -- newest processed purchase ids, so a repeated receipt is granted once
	settings: { [string]: Setting },
	progress: { [string]: Setting },
}

local Profile = {}

Profile.MAX_LEDGER = 50
Profile.MAX_RECEIPTS = 200
Profile.MAX_RECEIPT_LENGTH = 128
Profile.MAX_MONEY = 1e12
Profile.MAX_GARAGE = 60
local MAX_SETTINGS = 128

local function isWhole(value: any, low: number, high: number): boolean
	return type(value) == "number" and value >= low and value <= high and value % 1 == 0
end

local function isText(value: any, maxLength: number?): boolean
	return type(value) == "string" and #value > 0 and #value <= (maxLength or 64) and utf8.len(value) ~= nil
end

local MAX_DATE = 1e11

-- Whole seconds as stored, nil if this is no usable date. Server clocks may return fractions.
function Profile.date(value: number): number?
	local whole = if type(value) == "number" then math.floor(value) else nil
	return if isWhole(whole, 0, MAX_DATE) then whole else nil
end

local function countKeys(map: { [any]: any }): number
	local count = 0
	for _ in map do
		count += 1
	end
	return count
end

local function flatMapProblem(map: any, name: string): string?
	if type(map) ~= "table" then
		return `{name} must be a table`
	end
	if countKeys(map) > MAX_SETTINGS then
		return `{name} has too many entries`
	end
	for key, value in map do
		local kind = type(value)
		if not isText(key) then
			return `{name} has an invalid key`
		elseif not (kind == "boolean" or kind == "number" or (kind == "string" and #value <= 200)) then
			return `{name}.{key} is invalid`
		end
	end
	return nil
end

-- Everything except the contents of the cars, which have their own validators.
local function validateStored(data: any): string?
	for _, key in { "startMoney", "money", "earned", "spent" } do
		if not isWhole(data[key], 0, Profile.MAX_MONEY) then
			return `{key} must be a whole amount`
		end
	end
	if data.money ~= data.startMoney + data.earned - data.spent then
		return "money does not match the totals"
	elseif not isWhole(data.createdAt, 0, 1e11) then
		return "createdAt is invalid"
	elseif not isWhole(data.garageSlots, 1, Profile.MAX_GARAGE) then
		return "garageSlots out of range"
	elseif not isWhole(data.nextCarNumber, 1, 1e9) then
		return "nextCarNumber out of range"
	end
	if type(data.ledger) ~= "table" or #data.ledger > Profile.MAX_LEDGER then
		return "ledger must be a bounded list"
	end
	for i, entry in data.ledger do
		if
			type(entry) ~= "table"
			or not isWhole(entry.date, 0, MAX_DATE)
			or not isWhole(entry.amount, -Profile.MAX_MONEY, Profile.MAX_MONEY)
			or not isText(entry.reason)
		then
			return `ledger[{i}] is malformed`
		end
	end
	if type(data.receipts) ~= "table" or #data.receipts > Profile.MAX_RECEIPTS then
		return "receipts must be a bounded list"
	end
	for i, id in data.receipts do
		if not isText(id, Profile.MAX_RECEIPT_LENGTH) then
			return `receipts[{i}] is malformed`
		end
	end
	if type(data.cars) ~= "table" or countKeys(data.cars) > data.garageSlots then
		return "cars must fit into the garage"
	end
	for id, car in data.cars do
		local number = if type(id) == "string" then tonumber(string.match(id, "^car(%d+)$")) else nil
		if not number or number >= data.nextCarNumber then
			return `car id "{tostring(id)}" is invalid`
		elseif type(car) ~= "table" or type(car.record) ~= "table" or type(car.damage) ~= "string" then
			return `cars.{id} is malformed`
		end
	end
	if data.activeCar ~= nil and not data.cars[data.activeCar] then
		return "activeCar is not in the garage"
	end
	return flatMapProblem(data.settings, "settings") or flatMapProblem(data.progress, "progress")
end

-- Append { migrate, validate } for version 2. Unknown fields of the same version are kept.
Profile.schema = SaveSchema.new({ { validate = validateStored } })

local function toHex(data: buffer): string
	return (
		string.gsub(buffer.tostring(data), ".", function(char)
			return string.format("%02x", string.byte(char))
		end)
	)
end

local function fromHex(text: string): buffer?
	if #text % 2 ~= 0 or string.find(text, "%X") then
		return nil
	end
	return buffer.fromstring((string.gsub(text, "%x%x", function(pair)
		return string.char(tonumber(pair, 16) :: number)
	end)))
end

function Profile.new(date: number, startMoney: number, garageSlots: number): Profile
	return {
		createdAt = date,
		startMoney = startMoney,
		money = startMoney,
		earned = 0,
		spent = 0,
		ledger = {},
		garageSlots = garageSlots,
		nextCarNumber = 1,
		activeCar = nil,
		cars = {},
		receipts = {},
		settings = {},
		progress = {},
	}
end

-- Stored form, or nil and the problem. The result shares nothing with the profile.
function Profile.pack(profile: Profile): (SaveSchema.Envelope?, string?)
	local flat = table.clone(profile) :: any
	flat.cars = {}
	for id, car in profile.cars do
		local record, problem = VehicleRecord.pack(car.record)
		if not record then
			return nil, `cars.{id}: {problem}`
		end
		local stored = table.clone(car) :: any -- keeps fields this build does not know
		stored.record, stored.damage = record, toHex(Codec.encode(car.damage))
		flat.cars[id] = stored
	end
	return Profile.schema:pack(flat)
end

--[[
	A single unreadable car fails the whole load on purpose: dropping it would delete the player's property with
	the next save.
]]
function Profile.unpack(stored: any): (Profile?, string?)
	local result = Profile.schema:load(stored)
	if not result.ok then
		return nil, `{result.code}: {result.message}`
	end
	local data = result.data :: any
	for id, car in data.cars do
		local record, recordProblem = VehicleRecord.load(car.record)
		if not record then
			return nil, `cars.{id}: {recordProblem}`
		end
		local bytes = fromHex(car.damage)
		local damage, damageProblem = Codec.decode(bytes)
		if not damage then
			return nil, `cars.{id}.damage: {damageProblem}`
		end
		car.record, car.damage = record, damage
	end
	return data, nil
end

-- Money ------------------------------------------------------------------------------------------

local function book(profile: Profile, amount: number, reason: string, date: number)
	table.insert(profile.ledger, { date = Profile.date(date) :: number, amount = amount, reason = reason })
	if #profile.ledger > Profile.MAX_LEDGER then
		table.remove(profile.ledger, 1)
	end
end

-- Checked before every change: an entry the save format refuses would block all later saves.
local function entryProblem(reason: string, date: number): string?
	if not Profile.date(date) then
		return "invalid_date"
	end
	return if isText(reason) then nil else "invalid_reason"
end

local function creditProblem(profile: Profile, amount: number): string?
	if not isWhole(amount, 0, Profile.MAX_MONEY) then
		return "invalid_amount"
	elseif math.max(profile.money, profile.earned) + amount > Profile.MAX_MONEY then
		return "limit"
	end
	return nil
end

local function debitProblem(profile: Profile, amount: number): string?
	if not isWhole(amount, 0, Profile.MAX_MONEY) then
		return "invalid_amount"
	elseif amount > profile.money then
		return "not_enough_money"
	elseif profile.spent + amount > Profile.MAX_MONEY then
		return "limit"
	end
	return nil
end

function Profile.credit(profile: Profile, amount: number, reason: string, date: number): string?
	local problem = creditProblem(profile, amount) or entryProblem(reason, date)
	if not problem then
		profile.money += amount
		profile.earned += amount
		book(profile, amount, reason, date)
	end
	return problem
end

function Profile.debit(profile: Profile, amount: number, reason: string, date: number): string?
	local problem = debitProblem(profile, amount) or entryProblem(reason, date)
	if not problem then
		profile.money -= amount
		profile.spent += amount
		book(profile, -amount, reason, date)
	end
	return problem
end

-- True exactly once per purchase id. Grant the product in the same step and confirm only after a successful save.
function Profile.claimReceipt(profile: Profile, purchaseId: string): boolean
	-- An error leaves the purchase unconfirmed, so it is offered again; `false` would confirm it without goods.
	assert(isText(purchaseId, Profile.MAX_RECEIPT_LENGTH), "malformed purchase id")
	if table.find(profile.receipts, purchaseId) then
		return false
	end
	table.insert(profile.receipts, purchaseId)
	if #profile.receipts > Profile.MAX_RECEIPTS then
		table.remove(profile.receipts, 1)
	end
	return true
end

-- Settings may come from the client; an invalid value here would make every later save fail.
function Profile.setSetting(profile: Profile, key: string, value: Setting): string?
	if type(key) ~= "string" then
		return "settings need text keys"
	end
	local candidate = table.clone(profile.settings)
	candidate[key] = value
	local problem = flatMapProblem(candidate, "settings")
	if not problem then
		problem = select(2, SaveSchema.copy(candidate))
	end
	if not problem then
		profile.settings = candidate
	end
	return problem
end

-- Garage -----------------------------------------------------------------------------------------

--[[
	Buys a catalogue car. price defaults to the list price; 0 for a gift. serial is unique per model.
	Returns the car id, or nil and "unknown_car" | "garage_full" | "not_enough_money" | ...
]]
function Profile.buyCar(
	profile: Profile,
	catalogId: string,
	serial: number,
	date: number,
	price: number?
): (string?, string?)
	local entry = Catalog.get(catalogId)
	if not entry then
		return nil, "unknown_car"
	elseif countKeys(profile.cars) >= profile.garageSlots then
		return nil, "garage_full"
	end
	local cost = price or entry.basePrice
	local day = Profile.date(date)
	local problem = if day then debitProblem(profile, cost) else "invalid_date"
	if problem then
		return nil, problem
	end
	local id = `car{profile.nextCarNumber}`
	-- Everything that can fail happens before the first change.
	local record = VehicleRecord.create(catalogId, { id = id, serial = serial, date = day :: number, price = cost })
	profile.nextCarNumber += 1
	profile.cars[id] = { record = record, damage = DamageState.new() }
	if cost > 0 then
		Profile.debit(profile, cost, "car_purchase", date)
	end
	profile.activeCar = profile.activeCar or id
	return id, nil
end

function Profile.sellCar(profile: Profile, id: string, price: number, date: number): string?
	if not profile.cars[id] then
		return "unknown_car"
	elseif countKeys(profile.cars) <= 1 then
		return "last_car" -- a player without a car cannot earn money
	end
	local problem = Profile.credit(profile, price, "car_sale", date)
	if problem then
		return problem
	end
	profile.cars[id] = nil
	if profile.activeCar == id then
		profile.activeCar = nil
		local best = math.huge
		for other in profile.cars do
			best = math.min(best, tonumber(string.sub(other, 4)) :: number)
		end
		profile.activeCar = `car{best}`
	end
	return nil
end

function Profile.selectCar(profile: Profile, id: string): string?
	if not profile.cars[id] then
		return "unknown_car"
	end
	profile.activeCar = id
	return nil
end

return table.freeze(Profile)
