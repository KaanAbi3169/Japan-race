--!nonstrict
-- Parts of the traffic against the headless stand-in for the Roblox API; start with world_traffic_view.sh.
-- NOT RUN IN STUDIO: it proves that the code runs and moves the right parts, not how they look.
local MeshCodec = require("../src/roblox/MeshCodec")
local Rig = require("./headless/Rig")
local T = require("./support/T")

local STUD = 0.28

return function(place: any)
	local rig = Rig.new(place)
	local server = rig.server
	local client = rig:join("viewer", 101, { locale = "en-us", input = "Touch", viewport = { 844, 390 } }).peer
	local function load(peer: any, path: string): any
		return peer:require(peer.game, `@game/ReplicatedStorage/Redline/{path}`)
	end
	local function own(name: string): any
		return client:require(client.game, `@game/StarterPlayer/StarterPlayerScripts/RedlineClient/traffic/{name}`)
	end
	local material = place.G.Enum.Material
	local net = load(client, "world/roads/RoadNetwork").build(load(client, "world/roads/FirstDistrict"))
	local Signals = load(client, "world/traffic/Signals")
	local Kinds = load(client, "world/traffic/VehicleKinds")
	local program = Signals.new(net)
	local world = client.workspace

	local function item(kind: number, colour: number, extra: any?): any
		local result = {
			id = 1,
			kind = kind,
			colour = colour,
			position = vector.create(10, 2, -30),
			heading = 0.7,
			pitch = 0.05,
			roll = -0.03,
			speed = 10,
			brake = false,
			indicator = 0,
			fresh = true,
		}
		for key, value in extra or {} do
			result[key] = value
		end
		return result
	end
	local function named(model: any, name: string): any
		return assert(model:FindFirstChild(name), name)
	end

	T.test("bodies: every kind and colour, part count, mass and the pose on the road", function()
		local Body = load(client, "roblox/TrafficBody")
		for kind, data in Kinds.KINDS do
			local model = Body.new(kind, 1)
			local body = model.PrimaryPart
			T.equal(body.Name, "Body")
			T.equal(model.Parent, nil)
			T.equal(body:GetAttribute("DamageMaterial"), "vehicle")
			local solid, count = 0, 0
			for _, part in model:GetChildren() do
				count += 1
				solid += if part.CanCollide then 1 else 0
				T.truthy(part.Anchored)
				T.truthy(part == body or part.Massless)
			end
			T.equal(solid, 1)
			-- The bar, its lamps and the stripes of the police: at most six of these are on the road
			local most = if kind == Kinds.POLICE then 17 else 14
			T.truthy(count <= most, `{data.id}: {count} parts`)
			local pose = item(kind, 1)
			model:PivotTo(Body.frame(kind, pose.position, pose.heading, pose.pitch, pose.roll))
			-- The lowest points of the tires lie on the plane of the road under the vehicle.
			local up = body.CFrame.UpVector
			for _, part in model:GetChildren() do
				if part.Name == "Tire" then
					local bottom = part.Position * STUD - up * (part.Size.y * STUD / 2)
					T.near(vector.dot(bottom - pose.position, up), 0, 1e-3)
				end
			end
			T.near(-math.sin(pose.heading) * body.CFrame.LookVector.x, math.sin(pose.heading) ^ 2, 0.02, "heading")
			T.truthy(body.CFrame.LookVector.y > 0.04, "nose up")
			T.truthy(body.CFrame.RightVector.y < -0.02, "right side down")
			model:Destroy()
		end
	end)

	T.test("bodies: lamps and wheels, written only on change", function()
		local Body = load(client, "roblox/TrafficBody")
		local model = Body.new(2, 1)
		local rear, front, left, right =
			named(model, "Rear"), named(model, "Front"), named(model, "Left"), named(model, "Right")
		Body.set(model, item(2, 1), 0.1, false)
		T.truthy(rear.Material ~= material.Neon and front.Material ~= material.Neon)
		Body.set(model, item(2, 1), 0.1, true)
		T.truthy(rear.Material == material.Neon and front.Material == material.Neon)
		local tail = rear.Color
		Body.set(model, item(2, 1, { brake = true }), 0.1, true)
		T.truthy(rear.Color.R > tail.R, "brake brighter than tail lamp")
		-- One second with the indicator at 60 frames: at most 2 Hz, on the right side only
		local changes, before = 0, left.Material
		for _ = 1, 600 do
			Body.set(model, item(2, 1, { indicator = 1 }), 1 / 60, false)
			changes += if left.Material ~= before then 1 else 0
			before = left.Material
			T.truthy(right.Material ~= material.Neon)
		end
		T.between(changes, 20, 40, "flashes of 10 s, counted on and off")
		-- One turn of the wheels after one circumference
		local axle, body = named(model, "Axle"), model.PrimaryPart
		local function upright(): any
			return body.CFrame:Inverse() * axle.CFrame
		end
		local start = upright()
		local circumference = named(model, "Tire").Size.y * STUD * math.pi
		Body.set(model, item(2, 1, { speed = circumference / 4 }), 1, false)
		T.near(vector.dot(upright().UpVector, start.UpVector), 0, 1e-3, "a quarter turn")
		T.truthy(vector.dot(upright().UpVector, start.LookVector) > 0.99, "rolls forward")
		for _ = 1, 3 do
			Body.set(model, item(2, 1, { speed = circumference / 4 }), 1, false)
		end
		T.near(vector.dot(upright().UpVector, start.UpVector), 1, 1e-3)
		T.truthy(vector.magnitude(upright().Position - start.Position) < 1e-3, "the axle stays in its place")
		model:Destroy()
	end)

	T.test("wreck: mass of the kind, speed in studs, one loose assembly", function()
		local Body = load(server, "roblox/TrafficBody")
		for kind, data in Kinds.KINDS do
			local model = Body.new(kind, 3)
			model:PivotTo(Body.frame(kind, vector.create(0, 50, 0), 0, 0, 0))
			T.throws(function()
				Body.release(model, vector.zero)
			end, "workspace")
			model.Parent = server.workspace
			Body.release(model, vector.create(0, 0, -14))
			local body = model.PrimaryPart
			T.near(body.AssemblyLinearVelocity.z * STUD, -14, 1e-3)
			T.near(body.AssemblyMass * 21.952, data.mass, data.mass * 0.01, data.id)
			for _, part in model:GetChildren() do
				T.truthy(not part.Anchored)
				T.truthy(part.AssemblyRootPart == body, "one assembly")
				T.truthy(part.CanCollide == (part.Name == "Tire" or part == body))
			end
			model:Destroy()
		end
	end)

	T.test("meshes: boxes until they arrive, then the same body and tires and everything the boxes did", function()
		local Body = load(client, "roblox/TrafficBody")
		local early = {}
		for kind in Kinds.KINDS do
			early[kind] = Body.new(kind, 1)
			T.truthy(not Body.stale(early[kind]))
		end
		Body.preload()
		rig:run(8)
		for kind, data in Kinds.KINDS do
			T.truthy(Body.stale(early[kind]), `{data.id}: meshes have arrived`)
			local model, boxes = Body.new(kind, 2), load(server, "roblox/TrafficBody").new(kind, 2)
			local body, plain = model.PrimaryPart, boxes.PrimaryPart
			T.truthy(not Body.stale(model))
			T.equal(body.Transparency, 1)
			T.truthy(body.Size == plain.Size and body.CFrame == plain.CFrame, "collision box")
			T.equal(body.CustomPhysicalProperties.Density, plain.CustomPhysicalProperties.Density)
			local count, solid, tires, rims, drawn = 0, 0, 0, 0, 0
			for _, part in model:GetChildren() do
				count += 1
				solid += if part.CanCollide then 1 else 0
				tires += if part.Name == "Tire" then 1 else 0
				rims += if part.Name == "Axle" then 1 else 0
				drawn += if part.ClassName == "MeshPart" then 1 else 0
				T.truthy(part == body or part.Massless)
				T.equal(part.CanQuery, part == body, `{data.id}: only the body is found by rays`)
			end
			-- Every mesh stands where its data says (the bus is stored at half size), the rims on both axles
			local folder = "../src/roblox/traffic_meshes/" .. data.id
			local manifest = require(folder)
			local scale = manifest.scale or 1
			local centre = require("../src/world/traffic/VehicleShapes").SHAPES[kind][1].center
			local axles = {}
			for _, piece in require("../src/world/traffic/VehicleShapes").SHAPES[kind] do
				if piece.role == "axle" then
					table.insert(axles, piece.center)
				end
			end
			for _, entry in manifest.parts do
				local chunks = {}
				for i, name in entry.chunks do
					chunks[i] = require(folder .. "/" .. name)
				end
				local geometry = MeshCodec.decode(entry, MeshCodec.base64(table.concat(chunks)))
				local pivot = MeshCodec.pivot(entry)
				local at = (pivot + (geometry.center - pivot)) * scale
				local rim = entry.name == "wheel"
				local name = if rim
					then "Axle"
					else ({ paint = "Hull" })[entry.name] or entry.name
						:gsub("^%l", string.upper)
						:gsub("_(%l)", string.upper)
				local expected = {}
				for _, offset in if rim then axles else { vector.zero } do
					table.insert(expected, at + offset - centre)
				end
				local found = 0
				for _, part in model:GetChildren() do
					if part.Name == name then
						found += 1
						local close = false
						for _, position in expected do
							close = close or vector.magnitude(part.Position * STUD - position) < 0.01
						end
						T.truthy(close, `{data.id}: {name} stands at {part.Position * STUD}`)
					end
				end
				T.equal(found, #expected, `{data.id}: {name}`)
			end
			T.truthy(count <= 17, `{data.id}: {count} parts`)
			T.equal(solid, 1)
			T.equal(tires, 4)
			T.equal(rims, 2)
			T.equal(drawn, count - 5)
			for _, name in { "Hull", "Glass", "Dark", "Front", "Rear", "Left", "Right" } do
				T.equal(named(model, name).ClassName, "MeshPart", `{data.id}: {name}`)
			end
			T.equal(boxes:FindFirstChild("Dark"), nil, "the server builds boxes")
			-- A mesh stands where the data says: the bus is stored at half size
			local hull = named(model, "Hull")
			T.near(
				hull.Size.z * STUD,
				if data.id == "light_truck" then 1.52 else data.length,
				0.35,
				`{data.id}: length of the paint`
			)
			T.truthy(data.id == "light_truck" or math.abs(hull.Position.z * STUD) < 0.3)
			model:Destroy()
			boxes:Destroy()
		end
		local police = Body.new(Kinds.POLICE, 1)
		T.truthy(named(police, "Band"):FindFirstChildOfClass("SurfaceGui"), "livery")
		T.equal(named(police, "BeaconLeft").ClassName, "MeshPart")
		police:Destroy()

		local model = Body.new(2, 1)
		Body.set(model, item(2, 1, { brake = true }), 0.1, true)
		T.truthy(named(model, "Rear").Material == material.Neon and named(model, "Front").Material == material.Neon)
		local hull = named(model, "Hull")
		local before = hull.Color
		Body.repaint(model, 4)
		T.truthy(hull.Color ~= before)
		local axle, start = named(model, "Axle"), named(model, "Axle").CFrame
		Body.set(model, item(2, 1, { speed = 1 }), 0.3, false)
		T.truthy(axle.CFrame ~= start, "the rims turn")
		model:Destroy()
	end)

	T.test("meshes: a wreck of the server gets the shape on the client and keeps its physics", function()
		local Body = load(client, "roblox/TrafficBody")
		local wreck = load(server, "roblox/TrafficBody").new(Kinds.POLICE, 3)
		wreck.Parent = server.workspace
		load(server, "roblox/TrafficBody").release(wreck, vector.create(0, 0, -5))
		local mass = wreck.PrimaryPart.AssemblyMass
		local skin = Body.skin(wreck)
		T.truthy(skin)
		for _, part in skin:GetChildren() do
			T.truthy(part.Anchored and not part.CanCollide and not part.CanQuery, part.Name)
		end
		T.truthy(named(skin, "Hull").Color == named(wreck, "Hull").Color)
		for _, part in wreck:GetChildren() do
			T.equal(part.LocalTransparencyModifier, 1, part.Name)
			T.truthy(part.CanCollide == (part.Name == "Tire" or part == wreck.PrimaryPart))
		end
		T.equal(wreck.PrimaryPart.AssemblyMass, mass)
		skin:Destroy()
		wreck:Destroy()
	end)

	-- A client of its own with the loop of the traffic, whose meshes are still on the way
	local function loopOn(name: string, userId: number, config: any, spoil: ((any) -> ())?): any
		local peer = rig:join(name, userId, config).peer
		if spoil then
			spoil(peer)
		end
		local Loop = peer:require(peer.game, "@game/StarterPlayer/StarterPlayerScripts/RedlineClient/TrafficLoop")
		local Protocol = load(peer, "network/Protocol")
		local wrecks = peer.workspace:FindFirstChild(Protocol.TRAFFIC_FOLDER)
		if not wrecks then
			wrecks = peer.globals.Instance.new("Folder")
			wrecks.Name = Protocol.TRAFFIC_FOLDER
			wrecks.Parent = peer.workspace
		end
		local loop =
			Loop.new(peer.globals.Instance.new("UnreliableRemoteEvent"), peer.globals.Instance.new("RemoteEvent"))
		local View = load(peer, "world/traffic/TrafficView")
		local time = 0
		local function show(vehicles: { any })
			time += 1
			View.push(loop._view, { time = time, vehicles = vehicles })
			loop:update(time + 0.5, 1 / 60, false, nil, vector.create(2, 1.4, 4.5), false)
		end
		return { peer = peer, loop = loop, wrecks = wrecks, Body = load(peer, "roblox/TrafficBody"), show = show }
	end

	T.test("loop: boxes while loading are rebuilt, pooled ones too", function()
		local world = loopOn("loading", 300, { locale = "en-us" })
		local loop = world.loop
		local two = { item(2, 1), item(3, 1, { id = 2 }) }
		world.show(two)
		T.equal(loop._shown[1].model:FindFirstChild("Dark"), nil, "boxes")
		local pooled = loop._shown[2].model
		world.show({ two[1] })
		T.equal(pooled.Parent, nil, "put aside")
		rig:run(8)
		world.show(two)
		T.truthy(loop._shown[2].model:FindFirstChild("Dark"), "no boxes come out of the pool")
		world.show(two)
		for id = 1, 2 do
			T.truthy(loop._shown[id].model:FindFirstChild("Dark"), `vehicle {id} is meshed`)
		end
		T.truthy(loop._shown[2].model ~= pooled)
	end)

	T.test("loop: after a mesh failure loading stops and the boxes are kept as they are", function()
		local Kind = Kinds.KINDS[2].id
		local world = loopOn("failure", 301, { locale = "en-us" }, function(peer)
			peer.game:GetService("ReplicatedStorage").Redline.roblox.traffic_meshes[Kind]:Destroy()
		end)
		rig:run(8)
		world.show({ item(3, 1) })
		local model = world.loop._shown[1].model
		T.equal(model:FindFirstChild("Dark"), nil, "nothing is loaded after the failure")
		world.show({ item(3, 1) })
		T.truthy(world.loop._shown[1].model == model, "and not built again")
	end)

	T.test("loop: the shape of a wreck is made, follows it between physics and drawing, and goes with it", function()
		local world = loopOn("wrecks", 302, { locale = "en-us" })
		local loop, peer = world.loop, world.peer
		local wreck = world.Body.new(2, 1)
		wreck:SetAttribute(load(peer, "network/Protocol").ATTRIBUTE_TRAFFIC, 9)
		wreck.Parent = world.wrecks
		rig:run(8)
		T.equal(next(loop._skins), nil)
		T.equal(loop._follow, nil, "no work without wrecks")
		world.show({})
		local skin = loop._skins[wreck]
		T.truthy(skin and skin.Parent, "dressed")
		for _ = 1, 3 do
			world.show({}) -- before physics
			wreck:PivotTo(wreck:GetPivot() + peer.globals.Vector3.new(0, 0, -20 / 60 / STUD)) -- physics
			peer:phase("RunService", "PreRender", 1 / 60) -- drawing
			T.truthy(vector.magnitude(skin:GetPivot().Position - wreck:GetPivot().Position) < 1e-4, "together")
		end
		local following = loop._follow
		wreck.Parent = nil
		rig:run(0.2)
		T.equal(skin.Parent, nil, "destroyed")
		T.equal(next(loop._skins), nil)
		T.equal(loop._follow, nil)
		T.truthy(following and not following.Connected, "disconnected")
	end)

	T.test("meshes: without EditableMesh the boxes stay", function()
		for i, mode in { "refused", "budget", "live" } do
			local other = rig:join(`boxes{i}`, 200 + i, { locale = "en-us", mesh = mode }).peer
			local Body = load(other, "roblox/TrafficBody")
			Body.preload()
			rig:run(3)
			local model = Body.new(1, 1)
			T.equal(model:FindFirstChild("Dark"), nil, mode)
			T.truthy(not Body.stale(model))
			T.equal(other.meshes or 0, 0, `{mode}: no EditableMesh is kept`)
			model:Destroy()
		end
	end)

	T.test("signals: lenses follow the shared time, far junctions are not in the world", function()
		local view = own("SignalView").new(net)
		local node = net.nodeById.shrine
		local here = node.position / STUD
		local folder = named(world, "Signals")
		for tick = 0, 300 do
			local time = 5000 + tick / 5
			view:update(time, here)
			local site = named(folder, "shrine")
			local lit = 0
			for _, part in site:GetChildren() do
				lit += if part.Material == material.Neon then 1 else 0
			end
			T.equal(lit, #node.arms, "one lamp per head")
			local greens = 0
			for group = 1, 2 do
				greens += if Signals.aspect(program, node.index, group, time) == "green" then 2 else 0
			end
			local seen = 0
			for _, part in site:GetChildren() do
				local c = part.Color
				seen += if part.Material == material.Neon and c.G > c.R then 1 else 0
			end
			T.equal(seen, greens)
		end
		T.truthy(
			folder:FindFirstChild("west_crossing") == nil
				or vector.magnitude(net.nodeById.west_crossing.position - node.position) < 250
		)
		view:update(5000, vector.create(1e5, 0, 0))
		T.equal(#folder:GetChildren(), 0, "nothing far away")
		view:destroy()
		T.equal(world:FindFirstChild("Signals"), nil)
	end)

	T.test("crossing: arms come down, lamps take turns at 1 Hz, the train passes on the axis", function()
		local view = own("SignalView").new(net)
		local node = net.nodeById.east_crossing
		local folder = named(world, "Signals")
		local down, up, passed, flashes = false, false, false, 0
		local last: any = nil
		for tick = 0, 2400 do
			local time = tick / 10
			view:update(time, node.position / STUD)
			local site = named(folder, node.id)
			local tip = named(site, "BarrierArm").CFrame.RightVector.y
			local arm = Signals.arm(program, node.index, time)
			T.near(tip, math.sin((1 - arm) * math.pi / 2), 0.02)
			down, up = down or tip < 0.01, up or tip > 0.99
			local lit = 0
			local first: any = nil
			for _, part in site:GetChildren() do
				if part.Name == "Lens" then
					first = first or part
					lit += if part.Material == material.Neon then 1 else 0
				end
			end
			T.equal(lit, if Signals.barrier(program, node.index, time) == "open" then 0 else 2)
			if last ~= nil and (first.Material == material.Neon) ~= last then
				flashes += 1
			end
			last = first.Material == material.Neon
			local train = folder:FindFirstChild("Train")
			if train then
				for _, part in train:GetChildren() do
					T.truthy(not part.CanCollide)
					local d = part.Position * STUD - node.position
					passed = passed or math.sqrt(d.x * d.x + d.z * d.z) < 3
				end
			end
		end
		T.truthy(down and up and passed, "closed, opened and saw the train")
		local ringing = 0
		for tick = 0, 2400 do
			ringing += if Signals.barrier(program, node.index, tick / 10) ~= "open" then 0.1 else 0
		end
		T.truthy(flashes <= ringing * 2 + 4, `{flashes} changes in {ringing} s`)
		view:destroy()
	end)

	T.finish()
end
