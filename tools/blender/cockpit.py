"""Moving parts of the cockpit: needles, pedals and the table the game moves them with (ARCHITECTURE.md section 6).

The generators register needles and pedals here while they build a cabin; car.build adds them as parts of their own. All angles are
right-handed about an axis given in the contract frame. A needle is built at its zero and turns clockwise, seen by the driver.
"""

import os
import re

import numpy as np

from carkit.mesh import Mesh, join

CATALOG = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "src", "vehicles", "catalog")
SWEEP = np.radians(270)  # from the zero at the lower left clockwise to the full scale at the lower right
TRAVEL = {"throttle": 0.26, "brake": 0.17, "clutch": 0.30}  # rad of a pedal about its hinge, + = the pad goes forward

# source: (zero, full, step between marks, step between long marks). Speed in km/h, boost in bar, coolant in degrees C.
# Cars without an entry have digital instruments, which stay as they are.
DIALS = {
    "kobune_hiyori_1600": {"rpm": (0, 7000, 500, 1000), "speed": (0, 200, 20, 100)},
    "kobune_tomari": {"speed": (0, 220, 20, 100)},
    "tsurugane_yoiyami_rs": {"rpm": (0, 8000, 500, 1000), "speed": (0, 300, 20, 100), "boost": (0, 1.2, 0.2, 0.6)},
    "ridgemark_saltpan_70": {"rpm": (0, 8000, 500, 1000), "speed": (0, 320, 20, 100), "coolant": (40, 120, 10, 40)},
    "veltrani_falcetta": {"rpm": (0, 10000, 500, 1000), "speed": (0, 360, 60, 120), "coolant": (40, 120, 20, 40)},
}
LIMIT = {"rpm": "redlineRpm", "coolant": "overheatTemperature", "boost": "maxBoost"}  # first red mark, as the physics has it

car = None  # id of the car that is being built
parts = {}  # name: (material, pivot, list of meshes)
entries = {}  # name: (source, axis, stop, zero, full)


def start(vehicle):
    global car
    car = vehicle
    parts.clear()
    entries.clear()


def limit(source):
    """Value from which a dial is red, or None."""
    if source not in LIMIT:
        return None
    with open(os.path.join(CATALOG, car + ".luau")) as f:
        return float(re.search(rf"\b{LIMIT[source]} = ([\d.]+)", f.read())[1])


def marks(source):
    """[(share of the sweep, long, red)] of the dial of a source; the red line itself comes last and is marked "limit"."""
    zero, full, step, long = DIALS[car][source]
    red = limit(source)
    out = []
    for i in range(int(round((full - zero) / step)) + 1):
        value = zero + i * step
        is_long = abs(value / long - round(value / long)) < 1e-6
        if red is None or abs(value - red) > step * 0.2:
            out.append(((value - zero) / (full - zero), "long" if is_long else "short", red is not None and value > red))
    if red is not None:
        out.append(((red - zero) / (full - zero), "limit", True))
    return out


def angle(share):
    """Direction of a mark or needle on the dial in degrees, 0 = right, 90 = up."""
    return 225 - 270 * share


class Needle:
    """Needle of one dial with its place and axis, both turned and moved together."""

    def __init__(self, source, mesh, pivot, axis=(0, -1, 0)):
        self.source, self.mesh = source, mesh
        self.at = Mesh(np.array([pivot], float), np.zeros((0, 3), int), np.array([axis], float), np.zeros((1, 2)))

    def _new(self, mesh, at):
        out = Needle(self.source, mesh, (0, 0, 0))
        out.at = at
        return out

    def rotate(self, *a):
        return self._new(self.mesh.rotate(*a), self.at.rotate(*a))

    def move(self, *a):
        return self._new(self.mesh.move(*a), self.at.move(*a))


def to_contract(v):
    return np.array([v[0], v[2], -v[1]], float) + 0.0


def add(name, material, meshes, pivot, source, axis, stop, zero=0.0, full=1.0):
    parts[name] = (material, np.asarray(pivot, float), join(meshes))
    entries[name] = (source, to_contract(axis), stop, zero, full)


def dial(needle, material):
    zero, full = DIALS[car][needle.source][:2]
    add("cockpit_" + needle.source, material, [needle.mesh], needle.at.v[0], needle.source, needle.at.n[0], -SWEEP, zero, full)


def pedal(source, material, meshes, hinge, stem=""):
    """Pad and arm of a pedal, hung at hinge."""
    add(f"cockpit_{source}{stem}", material, meshes, hinge, source, (1, 0, 0), TRAVEL[source])


def built():
    """{name: (material, pivot, mesh)} of what was registered."""
    return {n: (m, p, mesh.clean(n)) for n, (m, p, mesh) in parts.items()}


def table(names, tilt):
    """[{part, source, axis, rest, stop, zero, full}] for the parts of a car. The steering wheel turns about its column (tilt in degrees), its ratio is in the game."""
    out = []
    for name in names:
        if name.startswith("steering_wheel"):
            t = np.radians(tilt)
            out.append({"part": name, "source": "steer", "axis": [0, np.sin(t), np.cos(t)], "rest": 0, "stop": -1, "zero": 0, "full": 1})
        elif name in entries:
            source, axis, stop, zero, full = entries[name]
            out.append({"part": name, "source": source, "axis": list(axis), "rest": 0, "stop": stop, "zero": zero, "full": full})
    for row in out:
        for key in ("rest", "stop", "zero", "full"):
            row[key] = round(float(row[key]), 4) + 0.0
        row["axis"] = [round(float(c), 4) + 0.0 for c in row["axis"]]
    return out
