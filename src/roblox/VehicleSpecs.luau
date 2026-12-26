--!strict
-- Physics data of a car: stock from the catalogue, or with the set-up its model carries as an attribute.
local Catalog = require("../vehicles/Catalog")
local PhysicsTypes = require("../physics/Types")
local SetupCodec = require("../vehicles/SetupCodec")
local Tuning = require("../vehicles/Tuning")

local VehicleSpecs = {}

-- Ids and set-ups may come from the network, so both are checked. setup: text of SetupCodec, "" = stock.
function VehicleSpecs.get(id: string, setup: string): PhysicsTypes.VehicleSpec?
	local entry = Catalog.get(id)
	if not entry or setup == "" then
		return if entry then entry.spec else nil
	end
	local decoded = SetupCodec.decode(setup)
	local result = if decoded then Tuning.apply(entry.spec, decoded) else nil
	return if result and result.ok then result.spec else nil
end

return table.freeze(VehicleSpecs)
