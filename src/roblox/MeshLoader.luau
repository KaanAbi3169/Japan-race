--!strict
--[[
	Builds MeshParts from `meshes/<vehicleId>` through EditableMesh (client side: editable
	content does not replicate). Any failure - module missing, API disabled for the published
	game ("Allow Mesh / Image APIs"), memory budget - returns nil plus the reason.
	Templates are cached per vehicle; cars use clones that share the mesh content.
]]
local AssetService = game:GetService("AssetService")
local Convert = require("./Convert")
local EncodingService = game:GetService("EncodingService")
local Materials = require("./Materials")
local Cockpit = require("./Cockpit")
local MeshCodec = require("./MeshCodec")

local MeshLoader = {}

export type Template = {
	part: MeshPart,
	material: string,
	center: vector,
	pivot: vector,
	role: MeshCodec.WheelRole?,
	entry: MeshCodec.Part,
	data: buffer, -- compact, decoded again when a dented copy is needed
	color: Color3?, -- of this car instead of the one of the material
}

export type Room = { front: MeshCodec.WheelRoom?, rear: MeshCodec.WheelRoom? }

local cache: { [string]: { Template } } = {}
local rooms: { [string]: Room } = {}
local eyes: { [string]: vector } = {}
local cockpits: { [string]: { Cockpit.Entry } } = {}

