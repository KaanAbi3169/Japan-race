--!strict
--[[
	What the end of a case costs, as plain data. The server applies it: it knows the money, takes the fine and holds the
	car for `wait` seconds. Never more than a share of the cash, never a car, a part or progress. Pulling over when asked is
	the cheapest end for anybody whose plate is known.
]]
local Config = require("./EmergencyConfig")

export type Outcome =
	"complied" -- pulled over when asked
	| "stopped" -- fled first
	| "recorded" -- pursuit broken off, but the plate was read: the fine comes by mail
	| "abandoned" -- left by a reset, the garage, a race or the exit after he was asked to stop
	| "excused" -- the same, but the server moved him
	| "released" -- nothing certain against him
	| "escaped"
	| "escaped_known" -- got away, but the plate was read: the small fine comes by mail
export type Consequence = {
	fine: number, -- yen, whole
	towed: boolean, -- car goes to the garage as it is
	wait: number, -- s
	message: string, -- localisation key
}

local Consequences = {}

function Consequences.of(outcome: Outcome, level: number, cash: number): Consequence
	local stopped = Config.STOPPED[math.clamp(level, 1, 4)]
	local rate = if outcome == "complied" or outcome == "excused"
		then Config.COMPLIED
		elseif outcome == "stopped" or outcome == "abandoned" then stopped
		elseif outcome == "recorded" then Config.RECORDED
		elseif outcome == "escaped_known" then Config.ESCAPED_KNOWN
		else nil
	local money = if cash > 0 and cash < math.huge then cash else 0
	return {
		fine = if rate then math.min(money * rate.share, rate.cap) // 1 else 0,
		towed = outcome == "stopped" and level >= 3,
		wait = if rate and (outcome == "complied" or outcome == "stopped") then rate.wait else 0,
		message = `police.outcome.{outcome}`,
	}
end

return table.freeze(Consequences)
