--!strict
-- Loads `vehicles/catalog/<id>` on demand; ids may come from the network, so they are checked.
local PhysicsTypes = require("../physics/Types")

local VehicleSpecs = {}

VehicleSpecs.DEFAULT = "tsurugane_setsuna_rs"

function VehicleSpecs.get(id: string): PhysicsTypes.VehicleSpec?
	local redline = script.Parent.Parent
	local vehicles = redline:FindFirstChild("vehicles")
	local catalog = vehicles and vehicles:FindFirstChild("catalog")
	local module = catalog and catalog:FindFirstChild(id)
	if module and module:IsA("ModuleScript") then
		return (require :: any)(module)
	end
	return nil
end

return table.freeze(VehicleSpecs)
