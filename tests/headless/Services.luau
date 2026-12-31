--!nonstrict
--[[
	Headless stand-in, NOT Roblox: behaviour of the classes the game uses. Each entry is "Class.Member"; Peer.setup
	refuses entries that the engine's definitions do not contain, and members without an entry raise when used.
]]
local Geometry = require("./Geometry")
local Peer = require("./Peer")
local Physics = require("./Physics")
local Streaming = require("./Streaming")
local Terrain = require("./Terrain")
local Values = require("./Values")

local Services = {}
local get, set, method = Peer.getters, Peer.setters, Peer.methods
local value = Physics.value

-- Object, Instance --------------------------------------------------------------------------------

method["Object.IsA"] = function(self, class)
	if not Services.api.classes[class] then
		error(`IsA("{class}"): no such class`, 3)
	end
	return self._i.desc.is[class] == true
end
method["Object.GetPropertyChangedSignal"] = function(self, property)
	local member = self._i.desc.members[property]
	if not member or member.kind ~= "property" then
		error(`{property} is not a valid property name.`, 3)
	end
	return Peer.signalOf(self, `Changed:{property}`)
end
get["Object.ClassName"] = function(_, i)
	return i.class
end
get["Instance.Parent"] = function(_, i)
	return i.parent
end
set["Instance.Parent"] = function(self, i, parent)
	i.peer:setParent(self, parent)
end
method["Instance.GetFullName"] = function(self)
	local parts, at = {}, self
	while at and at ~= self._i.peer.game do
		table.insert(parts, 1, at.Name)
		at = at._i.parent
	end
	return table.concat(parts, ".")
end
method["Instance.GetChildren"] = function(self)
	return table.clone(self._i.children)
end
method["Instance.GetDescendants"] = function(self)
	local out = {}
	Peer.walk(self, function(item)
		if item ~= self then
			table.insert(out, item)
		end
	end)
	return out
end
method["Instance.FindFirstChild"] = function(self, name, recursive)
	if not recursive then
		return Peer.findChild(self, name)
	end
	for _, item in self:GetDescendants() do
		if item.Name == name then
			return item
		end
	end
	return nil
end
method["Instance.WaitForChild"] = function(self, name, timeout)
	local peer = self._i.peer
	local started, warned = peer.clock.t, false
	while true do
		local child = Peer.findChild(self, name)
		if child then
			return child
		end
		local waited = peer.clock.t - started
		if timeout and waited >= timeout then
			return nil
		elseif not timeout and waited > 5 and not warned then
			warned = true
			peer:report(`Infinite yield possible on '{self:GetFullName()}:WaitForChild("{name}")'`)
		end
		peer:pause(0)
	end
end
method["Instance.IsDescendantOf"] = function(self, ancestor)
	return self ~= ancestor and Peer.under(self, ancestor)
end
method["Instance.Destroy"] = function(self)
	self._i.peer:destroy(self)
end
method["Instance.Clone"] = function(self)
	return self._i.peer:clone(self)
end

local ATTRIBUTE_TYPES = {}
for _, name in
	{ "string", "boolean", "number", "UDim", "UDim2", "Color3", "Vector2", "Vector3", "CFrame", "Rect", "Font" }
do
	ATTRIBUTE_TYPES[name] = true
end
local function attributeName(name: string)
	if #name == 0 or #name > 100 or string.find(name, "[^%w_%-%./]") or string.sub(name, 1, 3) == "RBX" then
		error(`"{name}" is not a valid attribute name`, 4)
	end
end
method["Instance.GetAttribute"] = function(self, name)
	attributeName(name)
	return self._i.attributes[name]
end
method["Instance.SetAttribute"] = function(self, name, v)
	attributeName(name)
	if v ~= nil and not ATTRIBUTE_TYPES[Values.typeof(v)] then
		error(`{Values.describe(v)} is not a supported attribute type`, 3)
	end
	local i = self._i
	if i.attributes[name] ~= v then
		i.attributes[name] = v
		i.peer:changed(i, "attribute", name, v)
		Peer.notify(self, `Attribute:{name}`)
	end
end
method["Instance.GetAttributeChangedSignal"] = function(self, name)
	return Peer.signalOf(self, `Attribute:{name}`)
end

-- DataModel ---------------------------------------------------------------------------------------

