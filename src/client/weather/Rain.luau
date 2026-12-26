--!strict
--[[
	Falling rain: five boxes above and ahead of the camera, each with one emitter. The default texture of the engine,
	stretched to a streak, is the way the Roblox documentation recommends; no asset is needed.
	A box below a roof stops emitting. The narrow box in the path of the car is off in the cockpit view, otherwise drops
	would fall through the cabin.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Cover = require("./Cover")
local Look = require("./Look")
local Units = require("@game/ReplicatedStorage/Redline/shared/Units")
local Weather = require("@game/ReplicatedStorage/Redline/world/Weather")

local Rain = {}
Rain.__index = Rain

local HEIGHT = 5 -- m above the camera
local FALL = 9 -- m/s, a large drop
local LIFE = 0.9 -- s
-- Per box and second. Phones emit 100 at most, so all boxes together show about 5 * 90 * 0.9 = 405 drops.
local RATE = 90
local CALM = 0.35 -- share of the drops with reduced motion
local CHECK = 0.1 -- s between two cover tests; each box is tested twice a second

-- Metres in the frame of the view: to the right, ahead; width, length. `path`: the car drives through it.
local BOXES = {
	{ x = -6, ahead = 2, width = 8, length = 10, path = false },
	{ x = 6, ahead = 2, width = 8, length = 10, path = false },
	{ x = -7, ahead = 14, width = 10, length = 12, path = false },
	{ x = 7, ahead = 14, width = 10, length = 12, path = false },
	{ x = 0, ahead = 10, width = 4, length = 16, path = true },
}

type Box = { part: Part, emitter: ParticleEmitter, covered: boolean, ground: vector }
type Fields = {
	_folder: Folder,
	_boxes: { Box },
	_cover: Cover.Cover,
	_since: number,
	_next: number,
	_calm: boolean?,
}
export type Rain = typeof(setmetatable({} :: Fields, Rain))

function Rain.new(cover: Cover.Cover): Rain
	local folder = Instance.new("Folder")
	folder.Name = "RedlineRain"
	local boxes: { Box } = {}
	for i, box in BOXES do
		local part = Instance.new("Part")
		part.Name = "Rain"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = Convert.studs(vector.create(box.width, 0.3, box.length))
		local emitter = Instance.new("ParticleEmitter")
		emitter.EmissionDirection = Enum.NormalId.Bottom
		emitter.Shape = Enum.ParticleEmitterShape.Box
		emitter.Orientation = Enum.ParticleOrientation.VelocityParallel
		emitter.SpreadAngle = Vector2.zero
		emitter.Speed = NumberRange.new(FALL * Units.STUDS_PER_METER)
		emitter.Lifetime = NumberRange.new(LIFE)
		emitter.Color = ColorSequence.new(Color3.fromRGB(176, 188, 206))
		emitter.LightInfluence = 0.85 -- lit by lamps, just visible without
		emitter.Transparency = NumberSequence.new(0.45)
		emitter.Rate = 0
		emitter.Enabled = false
		emitter.Parent = part
		part.Parent = folder
		boxes[i] = { part = part, emitter = emitter, covered = false, ground = vector.zero }
	end
	folder.Parent = workspace
	return setmetatable(
		{ _folder = folder, _boxes = boxes, _cover = cover, _since = 0, _next = 1, _calm = nil } :: Fields,
		Rain
	)
end

--[[
	camera: position of the camera; velocity: of the car (m/s). The boxes run ahead by half the life of a drop, so that
	the car is always in the middle of the rain it drives through.
]]
function Rain.update(
	self: Rain,
	state: Weather.State,
	camera: CFrame,
	velocity: vector,
	calm: boolean,
	cockpit: boolean,
	dt: number
)
	local amount = Look.drops(state.rain)
	if amount <= 0 then
		for _, box in self._boxes do
			if box.emitter.Enabled then
				box.emitter.Enabled = false
			end
		end
		return
	end
	if self._calm ~= calm then
		self._calm = calm
		for _, box in self._boxes do
			box.emitter.Squash = NumberSequence.new(if calm then -1.5 else -3)
			box.emitter.Size = NumberSequence.new(if calm then 0.3 else 0.5)
		end
	end

	local look = camera.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	local origin = Convert.meters(camera.Position) + vector.create(velocity.x, 0, velocity.z) * (LIFE / 2)
	local right = vector.create(math.cos(yaw), 0, -math.sin(yaw))
	local forward = vector.create(-math.sin(yaw), 0, -math.cos(yaw))
	-- The drops leave through the bottom of the box: lean it against the wind.
	local fall = vector.create(0, -FALL, 0) + (if calm then vector.zero else state.wind * 0.6)
	local up = -vector.normalize(fall)
	for i, box in self._boxes do
		local plan = BOXES[i]
		local position = origin + right * plan.x + forward * plan.ahead
		box.ground = position - vector.create(0, 1, 0)
		local side = vector.normalize(right - up * vector.dot(right, up))
		-- Set back by the way the wind carries the drops until they reach the height of the camera
		local above = position - fall * (HEIGHT / FALL)
		box.part.CFrame = Convert.frame(above, side, up, vector.cross(side, up))
	end

	self._since += dt
	if self._since >= CHECK then
		self._since = 0
		local box = self._boxes[self._next]
		box.covered = self._cover:isCovered(box.ground)
		self._next = self._next % #self._boxes + 1
	end
	for i, box in self._boxes do
		local on = not box.covered and not (cockpit and BOXES[i].path)
		if box.emitter.Enabled ~= on then
			box.emitter.Enabled = on
		end
		if on then
			-- Whole steps of 5 so that the property changes rarely
			local rate = math.ceil(RATE * amount * (if calm then CALM else 1) / 5) * 5
			if box.emitter.Rate ~= rate then
				box.emitter.Rate = rate
			end
		end
	end
end

function Rain.destroy(self: Rain)
	self._folder:Destroy()
end

return table.freeze(Rain)
