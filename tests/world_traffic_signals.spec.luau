--!strict
--!native
-- What the player sees of the traffic, as far as it is geometry: signal heads, crossings, train, vehicle shapes.
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local FirstDistrictGround = require("../src/world/ground/FirstDistrictGround")
local Ground = require("../src/world/ground/Ground")
local Primitives = require("../src/world/Primitives")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local SignalParts = require("../src/world/traffic/SignalParts")
local Signals = require("../src/world/traffic/Signals")
local T = require("./support/T")
local Town = require("../src/world/buildings/Town")
local Train = require("../src/world/traffic/Train")
local VehicleKinds = require("../src/world/traffic/VehicleKinds")
local VehicleShapes = require("../src/world/traffic/VehicleShapes")

local net = RoadNetwork.build(FirstDistrict)
local parts = SignalParts.generate(net)
local program = Signals.new(net)
local ground = Ground.build(net, FirstDistrictGround)
local town = Town.generate(net, function(x: number, z: number): number
	return Ground.height(ground, x, z)
end)

local function level(v: vector): number
	return math.sqrt(v.x * v.x + v.z * v.z)
end
local function road(p: vector): number?
	return (RoadSurface.sample(net.field, p.x, p.y, p.z, RoadSurface.newHint()))
end
local function armOf(node: number, edge: number): any
	for _, arm in net.nodes[node].arms do
		if arm.edge == edge then
			return arm
		end
	end
	error("no such arm")
end

local function reach(p: Primitives.Primitive, axis: vector): number
	return math.abs(vector.dot(p.right, axis)) * p.size.x / 2
		+ math.abs(vector.dot(p.up, axis)) * p.size.y / 2
		+ math.abs(vector.dot(p.back, axis)) * p.size.z / 2
end
-- Separating axes; wedges and cylinders count as their boxes
local function overlap(a: Primitives.Primitive, b: Primitives.Primitive): boolean
	local d = b.position - a.position
	if vector.magnitude(d) > (vector.magnitude(a.size) + vector.magnitude(b.size)) / 2 then
		return false
	end
	local mine, theirs = { a.right, a.up, a.back }, { b.right, b.up, b.back }
	local axes = { a.right, a.up, a.back, b.right, b.up, b.back }
	for _, m in mine do
		for _, t in theirs do
			local c = vector.cross(m, t)
			if vector.magnitude(c) > 1e-4 then
				table.insert(axes, vector.normalize(c))
			end
		end
	end
	for _, axis in axes do
		if math.abs(vector.dot(d, axis)) >= reach(a, axis) + reach(b, axis) then
			return false
		end
	end
	return true
end