method["ServiceProvider.GetService"] = function(self, name)
	return self._i.peer:service(name)
end
method["DataModel.IsLoaded"] = function(self)
	return self._i.peer.loaded == true
end

-- Parts -------------------------------------------------------------------------------------------

local function assemblyOf(i: any): any
	return i.peer.physics:assembly(i)
end
local function mine(peer: any, root: any): boolean
	if peer.isServer then
		return root.owner == nil
	elseif not root.id then
		return true -- made on this client, nobody else knows it
	end
	return root.owner ~= nil and root.owner == peer.client.userId
end
Services.mine = mine

local function refile(name: string)
	set[`BasePart.{name}`] = function(_, i, v)
		i.props[name] = v
		i.assembly = nil
		i.peer.physics.topology += 1
		i.peer.physics:file(i)
	end
end
refile("CanCollide")
refile("CanQuery")
set["Part.Shape"] = function(_, i, v)
	i.props.Shape = v
	i.peer.physics:file(i)
end
set["BasePart.Size"] = function(_, i, v)
	-- The engine clamps silently; then the part is not where the layout wants it.
	for _, x in { v.x, v.y, v.z } do
		if x < 0.05 - 1e-6 or x > 2048 then
			error(`{i.class}.Size {v}: outside 0.05..2048 studs, the engine would clamp it`, 3)
		end
	end
	i.props.Size = v
	i.peer.physics.topology += 1
	i.peer.physics:file(i)
end
for _, name in { "Massless", "RootPriority", "CustomPhysicalProperties" } do
	set[`BasePart.{name}`] = function(_, i, v)
		i.props[name] = v
		i.peer.physics.topology += 1
	end
end
set["BasePart.Anchored"] = function(_, i, v)
	i.props.Anchored = v
	i.peer.physics:anchored(i)
end
set["BasePart.CFrame"] = function(_, i, v)
	if i.inWorld and i.welded then
		error("stand-in: CFrame of a welded part is not modelled, use PivotTo", 3)
	end
	i.peer.physics:move(i, v)
end
set["BasePart.Position"] = function(_, i, v)
	local cf = value(i, "CFrame")
	set["BasePart.CFrame"](nil, i, cf + (v - cf._p))
end
get["BasePart.Position"] = function(_, i)
	return value(i, "CFrame")._p
end
get["BasePart.AssemblyRootPart"] = function(_, i)
	return assemblyOf(i).root.instance
end
get["BasePart.AssemblyMass"] = function(_, i)
	return assemblyOf(i).mass
end
get["BasePart.AssemblyCenterOfMass"] = function(_, i)
	return value(assemblyOf(i).root, "CFrame")._p -- the only massive part
end
for property, field in { AssemblyLinearVelocity = "lin", AssemblyAngularVelocity = "ang" } do
	get[`BasePart.{property}`] = function(_, i)
		return assemblyOf(i).motion[field]
	end
	set[`BasePart.{property}`] = function(_, i, v)
		local a = assemblyOf(i)
		if i.inWorld and not a.anchored and not mine(i.peer, a.root) then
			error(`{property} is set on the {i.peer.name}, but another machine owns the assembly and overwrites it`, 3)
		end
		a.motion[field] = v
	end
end
get["BasePart.ReceiveAge"] = function(_, i)
	local a = assemblyOf(i)
	if a.anchored or mine(i.peer, a.root) then
		return 0
	end
	return math.max(1 / 60, i.peer.clock.t - (a.root.received or 0))
end
method["BasePart.GetVelocityAtPosition"] = function(self, position)
	local a = assemblyOf(self._i)
	return a.motion.lin + vector.cross(a.motion.ang, position - value(a.root, "CFrame")._p)
end
method["BasePart.GetClosestPointOnSurface"] = function(self, position)
	local i = self._i
	local shape: any = { kind = Physics.kind(i) }
	Geometry.place(shape, value(i, "CFrame"), value(i, "Size"))
	local _, point = Geometry.closest(shape, position)
	return point
