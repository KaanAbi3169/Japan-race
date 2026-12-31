--!nonstrict
-- A tiny car in the mesh format of ARCHITECTURE.md section 6, plus broken variants, as ModuleScripts of one client.
local TestMesh = {}

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64(b: buffer): string
	local out, n = {}, buffer.len(b)
	for i = 0, n - 1, 3 do
		local left = n - i
		local v = buffer.readu8(b, i) * 65536
			+ (if left > 1 then buffer.readu8(b, i + 1) * 256 else 0)
			+ (if left > 2 then buffer.readu8(b, i + 2) else 0)
		for k = 1, 4 do
			local index = v // 64 ^ (4 - k) % 64 + 1
			table.insert(out, if k <= left + 1 then string.sub(ALPHABET, index, index) else "=")
		end
	end
	return table.concat(out)
end

-- Box: 8 corners, 12 triangles; half sizes in metres
local function box(x: number, y: number, z: number): string
	local v, t = 8, 12
	local b = buffer.create(v * 13 + t * 6)
	for i = 0, v - 1 do
		local corner = { bit32.band(i, 1) * 2 - 1, bit32.band(i, 2) - 1, bit32.band(i, 4) / 2 - 1 }
		for k, half in { x, y, z } do
			buffer.writei16(b, i * 6 + (k - 1) * 2, math.round(corner[k] * half * 10000))
			buffer.writei8(b, v * 6 + i * 3 + k - 1, corner[k] * 73)
		end
		buffer.writeu16(b, v * 9 + i * 4, bit32.band(i, 1) * 65535)
	end
	local faces =
		{ 0, 1, 3, 0, 3, 2, 4, 7, 5, 4, 6, 7, 0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6, 0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3 }
	for i, index in faces do
		buffer.writeu16(b, v * 13 + (i - 1) * 2, index)
	end
	return base64(b)
end

-- fault: nil, "characters", "short", "missing chunk", "version"
function TestMesh.install(vehicle: string, fault: string?): (any) -> ()
	return function(peer)
		local parent = peer.game.ReplicatedStorage.Redline.roblox
		local old = parent:FindFirstChild("meshes")
		if old then
			peer:destroy(old)
		end
		local function add(class: string, name: string, into: any, source: any?): any
			local item = peer:create(class)
			item._i.props.Name = name
			item._i.source = source
			peer:setParent(item, into)
			return item
		end
		local module = add("ModuleScript", vehicle, add("Folder", "meshes", parent), function()
			return {
				version = if fault == "version" then 2 else 1,
				vehicle = vehicle,
				parts = {
					{
						name = "body",
						material = "paint",
						pivot = { 0, 0.7, 0 },
						vertices = 8,
						triangles = 12,
						chunks = { "body_1", "body_2" },
					},
					{
						name = "wheel",
						material = "rubber",
						pivot = { 0, 0, 0 },
						vertices = 8,
						triangles = 12,
						chunks = { "wheel_1" },
					},
				},
			}
		end)
		local body = box(0.9, 0.5, 2.2)
		if fault == "characters" then
			body = "!!!!" .. string.sub(body, 5)
		elseif fault == "short" then
			body = string.sub(body, 1, -9)
		end
		local parts =
			{ body_1 = string.sub(body, 1, 40), body_2 = string.sub(body, 41), wheel_1 = box(0.12, 0.33, 0.33) }
		if fault == "missing chunk" then
			parts.body_2 = nil
		end
		for name, text in parts do
			add("ModuleScript", name, module, function()
				return text
			end)
		end
	end
end

return TestMesh
