--!nocheck
-- Feeds the generated modules through the game's own decoder. Run: luau tools/blender/verify_modules.luau
local MeshCodec = require("../../src/roblox/MeshCodec")

local function verify(id: string)
	local manifest = require("../../src/roblox/meshes/" .. id)
	assert(manifest.vehicle == id, id)
	local triangles, characters, wheels = 0, 0, 0
	for _, part in manifest.parts do
		local pieces = {}
		for i, name in part.chunks do
			pieces[i] = require("../../src/roblox/meshes/" .. id .. "/" .. name)
			characters += #pieces[i]
		end
		local geometry = MeshCodec.decode(part, MeshCodec.base64(table.concat(pieces)))
		local role = MeshCodec.wheelRole(part.name, MeshCodec.pivot(part))
		assert(#geometry.indices == part.triangles and #geometry.positions == part.vertices)
		assert((role ~= nil) == (part.name:find("^wheel_") ~= nil or part.name:find("^caliper_") ~= nil), part.name)
		if role and role.corner == 0 then
			local axle = if part.name:find("^wheel_front_") then 1 elseif part.name:find("^wheel_rear_") then 2 else nil
			assert(role.axle == axle, part.name)
		end
		triangles += part.triangles
		wheels += if role then 1 else 0
	end
	print(
		`RESULT {id}: MeshCodec accepted {#manifest.parts} parts, {triangles} triangles, {wheels} wheel parts, {characters // 1024} KiB`
	)
end

-- Cars with generated bodies. A new car is added here.
for _, id in
	{
		"tsurugane_yoiyami_rs",
		"kobune_hiyori_1600",
		"kobune_tomari",
		"kaltenrode_markgraf_v8",
		"ridgemark_saltpan_70",
		"veltrani_falcetta",
		"shiranami_isoshigi",
	}
do
	verify(id)
end
