--!nonstrict
--!native
--[[
	Headless stand-in, NOT the Roblox solver: assemblies joined by WeldConstraints, integrated at 240 Hz as one rigid
	body (gravity, VectorForce, Torque, gyroscopic term) with impulse contacts against the real parts.

	Approximated: contacts are found from sample points on the colliding boxes (0.35 m grid) and from the corners of the
	obstacle, not from exact manifolds; resting penetration is pushed out by position; an assembly that another peer
	owns acts as a moving wall. Exact: mass, centre of mass and inertia of a block, shapes of all obstacles.
]]
local Geometry = require("./Geometry")
local Terrain = require("./Terrain")
local Values = require("./Values")

local Physics = {}
Physics.__index = Physics

local STEP = 1 / 240
local GRID = 1.25 -- studs between sample points
local dot, cross, create = vector.dot, vector.cross, vector.create

function Physics.new(G: any): any
	return setmetatable(
		{ terrain = Terrain.new(), index = Geometry.newIndex(), welds = {}, loose = {}, topology = 0, G = G },
		Physics
	)
end

local function value(i: any, name: string): any
	local v = i.props[name]
	if v == nil then
		v = i.desc.members[name].default
		if v == nil then
			error(`stand-in: value of {i.class}.{name} is not known`)
		end
	end
	return v
end
Physics.value = value

function Physics.kind(i: any): string
	if i.class == "WedgePart" then
		return "Wedge"
	elseif i.class == "Part" then
		local shape = value(i, "Shape").Name
		if shape == "Block" or shape == "Cylinder" then
			return shape
		end
		error(`stand-in: Part.Shape {shape} is not modelled`)
	end
	return "Block" -- mesh parts: bounding box
end

function Physics.touchable(i: any): boolean
	return value(i, "CanCollide") or value(i, "CanQuery")
end

-- Re-files a part after a change of place, size, shape, collision or anchoring
function Physics.file(self: any, i: any)
	if i.shape then
		Geometry.remove(self.index, i.shape)
	end
	if not i.inWorld or not Physics.touchable(i) then
		i.shape = nil
		return
	end
	local shape = i.shape or { part = i.instance, mark = 0 }
	i.shape = shape
	shape.kind = Physics.kind(i)
	Geometry.place(shape, value(i, "CFrame"), value(i, "Size"))
	if value(i, "Anchored") and not i.welded then
		Geometry.insert(self.index, shape)
	else
		self.index.dynamic[shape] = true
	end
end

-- Moves a part without touching weld offsets.
function Physics.move(self: any, i: any, cf: any)
	i.props.CFrame = cf
	local shape = i.shape
	if shape then
		if shape.cells or not self.index.dynamic[shape] then
			self:file(i)
		else
			Geometry.place(shape, cf, value(i, "Size"))
		end
	end
end

function Physics.worldChanged(self: any, _item: any, i: any)
	if i.desc.is.BasePart then
		self.topology += 1
		self:file(i)
		self.loose[i] = if i.inWorld and not value(i, "Anchored") then true else nil
	elseif i.class == "WeldConstraint" then
		self.welds[i] = if i.inWorld then true else nil
		self.topology += 1
	end
end

function Physics.anchored(self: any, i: any)
	self.topology += 1
	self.loose[i] = if i.inWorld and not value(i, "Anchored") then true else nil
	self:file(i)
end

function Physics.density(i: any): number
	local custom = i.props.CustomPhysicalProperties
	if not custom then
		error("stand-in: density of a part without CustomPhysicalProperties is not modelled")
	end
	return custom.Density
end

local function volume(i: any): number
	local s, kind = value(i, "Size"), Physics.kind(i)
	if kind == "Wedge" then
		return s.x * s.y * s.z / 2
	elseif kind == "Cylinder" then
		return s.x * math.pi / 4 * math.min(s.y, s.z) ^ 2
	end
	return s.x * s.y * s.z
end

export type Assembly = any

