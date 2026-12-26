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
     "\t\tcar.root.Anchored = false\n\t\tcar.released = true\n", "\t\tcar.released = true\n", "boot",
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
]


SPACED = ("server rules", "same physics")


def run(root, scenarios):
    build = ROOT / "build/headless/mutation"
    subprocess.run([sys.executable, HERE / "build.py", "--root", root, "--out", build], check=True)
    names = [n for n in SPACED if n in scenarios]
    rest = scenarios
    for n in names:
        rest = rest.replace(n, "")
    out = subprocess.run([ROOT / ".tools/bin/luau", "-O2", "--codegen", "main.luau", "-a", *names, *rest.split()], cwd=build,
                         capture_output=True, text=True, timeout=120)
    return out.returncode, out.stdout + out.stderr


wanted = {int(a) for a in sys.argv[1:]}
missed = 0
with tempfile.TemporaryDirectory() as folder:
    copy = pathlib.Path(folder)
    shutil.copy(GAME / "default.project.json", copy)
    shutil.copytree(GAME / "src", copy / "src", ignore=shutil.ignore_patterns("meshes"))
    needed = sorted({s for p in PLANTED for s in ([p[4]] if p[4] in SPACED else p[4].split())})
    _, control = run(copy, " ".join(needed))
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
        code, output = run(copy, scenarios)
        path.write_text(source)
        found = re.search(expected, output)
        good = code != 0 and found and not re.search(expected, control)
        missed += not good
        line = next((l.strip() for l in output.split("\n") if found and found.group(0) in l), "nothing noticed")
        print(f"{'caught' if good else 'MISSED'} {i:2} {what}: {line[:170]}")
print(f"RESULT mutations: {missed} not caught (stand-in, NOT RUN IN STUDIO)")
sys.exit(missed > 0)
