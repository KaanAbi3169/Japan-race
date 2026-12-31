--!strict
--[[
	Every number that decides how strict the service is, in one place. Set for a racing game: driving briskly is normal,
	being stopped is an event. Lists run by level 1 to 4. Reasons and measured effect: POLICE_SYSTEM.md.
]]
local EmergencyConfig = {
	-- What counts, against the speed limit: factor and m/s on top
	SPEEDING = { factor = 1.35, extra = 3 },
	RECKLESS = { factor = 2, extra = 5 },
	SPEEDING_TIME = 1.5, -- s without a break
	RECKLESS_TIME = 3,
	RED_TIME = 1.5, -- s the light has been red
	RED_SPEED = 9, -- m/s; whoever creeps over the line is spoken to by nobody
	COLLISION = 4, -- m/s his car brought into it
	STRUCK_TIME = 6, -- s after being struck in which nothing is held against him
	STRUCK_REST = 6, -- s after that in which another blow excuses nothing

	-- After a case
	PAUSE = 300, -- s in which a car is left alone after a stop, a broken off pursuit or a check
	PAUSE_DANGEROUS = 45, -- the same for dangerous driving and collisions
	MEMORY = 240, -- s a plate that got away counts as known to flee

	-- During a case
	REQUEST_REACH = 40, -- m
	PATIENCE = 12, -- s to find a place to stop
	PATIENCE_SLOW = 30, -- the same for somebody who has slowed down
	SEARCH = { 60, 90, 120, 180 }, -- s without sight, then he got away
	CHASE = { 180, 180, 240, 300 }, -- s of pursuit in view, then it is broken off
	NOTICE = 90, -- s in view without any unit near him, then it is dropped
	LONGEST = 360, -- s, no case lasts longer
	FLIGHTS = 2, -- times out of view from which on level 3 becomes 4

	-- Units
	TEAM = { 1, 2, 3, 4 },
	PACE = { 1.5, 1.9, 2.4, 2.8 }, -- times the limit
	FASTEST = 50, -- m/s
	REACTION = 0.6, -- s from the eye to the pedal
	CARE = 0.75, -- share of the pace with bystanders at risk

	-- Fines: share of the cash, highest amount (yen), s the car is held
	COMPLIED = { share = 0.01, cap = 5000, wait = 4 },
	ESCAPED_KNOWN = { share = 0.015, cap = 7500, wait = 0 },
	RECORDED = { share = 0.03, cap = 15000, wait = 0 },
	STOPPED = {
		{ share = 0.02, cap = 10000, wait = 8 },
		{ share = 0.04, cap = 25000, wait = 10 },
		{ share = 0.07, cap = 60000, wait = 12 },
		{ share = 0.10, cap = 120000, wait = 15 },
	},
}

return EmergencyConfig