function Physics.assembly(self: any, part: any): Assembly
	if part.assembly and part.assembly.topology == self.topology then
		return part.assembly
	end
	-- Parts reachable through active welds
	local joined: { [any]: { any } } = {}
	local function link(a: any, b: any)
		joined[a] = joined[a] or {}
		table.insert(joined[a], b)
	end
	for weld in self.welds do
		local a, b = weld.props.Part0, weld.props.Part1
		if a and b and value(weld, "Enabled") and a._i.inWorld and b._i.inWorld then
			link(a._i, b._i)
			link(b._i, a._i)
		end
	end
	local parts, seen, at = { part }, { [part] = true }, 1
	while parts[at] do
		for _, other in joined[parts[at]] or {} do
			if not seen[other] then
				seen[other] = true
				table.insert(parts, other)
			end
		end
		at += 1
	end
	local root, anchored = parts[1], false
	for _, i in parts do
		anchored = anchored or value(i, "Anchored")
		local a, b = value(i, "RootPriority"), value(root, "RootPriority")
		if a > b or (a == b and not value(i, "Massless") and value(root, "Massless")) then
			root = i
		end
	end
	for _, i in parts do
		if i ~= root and not value(i, "Massless") and not anchored then
			error("stand-in: assemblies with more than one massive part are not modelled")
		end
	end
	local base = value(root, "CFrame"):Inverse()
	local offsets = {}
	for k, i in parts do
		offsets[k] = base * value(i, "CFrame")
	end
	local result: any = { root = root, parts = parts, offsets = offsets, anchored = anchored, topology = self.topology }
	if not root.motion then
		root.motion = { lin = vector.zero, ang = vector.zero }
	end
	result.motion = root.motion
	if anchored then
		result.mass = math.huge
	else
		if Physics.kind(root) ~= "Block" then
			error("stand-in: inertia of a free wedge or cylinder is not modelled")
		end
		local s = value(root, "Size")
		local m = Physics.density(root) * volume(root)
		result.mass = m
		result.inertia = create(s.y * s.y + s.z * s.z, s.x * s.x + s.z * s.z, s.x * s.x + s.y * s.y) * (m / 12)
		-- Sample points of every colliding part, in the frame of the root
		result.samples = {}
		for k, i in parts do
			if value(i, "CanCollide") then
				local h, points = value(i, "Size") / 2, {}
				local nx = math.ceil(2 * h.x / GRID)
				local ny = math.ceil(2 * h.y / GRID)
				local nz = math.ceil(2 * h.z / GRID)
				for x = 0, nx do
					for y = 0, ny do
						for z = 0, nz do
							if x == 0 or x == nx or y == 0 or y == ny or z == 0 or z == nz then
								local p = create(x / nx * 2 - 1, y / ny * 2 - 1, z / nz * 2 - 1) * h
								table.insert(points, offsets[k] * p)
							end
						end
					end
				end
				table.insert(result.samples, { part = i, points = points })
			end
		end
	end
	for _, i in parts do
		i.assembly = result
		if #parts > 1 and not i.welded then
			i.welded = true
			self:file(i)
		end
	end
	return result
end

local function combine(a: any, b: any): (number, number)
	local wa, wb = a.FrictionWeight, b.FrictionWeight
	local ea, eb = a.ElasticityWeight, b.ElasticityWeight
	return (a.Friction * wa + b.Friction * wb) / math.max(wa + wb, 1e-6),
		(a.Elasticity * ea + b.Elasticity * eb) / math.max(ea + eb, 1e-6)
end
local WORLD = { Friction = 0.6, Elasticity = 0.2, FrictionWeight = 1, ElasticityWeight = 1 } -- typical track material

function Physics.simulate(self: any, isMine: (any) -> boolean, gravity: number, dt: number)
	local bodies = {}
	for i in self.loose do
		local a = self:assembly(i)
		if not a.anchored and i == a.root and isMine(a) then
			table.insert(bodies, a)
		end
	end
	for _, a in bodies do
		self:integrate(a, gravity, dt)
	end
end

