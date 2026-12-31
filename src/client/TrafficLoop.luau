--!strict
--[[
	Traffic on this screen. Copies of the vehicles follow the snapshots of the server and are solid. Just before the
	own car touches one, the copy becomes a loose body with real mass, so the crash happens here without waiting for the
	server. The server then sends the wreck that everybody sees, and it takes the place of the copy.
]]
local RunService = game:GetService("RunService")

local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Footprint = require("@game/ReplicatedStorage/Redline/shared/Footprint")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local TouchWatch = require("@game/ReplicatedStorage/Redline/network/TouchWatch")
local TrafficBody = require("@game/ReplicatedStorage/Redline/roblox/TrafficBody")
local TrafficCodec = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficCodec")
local TrafficReport = require("@game/ReplicatedStorage/Redline/network/TrafficReport")
local TrafficView = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficView")
local VehicleKinds = require("@game/ReplicatedStorage/Redline/world/traffic/VehicleKinds")

type Shown = { model: Model, kind: number, colour: number, frame: CFrame? }
type Struck = { model: Model, since: number }
type Fields = {
	_view: TrafficView.View,
	_folder: Folder,
	_report: RemoteEvent,
	_shown: { [number]: Shown },
	_struck: { [number]: Struck },
	_wrecks: { [number]: boolean }, -- ids whose wreck has arrived
	_arriving: { [number]: Model }, -- wrecks whose parts are still on their way
	_clearUntil: number,
	_clearance: number, -- m around the own car without copies until then
	_dressing: Folder,
	_skins: { [Instance]: Model },
	_follow: RBXScriptConnection?, -- only while there are skins
	_pool: { [number]: { Model } }, -- by kind and colour
}

local TrafficLoop = {}
TrafficLoop.__index = TrafficLoop
export type TrafficLoop = typeof(setmetatable({} :: Fields, TrafficLoop))

local ANSWER = 2.5 -- s until a struck copy without a wreck is given back to the snapshots
local AHEAD = 0.05 -- s, longer when frames are
local MARGIN = 0.1 -- m
local CONTACT_SPEED = 0.5 -- m/s of one against the other
local UNIT_SPEED = 4.5 -- the same straight against a car of the police: slower it stays as solid as a wall and drives on
local CLEAR_TIME = 0.8 -- s: snapshots from before the server made room are still on their way
local POOL = 4 -- spare models of one look

local function look(kind: number, colour: number): number
	return kind * 16 + colour
end

local function hide(self: TrafficLoop, id: number)
	local shown = self._shown[id]
	if not shown then
		return
	end
	self._shown[id] = nil
	local key = look(shown.kind, shown.colour)
	local pool = self._pool[key] or {}
	self._pool[key] = pool
	if #pool < POOL then
		shown.model.Parent = nil
		table.insert(pool, shown.model)
	else
		shown.model:Destroy()
	end
end

-- After physics and before drawing: the skins are where their wrecks are in this very frame.
local function follow(self: TrafficLoop)
	for wreck, skin in self._skins do
		local root = (wreck :: Model).PrimaryPart
		if root and skin:GetPivot() ~= root.CFrame then
			skin:PivotTo(root.CFrame)
		end
	end
end

local function undress(self: TrafficLoop, wreck: Instance)
	local skin = self._skins[wreck]
	if not skin then
		return
	end
	self._skins[wreck] = nil
	skin:Destroy()
	if self._follow and next(self._skins) == nil then
		self._follow:Disconnect()
		self._follow = nil
	end
end

-- The wreck takes the place of the struck copy as soon as it can carry its motion.
local function takeOver(self: TrafficLoop, id: number, wreck: Model)
	local struck, root = self._struck[id], wreck.PrimaryPart
	if struck and not root then
		self._arriving[id] = wreck
		return
	end
	self._arriving[id] = nil
	if not struck then
		return
	end
	self._struck[id] = nil
	local mine = struck.model.PrimaryPart
	if mine and root then
		wreck:PivotTo(struck.model:GetPivot())
		root.AssemblyLinearVelocity = mine.AssemblyLinearVelocity
		root.AssemblyAngularVelocity = mine.AssemblyAngularVelocity
	end
	struck.model:Destroy()
