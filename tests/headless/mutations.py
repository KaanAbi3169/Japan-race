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
]


SPACED = ("server rules", "same physics", "streaming join", "streaming placement", "streaming limit", "streaming pause", "streaming race",
          "dents without memory", "dents on boxes", "dents in a pile-up", "streaming rules", "streaming silent device", "streaming ghost and traffic", "reset beside a wall")


def run(root, scenarios):
    build = ROOT / "build/headless/mutation"
    subprocess.run([sys.executable, HERE / "build.py", "--root", root, "--out", build], check=True)
    names = [n for n in SPACED if n in scenarios]
    rest = scenarios
    for n in names:
        rest = rest.replace(n, "")
    out = subprocess.run([ROOT / ".tools/bin/luau", "-O2", "--codegen", "main.luau", "-a", *names, *rest.split()], cwd=build,
                         capture_output=True, text=True, timeout=400)
    return out.returncode, out.stdout + out.stderr


wanted = {int(a) for a in sys.argv[1:]}
missed = 0
with tempfile.TemporaryDirectory() as folder:
    copy = pathlib.Path(folder)
    shutil.copy(GAME / "default.project.json", copy)
    shutil.copytree(GAME / "src", copy / "src", ignore=shutil.ignore_patterns("meshes"))
    meshes = copy / "src/roblox/meshes"  # slow to load, so only where the scenario is about them
    needed = sorted({s for p in PLANTED for s in ([p[4]] if p[4] in SPACED else p[4].split())})
    _, control = run(copy, " ".join(n for n in needed if not n.startswith("dents")))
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
