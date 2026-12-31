#!/usr/bin/env python3
"""Proves that the headless stand-in notices mistakes: plants one typical error at a time in a scratch copy and
expects the smoke test to fail with the right message. Stand-in only, NOT Roblox Studio.
Usage: mutations.py [number ...]"""
import os, pathlib, re, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
GAME = pathlib.Path(os.environ.get("HEADLESS_ROOT", ROOT))

# what, file, old text, new text, scenarios, expected in the output
PLANTED = [
    ("misspelled property", "src/roblox/ChassisAdapter.luau", "Convert.meters(root.AssemblyLinearVelocity) - predicted",
     "Convert.meters(root.AssemblyLinearVelosity) - predicted", "boot",
     r"src/roblox/ChassisAdapter.luau:\d+: AssemblyLinearVelosity is not a valid member of Part"),
    ("unknown enum item", "src/roblox/Materials.luau", "Enum.Material.Rubber", "Enum.Material.Ruber", "boot",
     r"Ruber is not a valid member of Enum.Material"),
    ("unknown class", "src/roblox/ChassisBuilder.luau", 'Instance.new("WeldConstraint")', 'Instance.new("WeldConstrain")', "boot",
     r'Unable to create an Instance of type "WeldConstrain"'),
    ("wrong property type", "src/client/Hud.luau", "item.Size = size", "item.Size = Vector2.new(1, 1)", "boot",
     r"property Size of Frame. UDim2 expected, got Vector2"),
    ("wrong argument type", "src/roblox/GroundQuery.luau", "workspace:Raycast(\n\t\t\tConvert.studs(origin),",
     "workspace:Raycast(\n\t\t\tCFrame.new(Convert.studs(origin)),", "boot", r"Raycast: argument 1 must be Vector3, got CFrame"),
    ("swapped arguments", "src/client/ClientMain.luau", '"RedlineFrame", Enum.RenderPriority.Camera.Value,',
     'Enum.RenderPriority.Camera.Value, "RedlineFrame",', "boot", r"BindToRenderStep: argument 1 must be string, got number"),
    ("dot instead of colon", "src/server/GameServer.luau", "car.model:PivotTo(frame)", "car.model.PivotTo(frame)", "boot",
     r'PivotTo must be called with ":"'),
    ("nil call of an own method", "src/client/ClientMain.luau", "camera:snap()", "camera:snapp()", "boot",
     r"attempt to call .*snapp"),
    ("wrong order: ownership of an anchored part", "src/server/GameServer.luau",
     "\t\troot.Anchored = false\n\t\tplace(visit, car, root.CFrame, reason)", "\t\tplace(visit, car, root.CFrame, reason)", "boot",
     r"Network Ownership API cannot be called on Anchored parts"),
    ("server API on the client", "src/client/ClientMain.luau", "\t\tready:FireServer()", "\t\troot:SetNetworkOwner(player)\n\t\tready:FireServer()",
     "boot", r"Network Ownership API can only be called from the Server"),
    ("read-only property", "src/roblox/ChassisAdapter.luau", "\tVehicle.resetTransients(self.sim)", "\tself.root.ReceiveAge = 0\n\tVehicle.resetTransients(self.sim)",
     "boot", r"property ReceiveAge. Property is read only"),
    ("mixed table through a remote", "src/client/ClientMain.luau", 'reset:FireServer("station", station)',
     'reset:FireServer("station", { station, kind = 1 })', "drive", r"mixed table"),
    ("waits for a child that never comes", "src/client/ClientMain.luau", "remotes:WaitForChild(Protocol.STATE)",
     'remotes:WaitForChild("DriverStat")', "boot", r"Infinite yield possible"),
    ("wrong require path", "src/client/CameraRig.luau", "Redline/shared/Units", "Redline/core/Units", "boot", r'could not resolve child component "Units"'),
    ("NaN force", "src/roblox/ChassisAdapter.luau", "self._force.Force = Convert.force(force)", "self._force.Force = Convert.force(force * (0 / 0))",
     "boot", r"VectorForce.Force is set to a non-finite value"),
    ("players who joined during the start are forgotten", "src/server/GameServer.luau",
     "\tfor _, player in Players:GetPlayers() do\n\t\ttask.spawn(join, player)\n\tend\n", "", "boot", r"FAIL car spawned"),
    ("forgotten clean-up", "src/roblox/CarModel.luau", "\tself._folder:Destroy()\n", "", "multiplayer", r"FAIL leaving removes its visuals"),
    ("leaked connection", "src/client/ClientMain.luau", "\t\tdamage = nil\n\t\tready:FireServer()",
     "\t\tdamage = nil\n\t\tRunService.Heartbeat:Connect(function() end)\n\t\tready:FireServer()", "server rules", r"FAIL no connection leaks"),
    ("steering sign", "src/client/TouchControls.luau", "(x - 0.5) / 0.42", "(0.5 - x) / 0.42", "steer", r"FAIL finger right"),
    ("wrong unit of the torque", "src/roblox/Convert.luau", "(v * Units.ROWTON_STUDS_PER_NEWTON_METER)", "(v * Units.ROWTONS_PER_NEWTON)", "same physics",
     r"FAIL (pitch|roll|yaw) like the pure simulation"),
    ("wheel ray in metres", "src/roblox/GroundQuery.luau", "direction * (maxDistance * Units.STUDS_PER_METER)", "direction * maxDistance", "boot",
     r"FAIL rests on its wheels|FAIL ride height"),
    ("camera looks backwards", "src/client/CameraRig.luau", "if lookBack then yaw + math.pi else yaw", "if lookBack then yaw else yaw + math.pi", "camera",
     r"FAIL chase"),
    ("damage never sent", "src/server/GameServer.luau", "damage:FireClient(visit.player, car.model, changed)", "", "crash", r"FAIL server damage"),
    ("module without a result", "src/roblox/Convert.luau", "return table.freeze(Convert)", "", "boot", r"did not return exactly one value"),
    ("yield without task", "src/roblox/WorldBuilder.luau", "task.wait()", "wait()", "boot", r"wait\(\) is deprecated"),
    ("released without looking at the ground", "src/world/streaming/Release.luau", "\tlocal late = waited >= Release.LIMIT\n",
     "\tif device then\n\t\treturn \"go\"\n\tend\n\tlocal late = waited >= Release.LIMIT\n", "streaming placement", r"FAIL summit: with road and terrain"),
    ("terrain is written around the garage only", "src/server/GameServer.luau", "if #places > 0 then places else { spawn }", "{ spawn }",
     "streaming placement", r"FAIL summit: released before the limit"),
    ("the device never reports its ground", "src/client/streaming/GroundWatch.luau", "\t\tself._report(number, count.floor, count.terrain)\n", "",
     "boot", r"FAIL loading screen removed"),
    ("missing terrain keeps the car for ever", "src/world/streaming/Release.luau", 'return if late then "late" else "wait"', 'return "wait"',
     "streaming limit", r"FAIL released at the limit"),
    ("the driver does not learn why he waits", "src/client/ClientMain.luau", "race = if noGround", "race = if false", "streaming limit",
     r"FAIL the driver is told"),
    ("roads stream like decoration", "src/roblox/WorldBuilder.luau", "Enum.ModelStreamingMode.Persistent", "Enum.ModelStreamingMode.Nonatomic",
     "streaming join", r"FAIL whatever can be hit is persistent"),
    ("no ground is requested ahead", "src/server/GameServer.luau", "\t\t\t\t\trequestGround(visit, ahead, false)\n", "", "streaming pause",
     r"FAIL the server asked for the ground ahead"),
    ("any placement number is accepted", "src/server/GameServer.luau", "if waiting and report and number == waiting.number then",
     "if waiting and report then", "streaming rules", r"FAIL old reports do not count"),
    ("the end of a hold releases a car without ground", "src/server/GameServer.luau", "if car.waiting or now < (car.heldUntil or 0) then",
     "if (car.waiting and not car.heldUntil) or now < (car.heldUntil or 0) then\n\t\t\tcar.waiting = if now < (car.heldUntil or 0) then car.waiting else nil",
     "streaming race", r"FAIL the other one still waits after green"),
    ("workshop while waiting", "src/server/GameServer.luau", 'elseif car and stands(car) then\n\t\t\treturn "no_car"',
     'elseif car and car.heldUntil then\n\t\t\treturn "no_car"', "streaming rules", r"FAIL no workshop while waiting"),
    ("a placement asks for no ground", "src/server/GameServer.luau", "\t\trequestGround(visit, Convert.meters(frame.Position), true)\n", "",
     "streaming rules", r"FAIL the ground of summit is asked for"),
    ("a placement request is lost behind another", "src/server/GameServer.luau", "visit.nextGround = if must then position else visit.nextGround", "",
     "streaming rules", r"FAIL the ground of shrine is asked for"),
    ("the device ignores GameplayPaused", "src/client/streaming/GroundWatch.luau", "if Players.LocalPlayer.GameplayPaused then", "if false then",
     "streaming rules", r"FAIL a paused device has no ground"),
    ("a silent device blocks the road", "src/server/GameServer.luau", "\t\t\t\t\t\tsetSolid(car, false)", "\t\t\t\t\t\tsetSolid(car, true)",
     "streaming silent device", r"FAIL another car drives through"),
    ("traffic waits behind a ghost", "src/server/GameServer.luau", "if car and car.released and not car.ghost then\n\t\t\t\ttable.insert(drivers",
     "if car and car.released then\n\t\t\t\ttable.insert(drivers", "streaming ghost and traffic", r"FAIL traffic does not see the ghost"),
    ("solid again around somebody", "src/server/GameServer.luau", "if isInside(car) then", "if false then", "streaming silent device",
     r"FAIL not solid again while somebody is inside"),
    ("every reset starts the wait again", "src/server/GameServer.luau", "since = if before and same then before.since else now", "since = now",
     "streaming rules", r"FAIL resets do not prolong the wait"),
    ("an old hold refuses the TEST button", "src/server/GameServer.luau", "os.clock() < (car.heldUntil or 0) then", "car.heldUntil then",
     "streaming rules", r"FAIL TEST works after the hold"),
    ("RESET lands on the side of a wall", "src/server/GameServer.luau", "if not hit or hit.Normal.Y >= STEEP then", "if true then", "reset beside a wall",
     r"FAIL upright on the ground"),
    ("a number releases a new car", "src/server/GameServer.luau", "elseif number ~= nil then", "elseif false then", "streaming rules",
     r"FAIL a number does not release a new car"),
    ("the ground of the grid is not asked for", "src/server/GameServer.luau", "\t\t\t\trequestGround(visit, grid.position, true)\n", "",
     "streaming race", r"FAIL the ground of the grid is asked for"),
    ("the start counts from green for everybody", "src/race/Director.luau", "if known and waits then", "if false then", "streaming race",
     r"FAIL and gets his time to start"),
    ("dents reach the driver only", "src/server/CarDamage.luau", "\t\tself.model:SetAttribute(Protocol.ATTRIBUTE_DENTS, dents)\n", "",
     "dents", r"FAIL the other client receives the dents"),
    ("dents of other cars are not shown", "src/client/ClientMain.luau", "\t\t\t\t\tdents:track(visual, model :: Model, spec)\n", "",
     "dents", r"FAIL both clients see exactly the same shape"),
    ("a repair leaves the dents", "src/client/vehicle/DeformationView.luau", "\t\tcar.visual:reshape(piece)\n", "\t\t_ = piece\n",
     "dents", r"FAIL repaired: exactly the original for the driver"),
    ("the picture can be hit", "src/roblox/MeshLoader.luau", "\tpart.CanQuery = false\n", "", "dents",
     r"FAIL nothing of the picture can be touched"),
    ("every car keeps its dented meshes", "src/client/vehicle/DeformationView.luau", "local NEAR, FAR = 70, 90", "local NEAR, FAR = 7000, 9000",
     "dents", r"FAIL from far away it costs nothing"),
    ("editable meshes pile up", "src/roblox/MeshLoader.luau", "\tif converted then\n\t\tmesh:Destroy()\n\tend\n", "", "dents",
     r"FAIL editable meshes are freed"),
    ("a mixture of dented and whole parts", "src/client/vehicle/DeformationView.luau",
     "\trestore(car)\n\tdress(car, car.wanted)\n", "\tdress(car, car.wanted)\n", "dents without memory", r"FAIL memory ends halfway"),
    ("no fallback", "src/client/vehicle/DeformationView.luau", "\t\t\tself.refusedUntil = os.clock() + RETRY\n\t\telse", "\t\t\ttask.wait()\n\t\telse",
     "dents without memory", r"FAIL no memory: the panel is pushed in"),
    ("boxes without dents", "src/client/vehicle/DeformationView.luau", "\t\t\t\tguarded(self, simple, car)\n", "\t\t\t\t_ = simple\n",
     "dents on boxes", r"FAIL the box is shorter"),
    ("an outdated part is shown", "src/client/vehicle/DeformationView.luau",
     "if not alive or newer and (car.wanted == \"\" or keyOf(shapeOf(car, car.wanted), car.wanted, piece) ~= key) then", "if not alive then",
     "dents in a pile-up", r"FAIL a repair while parts"),
    ("a repair during the work is taken for done", "src/client/vehicle/DeformationView.luau",
     "\t\tcar.shown = nil -- a mixture until all parts are done, also if a repair in the meantime thought otherwise\n", "",
     "dents in a pile-up", r"FAIL a repair while parts"),
    ("the part in work is thrown away", "src/client/vehicle/DeformationView.luau",
     "if not alive or newer and (", "if not alive or newer or (",
     "dents in a pile-up", r"FAIL a second hit does not waste"),
    ("cars that left are still built", "src/client/vehicle/DeformationView.luau",
     "\t\tcar.gone = true\n", "",
     "dents in a pile-up", r"FAIL cars that leave take"),
    ("no limit of cars", "src/client/vehicle/DeformationView.luau",
     "local MAX_CARS = 8", "local MAX_CARS = 99",
     "dents in a pile-up", r"FAIL the 8 nearest cars"),
    ("two cars take turns", "src/client/vehicle/DeformationView.luau",
     "local KEEP = 10", "local KEEP = 0",
     "dents in a pile-up", r"FAIL two cars side by side"),
    ("the budget never yields", "src/client/vehicle/DeformationView.luau",
     "if os.clock() - started > BUDGET then", "if os.clock() - started > 1e9 then",
     "dents in a pile-up", r"FAIL a slow phone builds in slices"),
    ("an error ends the dents", "src/client/vehicle/DeformationView.luau",
     "\tguarded(self, build, self)\n", "\tbuild(self)\n",
     "dents in a pile-up", r"FAIL .*error"),
    ("lamps go out with a new mesh", "src/roblox/CarModel.luau",
     "\tself._lights, self._braking = nil, nil -- lamps are switched again\n", "",
     "dents in a pile-up", r"FAIL lamps stay switched on"),
    ("creases without shading", "src/roblox/MeshLoader.luau",
     "geometry.normalIndices or geometry.indices", "geometry.indices",
     "dents in a pile-up", r"FAIL creases have their own"),
    ("a failed mesh is not freed", "src/roblox/MeshLoader.luau",
     "\tif not ok then\n\t\tmesh:Destroy()\n", "\tif not ok then\n",
     "dents in a pile-up", r"FAIL no room for the content"),
    ("an idle car stays on the grid", "src/race/Director.luau", "if self._host.idle then", "if false then", "opponents idle",
     r"FAIL his car is taken off the grid"),
    ("a race without a player goes on", "src/race/Director.luau", "if not player then", "if false then", "opponents idle",
     r"FAIL (nothing is paid|no race without a player)"),
    ("opponents are never taken away", "src/server/Opponents.luau", "if now >= car.removeAt or not isIntact(car) then", "if not isIntact(car) then",
     "opponents idle", r"FAIL no race without a player"),
    ("opponents do not see the players", "src/server/Opponents.luau", "see(body, driver.root)\n\t\ttable.insert(seen, body)",
     "see(body, driver.root)", "opponents idle", r"FAIL without touching it"),
    ("damage does not reach the driver", "src/server/Opponents.luau", "Driver.inspect(driver, car.adapter.sim.condition)", "", "opponents crash",
     r"FAIL a wrecked opponent gives up"),
    ("physics of the opponents stand still", "src/server/Opponents.luau", "adapter:before(dt)", "", "opponents idle", r"FAIL they drive round a car"),
    ("held on the grid for ever", "src/server/Opponents.luau", "car.root.Anchored = false\n", "", "opponents idle", r"FAIL they drive round a car|not be called|cannot be called"),
    ("snapshots of the traffic for a car without a player", "src/server/TrafficHost.luau",
     "\t\tif driver.player then\n\t\t\tlocal position", "\t\tif driver.id then\n\t\t\tlocal position", "opponents idle", r"FireClient"),
    ("a winner starts in front", "src/server/Opponents.luau", "Lineup.ahead(skill, #out)", "0", "opponents champion", r"FAIL good drivers beat"),
    ("names not translated", "src/client/ClientMain.luau", "NameTag.add(model, root, language)", 'NameTag.add(model, root, "en")',
     "opponents beginner", r"FAIL with names in his language"),
    ("no distance to the car of a player", "src/server/Opponents.luau", "vector.create(0.3, 0, 0.6)", "vector.create(0, 0, 0)", "district drive",
     r"FAIL (finishes the town circuit|stays on the road)"),
    ("an idle car blocks the others until their time is up", "src/race/Director.luau", "START_PATIENCE else IDLE_PATIENCE", "START_PATIENCE else START_PATIENCE",
     "opponents idle", r"FAIL his car is taken off the grid"),
    ("who is blocked has to pause as well", "src/race/Director.luau", "progress.drives = known and pressed == true", "progress.drives = false",
     "opponents pedal", r"FAIL who tries has 15 s"),
    ("nobody looks at the pedal", "src/server/GameServer.luau", "car.gas > 0.1", "false", "opponents pedal", r"FAIL who tries has 15 s"),
    ("no fresh time for those behind an idle car", "src/race/Director.luau", "progress.at = math.max(progress.at, now)", "progress.at += 0",
     "opponents pedal", r"FAIL who tries has 15 s"),
    ("the drivers know of no water", "src/server/Opponents.luau", "Driver.setWater(car.driver, weather.waterDepth)", "", "opponents wiring",
     r"FAIL they plan slower in the rain"),
    ("a reset is not told to the referee", "src/server/Opponents.luau", "self._host.moved(car.id)", "", "opponents wiring",
     r"FAIL the referee knows of the reset"),
    ("the engine gives opponents to players", "src/server/Opponents.luau", "car.root:SetNetworkOwner(nil)", "", "opponents wiring",
     r"FAIL this server owns every one"),
    ("opponents do not see the traffic", "src/server/Opponents.luau", "table.move(self._traffic, 1, #self._traffic, #seen + 1, seen)", "", "opponents wiring",
     r"FAIL they drive round a standing vehicle"),
    ("the speed of an opponent does not count for a hit", "src/server/GameServer.luau", "local nearby = opponents:near(position, radius, except) or 0",
     "local nearby = 0", "opponents wiring", r"FAIL a parked car hit by an opponent"),
    ("a car appears inside an opponent", "src/server/GameServer.luau", "return opponents:near(position, 6) == nil", "return true", "opponents wiring",
     r"FAIL nobody appears inside an opponent"),
    ("no time budget", "src/server/Opponents.luau", "if self._cost > 0 then", "if false then", "opponents wiring", r"FAIL 0.9 ms each: 2 come"),
    ("leftovers on a full grid", "src/race/Director.luau", "if not guests or #players == 0 then", "if not guests or #players == 0 or free <= 0 then",
     "opponents full grid", r"FAIL a full grid starts at once and without them"),
    ("who gives up on the grid leaves his car there", "src/server/GameServer.luau", "if director:quit(racerId(player), now) then", "director:quit(racerId(player), now)\n\t\t\tif false then",
     "opponents deserter", r"FAIL (river_sprint, 1 idle: every opponent|and the driving player)"),
    ("an opponent stuck on the way costs a part of the prize", "src/race/Director.luau", "heat.removed[id] = guests ~= nil or nil", "_ = guests",
     "spec:race_opponents", r"FAIL\s+opponents the game takes out still count"),
    ("the pedal of before the race counts", "src/server/GameServer.luau", "car.heldUntil, car.gas = greenAt, 0", "car.heldUntil = greenAt",
     "opponents pedal", r"FAIL who shows no life goes"),
    ("no underside", "src/roblox/ChassisBuilder.luau", 'box("Floor", track - 0.12, clearance, overhang, middle - belly / 2, middle + belly / 2, 0.1),', "",
     "underside", r"FAIL every car has an underside"),
    ("a fine is charged again when the rules follow", "src/server/PoliceHost.luau", "if not player or not track or self._settled[track] then", "if not player or not track then",
     "police two players", r"FAIL and only once"),
    ("everybody pays what the first in the list did", "src/server/PoliceHost.luau", "local player = if track then Perception.owner(self.perception, track) else nil",
     "local player = if track then self._host.suspects()[#self._host.suspects()].id else nil", "police two players", r"FAIL one bill for the one who sped"),
    ("the case is settled after the profile is closed", "src/server/GameServer.luau", "			if police and not closing then", "			if police and visit.active then",
     "police reset", r"FAIL whoever leaves pays"),
    ("moved by the server costs as much as a reset", "src/server/PoliceHost.luau", "{ tracks = tracks, forced = forced }", "{ tracks = tracks, forced = false }",
     "police reset", r"FAIL moved by the server"),
    ("a reset is not announced", "src/server/GameServer.luau", "police:moved(visit.player.UserId, not asked, reason == \"cleared\" or reason == \"corrected\")", "_ = asked", "police reset",
     r"FAIL a reset does not end it for free"),
    ("racing without a permit", "src/race/RollOut.luau", "return true, now + RollOut.TIME", "return false, 0", "police race", r"FAIL it knows that he races"),
    ("the waiting list protects from the police", "src/race/Director.luau", "return session ~= nil and session.heat ~= nil and not table.find(session.waiting, id)",
     "return session ~= nil", "police race", r"FAIL the waiting list is no way out"),
    ("opponents are observed like players", "src/server/PoliceHost.luau", "	local touched = contacts(", """	for _, other in host.others() do
		table.insert(suspects, { id = other.id, root = other.root, size = other.size, body = "", colour = "", plate = "", lamps = true, permit = false, solid = true })
	end
	local touched = contacts(""", "police contacts", r"FAIL an opponent is not observed"),
    ("velocity after the crash", "src/network/TouchWatch.luau", "return list[i - 1].velocity, true", "return list[i].velocity, true", "police contacts",
     r"FAIL a real crash counts|FAIL with the speed from before"),
    ("a unit can be leaned off the road", "src/server/TrafficHost.luau", "< UNIT_CLOSING then", "< 0 then", "police contacts", r"FAIL leaning on it"),
    ("clients hear of every unit", "src/server/PoliceHost.luau", "return (self._visible[`{player}/{unit}`] or 0) > self._time", "return true", "police many",
     r"FAIL nobody is told about units"),
    ("units ignore the traffic", "src/server/PoliceHost.luau", "if body.player or body.unit == unit.id or math.abs(d.y) > 4", "if true or math.abs(d.y) > 4", "police contacts",
     r"FAIL a unit stops behind others"),
    ("the switch does nothing", "src/server/GameServer.luau", "if patrolled and traffic and", "if traffic and", "police off", r"FAIL Police = false: no service"),
    ("he is not held after the stop", "src/server/GameServer.luau", 'place(visit, car, car.root.CFrame, "held")', "car.heldUntil = nil", "police stop", r"FAIL he is held"),
    ("both lamps at once", "src/world/emergency/Beacon.luau", "if left then 0 else 1", "if left then 1 else 0", "police stop", r"FAIL the unit is on his screen"),
    ("the notice lies over the buttons", "src/client/PoliceNotice.luau", "UDim2.new(0.5, 0, 0.34, 0)", "UDim2.new(0.5, 0, 0.05, 0)", "police stop", r"FAIL it covers no control"),
    # The review of the police: what it planted, then one for each finding
    ("night and fog never reach the eyes", "src/server/PoliceHost.luau", "witnesses, host.conditions())", "witnesses, { daylight = 1, rain = 0, fog = 0 })", "police escape", r"FAIL (they lose him|nobody knows him)"),
    ("units run red lights", "src/server/PoliceHost.luau", 'or (goal.signal == "off" and Signals.aspect(self._program, way.node, way.group, time) ~= "green")', "", "police driving", r"FAIL no patrol runs a red light"),
    ("units drive into cars", "src/server/PoliceHost.luau", "if meets(unit, position, heading, bodies) then", "if false then", "police driving", r"FAIL a unit never drives into"),
    ("units appear in view", "src/server/PoliceHost.luau", "if free and Perception.hidden(self.perception, enter.position, viewers) then", "if free then", "police many", r"FAIL nobody sees one appear"),
    ("units vanish in view", "src/server/PoliceHost.luau", "(done and Perception.hidden(self.perception, unit.shown.position, viewers))", "done", "police many", r"FAIL nobody sees one appear"),
    ("fines while the server closes, on leaving", "src/server/GameServer.luau", "if police and not closing then", "if police then", "police shutdown", r"FAIL the account is not touched"),
    ("fines while the server closes, by the rules", "src/server/GameServer.luau", "if closing or not visit or not profile then\n\t\t\treturn nil", "if not visit or not profile then\n\t\t\treturn nil", "police shutdown", r"FAIL nor afterwards"),
    ("nobody is towed", "src/server/GameServer.luau", "if due.towed then", "if false then", "police notice", r"FAIL stopped at level 4"),
    ("parked on a grid counts as his wish", "src/server/GameServer.luau", 'place(other, parked, stationFrame(parked.spec, parked, 1), "cleared")', 'place(other, parked, stationFrame(parked.spec, parked, 1), "cleared", true)', "police evasion", r"FAIL level 1"),
    ("no roll-out after the finish", "src/race/RollOut.luau", "return now < till, till", "return false, till", "spec:race_roll_out", r"FAIL\s+after a race"),
    ("ghosts are solid for the police", "src/server/GameServer.luau", "solid = not car.ghost", "solid = true", "police beside", r"FAIL he waits as a ghost"),
    ("the request to stop fades", "src/server/PoliceHost.luau", "stays = asked or nil", "stays = nil", "police notice", r"FAIL the request stays"),
    ("leaning on a unit strikes it on the screen", "src/client/TrafficLoop.luau", "local UNIT_SPEED = 4.5", "local UNIT_SPEED = 0.5", "police copy", r"FAIL leaning on a unit"),
    ("a struck car still collides at its own cost", "src/world/emergency/Offences.luau", "if seen.impact >= Config.COLLISION and not excused then", "if seen.impact >= Config.COLLISION then", "spec:world_emergency_law", r"FAIL\s+a push excuses"),
    ("a push excuses nothing", "src/server/PoliceHost.luau", "pushed = TouchWatch.shoved(self._touches, suspect.id, time, vector.magnitude(velocity)),", "", "police shoved", r"FAIL pushed: he answers"),
    ("a push excuses his own speed", "src/world/emergency/Perception.luau", "if truth.contact and vector.magnitude(truth.contact.own) <= push then", "if truth.contact and truth.pushed then", "spec:world_emergency_law", r"FAIL\s+a push excuses"),
    ("being pushed is a refusal", "src/world/emergency/Cases.luau", "case.mercy += dt\n", "case.mercy += dt\n\t\trequest.seen += dt\n", "police pushed on", r"FAIL being pushed is no refusal"),
    ("two friends push each other for ever", "src/world/emergency/Cases.luau", "elseif request and case.shoved and case.mercy < MERCY then", "elseif request and case.shoved then", "police pushed on", r"FAIL two friends"),
    ("a look-alike hears of the search", "src/server/PoliceHost.luau", "(event.kind == \"stop_request\" or self._told[player] == event.case)", "true", "police lookalike", r"FAIL the innocent one"),
    ("a look-alike is never told that it is over", "src/server/PoliceHost.luau", "		if not current then\n", "		if false then\n", "police lookalike", r"FAIL and then he hears"),
    ("scraping removes units", "src/server/TrafficHost.luau", "if vector.dot(car.velocity - vehicle.velocity, toward) < UNIT_CLOSING then", "if vector.magnitude(car.velocity - vehicle.velocity) < UNIT_CLOSING then", "police scrape", r"FAIL scraping along"),
    ("put into a unit without waiting", "src/server/GameServer.luau", "if onUnit(car) and not car.ghost then", "if false then", "police beside", r"FAIL he waits as a ghost"),
    ("the grid is a way out for who fled", "src/server/PoliceHost.luau", "evasion = evasion }", "evasion = nil }", "police evasion", r"FAIL level 3"),
    ("units drive through a race", "src/server/PoliceHost.luau", "Streets.close(self._streets, edges, nodes)", "", "police race streets", r"FAIL town_circuit"),
    ("nobody stops at the barrier", "src/world/emergency/LaneDriver.luau", "stopIn, arrive = line, 0", "", "spec:world_emergency_host", r"FAIL\s+a unit stops at the barrier"),
    ("a service that is off still bills", "src/server/PoliceHost.luau", "	if self._off then\n		return\n	end\n", "", "police errors", r"FAIL nobody pays a service"),
    ("hits pile up without police", "src/server/TrafficHost.luau", "if self.before then\n				table.insert(", "if true then\n				table.insert(", "police errors", r"FAIL and is not kept"),
    ("no reason", "src/client/PoliceNotice.luau", "if reason and string.match(reason, REASON) then", "if false then", "police notice", r"FAIL the request stays"),
    ("a fine of nothing", "src/server/PoliceHost.luau", "if fine == 0 then", "if false then", "police errors", r"FAIL nothing to pay"),
    ("turns round without a sign", "src/server/PoliceHost.luau", "or car.turning > 0 then 1 else 0", "then 1 else 0", "police driving", r"FAIL roof lamps"),
    ("turns round in front of others", "src/server/PoliceHost.luau", "changed.ahead, changed.wait = best, wait", "changed.ahead = best", "police driving", r"FAIL it lets others pass"),
    ("a chain of blows excuses everything", "src/world/emergency/Offences.luau", "if seen.time >= watch.excusedUntil + Config.STRUCK_REST then", "if true then", "spec:world_emergency_law", r"FAIL\s+a push excuses"),
    ("the host excuses every blow", "src/network/TouchWatch.luau", "if (watch.rests[id] or -math.huge) <= time then", "if true then", "spec:network_touch", r"FAIL\s+who pushes whom"),
    ("a bump excuses driving out of view", "src/world/emergency/Cases.luau", "then case.ownSpeed else case.record.speed", "then 0 else case.record.speed", "police bumped", r"FAIL driving out of view"),
    ("corrected while fleeing is cheap", "src/server/GameServer.luau", 'elseif reason == "corrected" then "mail"', 'elseif false then "mail"', "police evasion", r"FAIL corrected while fleeing"),
    ("released before the bill", "src/server/PoliceHost.luau", "(if lone < RELEASE then id else nil)", "nil", "police bumped", r"FAIL a leap"),
    ("the second ram is his fault", "src/server/PoliceHost.luau", "if vector.magnitude(contact.own) < Config.COLLISION then", "if false then", "police twice", r"FAIL rammed twice"),
    ("waits for a gap for ever", "src/server/PoliceHost.luau", "unit.onward, unit.waited = car.way, 0", "", "police driving", r"FAIL it does not wait"),
]


