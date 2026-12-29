--!nonstrict
--[[
	Headless stand-in, NOT Roblox: copies the server's data model to every client and carries remote events, ownership
	and motion, all delayed by `latency`. Reliable traffic keeps its order; unreliable traffic arrives out of order and
	is partly lost (fixed pattern, so that runs repeat exactly).
	Terrain streams if `streaming` is set (Streaming.luau).
	Not modelled: bandwidth limits, interpolation of remote motion.
]]
local Peer = require("./Peer")
local Physics = require("./Physics")
local Streaming = require("./Streaming")
local Values = require("./Values")

local Network = {}
Network.__index = Network

local BATCH = 700 -- instances a client receives per frame while it joins
local MOTION = 2 -- frames between motion packets
local UNRELIABLE_LIMIT = 1000 -- bytes, engine reference

function Network.new(clock: any, server: any): any
	local self = setmetatable({
		latency = 0.05, -- s each way
		lateParts = nil, -- s the parts of a wreck come after its model, as streaming may do
		streaming = nil, -- { rate = regions per s, target = studs?, min = studs? }, set before a client joins
		lateArea = nil, -- { name = persistent model, delay = s } that arrives late at clients who join
		requested = {}, -- places of RequestStreamAroundAsync and of the focus at that time, studs
		clock = clock,
		server = server,
		clients = {},
		sent = {},
		dropped = 0,
	}, Network)
	server.entered = function(_, instance)
		if self:replicates(instance) then
			local whole = self:snapshot(instance)
			if self.lateParts and instance._i.parent._i.props.Name == "TrafficWrecks" then
				local parts = table.move(whole.list, 2, #whole.list, 1, {})
				self:broadcast({ kind = "create", list = { whole.list[1] } })
				for _, client in self.clients do
					self:send(client, { kind = "create", list = table.clone(parts) }, false, self.lateParts)
				end
				return
			end
			self:broadcast(whole)
		end
	end
	server.leaving = function(_, instance)
		if instance._i.id then
			self:broadcast({ kind = "remove", id = instance._i.id })
		end
	end
	server.changed = function(_, inner, what, key, v)
		if inner.id and inner.inGame and self:replicates(inner.instance) then
			self:broadcast({ kind = what, id = inner.id, key = key, value = v })
		end
	end
	return self
end

function Network.replicates(self: any, instance: any): boolean
	local at = instance
	while at._i.parent and at._i.parent ~= self.server.game do
		at = at._i.parent
	end
	return at._i.class == "Workspace" or at._i.class == "ReplicatedStorage"
end

function Network.send(self: any, client: any, message: any, toServer: boolean?, delay: number?)
	local queue = if toServer then client.up else client.down
	message.at = self.clock.t + self.latency + (delay or 0)
	table.insert(queue, message)
end

function Network.broadcast(self: any, message: any)
	for _, client in self.clients do
		self:send(client, table.clone(message))
	end
end

-- Flat copy of a subtree, parents first
function Network.snapshot(self: any, instance: any): any
	local list = {}
	Peer.walk(instance, function(item)
		local i = item._i
		i.id = i.id or Peer.newId()
		self.server.byId[i.id] = item
		table.insert(list, {
			id = i.id,
			class = i.class,
			parent = i.parent._i.id,
			props = table.clone(i.props),
			attributes = table.clone(i.attributes),
			tags = table.clone(i.tags),
		})
	end)
	return { kind = "create", list = list }
end

-- Remote arguments --------------------------------------------------------------------------------

local function copy(argument: any, from: any, to: any, path: string): (any, number)
	local kind = Values.typeof(argument)
	if kind == "function" or kind == "thread" then
		error(`{path}: a {kind} cannot be sent through a remote event`, 0)
	elseif kind == "RBXScriptSignal" or kind == "RBXScriptConnection" or kind == "RaycastParams" then
		error(`{path}: {kind} cannot be sent through a remote event`, 0)
	elseif kind == "Instance" then
		local i = argument._i
		if i.peer ~= from then
			error(`{path}: instance of another data model`, 0)
		elseif not i.id then
			error(`{path}: {argument:GetFullName()} exists only on the {from.name}, the receiver gets nil`, 0)
		end
		local other = to.byId[i.id]
		return other, 8
	elseif kind == "buffer" then
		local new = buffer.create(buffer.len(argument))
		buffer.copy(new, 0, argument)
		return new, buffer.len(argument)
	elseif kind == "string" then
		return argument, #argument
	elseif kind == "number" then
		if argument ~= argument then
			error(`{path}: NaN`, 0)
		end
		return argument, 9
	elseif kind == "table" then
		if getmetatable(argument) then
			error(`{path}: a metatable is lost in a remote event`, 0)
		end
		local new, size, numbers, strings = {}, 2, 0, 0
		for k, v in argument do
			if type(k) == "number" then
				numbers += 1
				if k ~= k or k % 1 ~= 0 or k < 1 then
					error(`{path}: index {k} cannot be sent through a remote event`, 0)
				end
			elseif type(k) == "string" then
				strings += 1
			else
				error(`{path}: {Values.typeof(k)} keys cannot be sent through a remote event`, 0)
			end
			local bytes
			new[k], bytes = copy(v, from, to, `{path}[{k}]`)
			size += bytes + (if type(k) == "string" then #k else 0)
		end
		if numbers > 0 and strings > 0 then
			error(`{path}: mixed table, the string keys are lost in a remote event`, 0)
		elseif numbers ~= #argument then
			error(`{path}: array with gaps is cut off in a remote event`, 0)
		end
		return new, size
	end
	return argument, 13
end
Network.copy = copy

function Network.remote(self: any, client: any, instance: any, toServer: boolean, ...: any)
	local i = instance._i
	local from = if toServer then client.peer else self.server
	local to = if toServer then self.server else client.peer
	local unreliable = i.class == "UnreliableRemoteEvent"
	if not i.id then
		error(`{instance:GetFullName()} exists only on the {from.name}`, 0)
	end
	local arguments, size = table.pack(...), 0
	for k = 1, arguments.n do
		-- instances are looked up on arrival, everything else is copied now
		local _, bytes = copy(arguments[k], from, to, `{instance.Name} argument {k}`)
		size += bytes
	end
	if unreliable and size > UNRELIABLE_LIMIT then
		error(`{instance.Name}: {size} bytes are too much for an unreliable event`, 0)
	end
	local key = `{instance.Name} {if toServer then "up" else "down"}`
	local count = (self.sent[key] or 0) + 1
	self.sent[key] = count
	if unreliable and count % 11 == 0 then
		self.dropped += 1
		return
	end
	local frozen = {}
	for k = 1, arguments.n do
		local v = arguments[k]
		frozen[k] = if Values.typeof(v) == "Instance" then { ref = v._i.id } else { v = (copy(v, from, to, "")) }
	end
	self:send(client, {
		kind = "event",
		id = i.id,
		arguments = frozen,
		count = arguments.n,
		unreliable = unreliable,
	}, toServer, if unreliable and count % 5 == 0 then 0.08 else 0)
end

local function deliver(peer: any, message: any, player: any)
	local remote = peer.byId[message.id]
	if not remote or remote._i.destroyed then
		return
	end
	local list = {}
	for k = 1, message.count do
		local a = message.arguments[k]
		list[k] = if a.ref then peer.byId[a.ref] else a.v
	end
	local signal = Peer.signalOf(remote, if player then "OnServerEvent" else "OnClientEvent")
	if player then
		table.insert(list, 1, player)
	end
	local count = message.count + (if player then 1 else 0)
	if #signal._list == 0 then
		if not message.unreliable then
			signal._queue = signal._queue or {}
			local packed: any = list
			packed.n = count
			table.insert(signal._queue, packed)
		end
		return
	end
	peer:fire(signal, table.unpack(list, 1, count))
end

-- Clients -----------------------------------------------------------------------------------------

local function applyValue(peer: any, instance: any, key: string, v: any)
	local i = instance._i
	if Values.typeof(v) == "Instance" then
		local own = v._i.id and peer.byId[v._i.id]
		if not own then
			peer.missing[v._i] = peer.missing[v._i] or {}
			table.insert(peer.missing[v._i], { instance, key })
			return
		end
		v = own
	end
	if key == "CFrame" then
		peer.physics:move(i, v)
	else
		i.props[key] = v
		if i.desc.is.BasePart then
			if key == "Anchored" then
				peer.physics:anchored(i)
			elseif key == "Size" or key == "CanCollide" or key == "CanQuery" or key == "Shape" then
				peer.physics:file(i)
			end
		elseif i.class == "WeldConstraint" then
			peer.physics.topology += 1
		end
	end
	Peer.notify(instance, `Changed:{key}`)
	Peer.notify(instance, "Changed", key)
end

local function apply(self: any, client: any, message: any)
	local peer = client.peer
	local kind = message.kind
	if kind == "event" then
		deliver(peer, message, nil)
		return
	elseif kind == "create" then
		for _, item in message.list do
			local parent = peer.byId[item.parent]
			if parent and not peer.byId[item.id] then
				local instance = peer:create(item.class)
				local i = instance._i
				i.id = item.id
				i.tags, i.attributes = item.tags, item.attributes
				peer.byId[item.id] = instance
				i.props = {}
				for key, v in item.props do
					applyValue(peer, instance, key, v)
				end
				local waiting = self.server.byId[item.id]
				local serverInner = waiting and waiting._i
				if serverInner and peer.missing[serverInner] then
					for _, entry in peer.missing[serverInner] do
						applyValue(peer, entry[1], entry[2], waiting)
					end
					peer.missing[serverInner] = nil
				end
				peer:setParent(instance, parent)
			end
		end
		return
	end
	local instance = peer.byId[message.id]
	if not instance or instance._i.destroyed then
		return
	end
	local i = instance._i
	if kind == "remove" then
		peer:destroy(instance)
	elseif kind == "property" then
		applyValue(peer, instance, message.key, message.value)
	elseif kind == "attribute" then
		i.attributes[message.key] = message.value
		Peer.notify(instance, `Attribute:{message.key}`)
	elseif kind == "tag" then
		i.tags[message.key] = message.value or nil
		peer:tagChanged(instance, message.key, message.value == true)
	elseif kind == "owner" or kind == "motion" then
		if kind == "owner" then
			i.owner, i.epoch = message.owner, message.epoch
		elseif i.owner == client.userId then
			return -- our own simulation wins
		end
		local a = peer.physics:assembly(i)
		peer.physics:pose(a, message.cf)
		a.motion.lin, a.motion.ang = message.lin, message.ang
		i.received = self.clock.t
	end
end

function Network.join(self: any, peer: any, userId: number): any
	local client = { peer = peer, userId = userId, up = {}, down = {} }
	peer.missing = {}
	peer.network, peer.client = self, client
	-- Everything the server has created so far, in portions
	local list, late, held = {}, {}, {}
	for _, top in { "ReplicatedStorage", "Workspace" } do
		for _, child in self.server:service(top)._i.children do
			local i = child._i
			if not peer.byId[i.id or -1] then
				for _, item in self:snapshot(child).list do
					local wait = self.lateArea
					if held[item.parent] or (wait and item.props.Name == wait.name) then
						held[item.id] = true
						table.insert(late, item)
					else
						table.insert(list, item)
					end
				end
			end
		end
	end
	for at = 1, #list, BATCH do
		self:send(client, {
			kind = "create",
			list = table.move(list, at, math.min(at + BATCH - 1, #list), 1, {}),
		}, false, at // BATCH / 60)
	end
	if #late > 0 then
		self:send(client, { kind = "create", list = late, loose = true }, false, self.lateArea.delay)
	end
	if self.streaming then
		Streaming.join(self, client)
	end
	client.ready = self.clock.t + self.latency + #list // BATCH / 60 -- when game.Loaded may fire
	table.insert(self.clients, client)
	return client
end

function Network.leave(self: any, client: any)
	table.remove(self.clients, assert(table.find(self.clients, client)))
end

local function due(self: any, queue: { any }): { any }
	local now, out, rest = self.clock.t + 1e-9, {}, {}
	local blocked = false
	for _, message in queue do
		if message.unreliable or message.loose or message.kind == "motion" then
			table.insert(if message.at <= now then out else rest, message)
		else
			blocked = blocked or message.at > now
			table.insert(if blocked then rest else out, message)
		end
	end
	table.clear(queue)
	table.move(rest, 1, #rest, 1, queue)
	return out
end

function Network.deliverUp(self: any)
	local server = self.server
	for _, client in table.clone(self.clients) do
		for _, message in due(self, client.up) do
			if message.kind == "event" then
				deliver(server, message, client.player)
			else
				local instance = server.byId[message.id]
				local i = instance and instance._i
				-- Packets sent before the server took the car back are dropped.
				if i and not i.destroyed and i.inWorld and i.owner == client.userId and i.epoch == message.epoch then
					local a = server.physics:assembly(i)
					if not a.anchored then
						server.physics:pose(a, message.cf)
						a.motion.lin, a.motion.ang = message.lin, message.ang
						i.received = self.clock.t
					end
				end
			end
		end
	end
	server:flush()
end

function Network.deliverDown(self: any, client: any, dt: number)
	for _, message in due(self, client.down) do
		apply(self, client, message)
	end
	if self.streaming then
		Streaming.step(self, client, dt)
	end
	client.peer:flush()
end

local function motionOf(a: any): any
	return {
		id = a.root.id,
		cf = Physics.value(a.root, "CFrame"),
		lin = a.motion.lin,
		ang = a.motion.ang,
		epoch = a.root.epoch,
	}
end

function Network.owner(self: any, a: any, userId: number?)
	local i = a.root
	i.owner = userId
	i.epoch = (i.epoch or 0) + 1
	local message = motionOf(a)
	message.kind, message.owner = "owner", userId
	self:broadcast(message)
end

function Network.motion(self: any)
	if self.clock.frame % MOTION ~= 0 then
		return
	end
	local server = self.server
	for i in server.physics.loose do
		local a = server.physics:assembly(i)
		if i == a.root and not a.anchored then
			for _, client in self.clients do
				if i.owner ~= client.userId then
					local message = motionOf(a)
					message.kind = "motion"
					self:send(client, message)
				end
			end
		end
	end
	for _, client in self.clients do
		local peer = client.peer
		for i in peer.physics.loose do
			if i.owner == client.userId then
				local a = peer.physics:assembly(i)
				if i == a.root and not a.anchored then
					local message = motionOf(a)
					message.kind = "motion"
					if client.forged then
						message.cf, message.lin = client.forged.cf, client.forged.lin -- a manipulated device
					end
					self:send(client, message, true)
				end
			end
		end
	end
end

return Network
