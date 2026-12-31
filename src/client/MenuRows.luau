--!strict
--[[
	Contents of the menu as data: what each tab lists and what its buttons ask the server for. Prices, parts and
	figures come from the same catalogue the server uses; the server decides again on every request.
]]
local Catalog = require("@game/ReplicatedStorage/Redline/vehicles/Catalog")
local Events = require("@game/ReplicatedStorage/Redline/race/Events")
local GarageDesk = require("@game/ReplicatedStorage/Redline/profile/GarageDesk")
local Performance = require("@game/ReplicatedStorage/Redline/vehicles/Performance")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RouteGuide = require("./RouteGuide")
local SpecAnalysis = require("@game/ReplicatedStorage/Redline/vehicles/SpecAnalysis")
local Tuning = require("@game/ReplicatedStorage/Redline/vehicles/Tuning")
local Workshop = require("@game/ReplicatedStorage/Redline/profile/Workshop")

export type Button = {
	text: string,
	enabled: boolean,
	confirm: boolean, -- asks a second time: the step costs a lot or cannot be undone
	remote: "garage" | "race" | "route", -- "route" stays on this device
	arguments: { string },
}
export type Row = { title: string, note: string, value: string, marked: boolean, buttons: { Button } }
export type Tab = "races" | "map" | "cars" | "dealer" | "parts" | "workshop"
export type State = {
	update: Protocol.GarageUpdate?,
	events: { Events.Event },
	places: { RouteGuide.Place }?, -- worlds with streets
	route: string?, -- place he is led to
	racingIn: string?, -- event the player waits for or drives in
}
type Text = (key: string) -> string

local MenuRows = {}

MenuRows.TABS = { "races", "map", "cars", "dealer", "parts", "workshop" } :: { Tab }

function MenuRows.yen(amount: number): string
	local digits = string.format("%d", math.abs(amount))
	local grouped = string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")
	return `{if amount < 0 then "-" else ""}¥{string.gsub(string.reverse(grouped), "^,", "")}`
end

local function garageButton(text: string, enabled: boolean, confirm: boolean, ...: string): Button
	return { text = text, enabled = enabled, confirm = confirm, remote = "garage", arguments = { ... } }
end

local function carOf(garage: GarageDesk.View): GarageDesk.CarView?
	for _, car in garage.cars do
		if car.id == garage.active then
			return car
		end
	end
	return nil
end

local function races(state: State, t: Text): { Row }
	local rows: { Row } = {}
	local update = state.update
	for _, event in state.events do
		local class = if update and update.rating then event.classes[update.rating] else nil
		local entered = state.racingIn == event.id
		table.insert(rows, {
			title = t(`event.{event.id}`),
			note = if class
				then `{t(`event.{event.id}.note`)} {t("menu.reference")}: {string.format("%.1f s", class.referenceTime)}`
				else t("menu.measuring"),
			value = if class then `{t("menu.up_to")} {MenuRows.yen(class.purse)}` else "",
			marked = entered,
			buttons = {
				{
					text = t(if entered then "menu.leave" else "menu.enter"),
					enabled = entered or (class ~= nil and state.racingIn == nil),
					confirm = false,
					remote = "race" :: "race",
					arguments = if entered then { "leave" } else { "enter", event.id },
				},
			},
		})
	end
	return rows
end

local function map(state: State, t: Text): { Row }
	local rows: { Row } = {}
	for _, place in state.places or {} do
		local led = state.route == place.id
		table.insert(rows, {
			title = t(`station.{place.id}`),
			note = if led then t("menu.led") else "",
			value = RouteGuide.distance(place.metres),
			marked = led,
			buttons = {
				{
					text = t(if led then "menu.end_route" else "menu.route"),
					enabled = true,
					confirm = false,
					remote = "route" :: "route",
					arguments = { place.id },
				},
			},
		})
	end
	return rows
end

