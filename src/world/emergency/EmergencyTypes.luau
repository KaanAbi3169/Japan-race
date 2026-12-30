--!strict
--[[
	What the parts of the emergency package tell each other. The true state of a player's car has no type here: it is
	`Perception.Truth`, and only Perception takes it.
]]
export type Offence = "speeding" | "red_light" | "refusal" | "dangerous" | "collision"
export type Source = "unit" | "camera" | "witness"
-- plate: nil = not read
export type Description = { body: string, colour: string, plate: string? }
-- A place on the road graph: way of Streets, m from its start
export type Spot = { way: number, along: number }

-- One car in the view of at least one unit, now.
export type Sighting = {
	track: number, -- the same for as long as units keep him in view; a new number each time he is found again
	unit: number, -- the nearest one that sees him
	time: number,
	position: vector,
	heading: number,
	speed: number, -- m/s
	description: Description,
	permit: boolean, -- drives in an organised event
	impact: number, -- m/s his car brought into a car or person since the last step, 0 = none, or he was struck
	struck: boolean?, -- somebody else drove into him since the last step
	pushed: boolean?, -- moves as somebody else's car makes him move, not faster
	bystanders: number, -- people and other vehicles close to him
}
-- What a camera or a caller tells the control room, after a delay.
export type Report = {
	source: Source,
	observedAt: number,
	position: vector,
	heading: number,
	speed: number, -- 0 = not measured
	description: Description,
	offence: Offence,
}
-- A player who is not where he was: reset, garage, race, exit. No knowledge for units (they are not told a place), but
-- the end of a case about one of these tracks. forced = the server did it, not he.
-- evasion: what a forced one is for somebody who had fled, because he can bring it about: his own wish, or a fine by mail.
export type Departure = { tracks: { number }, forced: boolean, evasion: Evasion? }
export type Evasion = "wish" | "mail"
export type Observations = {
	time: number,
	sightings: { Sighting },
	reports: { Report },
	departures: { Departure }?,
}

-- Why the control room believes something
export type Evidence = { source: Source, observedAt: number, unit: number? }
export type Record = {
	description: Description,
	position: vector,
	heading: number,
	speed: number,
	spot: Spot?, -- nil beside the streets
	evidence: Evidence,
	seenAt: number, -- last time a unit had him in view; the search ends by this clock alone
}

-- A station of the service or a camera
export type Post = { position: vector, heading: number }
export type Pose = { position: vector, heading: number, speed: number }

export type Behaviour =
	"patrol"
	| "respond" -- on the way to a known place
	| "request_stop" -- behind him with lights, asks him to pull over
	| "pursue"
	| "search"
	| "post" -- waits at a junction ahead, on its own lane
	| "block" -- roadblock, see Dispatcher.World.blocks for its geometry
	| "stand" -- stays where it is, at a stopped car
	| "return" -- to its station; the host may take it away once nobody sees it
-- A car the unit sees on its way. The driver keeps `gap` behind it, or, with `aside`, drives past at walking pace, that many
-- m right of the kerb lane.
export type Ahead = { place: vector, meters: number, speed: number, gap: number, aside: number? }
export type Goal = {
	unit: number,
	behaviour: Behaviour,
	place: vector,
	heading: number,
	spot: Spot, -- the same place on the road graph
	gap: number, -- m of road to keep from the place
	speed: number, -- m/s, never faster on the way
	arrive: number, -- m/s at the end of the way
	ahead: Ahead?,
	turn: boolean, -- there is room to turn round here
	onward: boolean?, -- from the host: no gap came to turn round, on to the next junction by any exit
	wait: boolean?, -- from the host: somebody is coming, so it stands until it may begin to turn
	signal: "off" | "lights" | "siren",
	case: number?,
	evidence: Evidence?, -- nil only without a case
}

return {}