function Physics.integrate(self: any, a: any, gravity: number, dt: number)
	local root, motion = a.root, a.motion
	local cf = value(root, "CFrame")
	local p, r, u, b = cf._p, cf._r, cf._u, cf._b
	local lin, ang = motion.lin, motion.ang
	local m, inertia = a.mass, a.inertia

	local force, torque = vector.zero, vector.zero
	for _, i in a.parts do
		for _, child in i.children do
			local c = child._i
			if (c.class == "VectorForce" or c.class == "Torque") and value(c, "Enabled") then
				if not c.props.Attachment0 or not c.props.Attachment0._i.inWorld then
					error(`{c.class} has no active Attachment0`)
				elseif value(c, "RelativeTo").Name ~= "World" then
					error(`stand-in: {c.class}.RelativeTo {value(c, "RelativeTo").Name} is not modelled`)
				end
				if c.class == "Torque" then
					torque += value(c, "Torque")
				else
					if not value(c, "ApplyAtCenterOfMass") then
						error("stand-in: VectorForce away from the centre of mass is not modelled")
					end
					force += value(c, "Force")
				end
			end
		end
	end

	local steps = math.max(1, math.round(dt / STEP))
	local h = dt / steps
	for _ = 1, steps do
		lin += (force / m - create(0, gravity, 0)) * h
		local x, y, z = dot(ang, r), dot(ang, u), dot(ang, b)
		x += (dot(torque, r) - (inertia.z - inertia.y) * y * z) / inertia.x * h
		y += (dot(torque, u) - (inertia.x - inertia.z) * z * x) / inertia.y * h
		z += (dot(torque, b) - (inertia.y - inertia.x) * x * y) / inertia.z * h
		ang = r * x + u * y + b * z

		-- Contacts
		local contacts = {}
		for _, sample in a.samples do
			local i = sample.part
			local shape = i.shape
			for _, other in Geometry.near(self.index, shape.low, shape.high) do
				local o = other.part._i
				if o.assembly ~= a and value(o, "CanCollide") then
					local friction, elasticity =
						combine(i.props.CustomPhysicalProperties, o.props.CustomPhysicalProperties or WORLD)
					local wall = vector.zero
					if o.assembly and not o.assembly.anchored then
						wall = o.assembly.motion.lin
					end
					local function add(point: vector, depth: number, normal: vector)
						table.insert(contacts, {
							arm = point - p,
							depth = depth,
							normal = normal,
							friction = friction,
							elasticity = elasticity,
							wall = wall,
							push = 0,
							rub = vector.zero,
						})
					end
					for _, q in sample.points do
						local point = p + r * q.x + u * q.y + b * q.z
						local distance, _, normal = Geometry.closest(other, point)
						if distance < 0 then
							add(point, -distance, normal)
						end
					end
					-- Corners of the obstacle inside our box
					local s = other.half
					for sx = -1, 1, 2 do
						for sy = -1, 1, 2 do
							for sz = -1, 1, 2 do
								if not (other.kind == "Wedge" and sy == 1 and sz == -1) then
									local corner = other.p
										+ other.r * (sx * s.x)
										+ other.u * (sy * s.y)
										+ other.b * (sz * s.z)
									local distance, _, normal = Geometry.closest(shape, corner)
									if distance < 0 then
										add(corner, -distance, -normal)
									end
								end
							end
						end
					end
				end
			end
		end
		if #contacts > 0 then
			table.sort(contacts, function(c, d)
				return c.depth > d.depth
			end)
			local count = math.min(#contacts, 32)
			local function solve(v: vector): vector -- inverse inertia
				return r * (dot(v, r) / inertia.x) + u * (dot(v, u) / inertia.y) + b * (dot(v, b) / inertia.z)
			end
			for c = 1, count do
				local contact = contacts[c]
				local n = contact.normal
				contact.spin = solve(cross(contact.arm, n))
				contact.inverse = 1 / m + dot(cross(contact.spin, contact.arm), n)
				local approach = dot(lin + cross(ang, contact.arm) - contact.wall, n)
				-- slow contacts do not bounce
				contact.target = if approach < -3 then -approach * contact.elasticity else 0
			end
			for _ = 1, 12 do
				for c = 1, count do
					local contact = contacts[c]
					local n, arm = contact.normal, contact.arm
					local v = lin + cross(ang, arm) - contact.wall
					local push = math.max(0, contact.push + (contact.target - dot(v, n)) / contact.inverse)
					local delta = push - contact.push
					contact.push = push
					lin += n * (delta / m)
					ang += contact.spin * delta
					v = lin + cross(ang, arm) - contact.wall
					local slide = v - n * dot(v, n)
					local speed = vector.magnitude(slide)
					if speed > 1e-4 then
						local t = slide / speed
						local k = 1 / m + dot(cross(solve(cross(arm, t)), arm), t)
						local rub = contact.rub - t * (speed / k)
						local limit = contact.friction * push
						if vector.magnitude(rub) > limit then
							rub = vector.normalize(rub) * limit
						end
						local j = rub - contact.rub
						contact.rub = rub
						lin += j / m
						ang += solve(cross(arm, j))
					end
				end
			end
			local deepest = contacts[1]
			p += deepest.normal * (math.max(0, deepest.depth - 0.02) * 0.3)
			motion.contacts = (motion.contacts or 0) + 1
		end

		p += lin * h
		local angle = vector.magnitude(ang) * h
		if angle > 1e-9 then
			local axis = vector.normalize(ang)
			local c, s = math.cos(angle), math.sin(angle)
			local function turn(v: vector): vector
				return v * c + cross(axis, v) * s + axis * (dot(axis, v) * (1 - c))
			end
			r, u = vector.normalize(turn(r)), turn(u)
			u = vector.normalize(u - r * dot(u :: any, r))
			b = cross(r, u)
		end
		self:pose(a, self.G.CFrame.fromMatrix(p, r, u, b))
	end
	motion.lin, motion.ang = lin, ang
end

-- Places the whole assembly by its root.
function Physics.pose(self: any, a: any, cf: any)
	for k, i in a.parts do
		self:move(i, if i == a.root then cf else cf * a.offsets[k])
	end
end

-- Queries ----------------------------------------------------------------------------------------

function Physics.filter(params: any): (any) -> boolean
	local listed: { [any]: boolean } = {}
	local include, respect = false, false
	if params then
		for _, instance in params.FilterDescendantsInstances do
			listed[instance] = true
		end
		include = params.FilterType.Name == "Include"
		respect = params.RespectCanCollide
	end
	return function(part)
		local i = part._i
		if not value(i, if respect then "CanCollide" else "CanQuery") then
			return false
		end
		local at = part
		while at do
			if listed[at] then
				return include
			end
			at = at._i.parent
		end
		return not include
	end
end

function Physics.raycast(self: any, origin: vector, direction: vector, params: any): any
	if vector.magnitude(direction) > 15000 then
		error("Raycast: direction is longer than 15000 studs")
	end
	local target = origin + direction
	local accept = Physics.filter(params)
	local best, bestT, bestNormal = nil, math.huge, nil
	for _, shape in Geometry.near(self.index, vector.min(origin, target), vector.max(origin, target)) do
		local t, normal = Geometry.ray(shape, origin, direction)
		if t and t < bestT and accept(shape.part) then
			best, bestT, bestNormal = shape.part, t, normal
		end
	end
	local ground = self.terrainPart
	if ground and accept(ground) then
		local t, normal, material = Terrain.ray(self.terrain, origin, direction)
		if t and t < bestT then
			return Values.raycastResult(
				ground,
				origin + direction * t,
				normal,
				material,
				vector.magnitude(direction) * t
			)
		end
	end
	if not best then
		return nil
	end
	local material = value(best._i, "Material")
	return Values.raycastResult(
		best,
		origin + direction * bestT,
		bestNormal,
		material,
		vector.magnitude(direction) * bestT
	)
end

function Physics.spherecast(self: any, origin: vector, radius: number, direction: vector, params: any): any
	local target, pad = origin + direction, vector.one * radius
	local accept = Physics.filter(params)
	local best, bestT, bestPoint, bestNormal = nil, math.huge, nil, nil
	for _, shape in Geometry.near(self.index, vector.min(origin, target) - pad, vector.max(origin, target) + pad) do
		if accept(shape.part) then
			local t, point, normal = Geometry.sphere(shape, origin, radius, direction)
			if t and t < bestT then
				best, bestT, bestPoint, bestNormal = shape.part, t, point, normal
			end
		end
	end
	if not best then
		return nil
	end
	return Values.raycastResult(
		best,
		bestPoint,
		bestNormal,
		value(best._i, "Material"),
		vector.magnitude(direction) * bestT
	)
end

return Physics
