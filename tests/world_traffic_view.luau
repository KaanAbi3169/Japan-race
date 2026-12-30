--!nonstrict
-- Parts of the traffic against the headless stand-in for the Roblox API; start with world_traffic_view.sh.
-- NOT RUN IN STUDIO: it proves that the code runs and moves the right parts, not how they look.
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
