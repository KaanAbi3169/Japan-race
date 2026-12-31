--!strict
-- Minimal test harness for the plain luau CLI. One process per *.spec.luau file.
local T = {}

local passed, failed = 0, 0
local failures: { string } = {}

function T.test(name: string, fn: () -> ())
	local err = ""
	local ok = xpcall(fn, function(e)
		err = tostring(e) .. "\n" .. debug.traceback()
	end)
	if ok then
		passed += 1
		print(`  ok    {name}`)
	else
		failed += 1
		table.insert(failures, name)
		print(`  FAIL  {name}\n{err}`)
	end
end

function T.equal(actual: any, expected: any, message: string?)
	if actual ~= expected then
		error(`{message or "values differ"}: expected {expected}, got {actual}`, 2)
	end
end

function T.near(actual: number, expected: number, tolerance: number, message: string?)
	-- written so that NaN fails
	if not (math.abs(actual - expected) <= tolerance) then
		error(`{message or "value out of tolerance"}: expected {expected} +/- {tolerance}, got {actual}`, 2)
	end
end

function T.between(actual: number, lo: number, hi: number, message: string?)
	if not (actual >= lo and actual <= hi) then
		error(`{message or "value out of range"}: expected {lo}..{hi}, got {actual}`, 2)
	end
end

function T.truthy(value: any, message: string?)
	if not value then
		error(message or "expected a truthy value", 2)
	end
end

function T.throws(fn: () -> (), pattern: string?, message: string?)
	local ok, err = pcall(fn)
	if ok then
		error(message or "expected an error", 2)
	end
	if pattern and not string.find(tostring(err), pattern) then
		error(`error "{err}" does not match "{pattern}"`, 2)
	end
end

-- Must be the last call of every spec file; non-zero exit code on failure.
function T.finish()
	print(`RESULT passed={passed} failed={failed}`)
	if failed > 0 then
		error(`{failed} test(s) failed: {table.concat(failures, ", ")}`, 0)
	end
end

return T
