--!strict
--[[
	Canonical JSON for vehicle data: sorted keys, shortest round-trip numbers, vectors as
	{x, y, z} objects. Identical input always gives identical text, so files can be diffed and
	fingerprinted. Pure replacement for HttpService in tests and command line tools.
]]
local SpecJson = {}

local ESCAPES: { [string]: string } = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}
local UNESCAPES: { [string]: string } = {
	n = "\n",
	r = "\r",
	t = "\t",
	b = "\b",
	f = "\f",
	["/"] = "/",
	["\\"] = "\\",
	['"'] = '"',
}

local function quote(s: string): string
	local escaped = string.gsub(s, '[%c"\\]', function(c: string): string
		return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
	end)
	return `"{escaped}"`
end

local function number(n: number): string
	if n ~= n or n == math.huge or n == -math.huge then
		error("JSON cannot represent a non-finite number", 0)
	end
	return if n == 0 then "0" else tostring(n) -- no "-0"
end

local function encode(value: any, indent: string?, prefix: string): string
	local kind = type(value)
	if kind == "string" then
		return quote(value)
	elseif kind == "number" then
		return number(value)
	elseif kind == "boolean" then
		return tostring(value)
	elseif kind == "vector" then
		value = { x = value.x, y = value.y, z = value.z }
	elseif kind ~= "table" then
		error(`JSON cannot represent a {kind}`, 0)
	end

	local inner = if indent then prefix .. indent else ""
	local parts: { string } = {}
	local scalar = true
	local count = 0
	for _ in value do
		count += 1
	end
	local isArray = #value == count
	if isArray then
		for _, item in ipairs(value) do
			scalar = scalar and type(item) ~= "table" and type(item) ~= "vector"
			table.insert(parts, encode(item, indent, inner))
		end
	else
		scalar = false
		local keys: { string } = {}
		for key in value do
			if type(key) ~= "string" then
				error("JSON objects need string keys; mixed or sparse table found", 0)
			end
			table.insert(keys, key)
		end
		table.sort(keys)
		for _, key in keys do
			table.insert(parts, quote(key) .. (if indent then ": " else ":") .. encode(value[key], indent, inner))
		end
	end
	local open, close = if isArray then "[" else "{", if isArray then "]" else "}"
	if not indent or #parts == 0 then
		return open .. table.concat(parts, ",") .. close
	elseif scalar then
		return open .. table.concat(parts, ", ") .. close
	end
	return `{open}\n{inner}{table.concat(parts, ",\n" .. inner)}\n{prefix}{close}`
end

-- An empty table encodes as []. `indent` (e.g. two spaces) enables pretty printing.
function SpecJson.encode(value: any, indent: string?): string
	return encode(value, indent, "")
end

local MAX_DEPTH = 64

function SpecJson.decode(text: string): any
	local position = 1

	local function fail(message: string): never
		error(`invalid JSON at byte {position}: {message}`, 0)
	end
	local function peek(): string
		position = string.find(text, "[^ \t\r\n]", position) or #text + 1
		return string.sub(text, position, position)
	end

	local function readString(): string
		position += 1
		local out: { string } = {}
		while true do
			local stop = string.find(text, '["\\]', position)
			if not stop then
				return fail("unterminated string")
			end
			table.insert(out, string.sub(text, position, stop - 1))
			position = stop + 1
			if string.sub(text, stop, stop) == '"' then
				return table.concat(out)
			end
			local escape = string.sub(text, position, position)
			position += 1
			if escape == "u" then
				local code = tonumber(string.sub(text, position, position + 3), 16)
				if not code or (code >= 0xD800 and code <= 0xDFFF) then
					return fail("unsupported unicode escape")
				end
				table.insert(out, utf8.char(code))
				position += 4
			else
				table.insert(out, UNESCAPES[escape] or fail("bad escape"))
			end
		end
	end

	local function read(depth: number): any
		if depth > MAX_DEPTH then
			fail("nested too deeply")
		end
		local c = peek()
		if c == '"' then
			return readString()
		elseif c == "{" or c == "[" then
			local close = if c == "{" then "}" else "]"
			local result: any = {}
			position += 1
			if peek() == close then
				position += 1
				return result
			end
			while true do
				if c == "{" then
					if peek() ~= '"' then
						fail("expected a key")
					end
					local key = readString()
					if peek() ~= ":" then
						fail("expected ':'")
					end
					position += 1
					result[key] = read(depth + 1)
				else
					table.insert(result, read(depth + 1))
				end
				local separator = peek()
				position += 1
				if separator == close then
					return result
				elseif separator ~= "," then
					fail("expected ',' or the closing bracket")
				end
			end
		end
		for word, value in { ["true"] = true, ["false"] = false } :: { [string]: boolean } do
			if string.sub(text, position, position + #word - 1) == word then
				position += #word
				return value
			end
		end
		local literal = string.match(text, "^-?%d+%.?%d*[eE]?[+-]?%d*", position)
		local parsed = if literal then tonumber(literal) else nil
		if not literal or not parsed then
			return fail("unexpected token")
		end
		position += #literal
		return parsed
	end

	local result = read(0)
	if peek() ~= "" then
		fail("trailing data")
	end
	return result
end

-- 32-bit FNV-1a of the canonical text; detects changed data, not tampering.
function SpecJson.fingerprint(value: any): string
	local text = encode(value, nil, "")
	local hash = 0x811C9DC5
	for i = 1, #text do
		hash = bit32.bxor(hash, string.byte(text, i))
		-- hash * 0x01000193 modulo 2^32 without leaving the exact double range
		local low, high = bit32.band(hash, 0xFFFF), bit32.rshift(hash, 16)
		hash = (low * 0x01000193 + (high * 0x0193 % 0x10000) * 0x10000) % 0x100000000
	end
	return string.format("%08x", hash)
end

return table.freeze(SpecJson)