end
method["BasePart.SetNetworkOwner"] = function(self, player)
	local i = self._i
	if not i.peer.isServer then
		error("Network Ownership API can only be called from the Server", 3)
	elseif not i.inWorld then
		error("Can only call Network Ownership API on a part that is descendent of Workspace", 3)
	end
	local a = assemblyOf(i)
	if a.anchored then
		error("Network Ownership API cannot be called on Anchored parts or parts welded to Anchored parts", 3)
	end
	i.peer.network:owner(a, if player then player.UserId else nil)
end

local function pivotOf(instance: any): any
	local i = instance._i
	if i.class == "Model" then
		local primary = i.props.PrimaryPart
		if not primary then
			error("stand-in: pivot of a model without PrimaryPart is not modelled", 3)
		end
		return value(primary._i, "CFrame")
	end
	return value(i, "CFrame")
end
method["PVInstance.GetPivot"] = pivotOf
method["PVInstance.PivotTo"] = function(self, target)
	local peer = self._i.peer
	local delta = target * pivotOf(self):Inverse()
	local primary = self._i.props.PrimaryPart
	Peer.walk(self, function(item)
		local i = item._i
		if i.desc.is.BasePart then
			-- The engine keeps the pivot exact, so that rounding errors do not add up call by call.
			peer.physics:move(i, if item == primary or item == self then target else delta * value(i, "CFrame"))
			peer:changed(i, "property", "CFrame", i.props.CFrame)
		end
	end)
end
method["Model.AddPersistentPlayer"] = function(self, player)
	if not self._i.peer.isServer then
		error("AddPersistentPlayer can only be called on the server", 3)
	elseif self.ModelStreamingMode.Name ~= "PersistentPerPlayer" then
		error("AddPersistentPlayer needs ModelStreamingMode.PersistentPerPlayer", 3)
	elseif not player then
		error("AddPersistentPlayer without a player", 3)
	end
end

method["Player.RequestStreamAroundAsync"] = function(self, position, timeOut)
	local network = self._i.peer.network
	if not self._i.peer.isServer then
		error("stand-in: RequestStreamAroundAsync is used on the server", 3)
	end
	for _, client in network.clients do
		if client.player == self and network.streaming then
			local focus = self.ReplicationFocus
			table.insert(network.requested, { p = position, focus = if focus then focus.Position else position })
			Streaming.request(network, client, position, timeOut or 0)
		end
	end
end

-- World queries -----------------------------------------------------------------------------------

get["Workspace.Terrain"] = function(_, i)
	local physics = i.peer.physics
	if not physics.terrainPart then
		physics.terrainPart = i.peer:create("Terrain")
		physics.terrainPart._i.parent = i.peer.workspace
	end
	return physics.terrainPart
end
method["Terrain.SetMaterialColor"] = function() end
method["Terrain.WriteVoxelChannels"] = function(self, region, resolution, channels)
	if resolution ~= 4 then
		error("WriteVoxelChannels: resolution must be 4", 3)
	elseif not self._i.peer.isServer then
		error("stand-in: terrain is written by the server", 3)
	end
	local peer = self._i.peer
	peer.work = (if peer.workFrame == peer.clock.frame then peer.work else 0) + (peer.writeTime or 0)
	peer.workFrame = peer.clock.frame
	Terrain.write(self._i.peer.physics.terrain, region._low, region._high - region._low, channels, Values.enums)
end
method["WorldRoot.Raycast"] = function(self, origin, direction, params)
	return self._i.peer.physics:raycast(origin, direction, params)
end
method["WorldRoot.Spherecast"] = function(self, origin, radius, direction, params)
	if radius > 256 or vector.magnitude(direction) > 1024 then
		error("Spherecast: radius is limited to 256 and direction to 1024 studs", 3)
	end
	return self._i.peer.physics:spherecast(origin, radius, direction, params)
end
method["WorldRoot.GetPartBoundsInRadius"] = function(self, center, radius, params)
	local pad, out = vector.one * radius, {}
	local accept = Physics.filter(params)
	local limit = if params and params.MaxParts > 0 then params.MaxParts else math.huge
	for _, shape in Geometry.near(self._i.peer.physics.index, center - pad, center + pad) do
		-- bounds: every shape counts as its box
		local kind = shape.kind
		shape.kind = "Block"
		local distance = Geometry.closest(shape, center)
		shape.kind = kind
		if distance <= radius and accept(shape.part) and #out < limit then
			table.insert(out, shape.part)
		end
	end
	return out
