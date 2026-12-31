--!strict
--[[
	Engine-independent building blocks (metres). The Roblox builder maps each primitive to one Part.
	Frame: size.x along `right`, size.y along `up`, size.z along `back`.
	A wedge is the box half that keeps its bottom (-up) and back (+back) faces.
]]
local PhysicsTypes = require("../physics/Types")

local Primitives = {}

export type Group = "surface" | "marking" | "barrier" | "prop"

export type Primitive = {
	shape: "box" | "wedge" | "cylinder", -- cylinder axis = right
	group: Group,
	style: string,
	position: vector,
	right: vector,
	up: vector,
	back: vector,
	size: vector,
	surface: PhysicsTypes.SurfaceId?,
	water: number?, -- mm of standing water
	smooth: { id: string, hint: number }?, -- analytic surface this part approximates
	text: string?, -- sign text or localisation key
	oneSided: boolean?, -- text on the front only: a sign on a wall
	streams: boolean?, -- solid, but may be missing far away: trunks, not roads
}

local Y = vector.create(0, 1, 0)

function Primitives.newBox(
	group: Group,
	style: string,
	position: vector,
	size: vector,
	forward: vector?,
	normal: vector?
): Primitive
	local up = normal or Y
	local f = forward or vector.create(0, 0, -1)
	f = vector.normalize(f - up * vector.dot(f, up))
	return {
		shape = "box",
		group = group,
		style = style,
		position = position,
		right = vector.cross(f, up),
		up = up,
		back = -f,
		size = size,
	}
end

-- Box whose top face is centred on `top`.
function Primitives.slab(
	group: Group,
	style: string,
	top: vector,
	width: number,
	thickness: number,
	length: number,
	forward: vector?,
	normal: vector?
): Primitive
	local up = normal or Y
	return Primitives.newBox(
		group,
		style,
		top - up * (thickness / 2),
		vector.create(width, thickness, length),
		forward,
		up
	)
end

-- Two wedges whose upper side faces are exactly the triangle a, b, c (thickness hangs below).
function Primitives.triangle(style: string, a: vector, b: vector, c: vector, thickness: number): { Primitive }
	local ab, ac, bc = vector.magnitude(b - a), vector.magnitude(c - a), vector.magnitude(c - b)
	-- b-c must be the longest side so that the altitude from a falls inside it.
	if ab > ac and ab > bc then
		a, c = c, a
	elseif ac > bc and ac > ab then
		a, b = b, a
	end
	local normal = vector.normalize(vector.cross(b - a, c - a))
	if normal.y < 0 then
		normal = -normal
	end
	local back = vector.normalize(c - b)
	local foot = b + back * vector.dot(a - b, back)
	local height = vector.magnitude(a - foot)
	local up = (a - foot) / height
	local offset = normal * (-thickness / 2)
	local function wedge(corner: vector, direction: vector): Primitive
		return {
			shape = "wedge",
			group = "surface",
			style = style,
			position = (a + corner) / 2 + offset,
			right = vector.cross(up, direction),
			up = up,
			back = direction,
			size = vector.create(thickness, height, vector.magnitude(foot - corner)),
		}
	end
	local out: { Primitive } = {}
	-- A right-angled triangle needs only one wedge.
	if vector.magnitude(foot - b) > 0.002 then
		table.insert(out, wedge(b, back))
	end
	if vector.magnitude(foot - c) > 0.002 then
		table.insert(out, wedge(c, -back))
	end
	return out
end

return table.freeze(Primitives)
