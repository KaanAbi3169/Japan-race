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
local MeshCodec = require("./MeshCodec")

local MeshLoader = {}

export type Template = { part: MeshPart, material: string, center: vector, pivot: vector, role: MeshCodec.WheelRole? }

local cache: { [string]: { Template } } = {}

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

local function buildPart(geometry: MeshCodec.Geometry): MeshPart
	local mesh = AssetService:CreateEditableMesh()
	if not mesh then
		error("editable mesh memory budget exhausted")
	end
	local function scaled(list: { vector }): { any }
		local out = table.create(#list)
		for i, p in list do
			out[i] = Convert.studs(p)
		end
		return out
	end
	local function corners(ids: { any }): { any }
		local out = table.create(#geometry.indices)
		for i, triangle in geometry.indices do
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
	local faceIds = mesh:BatchAdd(Enum.MeshAttribute.Face, corners(vertexIds))
	mesh:BatchSetFaceAttributes(faceIds, corners(normalIds))
	mesh:BatchSetFaceAttributes(faceIds, corners(uvIds))
	mesh:RemoveUnused()

	-- Opaque content is much cheaper than a live EditableMesh. Keep the editable one on failure.
	local content = Content.fromObject(mesh)
	local ok, result, opaque = pcall(function(): (any, any)
		return AssetService:CreateDataModelContentAsync(content)
	end)
	local converted = ok and result == Enum.CreateContentResult.Success
	local part = AssetService:CreateMeshPartAsync(if converted then opaque else content, {
		CollisionFidelity = Enum.CollisionFidelity.Box,
		RenderFidelity = Enum.RenderFidelity.Precise,
	})
	if converted then
		mesh:Destroy()
	end
	return part
end

-- Yields.
function MeshLoader.load(vehicleId: string): ({ Template }?, string?)
	local cached = cache[vehicleId]
	if cached then
		return cached, nil
	end
	local folder = script.Parent:FindFirstChild("meshes")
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
			local geometry = MeshCodec.decode(entry, readData(module, entry))
			local part = buildPart(geometry)
			part.Name = entry.name
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			Materials.apply(part, entry.material)
			local pivot = MeshCodec.pivot(entry)
			table.insert(templates, {
				part = part,
				material = entry.material,
				center = geometry.center,
				pivot = pivot,
				role = MeshCodec.wheelRole(entry.name, pivot),
			})
			task.wait() -- one part per frame keeps the client responsive
		end
	end)
	if not ok then
		for _, template in templates do
			template.part:Destroy()
		end
		return nil, tostring(problem)
	end
	cache[vehicleId] = templates
	return templates, nil
end

return table.freeze(MeshLoader)