end
-- Shared by all machines, unlike os.clock
method["Workspace.GetServerTimeNow"] = function(self)
	return 1_700_000_000 + self._i.peer.clock.t
end

method["Instance.FindFirstChildOfClass"] = function(self, class)
	for _, child in self:GetChildren() do
		if child.ClassName == class then
			return child
		end
	end
	return nil
end
method["WorldRoot.GetPartBoundsInBox"] = function(self, frame, size, params)
	local box: any = {}
	Geometry.place(box, frame, size)
	local out, accept = {}, Physics.filter(params)
	local limit = if params and params.MaxParts > 0 then params.MaxParts else math.huge
	for _, shape in Geometry.near(self._i.peer.physics.index, box.low, box.high) do
		if accept(shape.part) and #out < limit and Geometry.overlap(box, shape) then
			table.insert(out, shape.part)
		end
	end
	return out
end
method["WorldRoot.BulkMoveTo"] = function(self, parts, frames)
	if #parts ~= #frames then
		error(`BulkMoveTo: {#parts} parts, but {#frames} CFrames`, 3)
	end
	for k, part in parts do
		local cf = frames[k]
		if not (vector.dot(cf._p, cf._p) < math.huge and cf._r == cf._r and cf._u == cf._u) then
			error(`BulkMoveTo: CFrame {k} is not finite`, 3)
		elseif part._i.destroyed then
			error(`BulkMoveTo: part {k} is destroyed`, 3)
		end
		self._i.peer.physics:move(part._i, cf)
	end
end

-- Services ----------------------------------------------------------------------------------------

method["CollectionService.AddTag"] = function(self, instance, tag)
	local i, peer = instance._i, self._i.peer
	if not i.tags[tag] then
		i.tags[tag] = true
		if i.inGame then
			peer:tagChanged(instance, tag, true)
			peer:changed(i, "tag", tag, true)
		end
	end
end
method["CollectionService.GetTagged"] = function(self, tag)
	return table.clone(self._i.peer.tagged[tag] or {})
end
method["CollectionService.HasTag"] = function(_, instance, tag)
	return instance._i.tags[tag] == true
end
method["CollectionService.GetInstanceAddedSignal"] = function(self, tag)
	return self._i.peer:tagSignal("added", tag)
end
method["CollectionService.GetInstanceRemovedSignal"] = function(self, tag)
	return self._i.peer:tagSignal("removed", tag)
end

method["Players.GetPlayers"] = function(self)
	return table.clone(self._i.children)
end
get["Players.LocalPlayer"] = function(_, i)
	return i.peer.localPlayer
end

local function clientOnly(what: string)
	return function(_, i)
		if i.peer.isServer then
			error(`{what} can only be used on the client`, 3)
		end
	end
end
for _, name in { "RenderStepped", "PreRender" } do
	get[`RunService.{name}`] = clientOnly(`RunService.{name}`)
end
method["RunService.IsServer"] = function(self)
	return self._i.peer.isServer
end
method["RunService.IsClient"] = function(self)
	return not self._i.peer.isServer
end
method["RunService.BindToRenderStep"] = function(self, name, priority, f)
	local peer = self._i.peer
	clientOnly("RunService:BindToRenderStep")(self, self._i)
	if peer.renderSteps[name] then
		peer:report(`BindToRenderStep "{name}" is bound twice`)
	end
	peer.renderSteps[name] = { priority = priority, callback = f }
end
method["RunService.UnbindFromRenderStep"] = function(self, name)
	self._i.peer.renderSteps[name] = nil
end

method["GuiService.SetGameplayPausedNotificationEnabled"] = function(self, enabled)
	self._i.peer.pauseNotice = enabled
end
get["GuiService.ReducedMotionEnabled"] = function(_, i)
	return i.peer.config.reducedMotion == true
end
get["UserInputService.PreferredInput"] = function(_, i)
	return Values.enums.PreferredInput[i.peer.config.input or "Touch"]
end
get["UserInputService.TouchEnabled"] = function(_, i)
	return (i.peer.config.input or "Touch") == "Touch" or i.peer.config.touch == true
end
get["UserInputService.MouseEnabled"] = function(_, i)
	return i.peer.config.input == "KeyboardAndMouse"
