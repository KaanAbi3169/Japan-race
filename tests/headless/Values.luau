--!nonstrict
--[[
	Headless stand-in, NOT Roblox: datatypes, enums and run-time type checks. Names, argument types and overloads come
	from the engine's type definitions (Api.luau); only the arithmetic is written here. Anything that exists in Roblox
	but not here raises "not modelled", anything that does not exist in Roblox raises "not a valid member".
]]
local Values = {}

local api: any
local EnumItem = { __rbx = "EnumItem" }
local HIDDEN = { __mode = "k" }
Values.enums = {} :: { [string]: any }

-- Roblox' typeof(): "Vector3", "CFrame", "Instance", ...
function Values.typeof(v: any): string
	local kind = type(v)
	if kind == "vector" then
		return "Vector3"
	elseif kind == "table" then
		local mt = getmetatable(v)
		return if type(mt) == "table" and rawget(mt, "__rbx") then mt.__rbx else "table"
	end
	return kind
end

function Values.type(v: any): string
	local kind = type(v)
	return if kind == "table" and Values.typeof(v) ~= "table" then "userdata" else kind
end

-- A readable name for messages
function Values.describe(v: any): string
	local kind = Values.typeof(v)
	if kind == "Instance" then
		return v._i.class
	elseif kind == "EnumItem" then
		return tostring(v)
	end
	return kind
end

local ALIAS = {
	ContentId = "string",
	unknown = "any",
	Variant = "any",
	Object = "Instance",
}
local PRIMITIVE = { number = 1, string = 1, boolean = 1, buffer = 1, thread = 1, table = 1, ["function"] = 1 }

-- Is `v` assignable to the type expression `t` of the definitions file?
function Values.is(v: any, t: any): boolean
	if type(t) == "table" then
		local kind = t[1]
		if kind == "?" then
			return v == nil or Values.is(v, t[2])
		elseif kind == "|" then
			for i = 2, #t do
				if Values.is(v, t[i]) then
					return true
				end
			end
			return false
		elseif kind == "[]" then
			if type(v) ~= "table" or getmetatable(v) then
				return false
			end
			local count = 0
			for k, item in v do
				count += 1
				if type(k) ~= "number" or not Values.is(item, t[2]) then
					return false
				end
			end
			return count == #v
		end
		error(`type {kind} is not understood by the stand-in`)
	end
	if t == "any" then
		return v ~= nil
	end
	local actual = Values.typeof(v)
	if actual == t then
		return true
	elseif PRIMITIVE[t] then
		return false
	elseif actual == "EnumItem" then
		return t == "EnumItem" or t == "Enum" .. v._enum
	elseif actual == "Instance" then
		return v._i.desc.is[t] == true
	end
	local other = ALIAS[t]
	if other then
		return Values.is(v, other)
	elseif not api.classes[t] and not api.values[t] and t ~= "nil" and string.sub(t, 1, 4) ~= "Enum" then
		error(`type "{t}" is not understood by the stand-in`)
	end
	return t == "nil" and v == nil
end

local function typeText(t: any): string
	if type(t) == "string" then
		return t
	elseif t[1] == "?" then
		return typeText(t[2]) .. "?"
	elseif t[1] == "[]" then
		return `\{ {typeText(t[2])} \}`
	elseif t[1] == "..." then
		return "..." .. typeText(t[2])
	end
	local parts = {}
	for i = 2, #t do
		parts[i - 1] = typeText(t[i])
	end
	return table.concat(parts, " | ")
end
Values.typeText = typeText

