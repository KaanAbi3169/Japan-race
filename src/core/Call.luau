--!strict
-- Protected call that keeps the traceback of the failure. Shared by every service that isolates errors.
local Call = {}

-- Receives a fully formatted message. `Log:reporter(scope)` returns one of these.
export type ErrorReporter = (message: string) -> ()

local function withTraceback(err: any): string
	return `{tostring(err)}\n{debug.traceback()}`
end

-- Returns (true, first result) or (false, message with traceback).
function Call.protected(fn: (...any) -> ...any, ...: any): (boolean, any)
	return xpcall(fn, withTraceback, ...)
end

-- A broken reporter must never break the code that reports.
function Call.report(reporter: ErrorReporter, message: string)
	pcall(reporter, message)
end

return Call