T.test("signals: one head for every arm with arriving traffic", function()
	local arms = 0
	for _, node in net.nodes do
		if node.control == "signal" then
			arms += #node.arms
		end
	end
	T.equal(#parts.heads, arms)
	local seen: { [string]: boolean } = {}
	for _, head in parts.heads do
		local key = `{head.node}:{head.edge}`
		T.truthy(not seen[key], "two heads for one approach")
		seen[key] = true
		T.equal(head.group, armOf(head.node, head.edge).signalGroup)
	end
end)

T.test("signals: the head hangs beyond the junction, in view of the first driver, green on his left", function()
	for _, head in parts.heads do
		local node, arm = net.nodes[head.node], armOf(head.node, head.edge)
		local forward = vector.create(-arm.dx, 0, -arm.dz)
		local where = `{node.id}, group {head.group}`
		T.truthy(vector.dot(head.frame.position - node.position, forward) > 0, `{where}: before the junction`)
		local eye = head.stop + vector.create(0, 1.2, 0)
		local way = head.frame.position - eye
		T.between(level(way), 15, 45, `{where}: distance`)
		local aside = math.deg(math.acos(math.min(vector.dot(way, forward) / level(way), 1)))
		T.truthy(aside < 20, `{where}: {aside} deg aside`)
		T.truthy(math.deg(math.atan2(way.y, level(way))) < 14, `{where}: too steep to see from a low car`)
		-- The front looks back at him, lenses side by side on it
		local straight = vector.create(way.x, 0, way.z) / level(way)
		T.truthy(vector.dot(head.frame.back, straight) > 0.99, `{where}: turned away`)
		local left = vector.create(straight.z, 0, -straight.x)
		T.truthy(vector.dot(head.green - head.red, left) > 0.8, `{where}: colours the wrong way round`)
		T.near(vector.magnitude((head.green + head.red) / 2 - head.amber), 0, 1e-4)
		for step = 1, 40 do
			local p = eye + way * (step / 41)
			for _, thing in town.primitives do
				local q = p - thing.position
				T.truthy(
					math.abs(vector.dot(q, thing.right)) > thing.size.x / 2
						or math.abs(vector.dot(q, thing.up)) > thing.size.y / 2
						or math.abs(vector.dot(q, thing.back)) > thing.size.z / 2,
					`{where}: hidden by {thing.style}`
				)
			end
		end
	end
end)

T.test("signals: free height above the lanes, nothing solid on the road", function()
	local above = 0
	for _, p in parts.primitives do
		for _, x in { -0.5, 0, 0.5 } do
			for _, z in { -0.5, 0, 0.5 } do
				local at = p.position + p.right * (x * p.size.x) + p.back * (z * p.size.z)
				if p.shape == "cylinder" then
					at = p.position + p.up * (x * p.size.y) + p.back * (z * p.size.z)
				end
				local surface = road(at)
				if surface then
					T.truthy(p.group ~= "barrier", `{p.style} stands on the road`)
					above += 1
					T.truthy(
						at.y - reach(p, vector.create(0, 1, 0)) - surface >= SignalParts.CLEARANCE,
						`{p.style} low`
					)
				end
			end
		end
	end
	T.truthy(above > 100, "the arms do reach over the lanes")
end)

T.test("signals: clear of buildings, wires, posts and doors, the sidewalk stays passable", function()
	for _, p in parts.primitives do
		for _, thing in town.primitives do
			T.truthy(not overlap(p, thing), `{p.style} in {thing.style} at {p.position}`)
		end
		if p.group == "barrier" then
			for _, building in town.buildings do
				T.truthy(level(building.entrance - p.position) > 1.5, `{p.style} before the door of {building.id}`)
			end
			-- Close to the kerb, so that the sidewalk behind it stays wide
			local kerb = false
			for i = 1, 16 do
				local a = i * math.pi / 8
				local at = p.position + vector.create(math.cos(a) * 0.9, 1, math.sin(a) * 0.9)
				kerb = kerb or road(at) ~= nil
			end
			T.truthy(kerb, `{p.style} at {p.position} stands in the way`)
			-- 1.2 m to walk past it: to every side that is not the road
			local wide = table.clone(p)
			wide.position += vector.create(0, 1, 0)
			wide.size += if p.shape == "cylinder" then vector.create(0, 2.4, 2.4) else vector.create(2.4, 0, 2.4)
			for _, thing in town.primitives do
				local solid = thing.group == "surface" or thing.group == "barrier"
				T.truthy(not solid or not overlap(wide, thing), `{p.style} at {p.position} blocks {thing.style}`)
			end
		end
	end
end)

T.test("signals: every style is known and new to the town", function()
	local used: { [string]: boolean } = {}
	for _, p in parts.primitives do
		used[p.style] = true
		T.truthy(SignalParts.STYLES[p.style], p.style)
	end
	for name in SignalParts.STYLES do
		T.truthy(used[name], `{name} is not used`)
		T.truthy((Town.STYLES :: any)[name] == nil, `{name} exists twice`)
	end
	T.truthy(#parts.primitives <= 120, `{#parts.primitives} parts`)
end)

T.test("crossings: the closed arm spans the lane that enters, the open one leaves the road free", function()
	T.equal(#parts.crossings, 3)
	for _, crossing in parts.crossings do
		local node = net.nodes[crossing.node]
		T.equal(#crossing.gates, #node.arms)
		for i, gate in crossing.gates do
			local arm = node.arms[i]
			local pivot = gate.pivot
			T.truthy(road(pivot.position) == nil, "the machine stands on the road")
			local tip = pivot.position + pivot.right * gate.length
			local forward = vector.create(-arm.dx, 0, -arm.dz)
			local right = vector.create(-forward.z, 0, forward.x)
			-- Metres right of the centre line, seen by somebody who drives in
			T.between(vector.dot(tip - node.position, right), -0.3, 0.3, "tip at the centre line")
			T.truthy(vector.dot(pivot.position - node.position, right) < -arm.halfWidth, "starts left of the lane")
			for _, frame in crossing.lamps[i] do
				T.truthy(vector.dot(frame.back, forward) > 0.99, "lamps look at the driver")
			end
			local stop = vector.dot(pivot.position - node.position, forward)
			T.truthy(stop > -arm.stopLine and stop < -2.4, "between stop line and train")
		end
	end
end)

T.test("crossings: arms follow the state of the barrier and move without a jump", function()
	for node in program.crossings do
		local before = Signals.arm(program, node, 0)
		local lowest, highest = 1, 0
		for tick = 1, 2400 do
			local time = tick / 10
			local state, arm = Signals.barrier(program, node, time), Signals.arm(program, node, time)
			T.truthy(math.abs(arm - before) < 0.05, `jump at {time} s`)
			if state ~= "closed" then
				T.equal(arm, 0)
			end
			before, lowest, highest = arm, math.min(lowest, arm), math.max(highest, arm)
			for service = 1, #program.services do
				for car = 1, Train.CARS do
					local frame = Train.car(program, service, car, time)
					if frame and vector.magnitude(frame.position - net.nodes[node].position) < 12 then
						T.equal(arm, 1, "a train at an open barrier")
					end
				end
			end
		end
		T.equal(lowest, 0)
		T.equal(highest, 1)
	end
end)

T.test("railway: one track, never two trains", function()
	local ran = 0
	for tick = 0, 2400 do
		local count = 0
		for service = 1, #program.services do
			count += if Signals.train(program, service, tick / 10) then 1 else 0
		end
		T.truthy(count <= 1, `two trains after {tick / 10} s`)
		ran += count
	end
	T.truthy(ran > 1000)
end)

T.test("railway: the cars follow each other on the rails, nose first", function()
	local rail = assert(program.rail)
	for service, item in program.services do
		for t = 5, 110, 7 do
			local time = item.offset + t
			local first, second = Train.car(program, service, 1, time), Train.car(program, service, 2, time)
			local soon = Train.car(program, service, 1, time + 0.1)
			if first and second and soon then
				T.near(vector.magnitude(first.position - second.position), Train.CAR_LENGTH, 0.1)
				T.near(vector.magnitude(soon.position - first.position), Signals.TRAIN_SPEED * 0.1, 0.05)
				T.truthy(vector.dot(soon.position - first.position, first.back) < 0, "runs backwards")
				T.truthy(vector.dot(second.position - first.position, first.back) > 0, "the first car leads")
				local s = assert(Signals.train(program, service, time)) - item.direction * Train.CAR_LENGTH / 2
				T.near(first.position.y, RoadNetwork.corridorHeight(rail, s), 0.05)
			end
		end
	end
end)

T.test("vehicles: few pieces, one body as large as the simulation says, everything else close to it", function()
	T.equal(#VehicleShapes.SHAPES, #VehicleKinds.KINDS)
	for i, shape in VehicleShapes.SHAPES do
		local kind = VehicleKinds.KINDS[i]
		T.truthy(#shape <= VehicleShapes.MAX_PIECES, `{kind.id}: {#shape} pieces`)
		local body = shape[1]
		T.equal(body.role, "body")
		T.near(body.size.x, kind.width, 1e-4)
		T.near(body.size.z, kind.length, 1e-4)
		T.near(body.center.y - body.size.y / 2, kind.clearance, 1e-4)
		T.near(body.center.y + body.size.y / 2, kind.height, 1e-4)
		local count: { [string]: number } = {}
		for k, piece in shape do
			count[piece.role] = (count[piece.role] or 0) + 1
			T.truthy(k == 1 or piece.role ~= "body")
			local half = piece.size / 2
			T.truthy(half.x > 0.02 and half.y > 0.02 and half.z > 0.02, `{kind.id}: {piece.name} is too thin`)
			T.truthy(math.abs(piece.center.x) + half.x < kind.width / 2 + 0.05, `{kind.id}: {piece.name} too wide`)
			T.truthy(math.abs(piece.center.z) + half.z < kind.length / 2 + 0.05, `{kind.id}: {piece.name} too long`)
			T.truthy(piece.center.y - half.y > -1e-3, `{kind.id}: {piece.name} in the ground`)
			if piece.role == "tire" then
				T.near(piece.center.y, half.y, 1e-4, "tires touch the road")
				T.near(math.abs(piece.center.z), kind.wheelbase / 2, 1e-4)
			end
		end
		T.equal(count.tire, 4)
		T.equal(count.axle, 2)
		for _, role in { "front", "rear", "left", "right", "glass" } do
			T.truthy(count[role] == 1 or (role == "glass" and not body.hidden), `{kind.id}: {role}`)
		end
		-- Between water and air: no vehicle is a brick or a balloon
		T.between(kind.mass / (body.size.x * body.size.y * body.size.z), 60, 200, `{kind.id}: density`)
	end
end)

T.test("vehicles: axes of a pose", function()
	local right, up, back = VehicleShapes.basis(math.pi / 2, 0, 0)
	T.near(vector.magnitude(back - vector.create(1, 0, 0)), 0, 1e-6, "a left turn by 90 degrees drives towards -x")
	T.near(vector.magnitude(right - vector.create(0, 0, -1)), 0, 1e-6)
	T.near(up.y, 1, 1e-6)
	for _, pose in { { 0.4, 0.1, 0.05 }, { -2, -0.12, 0.08 }, { 3, 0, -0.1 } } do
		right, up, back = VehicleShapes.basis(pose[1], pose[2], pose[3])
		T.near(vector.magnitude(vector.cross(right, up) - back), 0, 1e-6, "right-handed")
		T.near(vector.dot(right, up), 0, 1e-6)
		T.near(-back.y, math.sin(pose[2]), 1e-6, "nose up")
		T.truthy(pose[3] == 0 or right.y * pose[3] > 0, "right side up")
	end
end)

T.finish()