end

local function wreckArrived(self: TrafficLoop, wreck: Instance)
	local id = wreck:GetAttribute(Protocol.ATTRIBUTE_TRAFFIC)
	if type(id) ~= "number" or not wreck:IsA("Model") then
		return
	end
	self._wrecks[id] = true
	hide(self, id)
	takeOver(self, id, wreck)
end

function TrafficLoop.new(snapshots: UnreliableRemoteEvent, report: RemoteEvent): TrafficLoop
	local folder = Instance.new("Folder")
	folder.Name = "TrafficCopies"
	folder.Parent = workspace
	local self = setmetatable(
		{
			_view = TrafficView.new(),
			_folder = folder,
			_report = report,
			_shown = {},
			_struck = {},
			_wrecks = {},
			_arriving = {},
			_clearUntil = 0,
			_clearance = 0,
			_pool = {},
			_skins = {},
		} :: Fields,
		TrafficLoop
	)
	TrafficBody.preload()
	local dressing = Instance.new("Folder")
	dressing.Name = "TrafficSkins" -- apart from the copies of moving traffic
	dressing.Parent = workspace
	self._dressing = dressing
	snapshots.OnClientEvent:Connect(function(payload: unknown)
		TrafficView.push(self._view, TrafficCodec.decode(payload))
	end)
	task.spawn(function()
		local wrecks = workspace:WaitForChild(Protocol.TRAFFIC_FOLDER)
		wrecks.ChildAdded:Connect(function(wreck)
			wreckArrived(self, wreck)
		end)
		wrecks.ChildRemoved:Connect(function(wreck)
			undress(self, wreck)
			local id = wreck:GetAttribute(Protocol.ATTRIBUTE_TRAFFIC)
			if type(id) == "number" then
				self._wrecks[id] = nil
				self._arriving[id] = nil
			end
		end)
		for _, wreck in wrecks:GetChildren() do
			wreckArrived(self, wreck)
		end
	end)
	return self
end

local function strike(self: TrafficLoop, item: TrafficView.Item, now: number)
	local shown = self._shown[item.id]
	self._shown[item.id] = nil
	local forward = Footprint.axes(item.heading)
	TrafficBody.release(shown.model, forward * item.speed)
	self._struck[item.id] = { model = shown.model, since = now }
	self._report:FireServer(TrafficReport.encode({ id = item.id, position = item.position, heading = item.heading }))
end

-- The own car was placed. The server has removed the traffic there, older snapshots still contain it.
function TrafficLoop.clear(self: TrafficLoop, radius: number)
	if radius > 0 then
		self._clearUntil, self._clearance = os.clock() + CLEAR_TIME, radius
	end
end

-- Bodies the own car can crash into, for the damage of the crash.
function TrafficLoop.loose(self: TrafficLoop): { BasePart }
	local out: { BasePart } = {}
	for _, struck in self._struck do
		if struck.model.PrimaryPart then
			table.insert(out, struck.model.PrimaryPart)
		end
	end
	local wrecks = workspace:FindFirstChild(Protocol.TRAFFIC_FOLDER)
	for _, wreck in if wrecks then wrecks:GetChildren() else {} do
		if wreck:IsA("Model") and wreck.PrimaryPart then
			table.insert(out, wreck.PrimaryPart)
		end
	end
	return out
end

-- The mesh shapes over the wrecks of the server, see TrafficBody.skin
local function dress(self: TrafficLoop)
	local wrecks = workspace:FindFirstChild(Protocol.TRAFFIC_FOLDER)
	for _, wreck in if wrecks then wrecks:GetChildren() else {} do
		if not (wreck:IsA("Model") and wreck.PrimaryPart) or self._skins[wreck] then
			continue
		end
		local made = TrafficBody.skin(wreck)
		if made then
			made.Parent = self._dressing
			self._skins[wreck] = made
			if not self._follow then
				self._follow = RunService.PreRender:Connect(function()
					follow(self)
				end)
			end
		end
	end