end
get["Workspace.CurrentCamera"] = function(_, i)
	local peer = i.peer
	if not peer.camera then
		if peer.isServer then
			return nil
		end
		peer.camera = peer:create("Camera")
		peer:setParent(peer.camera, peer.workspace)
	end
	return peer.camera
end

-- Data stores: rig.server.config.store = "ok" (default) | "refused" (no API access) | "silent" (never answers)
local STORE_DELAY = 0.15 -- s, made up
local function plain(item: any, path: string): any
	local kind = type(item)
	if kind == "table" then
		local out = {}
		local list = #item > 0
		for key, v in item do
			if type(key) ~= (if list then "number" else "string") then
				error(`DataStore: mixed or non-text keys at {path}`, 0)
			end
			out[key] = plain(v, `{path}.{key}`)
		end
		return out
	elseif
		kind == "string"
		or kind == "boolean"
		or (kind == "number" and item == item and math.abs(item) < math.huge)
	then
		return item
	end
	error(`DataStore: cannot store {kind} at {path}`, 0)
end
method["DataStoreService.GetDataStore"] = function(self, name)
	local peer = self._i.peer
	peer.stores = peer.stores or {}
	local store = peer:create("DataStore")
	peer.stores[name] = peer.stores[name] or {}
	store._i.entries = peer.stores[name]
	return store
end
method["GlobalDataStore.UpdateAsync"] = function(self, key, transform)
	local peer = self._i.peer
	peer:pause(STORE_DELAY)
	local mode = peer.config.store or "ok"
	if mode == "refused" then
		error("stand-in: data store access refused", 0)
	elseif mode == "silent" then
		coroutine.yield()
	end
	local entries = self._i.entries
	local entry = entries[key]
	local info = nil
	if entry then
		info = peer:create("DataStoreKeyInfo")
		info._i.users = entry.users
	end
	local new, users = transform(if entry then plain(entry.value, key) else nil, info)
	if new ~= nil then
		entries[key] = { value = plain(new, key), users = users or {} }
	end
	peer:pause(STORE_DELAY)
	return new, info
end
method["DataStoreKeyInfo.GetUserIds"] = function(self)
	return table.clone(self._i.users)
end
local guids = 0
method["HttpService.GenerateGUID"] = function(_, wrap)
	guids += 1
	local text = string.format("%08X-0000-4000-8000-%012X", guids, guids)
	return if wrap == false then text else `\{{text}\}`
end
method["DataModel.BindToClose"] = function(self, callback)
	local peer = self._i.peer
	peer.closing = peer.closing or {}
	table.insert(peer.closing, callback)
end
method["Player.Kick"] = function(self, message)
	local peer = self._i.peer
	peer.kicked = peer.kicked or {}
	peer.kicked[self.UserId] = message or ""
end

-- Remote events
local function remote(name: string, toServer: boolean, everyone: boolean)
	local function send(self, ...)
		local peer = self._i.peer
		if peer.isServer == toServer then
			error(`{name} can only be called from the {if toServer then "client" else "server"}`, 0)
		end
		local network = peer.network
		if toServer then
			network:remote(peer.client, self, true, ...)
		elseif everyone then
			for _, client in network.clients do
				network:remote(client, self, false, ...)
			end
		else
			local player = ...
			for _, client in network.clients do
				if client.player == player then
					network:remote(client, self, false, select(2, ...))
				end
			end
		end
	end
	return function(...)
		local ok, problem = pcall(send, ...)
		if not ok then
			error(`{name}: {problem}`, 3) -- names the line of the game code
		end
	end
end
for _, class in { "RemoteEvent", "UnreliableRemoteEvent" } do
	method[`{class}.FireServer`] = remote("FireServer", true, false)
	method[`{class}.FireClient`] = remote("FireClient", false, false)
	method[`{class}.FireAllClients`] = remote("FireAllClients", false, true)
	get[`{class}.OnServerEvent`] = function(_, i)
		if not i.peer.isServer then
			error("OnServerEvent can only be used on the server", 3)
		end
	end
	get[`{class}.OnClientEvent`] = clientOnly("OnClientEvent")
end

-- Gui: size and place ------------------------------------------------------------------------------

export type Box = { x: number, y: number, w: number, h: number, scale: number }

