--!strict
--[[
	Shows the dents of all cars on this client. The shape comes from the dent list on the car model
	(Protocol.ATTRIBUTE_DENTS) and the pure damage/Deformation, so all clients see the same car.

	* Cars with meshes: every part that a dent reaches is built once more in its new shape and swapped in, one part after
	  the other, a few milliseconds per frame. A repair puts clones of the original parts back.
	* Box bodies: the boxes get shorter and lose their colour.
	* No EditableMesh or no memory for one: the original meshes, panels pushed in a little and without their colour.

	Only the nearest cars are shaped; the others keep, or get back, the shared original mesh. Nothing here collides.
]]
local CarModel = require("@game/ReplicatedStorage/Redline/roblox/CarModel")
local Codec = require("@game/ReplicatedStorage/Redline/damage/Codec")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local DamageProfile = require("@game/ReplicatedStorage/Redline/damage/Profile")
local Deformation = require("@game/ReplicatedStorage/Redline/damage/Deformation")
local MeshLoader = require("@game/ReplicatedStorage/Redline/roblox/MeshLoader")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")

local DeformationView = {}
DeformationView.__index = DeformationView

local INTERVAL = 0.1 -- s between two looks at the attributes
local NEAR, FAR = 70, 90 -- m from the camera: shaped from here on, original again from there on
local MAX_CARS = 8 -- with changed meshes at the same time
local KEEP = 10 -- m that a shaped car counts as nearer, so that two cars side by side do not take turns
local BUDGET = 0.003 -- s per frame, exceeded by at most one call of the engine
local RETRY = 30 -- s after the device refused a mesh
local PANEL_SHIFT = 0.05 -- m, a whole panel must not disappear in the body behind it

type Car = {
	model: Model,
	visual: CarModel.CarModel,
	profile: DamageProfile.Profile,
	distance: number,
	near: boolean,
	chosen: boolean, -- one of the MAX_CARS
	plates: { DamageProfile.Box }?, -- of the mesh, nil = not looked for yet
	wanted: string, -- dents that should be visible
	shown: string?, -- dents that are; nil = unknown, look at every piece
	built: number, -- the set of pieces `shown` and `keys` are about
	keys: { [CarModel.Piece]: string }, -- dents in each changed mesh
	dressed: boolean, -- moved and discoloured panels instead of meshes
	gone: boolean,
}

type Fields = {
	refusedUntil: number, -- os.clock(); until then no meshes are tried
	_warned: boolean,
	_cars: { [CarModel.CarModel]: Car },
	_since: number,
	_working: boolean,
}
export type DeformationView = typeof(setmetatable({} :: Fields, DeformationView))

function DeformationView.new(): DeformationView
	return setmetatable(
		{ refusedUntil = 0, _warned = false, _cars = {}, _since = 0, _working = false } :: Fields,
		DeformationView
	)
end

function DeformationView.track(
	self: DeformationView,
	visual: CarModel.CarModel,
	model: Model,
	spec: PhysicsTypes.VehicleSpec
)
	self._cars[visual] = {
		model = model,
		visual = visual,
		profile = DamageProfile.fromSpec(spec),
		distance = math.huge,
		near = false,
		chosen = false,
		plates = nil,
		wanted = "",
		shown = nil,
		built = -1,
		keys = {},
		dressed = false,
		gone = false,
	}
end

-- Before the visual is destroyed
function DeformationView.forget(self: DeformationView, visual: CarModel.CarModel)
	local car = self._cars[visual]
	if car then
		car.gone = true
		self._cars[visual] = nil
	end
end

local function lampsOf(car: Car): { DamageProfile.Box }
	local lamps: { DamageProfile.Box } = {}
	for _, piece in car.visual:body() do
		if piece.template and (piece.material == "light_front" or piece.material == "light_rear") then
			-- One part holds the lamps of both sides.
			local half = vector.create(piece.size.x / 4, piece.size.y / 2, piece.size.z / 2)
			for side = -1, 1, 2 do
				table.insert(lamps, { center = piece.center + vector.create(side * half.x, 0, 0), half = half })
			end
		end
	end
	return lamps
end

local function platesOf(car: Car): { DamageProfile.Box }
	local plates: { DamageProfile.Box } = {}
	for _, piece in car.visual:body() do
		if piece.template and piece.material == "plate" then
			plates = Deformation.plates(MeshLoader.geometry(piece.template), car.profile.meshOrigin)
		end
	end
	return plates
end

local function shapeOf(car: Car, text: string): Deformation.Shape
	local plates = car.plates or platesOf(car)
	car.plates = plates
	local guard = Deformation.guard(car.profile, lampsOf(car), plates)
	return Deformation.shape(guard, Codec.dentsFromText(text) or {})
end

local function restore(car: Car)
	for piece in car.keys do
		car.visual:reshape(piece)
	end
	table.clear(car.keys)
end

-- Boxes and, without meshes, panels: cheap, done at once.
local function dress(car: Car, text: string)
	if text == "" then
		if car.dressed then
			for _, piece in car.visual:body() do
				car.visual:dress(piece)
			end
		end
		car.dressed = false
		return
	end
	local shape = shapeOf(car, text)
	for _, piece in car.visual:body() do
		local center, size, hurt = Deformation.box(shape, piece.center, piece.size)
		if hurt == 0 then
			car.visual:dress(piece)
			continue
		elseif piece.template then
			local shift = center - piece.center
			local length = vector.magnitude(shift)
			center = piece.center + (if length > PANEL_SHIFT then shift * (PANEL_SHIFT / length) else shift)
			size = piece.size
		end
		car.visual:dress(piece, center, size, hurt)
	end
	car.dressed = true
end

