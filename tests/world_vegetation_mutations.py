#!/usr/bin/env python3
"""Proves that world_vegetation.spec.luau and the headless scenario "district plants" notice mistakes: plants one defect at
a time in a scratch copy and expects the named test (in the scenario: the named check) to fail. Takes some minutes, so tools/check.sh does not run it. Usage: world_vegetation_mutations.py [number ...]"""
import os, pathlib, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
LUAU = ROOT / ".tools/bin/luau"

VIEW = "../../roblox/VegetationView.luau"
SCENARIO = "scenario: "
# what, file, old text, new text (or lists: where two rules cover each other, both have to go), start of the name of a test that has to fail
PLANTED = [
    ("crowns are wider than the rules think", "Species.luau", "radius = 4.4", "radius = 2", "no leaf"),
    ("grass comes through the pavement", "Vegetation.luau", "radius + 0.1 then", "0 then", "no leaf"),
    ("trunks at the edge of the road", "Vegetation.luau", ["math.max(Vegetation.TRUNK_GAP, radius + Vegetation.CROWN_GAP)", "Land.SIGHT + Land.TAKEN + Land.WIRE"], ["1", "Land.SIGHT"],
     "trunks: every tree"),
    ("the server does not know the trunks beside the road", "Vegetation.luau", "Vegetation.SERVER_TRUNKS = 14", "Vegetation.SERVER_TRUNKS = 4",
     "trunks: every tree"),
    ("trunks are persistent", "Vegetation.luau", "streams = true", "streams = nil", "trunks: every tree"),
    ("trunks end below the crown", "Vegetation.luau", "place(trunk.foot), place(trunk.tip)", "place(trunk.foot), place(trunk.tip * 0.3)", "trunks: every tree"),
    ("trunk and crown stand apart", "Vegetation.luau", "return origin + ((value - origin) // grain + 0.5) * grain", "return value", "trunks: every tree"),
    ("no look at bends", "Land.luau", "markLine(land, Land.SIGHT, a.x, a.z, b.x, b.z, 1.2)", "", "a driver at the speed limit"),
    ("no look at junctions", "Land.luau", "markLine(land, Land.SIGHT, eye.x, eye.z, target.x, target.z, 1.2)", "", "junctions"),
    ("signals behind leaves", "Land.luau", "markLine(land, Land.SIGHT, p.x, p.z, housing.x, housing.z, 1.2)", "", "junctions"),
    ("trees in the run-outs", "Land.luau", "bit32.bor(flags, Land.RUNOUT)", "flags", "a car that does not follow"),
    ("the forest closes the view", "Land.luau", "limit = math.min(limit, view.eye.y - view.fall * d)", "", "the horizon"),
    ("plants stand 1 m too high", "Vegetation.luau", "Ground.height(g.ground, x, z) - Vegetation.SINK", "Ground.height(g.ground, x, z) + 1", "nothing floats"),
    ("paddies float", "Vegetation.luau", "local level = high + 0.05", "local level = high + 1", "nothing floats"),
    ("trees in houses", "Land.luau", "Land.mark(land, Land.TAKEN, p.position.x", "Land.mark(land, 0, p.position.x", "nothing grows"),
    ("trees in the river", "Vegetation.luau", ["if solid then 5 else -1.5", "if level and level >"], ["-1000", "if false and level >"], "nothing grows"),
    ("another forest each time", "Land.luau", "local h = bit32.bxor((a", "local h = bit32.bxor(os.clock() * 1e9 % 4294967296 // 1, (a", "the same world twice"),
    ("long grass up to the road", "Land.luau", "if road < 3.2 or", "if", "blades of terrain grass"),
    ("no paddies in the ground", "Vegetation.luau", "if paddy then COVER.paddy else COVER.field", "COVER.field", "blades of terrain grass"),
    ("twice as many cedars", "Vegetation.luau", "lattice(CEDAR_PITCH", "lattice(CEDAR_PITCH * 0.7", "budget"),
    ("phones show what computers show", "Vegetation.luau", "low = { forest = 70, lone = 290, ground = 36", "low = { forest = 125, lone = 290, ground = 62", "budget"),
    ("the terrain takes a shape from the plants", "../World.luau", "ground.cover = ", "ground.heights[1] += 1 ground.cover = ", "nothing the town"),
    ("pieces of forest 6 m up", "Vegetation.luau", "math.max(gap + BURIED, 0)", "-6", "pieces of forest"),
    ("pieces of forest over the river", "Vegetation.luau", ["index(land, x, z) * 4) < WATER", "index(land, q.x, q.z) * 4) < ROUNDED"],
     ["index(land, x, z) * 4) < -99", "index(land, q.x, q.z) * 4) < -99"], "pieces of forest"),
    ("brown mountain", "Vegetation.luau", "canopy(land)\n\tlocal cells", "local cells", "from afar"),
    ("ground cover shifted 20 m", "../ground/Voxels.luau", "((i * CHUNK + x - 0.5) * SIZE) // cover.step", "((i * CHUNK + x - 0.5) * SIZE + 20) // cover.step", "from afar"),
    ("the device builds the server's trunks again", VIEW, "if plant.edge and not plant.served then", "if plant.edge then", SCENARIO + "trunks of the device"),
    ("trunks inside of the forest are never built", VIEW, 'if stage == "ground" then\n\t\t-- Inside', "if false then\n\t\t-- Inside", SCENARIO + "trunks of the device"),
    ("trunks of the device 2 m beside their crowns", VIEW, "Convert.frame(trunk.position,", "Convert.frame(trunk.position + vector.create(2, 0, 0),", SCENARIO + "trunks of the device"),
    ("trunks of the server stay visible without crowns", VIEW, ["part.Transparency = 1\n", "if far or square.dark[stage] then 1 else 0"], ["part.Transparency = 0\n", "0"], SCENARIO + "no trunk without a crown"),
    ("new squares are never looked for", VIEW, ["local MOVED = 5", "local MOVED_FAR = 30"], ["local MOVED = 1e9", "local MOVED_FAR = 1e9"], SCENARIO + "telephones get"),
    ("no limit for the work of a frame", VIEW, ["local WORK = 0.0015", "local URGENT = 0.003"], ["local WORK = 10", "local URGENT = 10"], SCENARIO + "building keeps to its time"),
    ("telephones get the large tier", "../../client/ClientMain.luau", "UserInputService.TouchEnabled, ", "false, ", SCENARIO + "telephones get"),
    ("a telephone with a gamepad gets the large tier", "../../client/ClientMain.luau", "UserInputService.TouchEnabled, ",
     "UserInputService.PreferredInput == Enum.PreferredInput.Touch, ", SCENARIO + "telephones get"),
    ("the higher limit for close squares holds always", VIEW, "self._urgent = distance < CLOSE", "self._urgent = true", SCENARIO + "building keeps to its time"),
    ("trunks are hidden after an error", VIEW, "showTrunks(broken.square, broken.stage)", "hideTrunks(self, broken.square, broken.stage)", SCENARIO + "after an error"),
    ("trunks are shown only with finished crowns", VIEW, "if square.dark[stage] and distance < range + AHEAD then", "if square.dark[stage] and square.parts[stage] and distance < range + AHEAD then", SCENARIO + "60 m/s on a slow device"),
    ("trunks arrive hidden", VIEW, "if far or square.dark[stage] then 1 else 0", "1", SCENARIO + "a trunk that streams in"),
    ("parts of a broken square stay", VIEW, "item.part:Destroy()\n\t\t\tend\n\t\t\tbroken", "\n\t\t\tend\n\t\t\tbroken", SCENARIO + "an error while building"),
]