end

--[[
	Every frame before the physics step. root, size: the own car (width, height, length in m), nil while it is held.
]]
function TrafficLoop.update(
	self: TrafficLoop,
	sharedTime: number,
	dt: number,
	night: boolean,
	root: BasePart?,
	size: vector,
	calm: boolean? -- reduced motion
)
	local view, now = self._view, os.clock()
	TrafficView.update(view, sharedTime)
	for _, id in view.removed do
		hide(self, id)
	end
	for id, wreck in self._arriving do
		takeOver(self, id, wreck)
	end
	dress(self)
	for id, struck in self._struck do
		if now - struck.since > ANSWER then
			struck.model:Destroy()
			self._struck[id] = nil
		end
	end

	local soonest = math.max(AHEAD, 1.5 * dt)
	local mine: Footprint.Footprint? = nil
	local velocity = vector.zero
	if root and not root.Anchored then
		local forward = root.CFrame.LookVector
		velocity = Convert.meters(root.AssemblyLinearVelocity)
		mine = {
			position = Convert.meters(root.Position),
			heading = math.atan2(-forward.X, -forward.Z),
			halfWidth = size.x / 2,
			halfLength = size.z / 2,
		}
	end
	local rebuilt = false -- at most one vehicle a frame changes from boxes to its meshes
	for id, item in view.items do
		if self._struck[id] or self._wrecks[id] then
			continue
		end
		if
			root
			and item.kind ~= VehicleKinds.POLICE -- the server leaves those where they are
			and now < self._clearUntil
			and vector.magnitude(item.position - Convert.meters(root.Position)) < self._clearance
		then
			hide(self, id)
			continue
		end
		local shown = self._shown[id]
		if shown and (shown.kind ~= item.kind or shown.colour ~= item.colour) then
			hide(self, id)
			shown = nil :: any
		elseif shown and not rebuilt and TrafficBody.stale(shown.model) then
			rebuilt = true
			self._shown[id] = nil
			shown.model:Destroy()
			shown = nil :: any
		end
		if not shown then
			local pool = self._pool[look(item.kind, item.colour)]
			local model = if pool and #pool > 0 then table.remove(pool) :: Model else nil
			if model and TrafficBody.stale(model) then
				model:Destroy()
				model = nil
			end
			model = model or TrafficBody.new(item.kind, item.colour)
			model.Parent = self._folder
			local new: Shown = { model = model, kind = item.kind, colour = item.colour }
			shown = new
			self._shown[id] = new
		end
		local frame = TrafficBody.frame(item.kind, item.position, item.heading, item.pitch, item.roll)
		if frame ~= shown.frame then
			shown.model:PivotTo(frame)
			shown.frame = frame
		end
		TrafficBody.set(shown.model, item, dt, night, calm)
		if mine and math.abs(item.position.y - mine.position.y) < 2.5 then
			local kind = VehicleKinds.KINDS[item.kind]
			local gap = item.position - mine.position
			local relative = velocity - Footprint.axes(item.heading) * item.speed
			local reach = kind.length + size.z + vector.magnitude(relative) * soonest
			if vector.magnitude(gap) < reach and vector.magnitude(relative) > CONTACT_SPEED then
				local soon = table.clone(mine)
				soon.position += relative * soonest
				local theirs: Footprint.Footprint = {
					position = item.position,
					heading = item.heading,
					halfWidth = kind.width / 2,
					halfLength = kind.length / 2,
				}
				local hard = item.kind ~= VehicleKinds.POLICE
					or vector.dot(relative, TouchWatch.normal(mine, theirs)) > UNIT_SPEED
				if not hard then
					continue
				end
				if Footprint.touching(mine, theirs, MARGIN) or Footprint.touching(soon, theirs, MARGIN) then
					strike(self, item, now)
				end
			end
		end
	end
end

return table.freeze(TrafficLoop)