-- The part of the list that a piece depends on, and the numbers of these dents in the shape
local function keyOf(shape: Deformation.Shape, text: string, piece: CarModel.Piece): (string, { number })
	local touching = Deformation.touching(shape, piece.center, vector.magnitude(piece.size) / 2)
	local names = table.create(#touching)
	for i, dent in touching do
		local number = shape.pushes[dent].dent
		names[i] = string.sub(text, (number - 1) * Codec.DENT_TEXT + 1, number * Codec.DENT_TEXT)
	end
	return table.concat(names), touching
end

-- Builds the parts that changed. Yields. Returns false if the device refuses.
local function reshape(car: Car, text: string): boolean
	local shape = shapeOf(car, text)
	local origin = car.profile.meshOrigin
	local started = os.clock()
	local function pause()
		if os.clock() - started > BUDGET then
			task.wait()
			started = os.clock()
		end
	end
	local pieces = car.visual:body()
	if #shape.pushes > 0 then
		local newest = shape.pushes[#shape.pushes].position
		table.sort(pieces, function(a: CarModel.Piece, b: CarModel.Piece)
			return vector.magnitude(a.center - newest) < vector.magnitude(b.center - newest)
		end)
	end
	for _, piece in pieces do
		local template = piece.template
		if not template then
			continue
		end
		local key, touching = keyOf(shape, text, piece)
		if key == (car.keys[piece] or "") then
			continue
		end
		local dented: Deformation.Mesh? = nil
		local part: MeshPart? = nil
		if key ~= "" then
			local geometry = MeshLoader.geometry(template)
			dented = Deformation.mesh(Deformation.only(shape, touching), geometry, origin, pause)
			if dented then
				part = MeshLoader.variant(template, {
					positions = dented.positions,
					normals = dented.normals,
					uvs = dented.uvs,
					indices = dented.indices,
					normalIndices = dented.normalIndices,
					center = dented.center,
				}, pause)
			end
		end
		-- Time has passed. With a newer list the part may still be right: keeping it shows progress in a pile-up.
		local alive = not car.gone and car.built == car.visual.built
		local newer = car.wanted ~= text
		if not alive or newer and (car.wanted == "" or keyOf(shapeOf(car, car.wanted), car.wanted, piece) ~= key) then
			if part then
				part:Destroy()
			end
			return true
		elseif dented and not part then
			return false
		end
		if car.dressed then
			dress(car, "")
		end
		if part or car.keys[piece] then
			car.visual:reshape(piece, part, if dented then dented.center + origin else nil)
		end
		car.keys[piece] = if key == "" then nil else key
		car.shown = nil -- a mixture until all parts are done, also if a repair in the meantime thought otherwise
		if newer then
			return true
		end
	end
	if car.dressed then
		dress(car, "")
	end
	car.shown = text
	return true
end

-- The nearest car whose meshes are out of date
local function nearest(self: DeformationView): Car?
	local best: Car? = nil
	for _, car in self._cars do
		if
			car.wanted ~= ""
			and car.shown ~= car.wanted
			and not car.visual.placeholder
			and (not best or car.distance < best.distance)
		then
			best = car
		end
	end
	return best
end

-- An error must cost neither the frame nor the dents of the session: like a refusal, reported once.
local function guarded(self: DeformationView, action: (...any) -> (), ...: any)
	local ok, problem = pcall(action, ...)
	if not ok then
		self.refusedUntil = os.clock() + RETRY
		if not self._warned then
			self._warned = true
			warn(`[client] dents: {problem}`)
		end
	end
end

local function build(self: DeformationView)
	while os.clock() >= self.refusedUntil do
		local car = nearest(self)
		if not car then
			break
		end
		local text = car.wanted
		if not reshape(car, text) then
			self.refusedUntil = os.clock() + RETRY
		elseif car.shown ~= text then
			task.wait() -- interrupted
		end
	end
end

local function work(self: DeformationView)
	guarded(self, build, self)
	self._working = false
end

local function simple(car: Car)
	restore(car)
	dress(car, car.wanted)
end

-- Once per frame
function DeformationView.update(self: DeformationView, camera: vector, dt: number)
	self._since += dt
	if self._since < INTERVAL then
		return
	end
	self._since = 0
	local cars: { Car } = {}
	for _, car in self._cars do
		local root = car.model.PrimaryPart
		car.distance = if root then vector.magnitude(Convert.meters(root.Position) - camera) else math.huge
		table.insert(cars, car)
	end
	local function rank(car: Car): number
		return car.distance - (if car.chosen then KEEP else 0)
	end
	table.sort(cars, function(a: Car, b: Car)
		return rank(a) < rank(b)
	end)
	local refused = os.clock() < self.refusedUntil
	local waiting = false
	local places = MAX_CARS
	for _, car in cars do
		if car.built ~= car.visual.built then
			-- The placeholder was replaced by meshes, or this car is new.
			car.built, car.shown, car.dressed, car.plates = car.visual.built, nil, false, nil
			table.clear(car.keys)
		end
		local boxes = car.visual.placeholder
		car.near = car.distance < (if car.near then FAR else NEAR)
		local text = car.model:GetAttribute(Protocol.ATTRIBUTE_DENTS)
		car.wanted = if type(text) == "string" and car.near and (boxes or places > 0) then text else ""
		car.chosen = car.wanted ~= "" and not boxes
		places -= if car.chosen then 1 else 0
		if car.shown ~= car.wanted then
			if boxes or refused or car.wanted == "" then
				car.shown = car.wanted
				guarded(self, simple, car)
			else
				waiting = true
			end
		elseif car.dressed and not refused and not boxes then
			car.shown = nil -- try the meshes again
			waiting = true
		end
	end
	if waiting and not self._working then
		self._working = true
		task.spawn(work, self)
	end
end

return table.freeze(DeformationView)
