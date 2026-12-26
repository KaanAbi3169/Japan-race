--!strict
--[[
	Signals, crossings, train and vehicles as lines for tools/world/render_town.py; used by render_traffic.sh.
	Time and places are chosen so that each picture shows something, not taken from a run.
]]
local FirstDistrict = require("../../src/world/roads/FirstDistrict")
local Primitives = require("../../src/world/Primitives")
local RoadNetwork = require("../../src/world/roads/RoadNetwork")
local SignalParts = require("../../src/world/traffic/SignalParts")
local Signals = require("../../src/world/traffic/Signals")
local Train = require("../../src/world/traffic/Train")
local VehicleKinds = require("../../src/world/traffic/VehicleKinds")
local VehicleShapes = require("../../src/world/traffic/VehicleShapes")

local net = RoadNetwork.build(FirstDistrict)
local signals = SignalParts.generate(net)
local program = Signals.new(net)

local function style(name: string, r: number, g: number, b: number, glow: boolean?)
	print(`S {name} {r} {g} {b} {if glow then 1 else 0} 0`)
end
local function part(shape: string, name: string, at: vector, frame: SignalParts.Frame, size: vector)
	local list = { "P", shape, "prop", name }
	for _, v in { at, frame.right, frame.up, frame.back, size } do
		for _, value in { v.x, v.y, v.z } do
			table.insert(list, string.format("%.3f", value))
		end
	end
	table.insert(list, "-")
	print(table.concat(list, " "))
end
local function lens(at: vector, face: SignalParts.Frame, name: string, diameter: number)
	local frame = { position = at, right = face.back, up = face.up, back = -face.right }
	part("cylinder", name, at, frame, vector.create(0.05, diameter, diameter))
end

for name, look in SignalParts.STYLES do
	style(name, look.color[1], look.color[2], look.color[3])
end
for _, name in { "green", "amber", "red" } do
	style(`t_dark_{name}`, 50, 40, 36)
end
style("t_green", 40, 235, 180, true)
style("t_amber", 255, 178, 40, true)
style("t_red", 255, 48, 36, true)
style("t_arm", 236, 196, 40)
for role, c in
	{
		body = { 226, 222, 206 },
		window = { 34, 40, 46 },
		stripe = { 178, 62, 44 },
		roof = { 150, 152, 150 },
		under = { 44, 44, 46 },
		front = { 255, 246, 224 },
		rear = { 255, 42, 30 },
	} :: { [string]: { number } }
do
	style(`t_train_{role}`, c[1], c[2], c[3])
end
for role, c in
	{
		body = { 30, 36, 42 },
		glass = { 30, 36, 42 },
		dark = { 36, 37, 39 },
		cargo = { 206, 208, 204 },
		tire = { 24, 24, 25 },
		axle = { 150, 152, 154 },
		front = { 214, 220, 224 },
		rear = { 104, 16, 16 },
		left = { 170, 98, 24 },
		right = { 170, 98, 24 },
		sign = { 236, 230, 210 },
	} :: { [string]: { number } }
do
	style(`t_car_{role}`, c[1], c[2], c[3])
end
for i, colour in VehicleKinds.COLOURS do
	style(`t_paint_{i}`, colour.rgb // 65536, colour.rgb // 256 % 256, colour.rgb % 256)
end

-- The moment in which the train passes the crossing next to the station
local crossing = net.nodeById.east_crossing
local now = 0
while true do
	local car = Train.car(program, 1, 2, now)
	if car and vector.magnitude(car.position - crossing.position) < 12 then
		break
	end
	now += 0.1
end

for _, p: Primitives.Primitive in signals.primitives do
	part(p.shape, p.style, p.position, p, p.size)
end
for _, head in signals.heads do
	local aspect = Signals.aspect(program, head.node, head.group, now)
	for name, at in { green = head.green, amber = head.amber, red = head.red } :: { [string]: vector } do
		lens(at, head.frame, if name == aspect then `t_{name}` else `t_dark_{name}`, SignalParts.LENS)
	end
end
for _, item in signals.crossings do
	local lowered = Signals.arm(program, item.node, now)
	for _, pair in item.lamps do
		for i, frame in pair do
			lens(
				frame.position,
				frame,
				if lowered > 0 and i == 1 then "t_red" else "t_dark_red",
				SignalParts.CROSSING_LENS
			)
		end
	end
	for _, gate in item.gates do
		local angle = (1 - lowered) * math.pi / 2
		local along = gate.pivot.right * math.cos(angle) + gate.pivot.up * math.sin(angle)
		local frame: SignalParts.Frame = {
			position = gate.pivot.position,
			right = along,
			up = vector.cross(gate.pivot.back, along),
			back = gate.pivot.back,
		}
		part("box", "t_arm", frame.position + along * (gate.length / 2), frame, vector.create(gate.length, 0.13, 0.08))
	end
end
for car, pieces in Train.PIECES do
	local at = Train.car(program, 1, car, now)
	if at then
		for _, piece in pieces do
			local p = at.position + at.right * piece.center.x + at.up * piece.center.y + at.back * piece.center.z
			part("box", `t_train_{piece.role}`, p, at, piece.size)
		end
	end
end

local function vehicle(kind: number, colour: number, position: vector, heading: number)
	local right, up, back = VehicleShapes.basis(heading, 0, 0)
	local frame = { position = position, right = right, up = up, back = back }
	for _, piece in VehicleShapes.SHAPES[kind] do
		if not piece.hidden then
			local p = position + right * piece.center.x + up * piece.center.y + back * piece.center.z
			local name = if piece.role == "paint" then `t_paint_{colour}` else `t_car_{piece.role}`
			part(if piece.cylinder then "cylinder" else "box", name, p, frame, piece.size)
		end
	end
end
-- One of each kind side by side, on a stage in the sky
local stage = vector.create(0, 300, 0)
for i = 1, #VehicleKinds.KINDS do
	local x = (i - 3.5) * 3.4
	vehicle(i, i, stage + vector.create(x, 0, 0), 0)
	vehicle(i, i + 2, stage + vector.create(x, 0, 14), math.pi)
end

local function camera(name: string, eye: vector, look: vector, down: number)
	print(`V {name} {eye.x} {eye.y} {eye.z} {look.x} {look.z} {down} 0`)
end
for _, head in signals.heads do
	local id = net.nodes[head.node].id
	if id == "shrine" or id == "station" or id == "bypass_centre" then
		local look = head.frame.position - head.stop
		local flat = vector.normalize(vector.create(look.x, 0, look.z))
		camera(`signal_{id}_{head.edge}`, head.stop - flat * 3 + vector.create(0, 1.25, 0), flat, -4)
	end
end
local arm = crossing.arms[1]
local away = vector.create(arm.dx, 0, arm.dz)
local side = vector.create(-arm.dz, 0, arm.dx)
camera("crossing", crossing.position + away * 17 + side * 1.6 + vector.create(0, 1.5, 0), -away, -3)
camera("vehicles_front", stage + vector.create(-9, 3, -11), vector.create(8, 0, 11), 12)
camera("vehicles_rear", stage + vector.create(-9, 3, 3), vector.create(8, 0, 11), 12)
