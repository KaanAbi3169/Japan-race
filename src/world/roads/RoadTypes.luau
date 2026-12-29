--!strict
--[[
	Data formats of the road system. A `Plan` is written by hand (see FirstDistrict), a `Network` is generated from it.

	PLAN. A road is a polyline whose points are node names or coordinates. It must run straight through every node on
	its way; coordinates in between are corners and get a radius. Two roads meet where they name the same node, and
	nowhere else (tests/world_roads.spec.luau); railway and river are crossed on a declared bridge or at a level
	crossing. RoadSurface can tell a road from one above it, but no plan uses that yet.

	NETWORK. Node = junction, end or level crossing. Edge = the part of one road between two nodes that follow each
	other. Lane = one driving lane of an edge, for its whole length between the two junction areas. Link = path through
	a junction from the end of one lane to the start of the next.
]]
local Alignment = require("./Alignment")
local GradeLine = require("./GradeLine")
local PhysicsTypes = require("../../physics/Types")
local RoadClasses = require("./RoadClasses")
local RoadSurface = require("./RoadSurface")

--[[
	Who waits at a junction (Link.rank, lower number goes first, equal numbers: the vehicle from the left goes first):
	  signal          one green phase per group. Group 1 = main road and the arm opposite to it, 2 = the crossing
	                  arms; an arm without an opposite one gets a group of its own. Inside a phase rank decides
	  priority        the main road goes first, the others stop at their stop line
	  equal           nobody has priority: left before right
	  level_crossing  every arm stops while a train is announced
	  turnaround      end of a road on a lot; vehicles may turn here (Link.path, radius 6.5 m, lot must be free)
]]
export type Control = "signal" | "priority" | "equal" | "level_crossing" | "turnaround"

export type PlanNode = {
	x: number,
	z: number,
	y: number?, -- m; without it the node lies on the ground plane of the plan
	slopeX: number?, -- dy/dx of the junction plane; default: ground plane, or flat if y is given
	slopeZ: number?,
	control: Control,
	main: string?, -- road with priority; default: the road of the highest class passing through
	crosswalk: boolean?,
}
export type PlanCorner = {
	x: number,
	z: number,
	radius: number,
	transition: number?, -- default: the ordinance value for this radius
	y: number?, -- height of the centre line in the middle of the corner
	grade: number?, -- with y: gradient held through the corner
}
export type StructureKind = "bridge" | "tunnel"
export type PlanRoad = {
	id: string,
	class: RoadClasses.ClassId,
	points: { string | PlanCorner },
	-- Marks by position, because arc lengths move whenever the plan is edited.
	structures: { { kind: StructureKind, x: number, z: number, length: number } }?,
	surfaces: { { surface: PhysicsTypes.SurfaceId, x: number, z: number, length: number } }?,
}
export type PlanLot = {
	id: string,
	node: string, -- the lot lies on the plane of this node and must contain it
	x: number,
	z: number,
	width: number, -- m along the local x axis
	depth: number,
	heading: number, -- rad
	surface: PhysicsTypes.SurfaceId,
}
-- Reserved strips that are not roads: railway and river. Points as in `Alignment.Vertex`, heights by position.
export type PlanCorridor = {
	id: string,
	kind: "rail" | "river",
	halfWidth: number,
	points: { Alignment.Vertex },
	y0: number, -- height at the first point, linear to
	y1: number, -- the last point
}
export type PlanRoute = {
	id: string,
	circuit: boolean,
	nodes: { string }, -- in driving order; a circuit names its first node again at the end
	startOffset: number, -- m from the first node to the start line
	finishOffset: number?, -- m before the last node, sprint only
	spacing: number, -- m between gates, about
}
export type Plan = {
	id: string,
	ground: { y: number, slopeX: number, slopeZ: number }, -- plane of the town, y at the origin
	nodes: { [string]: PlanNode },
	roads: { PlanRoad },
	lots: { PlanLot },
	corridors: { PlanCorridor },
	spawn: { x: number, z: number, heading: number, lot: string },
	routes: { PlanRoute },
}

export type Arm = {
	edge: number, -- edge index
	atStart: boolean, -- the node is the start (s = from) of the edge
	dx: number, -- unit direction away from the node
	dz: number,
	halfWidth: number,
	trim: number, -- m from the node to the end of the junction area; lanes and markings end here
	stopLine: number, -- m from the node
	main: boolean,
	signalGroup: number,
}
export type Node = {
	index: number,
	id: string,
	position: vector,
	slopeX: number,
	slopeZ: number,
	control: Control,
	crosswalk: boolean,
	arms: { Arm }, -- clockwise seen from above
	outline: { vector }, -- closed polygon of the junction area on the node plane, clockwise
	links: { number },
	lot: string?,
}
export type Structure = { kind: StructureKind, from: number, to: number }
export type Road = {
	index: number,
	id: string,
	class: RoadClasses.RoadClass,
	alignment: Alignment.Alignment,
	grade: GradeLine.GradeLine,
	surface: RoadSurface.Table,
	nodes: { { node: number, s: number } }, -- ascending s
	edges: { number },
	structures: { Structure },
}
export type Edge = {
	index: number,
	road: number,
	from: number, -- node index
	to: number,
	s0: number, -- arc length on the road at the two nodes
	s1: number,
	trim0: number, -- length of the junction areas at both ends
	trim1: number,
	lanes: { number },
}
export type Lane = {
	index: number,
	edge: number,
	direction: number, -- +1 along rising s, -1 against it
	order: number, -- 1 = next to the left kerb of its direction
	u: number, -- lateral position of the lane centre on the road
	width: number,
	limit: number, -- m/s
	links: { number }, -- ways on at its end
}
export type Movement = "straight" | "left" | "right" | "turnaround"
-- Drivable ground beside a road (forecourt, car park, carport), an even rectangle. The town knows them, the road parts
-- lower the kerb in front of them.
export type Driveway = {
	left: vector, -- ends of the front edge, on the surface, as seen from the street
	right: vector,
	back: vector, -- from the front edge to the rear edge, along the surface
}
export type Link = {
	index: number,
	node: number,
	from: number, -- lane
	to: number,
	movement: Movement,
	rank: number, -- 1 = goes first, see Control
	signalGroup: number,
	-- Cubic Bezier control points on the road surface. Junctions.linkPoint gives places on any link.
	p0: vector,
	p1: vector,
	p2: vector,
	p3: vector,
	-- Turnarounds only: points about every 0.5 m that replace the Bezier curve between p0 and p3
	path: { vector }?,
	length: number,
}
export type Corridor = {
	id: string,
	kind: "rail" | "river",
	halfWidth: number,
	alignment: Alignment.Alignment,
	y0: number,
	y1: number,
}
export type Network = {
	plan: Plan,
	roads: { Road },
	nodes: { Node },
	edges: { Edge },
	lanes: { Lane },
	links: { Link },
	corridors: { Corridor },
	field: RoadSurface.Field,
	roadById: { [string]: Road },
	nodeById: { [string]: Node },
	spawn: { position: vector, heading: number },
}

return {}