function Services.box(gui: any): Box
	local i = gui._i
	local peer = i.peer
	local viewport = peer.config.viewport or { 844, 390 }
	if i.class == "ScreenGui" then
		-- Notch and top bar of the phone; the origin is the corner of the inset area.
		local inset = peer.config.insets or { 0, 0, 0, 0 }
		if gui.IgnoreGuiInset or gui.ScreenInsets.Name == "None" then
			return { x = -inset[1], y = -inset[2], w = viewport[1], h = viewport[2], scale = 1 }
		end
		return {
			x = 0,
			y = 0,
			w = viewport[1] - inset[1] - inset[3],
			h = viewport[2] - inset[2] - inset[4],
			scale = 1,
		}
	elseif not i.desc.is.GuiObject or not i.parent then
		error(`stand-in: layout of {i.class} is not modelled`)
	end
	local parent = Services.box(i.parent)
	if i.parent._i.class == "ScrollingFrame" then
		-- Children are laid out on the canvas, which is at least as large as the window.
		local list = i.parent
		local canvas, at = list.CanvasSize, list.CanvasPosition
		local w = math.max(parent.w, parent.w * canvas.X.Scale + canvas.X.Offset * parent.scale)
		local h = math.max(parent.h, parent.h * canvas.Y.Scale + canvas.Y.Offset * parent.scale)
		parent = { x = parent.x - at.X, y = parent.y - at.Y, w = w, h = h, scale = parent.scale }
	end
	local own = 1
	for _, child in i.children do
		if child._i.class == "UIScale" then
			own = child.Scale
		elseif child._i.desc.is.UILayout or child._i.desc.is.UIConstraint then
			error(`stand-in: {child._i.class} is not modelled`)
		end
	end
	local size, position, anchor = gui.Size, gui.Position, gui.AnchorPoint
	local w = (parent.w * size.X.Scale + size.X.Offset * parent.scale) * own
	local h = (parent.h * size.Y.Scale + size.Y.Offset * parent.scale) * own
	return {
		x = parent.x + parent.w * position.X.Scale + position.X.Offset * parent.scale - anchor.X * w,
		y = parent.y + parent.h * position.Y.Scale + position.Y.Offset * parent.scale - anchor.Y * h,
		w = w,
		h = h,
		scale = parent.scale * own,
	}
end
get["GuiBase2d.AbsoluteSize"] = function(self)
	local box = Services.box(self)
	return Services.G.Vector2.new(box.w, box.h)
end
get["GuiBase2d.AbsolutePosition"] = function(self)
	local box = Services.box(self)
	return Services.G.Vector2.new(box.x, box.y)
end

function Services.visible(gui: any): boolean
	local at = gui
	while at and at._i.desc.is.GuiObject do
		if not at.Visible then
			return false
		end
		at = at._i.parent
	end
	return at ~= nil and at._i.class == "ScreenGui" and at.Enabled and at._i.inGame
end

-- Is the point inside every window that clips the item?
local function unclipped(gui: any, x: number, y: number): boolean
	local at = gui._i.parent
	while at and at._i.desc.is.GuiObject do
		if at._i.class == "ScrollingFrame" then
			local box = Services.box(at)
			if x < box.x or x > box.x + box.w or y < box.y or y > box.y + box.h then
				return false
			end
		end
		at = at._i.parent
	end
	return true
end