def attempt(item):
    number, (what, file, old, new, test) = item
    with tempfile.TemporaryDirectory() as folder:
        copy = pathlib.Path(folder)
        shutil.copytree(ROOT / "src", copy / "src", ignore=shutil.ignore_patterns("meshes"))
        shutil.copytree(ROOT / "tests", copy / "tests", ignore=shutil.ignore_patterns("headless"))
        path = copy / "src/world/vegetation" / file
        source = path.read_text()
        for a, b in zip(*(([old], [new]) if isinstance(old, str) else (old, new))):
            if a not in source:
                return number, what, False, "STALE: the text to change is gone"
            source = source.replace(a, b, 1)
        path.write_text(source)
        if test.startswith(SCENARIO):
            # The rest of the project is only read.
            for name in ("default.project.json", "src/roblox/meshes"):
                if not (copy / name).exists():
                    os.symlink(ROOT / name, copy / name)
            run = subprocess.run(["bash", str(ROOT / "tests/headless/run.sh"), "district plants"], capture_output=True, text=True,
                                 env={**os.environ, "HEADLESS_ROOT": str(copy), "HEADLESS_NAME": f"vegetation_{number}"})
            shutil.rmtree(ROOT / f"build/headless/vegetation_{number}", ignore_errors=True)
            failed = [l.strip()[4:].strip() for l in run.stdout.splitlines() if l.startswith("  FAIL")]
            return number, what, any(f.startswith(test[len(SCENARIO):]) for f in failed), "; ".join(f[:60] for f in failed[:3]) or "nothing noticed " + run.stderr[-200:]
        try:
            out = subprocess.run([LUAU, "-O2", "--codegen", "tests/world_vegetation.spec.luau"], cwd=copy, capture_output=True, text=True, timeout=600)
        except subprocess.TimeoutExpired:
            return number, what, False, "timeout"
        failed = [l.strip()[4:].strip() for l in out.stdout.splitlines() if l.startswith("  FAIL")]
        return number, what, any(f.startswith(test) for f in failed), "; ".join(f[:40] for f in failed) or "nothing noticed " + out.stderr[-200:]


wanted = {int(a) for a in sys.argv[1:]}
items = [i for i in enumerate(PLANTED, 1) if not wanted or i[0] in wanted]
missed = 0
with ThreadPoolExecutor(max_workers=int(os.environ.get("JOBS", 2))) as pool:
    for number, what, good, detail in pool.map(attempt, items):
        missed += not good
        print(f"{'caught' if good else 'MISSED'} {number:2} {what}: {detail}", flush=True)
print(f"RESULT mutations: {missed} of {len(items)} not caught (NOT RUN IN STUDIO)")
sys.exit(missed > 0)
