--!nocheck
-- Feeds the generated modules through the game's own decoder. Run: luau tools/blender/verify_modules.luau
local MeshCodec = require("../../src/roblox/MeshCodec")
local manifest = require("../../src/roblox/meshes/tsurugane_setsuna_rs")
local triangles, wheels = 0, 0
for _, part in manifest.parts do
	local pieces = {}
	for i, name in part.chunks do
		pieces[i] = require("../../src/roblox/meshes/tsurugane_setsuna_rs/" .. name)
	end
	local geometry = MeshCodec.decode(part, MeshCodec.base64(table.concat(pieces)))
	local role = MeshCodec.wheelRole(part.name, MeshCodec.pivot(part))
	assert(#geometry.indices == part.triangles and #geometry.positions == part.vertices)
	assert((role ~= nil) == (part.name:find("^wheel_") ~= nil or part.name:find("^caliper_") ~= nil), part.name)
	triangles += part.triangles
	wheels += if role then 1 else 0
end
print(`RESULT MeshCodec accepted {#manifest.parts} parts, {triangles} triangles, {wheels} wheel parts`)