-- Problem of the arguments with one overload, nil = fits
local function mismatch(params: { any }, ...: any): string?
	local count = select("#", ...)
	local limit = #params
	for i = 1, math.max(limit, count) do
		local param = params[i]
		local value = nil
		if i <= count then
			value = (select(i, ...))
		end
		local last = params[limit]
		if limit > 0 and i >= limit and type(last) == "table" and last[1] == "..." then
			-- `...any` may contain nil
			if i <= count and last[2] ~= "any" and not Values.is(value, last[2]) then
				return `argument {i} must be {typeText(last[2])}, got {Values.describe(value)}`
			end
		elseif i > limit then
			return `takes {limit} argument(s), got {count}`
		elseif not Values.is(value, param) then
			return `argument {i} must be {typeText(param)}, got {Values.describe(value)}`
		end
	end
	return nil
end

function Values.checkArguments(name: string, overloads: { any }, ...: any)
	local problem
	for _, params in overloads do
		local found = mismatch(params, ...)
		if not found then
			return
		end
		problem = problem or found
	end
	error(`{name}: {problem}`, 3)
end

local function dot(a: vector, b: vector): number
	return vector.dot(a, b)
end

--[[
	Builds a datatype. fields: readers, methods: functions; both must exist in the definitions.
	Objects are frozen tables with private keys that start with "_".
]]
local function datatype(name: string, fields: { [string]: any }, methods: { [string]: any }, operators: any?): any
	local definition = assert(api.values[name], name)
	local wrapped = {}
	for key in fields do
		assert(definition.p[key], `stand-in invents {name}.{key}`)
	end
	for key, method in methods do
		local overloads = assert(definition.m[key], `stand-in invents {name}:{key}`)
		wrapped[key] = function(self, ...)
			if Values.typeof(self) ~= name then
				error(`{name}.{key} must be called with ":"`, 2)
			end
			Values.checkArguments(`{name}:{key}`, overloads, ...)
			return method(self, ...)
		end
	end
	local mt: any = operators or {}
	for key in mt do
		assert(key == "__eq" or key == "__tostring" or definition.m[key], `stand-in invents {name}.{key}`)
	end
	mt.__rbx = name
	mt.__index = function(self, key)
		local read = fields[key]
		if read then
			return read(self)
		end
		local method = wrapped[key]
		if method then
			return method
		elseif definition.p[key] or definition.m[key] then
			error(`stand-in: {name}.{tostring(key)} is not modelled`, 2)
		end
		error(`{tostring(key)} is not a valid member of {name}`, 2)
	end
	mt.__newindex = function(_, key)
		error(`{name}.{tostring(key)} cannot be assigned to`, 2)
	end
	mt.__iter = function()
		error(`{name} cannot be iterated`, 2)
	end
	return mt
end

local function statics(name: string, functions: { [string]: any }): any
	local definition = api.statics[name]
	local out = {}
	for key, value in functions do
		local overloads = assert(definition[key], `stand-in invents {name}.{key}`)
		if overloads == true then
			out[key] = value
		else
			out[key] = function(...)
				Values.checkArguments(`{name}.{key}`, overloads, ...)
				return value(...)
			end
		end
	end
	return setmetatable(out, {
		__index = function(_, key)
			error(
				if definition[key]
					then `stand-in: {name}.{tostring(key)} is not modelled`
					else `{tostring(key)} is not a valid member of {name}`,
				2
			)
		end,
	})
end