SPACED = ("police twice", "police bumped", "police shoved", "police pushed on", "police lookalike", "police scrape", "police errors", "police race streets", "police driving", "police notice", "police copy",
          "police beside", "police evasion", "police shutdown", "police stop", "police reset", "police race", "police off", "police escape", "police two players", "police contacts", "police many", "server rules", "same physics", "streaming join", "streaming placement", "streaming limit", "streaming pause", "streaming race",
          "dents without memory", "dents on boxes", "dents in a pile-up", "streaming rules", "streaming silent device", "streaming ghost and traffic", "reset beside a wall",
          "opponents idle", "opponents crash", "opponents champion", "opponents beginner", "opponents left", "district drive", "opponents wiring", "opponents full grid",
          "opponents pedal", "opponents deserter")


def run(root, scenarios):
    if not scenarios:
        return 0, ""  # without a name the stand-in runs everything
    if scenarios.startswith("spec:"):  # a pure test instead of a scenario
        shutil.copytree(GAME / "tests", root / "tests", ignore=shutil.ignore_patterns("headless"), dirs_exist_ok=True)
        out = subprocess.run([ROOT / ".tools/bin/luau", f"tests/{scenarios[5:]}.spec.luau"], cwd=root, capture_output=True, text=True, timeout=300)
        return out.returncode, out.stdout + out.stderr
    build = ROOT / "build/headless/mutation"
    subprocess.run([sys.executable, HERE / "build.py", "--root", root, "--out", build], check=True)
    names = [n for n in SPACED if n in scenarios]
    rest = scenarios
    for n in names:
        rest = rest.replace(n, "")
    out = subprocess.run([ROOT / ".tools/bin/luau", "-O2", "--codegen", "main.luau", "-a", *names, *rest.split()], cwd=build,
                         capture_output=True, text=True, timeout=900)
    return out.returncode, out.stdout + out.stderr