local function readData(module: ModuleScript, part: MeshCodec.Part): buffer
	local pieces = table.create(#part.chunks)
	for i, name in part.chunks do
		local chunk = module:FindFirstChild(name)
		if not (chunk and chunk:IsA("ModuleScript")) then
			error(`mesh chunk "{name}" is missing`)
		end
		pieces[i] = (require :: any)(chunk) :: string
	end
	local text = table.concat(pieces)
	local ok, decoded = pcall(function()
		return EncodingService:Base64Decode(buffer.fromstring(text))
	end)
	return if ok then decoded else MeshCodec.base64(text)
end

local function fill(mesh: EditableMesh, geometry: MeshCodec.Geometry, pause: () -> (), keepEditable: boolean): MeshPart
	local function scaled(list: { vector }): { any }
		local out = table.create(#list)
		for i, p in list do
			out[i] = Convert.studs(p)
		end
		return out
	end
	local function corners(ids: { any }, indices: { { number } }): { any }
		local out = table.create(#indices)
		for i, triangle in indices do
			out[i] = { ids[triangle[1]], ids[triangle[2]], ids[triangle[3]] }
		end
		return out
	end
	local uvs = table.create(#geometry.uvs)
	for i, uv in geometry.uvs do
		uvs[i] = Vector2.new(uv.x, uv.y)
	end
	local vertexIds = mesh:BatchAdd(Enum.MeshAttribute.Vertex, scaled(geometry.positions))
	local normalIds = mesh:BatchAdd(Enum.MeshAttribute.Normal, geometry.normals :: { any })
	local uvIds = mesh:BatchAdd(Enum.MeshAttribute.UV, uvs)
	pause()
	local faceIds = mesh:BatchAdd(Enum.MeshAttribute.Face, corners(vertexIds, geometry.indices))
	pause()
	mesh:BatchSetFaceAttributes(faceIds, corners(normalIds, geometry.normalIndices or geometry.indices))
	mesh:BatchSetFaceAttributes(faceIds, corners(uvIds, geometry.indices))
	mesh:RemoveUnused()
	pause()

	-- Opaque content is much cheaper than a live EditableMesh. Keep the editable one on failure.
	local content = Content.fromObject(mesh)
	local ok, result, opaque = pcall(function(): (any, any)
		return AssetService:CreateDataModelContentAsync(content)
	end)
	local converted = ok and result == Enum.CreateContentResult.Success
	if not converted and not keepEditable then
		error("no room for more mesh content")
	end
	local part = AssetService:CreateMeshPartAsync(if converted then opaque else content, {
		CollisionFidelity = Enum.CollisionFidelity.Box,
		RenderFidelity = Enum.RenderFidelity.Precise,
	})
	if converted then
		mesh:Destroy()
	end
	return part
end

-- pause: called between the expensive calls, may yield. keepEditable: without opaque content show the editable mesh.
local function buildPart(geometry: MeshCodec.Geometry, pause: () -> (), keepEditable: boolean): MeshPart
	local mesh = AssetService:CreateEditableMesh()
	if not mesh then
		error("editable mesh memory budget exhausted")
	end
	local ok, result: any = pcall(fill, mesh, geometry, pause, keepEditable)
	if not ok then
		mesh:Destroy()
		error(result, 0)
	end
	return result
end

local function prepare(part: MeshPart, name: string, material: string, color: Color3?)
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	Materials.apply(part, material)
	if color then
		part.Color = color
	end
end

-- How far the drawn wheels of a loaded car may rise, see MeshCodec.wheelLift
function MeshLoader.wheelRoom(vehicleId: string): Room
	return rooms[vehicleId] or {}
end

-- Eye of the driver of a loaded car: body frame of the meshes, m. Nil if its manifest has none.
function MeshLoader.eye(vehicleId: string): vector?
	return eyes[vehicleId]
end

-- Moving parts of the cockpit of a loaded car; empty if its manifest has no table.
function MeshLoader.cockpit(vehicleId: string): { Cockpit.Entry }
	return cockpits[vehicleId] or {}
end

-- The original shape of a part, for a dented copy.
function MeshLoader.geometry(template: Template): MeshCodec.Geometry
	return MeshCodec.decode(template.entry, template.data)
end

-- A part like the template in another shape. Yields; nil and the reason if the device has no memory left for it.
function MeshLoader.variant(template: Template, geometry: MeshCodec.Geometry, pause: () -> ()): (MeshPart?, string?)
	local ok, result: any = pcall(buildPart, geometry, pause, false)
	if not ok then
		return nil, tostring(result)
	end
	prepare(result, template.entry.name, template.material, template.color)
	return result, nil
end

--[[
	Yields. folderName: another folder than `meshes` next to this module, for the civilian vehicles. Those never keep a
	live EditableMesh (the budget belongs to the cars of the players), and their manifest may carry `scale`: positions
	and pivots are stored that much smaller, so that a bus fits the range of the format.
]]
function MeshLoader.load(vehicleId: string, folderName: string?): ({ Template }?, string?)
	local key = if folderName then `{folderName}/{vehicleId}` else vehicleId
	local cached = cache[key]
	if cached then
		return cached, nil
	end
	local folder = script.Parent:FindFirstChild(folderName or "meshes")
	local module = folder and folder:FindFirstChild(vehicleId)
	if not (module and module:IsA("ModuleScript")) then
		return nil, `no mesh module for "{vehicleId}"`
	end
	local templates: { Template } = {}
	local ok, problem = pcall(function()
		local manifest = (require :: any)(module)
		if manifest.version ~= 1 then
			error(`unsupported mesh version {manifest.version}`)
		end
		for _, entry: MeshCodec.Part in manifest.parts do
			local data = readData(module, entry)
			local geometry = MeshCodec.decode(entry, data)
			local part = buildPart(geometry, function() end, folderName == nil)
			local scale: number = manifest.scale or 1
			local rgb = if manifest.colors then manifest.colors[entry.material] else nil
			local color = if rgb then Color3.fromRGB(rgb[1], rgb[2], rgb[3]) else nil
			prepare(part, entry.name, entry.material, color)
			local pivot = MeshCodec.pivot(entry)
			local center = geometry.center
			if scale ~= 1 then
				part.Size *= scale
				center = (pivot + (center - pivot)) * scale
				pivot *= scale
			end
			table.insert(templates, {
				part = part,
				material = entry.material,
				center = center,
				pivot = pivot,
				role = MeshCodec.wheelRole(entry.name, pivot),
				entry = entry,
				data = data,
				color = color,
			})
			task.wait() -- one part per frame keeps the client responsive
		end
		rooms[key] = manifest.wheelRoom or {}
		cockpits[key] = manifest.cockpit or {}
		if manifest.eye then
			eyes[key] = vector.create(manifest.eye[1], manifest.eye[2], manifest.eye[3])
		end
	end)
	if not ok then
		for _, template in templates do
			template.part:Destroy()
		end
		return nil, tostring(problem)
	end
	cache[key] = templates
	return templates, nil
end

return table.freeze(MeshLoader)