local function cars(garage: GarageDesk.View, t: Text): { Row }
	local rows: { Row } = {}
	for _, car in garage.cars do
		local entry = Catalog.get(car.model)
		local active = car.id == garage.active
		table.insert(rows, {
			title = if entry then entry.displayName else car.model,
			note = `{car.odometer} km · {t("menu.races")}: {car.races} · {t("menu.wins")}: {car.wins} · {t(
				"menu.parts"
			)}: {#car.parts}`,
			value = `{math.floor(car.condition * 100)} %`,
			marked = active,
			buttons = {
				garageButton(`{t("menu.sell")} {MenuRows.yen(car.sale)}`, #garage.cars > 1, true, "sell", car.id),
				garageButton(t(if active then "menu.driving" else "menu.drive"), not active, false, "select", car.id),
			},
		})
	end
	return rows
end

local function dealer(garage: GarageDesk.View, t: Text): { Row }
	local rows: { Row } = {}
	local offers = Catalog.list()
	table.sort(offers, function(a: Catalog.Entry, b: Catalog.Entry)
		return a.basePrice < b.basePrice
	end)
	for _, entry in offers do
		local index = Catalog.performanceIndex(entry.id) or 0
		local power = SpecAnalysis.figures(entry.spec).peakPower / 1000
		table.insert(rows, {
			title = `{entry.displayName} · {Performance.rating(index)} {math.round(index)}`,
			note = `{math.round(power)} kW · {math.round(entry.spec.mass)} kg. {t(entry.descriptionKey)}`,
			value = MenuRows.yen(entry.basePrice),
			marked = false,
			buttons = {
				garageButton(
					t("menu.buy"),
					garage.money >= entry.basePrice and #garage.cars < garage.slots,
					true,
					"buy",
					entry.id
				),
			},
		})
	end
	return rows
end

local function parts(garage: GarageDesk.View, t: Text): { Row }
	local rows: { Row } = {}
	local car = carOf(garage)
	local entry = if car then Catalog.get(car.model) else nil
	local now = if car and entry then Tuning.apply(entry.spec, { parts = car.parts }).spec else nil
	if not car or not entry or not now then
		return rows
	end
	local power = SpecAnalysis.figures(now).peakPower
	for _, part in Tuning.parts() do
		if not Tuning.fits(entry.spec, part) then
			continue
		end
		local place = table.find(car.parts, part.id)
		local list = table.clone(car.parts)
		if place then
			table.remove(list, place)
		else
			table.insert(list, part.id)
		end
		-- What installing changes, or what the installed part contributes
		local result = Tuning.apply(entry.spec, { parts = list })
		local other = result.spec
		local note: string
		if other then
			local sign = if place then -1 else 1
			local gain = sign * (SpecAnalysis.figures(other).peakPower - power) / 1000
			local mass = sign * (other.mass - now.mass)
			local changes: { string } = {}
			if math.abs(gain) >= 0.5 then
				table.insert(changes, string.format("%+d kW", math.round(gain)))
			end
			if math.abs(mass) >= 0.5 then
				table.insert(changes, string.format("%+d kg", math.round(mass)))
			end
			note = if part.cosmetic then t("menu.cosmetic") else table.concat(changes, " · ")
		else
			note = MenuRows.refusal(result.errors[1].code, t)
		end
		local refund = math.floor(part.price * Workshop.PART_REFUND)
		table.insert(rows, {
			title = t(part.nameKey),
			note = note,
			value = MenuRows.yen(if place then refund else part.price),
			marked = place ~= nil,
			buttons = {
				if place
					then garageButton(t("menu.remove"), result.ok, true, "remove", car.id, part.id)
					else garageButton(
						t("menu.install"),
						result.ok and garage.money >= part.price,
						false,
						"install",
						car.id,
						part.id
					),
			},
		})
	end
	return rows
end

local function workshop(garage: GarageDesk.View, t: Text): { Row }
	local rows: { Row } = {}
	local car = carOf(garage)
	if not car then
		return rows
	end
	local function job(name: string, price: number, enabled: boolean, action: string)
		table.insert(rows, {
			title = t(`menu.{name}`),
			note = t(`menu.{name}.note`),
			value = MenuRows.yen(price),
			marked = false,
			buttons = { garageButton(t("menu.order"), enabled, false, action, car.id) },
		})
	end
	job("repair", car.repair, car.repair > 0 and garage.money >= car.repair, "repair")
	job("maintain", car.maintain, car.maintain > 0 and garage.money >= car.maintain, "maintain")
	if car.repair > garage.money then
		job("emergency", 0, true, "emergency")
	end
	return rows
end

function MenuRows.refusal(code: string, t: Text): string
	local key = `refusal.{code}`
	local text = t(key)
	return if text == key then t("refusal.other") else text
end

function MenuRows.list(tab: Tab, state: State, t: Text): { Row }
	local garage = if state.update then state.update.garage else nil
	if tab == "races" then
		return races(state, t)
	elseif tab == "map" then
		return map(state, t)
	elseif not garage then
		return {}
	elseif tab == "cars" then
		return cars(garage, t)
	elseif tab == "dealer" then
		return dealer(garage, t)
	elseif tab == "parts" then
		return parts(garage, t)
	end
	return workshop(garage, t)
end

return table.freeze(MenuRows)
