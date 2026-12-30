--!strict
-- Names, limits and argument checks of every remote. The server creates the instances.
local GarageDesk = require("../profile/GarageDesk")

local Protocol = {}

Protocol.FOLDER = "RedlineRemotes"
Protocol.READY = "Ready" -- client -> server: () the car is loaded | (number of the placement, floor, terrain): ground there, see Release
Protocol.RESET = "RequestReset" -- client -> server: (kind, station index?)
Protocol.CAR_PLACED = "CarPlaced" -- server -> client: (reason, frame, number?) the server moved the car, do the same; number: it waits for Ready,
-- without one ("released", "returned" = was not solid meanwhile) it may drive
Protocol.STATE = "DriverState" -- unreliable, client -> server: DriverState buffer
Protocol.IMPACT = "Impact" -- client -> server: ImpactReport buffer (a claim)
Protocol.DAMAGE = "Damage" -- server -> driver: (car model, damage Codec buffer)
-- client -> server: ("view") or an action of GarageDesk.request (action, subject, detail?)
-- server -> client: GarageUpdate
Protocol.GARAGE = "Garage"
-- client -> server: ("enter", event id) | ("leave"); server -> client: Director.Message or { phase = "refused", code }
Protocol.RACE = "Race"
Protocol.TRAFFIC = "Traffic" -- unreliable, server -> client: TrafficCodec buffer
Protocol.TRAFFIC_HIT = "TrafficHit" -- client -> server: TrafficReport buffer (a claim)
-- server -> client: PoliceMessage, only to the driver it is about; clients never send it
Protocol.POLICE = "Police"

-- Attributes on a car model
Protocol.ATTRIBUTE_VEHICLE = "VehicleId"
Protocol.ATTRIBUTE_SETUP = "Setup" -- text of SetupCodec
Protocol.ATTRIBUTE_OWNER = "OwnerUserId"
Protocol.ATTRIBUTE_WORLD = "World"
Protocol.ATTRIBUTE_STEER = "Steer"
Protocol.ATTRIBUTE_BRAKE = "Brake"
Protocol.ATTRIBUTE_LIGHTS = "Lights"
Protocol.ATTRIBUTE_DENTS = "Dents" -- Codec.dentsToText, for everybody who sees the car
Protocol.ATTRIBUTE_TRAFFIC = "TrafficId" -- on a wreck: the vehicle it was
Protocol.CAR_TAG = "RedlineCar"
Protocol.WORLD_FOLDER = "ProvingGround"
Protocol.VEHICLE_FOLDER = "Vehicles"
Protocol.TRAFFIC_FOLDER = "TrafficWrecks"
Protocol.ATTRIBUTE_TRAFFIC_ON = "Traffic" -- on the workspace: false = empty streets, for tests
Protocol.ATTRIBUTE_POLICE_ON = "Police" -- on the workspace: false = no units; without a word empty streets have none either

Protocol.ATTRIBUTE_WEATHER = "WeatherSeed" -- on the remotes folder; missing = dry, 20 degrees, midday
Protocol.ATTRIBUTE_WEATHER_SHIFT = "WeatherShift" -- s added to the shared time, for tests

-- m around a placed car that traffic leaves at once, on the server and on the screen of its driver
function Protocol.clearance(reason: unknown): number
	if reason == "released" or reason == "held" then
		return 0
	end
	return if reason == "reset" or reason == "corrected" or reason == "returned" then 7 else 25
end

-- answer: to the action of the player; code nil = done
export type GarageUpdate = {
	garage: GarageDesk.View,
	index: number?, -- performance index of the driven car; nil while it is being measured
	rating: string?,
	answer: { action: string, code: string? }?,
}
-- key: of a text in shared/localization/Police. stays: until the next message. reason: police.reason.<reason>, what he did
export type PoliceMessage = { key: string, fine: number?, stays: boolean?, reason: string? }
export type ResetKind = "upright" | "station"
export type ResetRequest = { kind: ResetKind, station: number }

function Protocol.parseReset(kind: unknown, station: unknown, stationCount: number): ResetRequest?
	if kind == "upright" then
		return { kind = "upright", station = 0 }
	end
	if kind == "station" and type(station) == "number" then
		local index = station :: number
		if index == math.floor(index) and index >= 1 and index <= stationCount then
			return { kind = "station", station = index }
		end
	end
	return nil
end

return table.freeze(Protocol)
