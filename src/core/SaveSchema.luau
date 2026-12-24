--!strict
--[[
	Versioned save data. Stored form: { version = n, data = {...} }.
	versions[n] describes version n: `migrate` turns data of version n-1 into version n, `validate` returns a
	problem or nil. Migrations always work on a copy, the caller's table is never modified.
]]
local SaveSchema = {}
SaveSchema.__index = SaveSchema

export type Data = { [any]: any }
export type Envelope = { version: number, data: Data }
export type Version = {
	migrate: ((old: Data) -> Data)?, -- required from version 2 on
	validate: ((data: Data) -> string?)?,
}
export type ErrorCode = "corrupt" | "newer_version" | "migration_failed" | "invalid"
export type LoadResult = { ok: true, data: Data, fromVersion: number } | { ok: false, code: ErrorCode, message: string }
type Fields = { _versions: { Version }, version: number }
export type SaveSchema = typeof(setmetatable({} :: Fields, SaveSchema))

--[[
	Deep copy restricted to what survives JSON / DataStores: finite numbers, UTF-8 strings, booleans and tables that are
	either dense arrays or string-keyed maps. Returns nil and the path of the first problem otherwise.
]]
function SaveSchema.copy(value: any): (any, string?)
	local open: { [any]: boolean } = {} -- tables on the current path, to detect cycles

	local function copy(v: any, path: string): any
		local kind = type(v)
		if kind == "string" then
			if not utf8.len(v) then
				error(`{path}: string is not valid UTF-8`, 0)
			end
			return v
		elseif kind == "boolean" then
			return v
		elseif kind == "number" then
			if v ~= v or math.abs(v) == math.huge then
				error(`{path}: number is not finite`, 0)
			end
			return v
		elseif kind ~= "table" then
			error(`{path}: {kind} cannot be saved`, 0)
		elseif open[v] then
			error(`{path}: cyclic reference`, 0)
		end
		open[v] = true
		local out: Data = {}
		local length, count = #v, 0
		for key, child in v do
			count += 1
			if length > 0 then
				if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > length then
					error(`{path}: mixed or sparse table`, 0)
				end
			elseif type(key) ~= "string" then
				error(`{path}: key {tostring(key)} is not a string`, 0)
			elseif not utf8.len(key) then
				error(`{path}: a key is not valid UTF-8`, 0)
			end
			out[key] = copy(child, `{path}.{tostring(key)}`)
		end
		if length > 0 and count ~= length then
			error(`{path}: mixed or sparse table`, 0)
		end
		open[v] = nil
		return out
	end

	local ok, result = pcall(copy, value, "data")
	if ok then
		return result, nil
	end
	return nil, tostring(result)
end

function SaveSchema.new(versions: { Version }): SaveSchema
	assert(#versions >= 1, "SaveSchema needs at least one version")
	assert(versions[1].migrate == nil, "version 1 has nothing to migrate from")
	for number = 2, #versions do
		assert(versions[number].migrate, `version {number} needs a migrate function`)
	end
	return setmetatable({ _versions = table.clone(versions), version = #versions } :: Fields, SaveSchema)
end

local function fail(code: ErrorCode, message: string): LoadResult
	return { ok = false :: false, code = code, message = message }
end

-- A validator that throws (e.g. indexing a missing field) counts as "invalid".
local function problemIn(self: SaveSchema, version: number, data: Data): string?
	local validate = self._versions[version].validate
	if not validate then
		return nil
	end
	local ok, problem = pcall(validate, data)
	if ok and problem == nil then
		return nil
	end
	return `version {version}: {tostring(problem)}`
end

-- Validates and migrates step by step. Never throws because of bad data.
function SaveSchema.load(self: SaveSchema, stored: any): LoadResult
	if type(stored) ~= "table" or type(stored.data) ~= "table" then
		return fail("corrupt", "expected { version, data }")
	end
	local from = stored.version
	if type(from) ~= "number" or from < 1 or from % 1 ~= 0 then
		return fail("corrupt", `invalid version {tostring(from)}`)
	elseif from > self.version then
		return fail("newer_version", `save has version {from}, this build supports up to {self.version}`)
	end
	local data, copyProblem = SaveSchema.copy(stored.data)
	if copyProblem then
		return fail("corrupt", copyProblem)
	end
	local problem = problemIn(self, from, data)
	if problem then
		return fail("invalid", problem)
	end
	for version = from + 1, self.version do
		local migrate = self._versions[version].migrate :: (Data) -> Data
		local ok, migrated = pcall(migrate, data)
		if not ok or type(migrated) ~= "table" then
			local reason = if ok then "migrate returned no table" else tostring(migrated)
			return fail("migration_failed", `to version {version}: {reason}`)
		end
		local clean, migratedProblem = SaveSchema.copy(migrated)
		if migratedProblem then
			return fail("migration_failed", `to version {version}: {migratedProblem}`)
		end
		problem = problemIn(self, version, clean)
		if problem then
			return fail("migration_failed", problem)
		end
		data = clean
	end
	return { ok = true :: true, data = data, fromVersion = from }
end

-- Validated deep copy ready to be stored, or nil and the problem.
function SaveSchema.pack(self: SaveSchema, data: Data): (Envelope?, string?)
	local copy, copyProblem = SaveSchema.copy(data)
	if copyProblem then
		return nil, copyProblem
	elseif type(copy) ~= "table" then
		return nil, "data must be a table"
	end
	local problem = problemIn(self, self.version, copy)
	if problem then
		return nil, problem
	end
	return { version = self.version, data = copy }, nil
end

return SaveSchema
