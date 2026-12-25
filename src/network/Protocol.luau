--!strict
-- Names, limits and argument checks of every remote. The server creates the instances.
local Protocol = {}

Protocol.FOLDER = "RedlineRemotes"
Protocol.READY = "Ready" -- client -> server: car and track are loaded, release me
Protocol.RESET = "RequestReset" -- client -> server: (kind, station index?)
Protocol.CAR_PLACED = "CarPlaced" -- server -> client: (reason, frame) the server moved the car, do the same
Protocol.STATE = "DriverState" -- unreliable, client -> server: DriverState buffer
Protocol.IMPACT = "Impact" -- client -> server: ImpactReport buffer (a claim)
Protocol.DAMAGE = "Damage" -- server -> driver: (car model, damage Codec buffer)

-- Attributes on a car model
Protocol.ATTRIBUTE_VEHICLE = "VehicleId"
Protocol.ATTRIBUTE_OWNER = "OwnerUserId"
Protocol.ATTRIBUTE_STEER = "Steer"
Protocol.ATTRIBUTE_BRAKE = "Brake"
Protocol.ATTRIBUTE_LIGHTS = "Lights"
Protocol.CAR_TAG = "RedlineCar"
Protocol.WORLD_FOLDER = "ProvingGround"
Protocol.VEHICLE_FOLDER = "Vehicles"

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