-- Touch: phase "Begin" | "Change" | "End"; returns the InputObject of the finger.
function Services.touch(peer: any, phase: string, x: number, y: number, finger: any?): any
	local input = finger
	if not input then
		input = peer:create("InputObject")
		input._i.props.UserInputType = Values.enums.UserInputType.Touch
		input._i.props.KeyCode = Values.enums.KeyCode.Unknown
		-- topmost button under the finger
		local gui = peer:service("Players").LocalPlayer.PlayerGui
		local screens = {}
		for _, screen in gui:GetChildren() do
			if screen._i.class == "ScreenGui" then
				table.insert(screens, screen)
			end
		end
		table.sort(screens, function(a, b)
			return a.DisplayOrder < b.DisplayOrder
		end)
		local items = {}
		for _, screen in screens do
			table.move(screen:GetDescendants(), 1, #screen:GetDescendants(), #items + 1, items)
		end
		for _, item in items do
			if item._i.desc.is.GuiButton and item.Active and Services.visible(item) and unclipped(item, x, y) then
				local box = Services.box(item)
				if x >= box.x and x <= box.x + box.w and y >= box.y and y <= box.y + box.h then
					input._i.target = item
				end
			end
		end
	end
	input._i.props.Position = vector.create(x, y, 0)
	input._i.props.UserInputState = Values.enums.UserInputState[phase]
	local event = if phase == "Begin" then "InputBegan" elseif phase == "End" then "InputEnded" else "InputChanged"
	local target = input._i.target
	local service = peer:service("UserInputService")
	Peer.notify(service, event, input, target ~= nil)
	if target then
		Peer.notify(target, event, input)
		if phase == "End" and Services.visible(target) then
			local box = Services.box(target)
			if x >= box.x and x <= box.x + box.w and y >= box.y and y <= box.y + box.h then
				Peer.notify(target, "Activated", input, 1)
			end
		end
	end
	return input
end

-- Input Action System ------------------------------------------------------------------------------

function Services.key(peer: any, name: string, down: boolean)
	peer.keys = peer.keys or {}
	peer.keys[Values.enums.KeyCode[name] or error(name)] = down or nil
	for _, context in peer.game:GetDescendants() do
		if context._i.class == "InputContext" and context.Enabled then
			for _, action in context:GetChildren() do
				local before = action._i.state
				local now = action:GetState()
				action._i.state = now
				if action.Type.Name == "Bool" and before ~= now and (before or now) then
					Peer.notify(action, if now then "Pressed" else "Released")
				end
			end
		end
	end
end
method["InputAction.GetState"] = function(self)
	local peer = self._i.peer
	local keys = peer.keys or {}
	local kind = self.Type.Name
	local x, y = 0, 0
	for _, binding in self._i.children do
		if binding._i.class == "InputBinding" then
			if keys[binding.KeyCode] then
				x = 1
			end
			x += (if keys[binding.Right] then 1 else 0) - (if keys[binding.Left] then 1 else 0)
			y += (if keys[binding.Up] then 1 else 0) - (if keys[binding.Down] then 1 else 0)
		end
	end
	if kind == "Bool" then
		return x > 0
	elseif kind == "Direction1D" then
		return math.clamp(x + y, -1, 1)
	elseif kind == "Direction2D" then
		return Services.G.Vector2.new(math.clamp(x, -1, 1), math.clamp(y, -1, 1))
	end
	error(`stand-in: InputActionType {kind} is not modelled`, 3)
end

-- Meshes ------------------------------------------------------------------------------------------

method["EncodingService.Base64Decode"] = function(_, input)
	local text = string.gsub(buffer.tostring(input), "=+$", "")
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local out = buffer.create(#text * 3 // 4)
	local bits, count, at = 0, 0, 0
	for i = 1, #text do
		local index = string.find(alphabet, string.sub(text, i, i), 1, true)
		if not index then
			error("Base64Decode: invalid input", 3)
		end
		bits = bits % 65536 * 64 + index - 1
		count += 6
		if count >= 8 then
			count -= 8
			if at < buffer.len(out) then
				buffer.writeu8(out, at, bits // 2 ^ count % 256)
				at += 1
			end
		end
	end
	return out
end
-- config.mesh: "ok" (default), "refused" (API disabled), "budget" (nil), "live" (no opaque content)
method["AssetService.CreateEditableMesh"] = function(self)
	local peer = self._i.peer
	local mode = peer.config.mesh or "ok"
	if mode == "refused" then
		error("stand-in: EditableMesh is refused (Allow Mesh / Image APIs is off)", 3)
	elseif mode == "budget" then
		return nil
	end
	if peer.config.meshFailure and peer.config.meshFailure() then
		return nil -- the budget ends here
	end
	local mesh = peer:create("EditableMesh")
	mesh._i.lists = {}
	mesh._i.kindOf = {}
	mesh._i.place = {} -- of an id in its list
	peer.meshes = (peer.meshes or 0) + 1
	return mesh
end
local ELEMENT = { Vertex = "Vector3", Normal = "Vector3", UV = "Vector2", Color = "Color3", Face = "table" }
method["EditableMesh.BatchAdd"] = function(self, attribute, data)
	local i, kind = self._i, attribute.Name
	local expected = ELEMENT[kind] or error(`stand-in: BatchAdd {kind} is not modelled`, 3)
	local ids = {}
	for k, item in data do
		if Values.typeof(item) ~= expected then
			error(`EditableMesh:BatchAdd({kind}): item {k} must be {expected}, got {Values.describe(item)}`, 3)
		elseif kind == "Face" then
			if #item ~= 3 then
				error(`EditableMesh:BatchAdd(Face): item {k} needs three vertex ids`, 3)
			end
			for _, id in item do
				if i.kindOf[id] ~= "Vertex" then
					error(`EditableMesh:BatchAdd(Face): {tostring(id)} is not a vertex id`, 3)
				end
			end
		end
		local id = Peer.newId()
		i.kindOf[id] = kind
		i.place[id] = k
		ids[k] = id
	end
	i.lists[kind] = (i.lists[kind] or 0) + #data
	if kind == "Vertex" then
		i.points = data
	elseif kind == "Normal" then
		i.normals = data
	elseif kind == "Face" then
		i.faces = data
	end
	if (i.lists.Vertex or 0) > 60000 or (i.lists.Face or 0) > 20000 then
		error("EditableMesh: more than 60,000 vertices or 20,000 triangles", 3)
	end
	return ids
end
method["EditableMesh.BatchSetFaceAttributes"] = function(self, faces, attributes)
	local i = self._i
	if #faces ~= #attributes then
		error(`BatchSetFaceAttributes: {#faces} faces, but {#attributes} entries`, 3)
	end
	local kind
	for k, face in faces do
		if i.kindOf[face] ~= "Face" or #attributes[k] ~= 3 then
			error(`BatchSetFaceAttributes: entry {k} is not a face with three ids`, 3)
		end
		for _, id in attributes[k] do
			kind = kind or i.kindOf[id]
			if kind == nil or kind == "Vertex" or kind == "Face" or i.kindOf[id] ~= kind then
				error(`BatchSetFaceAttributes: {tostring(id)} is not an id of one face attribute`, 3)
			end
		end
	end
	if kind == "Normal" then
		i.creases = 0 -- corners with a normal of their own
		for k, ids in attributes do
			for c, id in ids do
				i.creases += if i.place[id] == i.place[i.faces[k][c]] then 0 else 1
			end
		end
	end
	i.set = i.set or {}
	i.set[kind] = true
end
method["EditableMesh.RemoveUnused"] = function()
	return {}
end
method["EditableMesh.Destroy"] = function(self)
	self._i.peer.meshes -= 1
	self._i.destroyed = true
end
method["AssetService.CreateDataModelContentAsync"] = function(self, content)
	local peer = self._i.peer
	peer:pause(0)
	if content.SourceType.Name ~= "Object" then
		error("CreateDataModelContentAsync needs content of an EditableMesh or EditableImage", 3)
	elseif peer.config.mesh == "live" then
		return Values.enums.CreateContentResult.StorageLimitExceeded, Services.G.Content.none
	end
	return Values.enums.CreateContentResult.Success, Values.opaqueContent(content.Object)
end
method["AssetService.CreateMeshPartAsync"] = function(self, content, options)
	local peer = self._i.peer
	peer:pause(0)
	for key, v in options or {} do
		if
			(key ~= "CollisionFidelity" and key ~= "RenderFidelity" and key ~= "FluidFidelity")
			or not Values.is(v, `Enum{key}`)
		then
			error(`CreateMeshPartAsync: option {key} = {Values.describe(v)}`, 3)
		end
	end
	local mesh = content.Object
	if not mesh or mesh._i.class ~= "EditableMesh" or mesh._i.destroyed then
		error("CreateMeshPartAsync: content without a mesh", 3)
	end
	local low, high = vector.one * math.huge, vector.one * -math.huge
	for _, p in mesh._i.points do
		low, high = vector.min(low, p), vector.max(high, p)
	end
	local part = peer:create("MeshPart")
	part._i.props.Size = vector.max(high - low, vector.one * 0.001)
	part._i.triangles = mesh._i.lists.Face
	part._i.points, part._i.normals = mesh._i.points, mesh._i.normals -- what a player would see
	part._i.creases = mesh._i.creases
	return part
end

function Services.setup(place: any)
	Services.api, Services.G = place.api, place.G
end

return Services