function Values.setup(definitions: any): { [string]: any }
	api = definitions
	local G: { [string]: any } = {}

	-- Enums
	for name, items in api.enums do
		local values = {}
		for _, item in items do
			local number = api.enumValues[name] and api.enumValues[name][item]
			values[item] = table.freeze(setmetatable({ _enum = name, _name = item, _value = number }, EnumItem))
		end
		Values.enums[name] = values
	end
	EnumItem.__index = function(self, key)
		if key == "Name" then
			return self._name
		elseif key == "Value" then
			return self._value or error(`stand-in: value of {tostring(self)} is not known`, 2)
		end
		error(`{tostring(key)} is not a valid member of {tostring(self)}`, 2)
	end
	EnumItem.__tostring = function(self)
		return `Enum.{self._enum}.{self._name}`
	end
	G.Enum = setmetatable({}, {
		__index = function(_, name)
			local values = Values.enums[name]
			if not values then
				error(`{tostring(name)} is not a valid member of Enum`, 2)
			end
			return setmetatable({}, {
				__rbx = "Enum",
				__index = function(_, item)
					return values[item] or error(`{tostring(item)} is not a valid member of Enum.{name}`, 2)
				end,
			})
		end,
	})

	-- CFrame: position and the three axes
	local CF: any
	local function cframe(p: vector, r: vector, u: vector, b: vector): any
		return table.freeze(setmetatable({ _p = p, _r = r, _u = u, _b = b }, CF))
	end
	local function rotate(c: any, v: vector): vector
		return c._r * v.x + c._u * v.y + c._b * v.z
	end
	local function unrotate(c: any, v: vector): vector
		return vector.create(dot(c._r, v), dot(c._u, v), dot(c._b, v))
	end
	local function map(f: (any, vector) -> vector)
		return function(c, ...)
			local list = { ... }
			for i, v in list do
				list[i] = f(c, v)
			end
			return table.unpack(list)
		end
	end
	local function inverse(c: any): any
		return cframe(
			-unrotate(c, c._p),
			vector.create(c._r.x, c._u.x, c._b.x),
			vector.create(c._r.y, c._u.y, c._b.y),
			vector.create(c._r.z, c._u.z, c._b.z)
		)
	end
	CF = datatype("CFrame", {
		Position = function(c)
			return c._p
		end,
		X = function(c)
			return c._p.x
		end,
		Y = function(c)
			return c._p.y
		end,
		Z = function(c)
			return c._p.z
		end,
		XVector = function(c)
			return c._r
		end,
		YVector = function(c)
			return c._u
		end,
		ZVector = function(c)
			return c._b
		end,
		RightVector = function(c)
			return c._r
		end,
		UpVector = function(c)
			return c._u
		end,
		LookVector = function(c)
			return -c._b
		end,
		Rotation = function(c)
			return cframe(vector.zero, c._r, c._u, c._b)
		end,
	}, {
		Inverse = inverse,
		PointToWorldSpace = map(function(c, v)
			return c._p + rotate(c, v)
		end),
		PointToObjectSpace = map(function(c, v)
			return unrotate(c, v - c._p)
		end),
		VectorToWorldSpace = map(rotate),
		VectorToObjectSpace = map(unrotate),
	}, {
		__mul = function(a, b)
			if Values.typeof(a) ~= "CFrame" then
				error(`attempt to perform arithmetic (mul) on {Values.describe(a)} and CFrame`, 2)
			elseif type(b) == "vector" then
				return a._p + rotate(a, b)
			elseif Values.typeof(b) == "CFrame" then
				return cframe(a._p + rotate(a, b._p), rotate(a, b._r), rotate(a, b._u), rotate(a, b._b))
			end
			error(`attempt to perform arithmetic (mul) on CFrame and {Values.describe(b)}`, 2)
		end,
		__add = function(a, b)
			if Values.typeof(a) ~= "CFrame" or type(b) ~= "vector" then
				error(`attempt to add {Values.describe(a)} and {Values.describe(b)}`, 2)
			end
			return cframe(a._p + b, a._r, a._u, a._b)
		end,
		__sub = function(a, b)
			if Values.typeof(a) ~= "CFrame" or type(b) ~= "vector" then
				error(`attempt to subtract {Values.describe(b)} from {Values.describe(a)}`, 2)
			end
			return cframe(a._p - b, a._r, a._u, a._b)
		end,
		__eq = function(a, b)
			return a._p == b._p and a._r == b._r and a._u == b._u and a._b == b._b
		end,
		__tostring = function(c)
			local r, u, b = c._r, c._u, c._b
			return `{c._p}, {r.x}, {u.x}, {b.x}, {r.y}, {u.y}, {b.y}, {r.z}, {u.z}, {b.z}`
		end,
	})
	local X, Y, Z = vector.create(1, 0, 0), vector.create(0, 1, 0), vector.create(0, 0, 1)
	local function lookAlong(at: vector, direction: vector, up: vector?): any
		local back = -vector.normalize(direction)
		local side = vector.cross(up or Y, back)
		if vector.magnitude(side) < 1e-6 then
			side = X
		end
		local right = vector.normalize(side)
		return cframe(at, right, vector.cross(back, right), back)
	end
	local function angles(x: number, y: number, z: number): any
		local cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
		-- Rx * Ry * Rz
		return cframe(
			vector.zero,
			vector.create(cy * cz, cx * sz + sx * sy * cz, sx * sz - cx * sy * cz),
			vector.create(-cy * sz, cx * cz - sx * sy * sz, sx * cz + cx * sy * sz),
			vector.create(sy, -sx * cy, cx * cy)
		)
	end
	G.CFrame = statics("CFrame", {
		identity = cframe(vector.zero, X, Y, Z),
		new = function(x, y, z, ...)
			local rest = select("#", ...)
			if rest == 4 then
				error("stand-in: CFrame.new from a quaternion is not modelled", 3)
			elseif rest == 9 then
				local a, b, c, d, e, f, g, h, i = ...
				return cframe(
					vector.create(x, y, z),
					vector.create(a, d, g),
					vector.create(b, e, h),
					vector.create(c, f, i)
				)
			elseif type(x) == "number" then
				return cframe(vector.create(x :: any, y, z), X, Y, Z)
			elseif y then
				return lookAlong(x, y - x)
			end
			return cframe(x or vector.zero, X, Y, Z)
		end,
		Angles = angles,
		fromEulerAnglesXYZ = angles,
		fromAxisAngle = function(axis, angle)
			local k, c, s = vector.normalize(axis), math.cos(angle), math.sin(angle)
			local function turned(v: vector): vector
				return v * c + vector.cross(k, v) * s + k * vector.dot(k, v) * (1 - c)
			end
			return cframe(vector.zero, turned(X), turned(Y), turned(vector.create(0, 0, 1)))
		end,
		lookAt = function(at, target, up)
			return lookAlong(at, target - at, up)
		end,
		lookAlong = lookAlong,
		fromMatrix = function(p, r, u, b)
			return cframe(p, r, u, b or vector.cross(r, u))
		end,
	})

	-- Vector3 is the vector primitive; its members are reached through __v / __vc (see build.py).
	G.Vector3 = statics("Vector3", {
		zero = vector.zero,
		one = vector.one,
		xAxis = X,
		yAxis = Y,
		zAxis = Z,
		new = function(x, y, z)
			return vector.create(x or 0, y or 0, z or 0)
		end,
	})
	local VectorMethods = {
		Dot = dot,
		Cross = vector.cross,
		Lerp = function(a, b, t)
			return a + (b - a) * t
		end,
		Max = function(...)
			return vector.max(...)
		end,
		Min = function(...)
			return vector.min(...)
		end,
		Abs = vector.abs,
	}
	function Values.vectorField(v: any, key: string): any
		if type(v) ~= "vector" then
			return v[key]
		end
		return if key == "Magnitude" then vector.magnitude(v) else vector.normalize(v)
	end
	function Values.vectorCall(v: any, key: string, ...: any): any
		if type(v) ~= "vector" then
			return v[key](v, ...)
		end
		Values.checkArguments(`Vector3:{key}`, api.values.Vector3.m[key], ...)
		local method = VectorMethods[key]
		if not method then
			error(`stand-in: Vector3:{key} is not modelled`, 2)
		end
		return method(v, ...)
	end

	-- Plain records
	local function record(name: string, keys: { string }, methods: { [string]: any }?, operators: any?): (...any) -> any
		local fields = {}
		for _, key in keys do
			fields[key] = function(self)
				return self["_" .. key]
			end
		end
		local ops: any = operators or {}
		ops.__eq = function(a, b)
			for _, key in keys do
				if a["_" .. key] ~= b["_" .. key] then
					return false
				end
			end
			return true
		end
		ops.__tostring = function(self)
			local parts = {}
			for i, key in keys do
				parts[i] = tostring(self["_" .. key])
			end
			return table.concat(parts, ", ")
		end
		local mt = datatype(name, fields, methods or {}, ops)
		return function(...)
			local self = {}
			for i, key in keys do
				self["_" .. key] = (select(i, ...))
			end
			return table.freeze(setmetatable(self, mt))
		end
	end

	local color
	color = record("Color3", { "R", "G", "B" }, {
		Lerp = function(a, b, t)
			return color(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
		end,
	})
	G.Color3 = statics("Color3", {
		new = function(r, g, b)
			return color(r or 0, g or 0, b or 0)
		end,
		fromRGB = function(r, g, b)
			for _, c in { r or 0, g or 0, b or 0 } do
				if c < 0 or c > 255 then
					error(`Color3.fromRGB: {c} is outside 0..255`, 3)
				end
			end
			return color((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
		end,
	})
	local region3 = datatype("Region3", {
		Size = function(self)
			return self._high - self._low
		end,
	}, {}, {})
	G.Region3 = statics("Region3", {
		new = function(low, high)
			if vector.min(low, high) ~= low then
				error("Region3.new: the first corner has to be the lower one", 3)
			end
			return table.freeze(setmetatable({ _low = low, _high = high }, region3))
		end,
	})
	local vector2 = record("Vector2", { "X", "Y" })
	G.Vector2 = statics("Vector2", {
		zero = vector2(0, 0),
		one = vector2(1, 1),
		new = function(x, y)
			return vector2(x or 0, y or 0)
		end,
	})
	local udim = record("UDim", { "Scale", "Offset" })
	G.UDim = statics("UDim", {
		new = function(scale, offset)
			return udim(scale or 0, offset or 0)
		end,
	})
	local udim2 = record("UDim2", { "X", "Y" })
	G.UDim2 = statics("UDim2", {
		new = function(a, b, c, d)
			if type(a) == "table" then
				return udim2(a, b)
			end
			return udim2(udim(a or 0, b or 0), udim(c or 0, d or 0))
		end,
		fromScale = function(x, y)
			return udim2(udim(x or 0, 0), udim(y or 0, 0))
		end,
		fromOffset = function(x, y)
			return udim2(udim(0, x or 0), udim(0, y or 0))
		end,
	})
	local range = record("NumberRange", { "Min", "Max" })
	G.NumberRange = statics("NumberRange", {
		new = function(low, high)
			return range(low, high or low)
		end,
	})
	for _, name in { "NumberSequence", "ColorSequence" } do
		local sequence = record(name, { "Keypoints" })
		G[name] = statics(name, {
			new = function(value)
				return sequence(value)
			end,
		})
	end
	local font = record("Font", { "Family", "Weight", "Style" })
	G.Font = statics("Font", {
		fromEnum = function(item)
			return font(item.Name, Values.enums.FontWeight.Regular, Values.enums.FontStyle.Normal)
		end,
	})
	local physical =
		record("PhysicalProperties", { "Density", "Friction", "Elasticity", "FrictionWeight", "ElasticityWeight" })
	G.PhysicalProperties = statics("PhysicalProperties", {
		new = function(density, friction, elasticity, frictionWeight, elasticityWeight)
			if type(density) ~= "number" then
				error("stand-in: PhysicalProperties.new(material) is not modelled", 3)
			end
			-- Roblox clamps silently; the game must not rely on that. Limits: engine reference, PhysicalProperties.
			for name, x in
				{
					density = { density, 0.0001, 100 },
					friction = { friction, 0, 2 },
					elasticity = { elasticity, 0, 1 },
					frictionWeight = { frictionWeight or 1, 0, 100 },
					elasticityWeight = { elasticityWeight or 1, 0, 100 },
				}
			do
				if not (x[1] >= x[2] and x[1] <= x[3]) then
					error(`PhysicalProperties: {name} {x[1]} is outside {x[2]}..{x[3]}`, 3)
				end
			end
			return physical(density, friction, elasticity, frictionWeight or 1, elasticityWeight or 1)
		end,
	})
	local content = record("Content", { "SourceType", "Object" })
	G.Content = statics("Content", {
		none = content(Values.enums.ContentSourceType.None, nil),
		fromObject = function(object)
			return content(Values.enums.ContentSourceType.Object, object)
		end,
	})
	Values.opaqueContent = function(mesh: any): any
		return content(Values.enums.ContentSourceType.Opaque, mesh)
	end
	Values.raycastResult = record("RaycastResult", { "Instance", "Position", "Normal", "Material", "Distance" })

	-- Mutable parameter objects with checked assignments
	local function params(name: string, defaults: { [string]: any })
		local definition = api.values[name]
		local stored = setmetatable({}, HIDDEN) :: any
		local mt: any = { __rbx = name }
		mt.__index = function(self, key)
			if not definition.p[key] then
				error(`{tostring(key)} is not a valid member of {name}`, 2)
			end
			local value = stored[self][key]
			if value == nil then
				error(`stand-in: {name}.{key} is not modelled`, 2)
			end
			return value
		end
		mt.__newindex = function(self, key, value)
			if not definition.p[key] then
				error(`{tostring(key)} is not a valid member of {name}`, 2)
			elseif not Values.is(value, definition.p[key]) then
				error(`{name}.{key} must be {typeText(definition.p[key])}, got {Values.describe(value)}`, 2)
			elseif defaults[key] == nil then
				error(`stand-in: {name}.{key} is not modelled`, 2)
			end
			-- The engine copies the list
			stored[self][key] = if type(value) == "table" and not getmetatable(value) then table.clone(value) else value
		end
		G[name] = statics(name, {
			new = function()
				local self = setmetatable({}, mt)
				stored[self] = table.clone(defaults)
				return self
			end,
		})
	end
	local filter = Values.enums.RaycastFilterType.Exclude
	params("RaycastParams", {
		FilterType = filter,
		FilterDescendantsInstances = {},
		RespectCanCollide = false,
		IgnoreWater = false,
	})
	params("OverlapParams", {
		FilterType = filter,
		FilterDescendantsInstances = {},
		RespectCanCollide = false,
		MaxParts = 0,
	})

	-- Every other global datatype exists, but must be added here before the game can use it.
	for name in api.statics do
		if not G[name] then
			G[name] = setmetatable({}, {
				__index = function(_, key)
					error(`stand-in: datatype {name}.{tostring(key)} is not modelled`, 2)
				end,
			})
		end
	end

	local function numbers(text: string): { number }
		local out = {}
		for part in string.gmatch(text, "[^,%s]+") do
			table.insert(out, tonumber(part) or error(text))
		end
		return out
	end
	-- Turns a default of api_facts.json into a value; nil = not understood.
	function Values.parse(kind: string, text: string): any
		if kind == "number" then
			return tonumber(text)
		elseif kind == "string" then
			return text
		elseif kind == "boolean" then
			return text == "true"
		elseif kind == "EnumItem" then
			local parts = string.split(text, ".")
			return Values.enums[parts[2]] and Values.enums[parts[2]][parts[3]]
		elseif kind == "Vector3" then
			return vector.create(table.unpack(numbers(text)))
		elseif kind == "CFrame" or kind == "Color3" or kind == "Vector2" or kind == "UDim" or kind == "UDim2" then
			return G[kind].new(table.unpack(numbers(text)))
		elseif kind == "Font" then
			local parts = string.split(text, ", ")
			return font(parts[1], Values.enums.FontWeight[parts[2]], Values.enums.FontStyle[parts[3]])
		elseif kind == "Content" and text == "Content(None)" then
			return G.Content.none
		end
		return nil
	end
	return G
end

return Values
