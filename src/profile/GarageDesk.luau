--!strict
--[[
	The counter between a player and the profile: carries out one request from the client and describes what the
	client may see. Requests are untrusted; everything is checked here or in Profile and Workshop.
	Prices of cars and parts are not sent, the client reads them from the same catalogue.
]]
local Catalog = require("../vehicles/Catalog")
local DamageState = require("../damage/State")
local Profile = require("./Profile")
local Repair = require("../damage/Repair")
local Workshop = require("./Workshop")

export type CarView = {
	id: string,
	model: string, -- catalogue id
	parts: { string },
	odometer: number, -- km
	races: number,
	wins: number,
	condition: number, -- 0..1, weakest component
	repair: number, -- yen, 0 = nothing to repair
	maintain: number,
	sale: number,
}
export type View = {
	money: number,
	slots: number,
	active: string?,
	cars: { CarView }, -- in order of purchase
	temporary: boolean, -- nothing of this is stored
}
-- code: nil = done. changed: the car the player drives is different now and has to be built again.
export type Answer = { code: string?, changed: boolean }

local GarageDesk = {}

GarageDesk.START_MONEY = 100000 -- yen
GarageDesk.GARAGE_SLOTS = 6
GarageDesk.STARTER = "kobune_hiyori_1600"

function GarageDesk.newProfile(date: number): Profile.Profile
	return Profile.new(date, GarageDesk.START_MONEY, GarageDesk.GARAGE_SLOTS)
end

-- A profile without cars belongs to a new player, who gets the first car as a gift.
function GarageDesk.welcome(profile: Profile.Profile, serial: number, date: number): boolean
	if next(profile.cars) ~= nil then
		return false
	end
	local id, problem = Profile.buyCar(profile, GarageDesk.STARTER, serial, date, 0)
	assert(id, problem)
	return true
end

function GarageDesk.activeCar(profile: Profile.Profile): Profile.Car?
	local id = profile.activeCar
	return if id then profile.cars[id] else nil
end

local function done(code: string?, changed: boolean): Answer
	return { code = code, changed = code == nil and changed }
end

--[[
	subject: car id, or catalogue id for "buy". detail: part id for "install" and "remove".
	serial: for a new car, from the server.
]]
function GarageDesk.request(
	profile: Profile.Profile,
	action: unknown,
	subject: unknown,
	detail: unknown,
	serial: number,
	date: number
): Answer
	if type(action) ~= "string" or type(subject) ~= "string" then
		return done("malformed", false)
	end
	local id = subject :: string
	if action == "buy" then
		local bought, problem = Profile.buyCar(profile, id, serial, date)
		return done(if bought then nil else problem, false)
	end
	local car = profile.cars[id]
	if not car then
		return done("unknown_car", false)
	end
	local isActive = profile.activeCar == id
	if action == "select" then
		return done(Profile.selectCar(profile, id), not isActive)
	elseif action == "sell" then
		return done(Workshop.sell(profile, id, date), isActive)
	elseif action == "repair" then
		return done(Workshop.repair(profile, id, nil, date), isActive)
	elseif action == "maintain" then
		return done(Workshop.maintain(profile, id, nil, date), false)
	elseif action == "emergency" then
		local damage = DamageState.clone(car.damage)
		if not Repair.emergency(damage) then
			return done("nothing_to_do", false)
		elseif profile.money >= Workshop.repairQuote(car).total then
			return done("can_pay", false) -- else it would be the free first half of every repair
		end
		car.damage = damage
		return done(nil, isActive)
	elseif action == "install" or action == "remove" then
		if type(detail) ~= "string" then
			return done("unknown_part", false)
		end
		local change = if action == "install" then Workshop.installPart else Workshop.removePart
		return done(change(profile, id, detail :: string, date), isActive)
	end
	return done("malformed", false)
end

function GarageDesk.view(profile: Profile.Profile, date: number, temporary: boolean): View
	local cars: { CarView } = {}
	for id, car in profile.cars do
		assert(Catalog.get(car.record.catalogId), "car is not in the catalogue")
		local condition = 1
		for _, health in car.damage.health do
			condition = math.min(condition, health)
		end
		for _, wheel in car.damage.wheels do
			condition = math.min(condition, wheel.attached)
		end
		table.insert(cars, {
			id = id,
			model = car.record.catalogId,
			parts = table.clone(car.record.setup.parts),
			odometer = math.floor(car.record.odometer),
			races = car.record.races,
			wins = car.record.wins,
			condition = condition,
			repair = Workshop.repairQuote(car).total,
			maintain = Workshop.maintenanceQuote(car).total,
			sale = Workshop.salePrice(car, date),
		})
	end
	table.sort(cars, function(a, b)
		return (tonumber(string.sub(a.id, 4)) :: number) < (tonumber(string.sub(b.id, 4)) :: number)
	end)
	return {
		money = profile.money,
		slots = profile.garageSlots,
		active = profile.activeCar,
		cars = cars,
		temporary = temporary,
	}
end

return table.freeze(GarageDesk)
