--!strict
--[[
	Layered scalar configuration. The schema holds the defaults; later layers win over earlier ones.
	A layer is applied completely or, if any value is invalid, not at all.
]]
local Config = {}
Config.__index = Config

export type Value = number | string | boolean
export type Rule = {
	default: Value, -- also defines the type
	min: number?,
	max: number?,
	integer: boolean?,
	oneOf: { Value }?,
}
export type Schema = { [string]: Rule }
type Fields = { _schema: Schema, _order: { string }, _layers: { [string]: { [string]: Value } } }
export type Config = typeof(setmetatable({} :: Fields, Config))

local function check(key: string, rule: Rule, value: any): string?
	local expected = type(rule.default)
	if type(value) ~= expected then
		return `{key}: expected {expected}, got {type(value)}`
	end
	if type(value) == "number" then
		if value ~= value or math.abs(value) == math.huge then
			return `{key}: must be finite`
		elseif rule.integer and value % 1 ~= 0 then
			return `{key}: must be an integer, got {value}`
		elseif rule.min and value < rule.min then
			return `{key}: {value} is below {rule.min}`
		elseif rule.max and value > rule.max then
			return `{key}: {value} is above {rule.max}`
		end
	end
	if rule.oneOf and not table.find(rule.oneOf, value) then
		return `{key}: "{tostring(value)}" is not allowed`
	end
	return nil
end

-- `layers` from weakest to strongest, e.g. { "place", "server", "session" }.
function Config.new(schema: Schema, layers: { string }): Config
	for key, rule in schema do
		local kind = type(rule.default)
		assert(kind == "number" or kind == "string" or kind == "boolean", `{key}: default must be a scalar`)
		assert(rule.min == rule.min and rule.max == rule.max, `{key}: min and max must not be NaN`)
		local problem = check(key, rule, rule.default)
		assert(problem == nil, `invalid default - {problem}`)
	end
	local contents: { [string]: { [string]: Value } } = {}
	for _, layer in layers do
		assert(contents[layer] == nil, `layer "{layer}" declared twice`)
		contents[layer] = {}
	end
	return setmetatable({ _schema = schema, _order = table.clone(layers), _layers = contents } :: Fields, Config)
end

-- Replaces the content of a layer ({} clears it). Returns false and every problem found, sorted.
function Config.setLayer(self: Config, layer: string, values: { [string]: any }): (boolean, { string })
	if not self._layers[layer] then
		error(`unknown config layer "{layer}"`, 2)
	end
	local problems: { string } = {}
	for key, value in values do
		local rule = self._schema[key]
		local problem = if rule then check(key, rule, value) else `{tostring(key)}: unknown key`
		if problem then
			table.insert(problems, problem)
		end
	end
	if #problems > 0 then
		table.sort(problems)
		return false, problems
	end
	self._layers[layer] = table.clone(values)
	return true, problems
end

-- Effective value and the layer it comes from ("default" for the schema).
function Config.resolve(self: Config, key: string): (Value, string)
	local rule = self._schema[key]
	if not rule then
		error(`unknown config key "{key}"`, 2)
	end
	for index = #self._order, 1, -1 do
		local layer = self._order[index]
		local value = self._layers[layer][key]
		if value ~= nil then
			return value, layer
		end
	end
	return rule.default, "default"
end

function Config.number(self: Config, key: string): number
	local value = self:resolve(key)
	assert(type(value) == "number", `config key "{key}" is not a number`)
	return value
end

function Config.string(self: Config, key: string): string
	local value = self:resolve(key)
	assert(type(value) == "string", `config key "{key}" is not a string`)
	return value
end

function Config.boolean(self: Config, key: string): boolean
	local value = self:resolve(key)
	assert(type(value) == "boolean", `config key "{key}" is not a boolean`)
	return value
end

return Config