wanted = {int(a) for a in sys.argv[1:]}
missed = 0
with tempfile.TemporaryDirectory() as folder:
    copy = pathlib.Path(folder)
    shutil.copy(GAME / "default.project.json", copy)
    shutil.copytree(GAME / "src", copy / "src", ignore=shutil.ignore_patterns("meshes"))
    meshes = copy / "src/roblox/meshes"  # slow to load, so only where the scenario is about them
    needed = sorted({s for i, p in enumerate(PLANTED, 1) if not wanted or i in wanted for s in ([p[4]] if p[4] in SPACED else p[4].split())})
    _, control = run(copy, " ".join(n for n in needed if not n.startswith(("dents", "spec:"))))
    for n in needed:
        if n.startswith("spec:"):
            control += run(copy, n)[1]
    shutil.copytree(GAME / "src/roblox/meshes", meshes)
    control += run(copy, " ".join(n for n in needed if n.startswith("dents")))[1]
    shutil.rmtree(meshes)
    for i, (what, file, old, new, scenarios, expected) in enumerate(PLANTED, 1):
        if wanted and i not in wanted:
            continue
        path = copy / file
        source = path.read_text()
        if old not in source:
            print(f"STALE  {i:2} {what}: the text to change is no longer in {file}")
            missed += 1
            continue
        path.write_text(source.replace(old, new, 1))
        if scenarios.startswith("dents"):
            shutil.copytree(GAME / "src/roblox/meshes", meshes)
        code, output = run(copy, scenarios)
        shutil.rmtree(meshes, ignore_errors=True)
        path.write_text(source)
        found = re.search(expected, output)
        good = code != 0 and found and not re.search(expected, control)
        missed += not good
        line = next((l.strip() for l in output.split("\n") if found and found.group(0) in l), "nothing noticed")
        print(f"{'caught' if good else 'MISSED'} {i:2} {what}: {line[:170]}")
print(f"RESULT mutations: {missed} not caught (stand-in, NOT RUN IN STUDIO)")
sys.exit(missed > 0)
