"""Builds the bodies of the civilian vehicles (ARCHITECTURE.md section 6) from a few numbers per kind.

    python3 tools/blender/traffic.py            writes src/roblox/traffic_meshes/<kind>/

Needs Python with bpy (5.3.1 used; carkit imports mathutils) and stylua on PATH. Frame: x right, y up, -z forward, metres;
the plans below count s from the bow. Every part is a closed solid or a panel lying on one, faces outward.
Sizes repeat src/world/traffic/VehicleKinds and VehicleShapes; tests/world_traffic_meshes.spec.luau compares them.
"""

import base64
import math
import os
import shutil
import subprocess
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bpy  # noqa: E402,F401 - makes mathutils importable
from carkit.mesh import shade  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(HERE))
OUT = os.path.join(ROOT, "src", "roblox", "traffic_meshes")
ROLES = ["paint", "glass", "dark", "cargo", "wheel", "front", "rear", "left", "right", "sign", "band",
         "beacon_left", "beacon_right"]
MATERIALS = dict(paint="paint", glass="glass", dark="black_trim", cargo="plate", wheel="rim", front="light_front",
                 rear="light_rear", left="light_indicator", right="light_indicator", sign="light_front",
                 band="black_trim", beacon_left="light_rear", beacon_right="light_rear")
MAX_TRIANGLES = 1200  # the four tire cylinders of the engine come on top, the limit per vehicle is 1500
MAX_BYTES = 40 * 1024
REACH = 3.2  # m from the pivot that i16 at 0.1 mm holds with a margin

# size: length, width, height, wheelbase, clearance; tire: radius
# nose: (s, top) of the lower body; glass: s of windscreen base, roof front, roof rear, rear base; roof: height
KINDS = {
    "kei_car": dict(size=(3.4, 1.48, 1.7, 2.45, 0.17), tire=0.28,
                    nose=[(0.0, 0.74), (0.12, 0.82), (0.62, 0.97), (3.3, 0.98), (3.4, 0.9)],
                    glass=(0.55, 1.08, 3.22, 3.37), roof=1.69, pillars=[1.72, 2.62], lamp=0.68, rear="tall"),
    "sedan": dict(size=(4.6, 1.75, 1.45, 2.7, 0.16), tire=0.32,
                  nose=[(0.0, 0.64), (0.14, 0.73), (1.33, 0.92), (3.7, 0.97), (4.5, 0.99), (4.6, 0.85)],
                  glass=(1.34, 2.15, 3.12, 3.88), roof=1.45, pillars=[2.6], lamp=0.62, rear="wide"),
    "van": dict(size=(4.7, 1.7, 1.95, 2.65, 0.19), tire=0.32,
                nose=[(0.0, 0.82), (0.12, 0.96), (0.45, 1.1), (4.6, 1.1), (4.7, 1.0)],
                glass=(0.36, 1.18, 4.56, 4.66), roof=1.95, pillars=[1.7, 2.9], lamp=0.72, rear="tall",
                windows=2),
    "light_truck": dict(size=(4.7, 1.7, 2.1, 2.5, 0.22), tire=0.32,
                        nose=[(0.0, 0.98), (0.1, 1.1), (1.52, 1.1)],
                        glass=(0.06, 0.3, 1.42, 1.5), roof=1.9, pillars=[], lamp=0.62, rear="wide", cab=1.52),
    "bus": dict(size=(7.0, 2.1, 2.9, 3.9, 0.28), tire=0.4,
                nose=[(0.0, 1.1), (0.14, 1.24), (6.86, 1.24), (7.0, 1.1)],
                glass=(0.02, 0.2, 6.84, 6.98), roof=2.76, pillars=[1.0, 2.1, 3.2, 4.3, 5.4], lamp=0.7,
                rear="tall"),
    "police_car": dict(size=(4.6, 1.75, 1.45, 2.7, 0.16), tire=0.32,
                       nose=[(0.0, 0.64), (0.14, 0.73), (1.33, 0.92), (3.7, 0.97), (4.5, 0.99), (4.6, 0.85)],
                       glass=(1.34, 2.15, 3.12, 3.88), roof=1.4, pillars=[2.6], lamp=0.62, rear="wide"),
    "taxi": dict(size=(4.4, 1.7, 1.75, 2.7, 0.17), tire=0.31,
                 nose=[(0.0, 0.7), (0.14, 0.82), (1.0, 0.98), (4.3, 1.0), (4.4, 0.88)],
                 glass=(0.98, 1.65, 3.82, 4.28), roof=1.66, pillars=[2.25, 3.2], lamp=0.7, rear="tall"),
}


class Kind:
    def __init__(self, plan):
        self.__dict__.update(plan)
        self.length, self.width, self.height, self.wheelbase, self.clearance = plan["size"]
        self.cab = plan.get("cab")
        self.windows = plan.get("windows")
        self.soup = {role: [] for role in ROLES}  # role -> [(vertices, triangles)]

    def z(self, s):
        return s - self.length / 2

    def add(self, role, points, faces):
        if len(faces):
            self.soup[role].append((np.asarray(points, float), np.asarray(faces, int)))

    def solid(self, role, points, faces):
        """A closed solid with one winding: turned outward by the sign of its volume."""
        p, f = np.asarray(points, float), np.asarray(faces, int)
        c = p.mean(0)
        a, b, d = p[f[:, 0]] - c, p[f[:, 1]] - c, p[f[:, 2]] - c
        if np.sum(a * np.cross(b, d)) < 0:
            f = f[:, ::-1]
        self.add(role, p, f)

    def box(self, role, x0, x1, y0, y1, s0, s1, top=1.0):
        """top: share of the x extent and of the length left at the upper face."""
        xm, sm = (x0 + x1) / 2, (s0 + s1) / 2
        p = []
        for y, k in ((y0, 1.0), (y1, top)):
            for x, s in ((x0, s0), (x1, s0), (x1, s1), (x0, s1)):
                p.append((xm + (x - xm) * k, y, self.z(sm + (s - sm) * k)))
        quads = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        self.solid(role, p, [t for q in quads for t in ((q[0], q[1], q[2]), (q[0], q[2], q[3]))])

    def quad(self, role, corners, toward):
        """A panel seen from one side only: the side `toward` points to."""
        p = np.asarray(corners, float)
        f = [(0, 1, 2), (0, 2, 3)]
        if np.dot(np.cross(p[1] - p[0], p[2] - p[0]), toward) < 0:
            f = [t[::-1] for t in f]
        self.add(role, p, f)


def lower_body(k):
    """Rounded loft from bow to stern with the wheel wells cut into its sides; underside and wells are dark."""
    end = k.cab or k.length
    half = k.width / 2
    radius = k.tire + 0.065
    axles = [(k.length - k.wheelbase) / 2, (k.length + k.wheelbase) / 2]
    if k.cab:
        axles = axles[:1]
    nose_s = [p[0] for p in k.nose]
    nose_y = [p[1] for p in k.nose]
    stations = set(nose_s) | {0.04, end - 0.04}
    # where an arch ends the side drops back to the sill: that station must not give way to a near one, or the dark of
    # the well runs on as a wedge to the next station
    ends = {round(a + d * radius, 4) for a in axles for d in (-1, 1) if 0 < a + d * radius < end}
    stations = {s for s in stations if all(abs(s - e) > 0.015 for e in ends)} | ends
    for a in axles:
        for d in (-0.86, -0.5, 0.5, 0.86):
            s = a + d * radius
            if 0 < s < end:
                stations.add(round(s, 4))
    rings = []
    ordered = sorted(stations)
    kept = [s for i, s in enumerate(ordered) if i == 0 or s - ordered[i - 1] > 0.015]
    for s in kept:
        top = float(np.interp(s, nose_s, nose_y))
        edge = min(s, end - s)
        # plan view: the corners are rounded
        hw = half - 0.005 - float(np.interp(edge, [0.0, 0.04, 0.14, 0.45], [0.16, 0.08, 0.03, 0.0]))
        if k.cab and s > end / 2:
            hw = half - 0.005
        yb = k.clearance + float(np.interp(edge, [0.0, 0.14, 0.4], [0.09, 0.02, 0.0]))
        ya = yb
        for a in axles:
            d = abs(s - a)
            if d < radius - 1e-3:
                ya = max(yb, k.tire + math.sqrt(radius * radius - d * d))
        xi = half - 0.23
        ya = min(ya, top - 0.09)
        ym = min(max(yb + 0.62 * (top - yb), ya + 0.07), top - 0.05)
        right = [(xi, yb), (xi, ya), (hw - 0.04, ya), (hw, ya + 0.04), (hw, ym), (hw - 0.05, top - 0.04),
                 (hw - 0.12, top)]
        ring = right + [(0.0, top + 0.025)] + [(-x, y) for x, y in reversed(right)]
        rings.append([(x, y, k.z(s)) for x, y in ring])
    n = len(rings[0])
    points = [p for ring in rings for p in ring]
    paint, dark = [], []
    for i in range(len(rings) - 1):
        for j in range(n):
            m = (j + 1) % n
            a, b, c, d = i * n + j, i * n + m, (i + 1) * n + m, (i + 1) * n + j
            # segments of the ring: bottom (the closing one), inner wall and ceiling of the well
            (dark if j in (n - 1, 0, 1, n - 2, n - 3) else paint).extend([(a, c, b), (a, d, c)])
    for i, front in ((0, True), (len(rings) - 1, False)):
        centre = len(points)
        points.append(tuple(np.mean(rings[i], 0)))
        for j in range(n):
            a, b = i * n + j, i * n + (j + 1) % n
            paint.append((centre, a, b) if front else (centre, b, a))
    # one winding for the whole shell: turn it outward by its volume
    p = np.asarray(points)
    f = np.asarray(paint + dark)
    c = p.mean(0)
    volume = np.sum((p[f[:, 0]] - c) * np.cross(p[f[:, 1]] - c, p[f[:, 2]] - c))
    for role, faces in (("paint", paint), ("dark", dark)):
        faces = np.asarray(faces)
        k.add(role, p, faces[:, ::-1] if volume < 0 else faces)


def greenhouse(k):
    """Cabin of three rings (belt, shoulder of the roof, roof) with the windows laid on its faces."""
    a, b, c, d = k.glass
    half = k.width / 2
    belt = float(np.interp(a, [p[0] for p in k.nose], [p[1] for p in k.nose]))
    belt = min(belt, float(np.interp(d, [p[0] for p in k.nose], [p[1] for p in k.nose]))) - 0.015
    upright = k.size[2] > 1.6
    wb, wt = half - 0.065, half - (0.13 if upright else 0.22)
    shoulder = k.roof - 0.09
    ch = 0.09

    def ring(y, hw, s0, s1):
        right = [(hw - ch, s0), (hw, s0 + ch), (hw, s1 - ch), (hw - ch, s1)]
        return [(x, y, k.z(s)) for x, s in right + [(-x, s) for x, s in reversed(right)]]

    t = (shoulder - belt) / (k.roof - belt)
    b1, c1 = a + (b - a) * t, d + (c - d) * t
    rings = [ring(belt - 0.03, wb, a - 0.01, d + 0.01), ring(shoulder, wt, b1, c1),
             ring(k.roof, wt - 0.09, b + 0.05, c - 0.05)]
    points = [p for r in rings for p in r]
    faces = []
    for i in range(2):
        for j in range(8):
            m = (j + 1) % 8
            q = (i * 8 + j, i * 8 + m, (i + 1) * 8 + m, (i + 1) * 8 + j)
            faces += [(q[0], q[1], q[2]), (q[0], q[2], q[3])]
    for base, flip in ((0, True), (16, False)):
        for j in range(1, 7):
            t3 = (base, base + j, base + j + 1)
            faces.append(t3[::-1] if flip else t3)
    k.solid("paint", points, faces)

    def level(y):
        u = (y - (belt - 0.03)) / (shoulder - (belt - 0.03))
        return (wb + (wt - wb) * u, a - 0.01 + (b1 - a + 0.01) * u, d + 0.01 + (c1 - d - 0.01) * u)

    y0, y1 = belt + 0.045, shoulder - 0.015
    # windscreen and rear window
    for front in (True, False):
        corners = []
        for y, side in ((y0, -1), (y0, 1), (y1, 1), (y1, -1)):
            hw, s0, s1 = level(y)
            s = s0 - 0.012 if front else s1 + 0.012
            corners.append((side * (hw - ch - 0.01), y + 0.008, k.z(s)))
        k.quad("glass", corners, (0, 0.5, -1 if front else 1))
    # side windows between the pillars
    cuts = [None] + k.pillars + [None]
    for side in (-1, 1):
        # the delivery van has a closed load compartment behind the second row
        for p0, p1 in list(zip(cuts, cuts[1:]))[: k.windows]:
            corners = []
            for y, rear in ((y0, False), (y0, True), (y1, True), (y1, False)):
                hw, s0, s1 = level(y)
                lo, hi = s0 + ch + 0.035, s1 - ch - 0.035
                if not rear:
                    s = lo if p0 is None else max(lo, p0 + 0.045)
                else:
                    s = hi if p1 is None else min(hi, p1 - 0.045)
                corners.append((side * (hw + 0.012), y, k.z(s)))
            if corners[1][2] - corners[0][2] > 0.12:
                k.quad("glass", corners, (side, 0.3, 0))
    return belt


def rim(k):
    """One pair of rims around the middle of an axle: ring, five spokes and hub over the face of the tire."""
    outer, inner = k.tire * 0.7, k.tire * 0.55
    for side in (-1, 1):
        face, back = side * (k.width / 2 + 0.032), side * (k.width / 2 + 0.018)

        def at(x, r, a):
            return (x, r * math.sin(a), r * math.cos(a))

        n = 12
        for i in range(n):
            a0, a1 = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n
            k.quad("wheel", [at(face, inner, a0), at(face, outer, a0), at(face, outer, a1), at(face, inner, a1)],
                   (side, 0, 0))
            mid = (a0 + a1) / 2
            k.quad("wheel", [at(face, outer, a0), at(back, outer, a0), at(back, outer, a1), at(face, outer, a1)],
                   (0, math.sin(mid), math.cos(mid)))
        for i in range(5):
            a = 2 * math.pi * i / 5 + math.pi / 2
            k.quad("wheel", [at(face, k.tire * 0.1, a - 0.9), at(face, inner * 1.02, a - 0.17),
                             at(face, inner * 1.02, a + 0.17), at(face, k.tire * 0.1, a + 0.9)], (side, 0, 0))
        hub = [at(face + side * 0.002, k.tire * 0.17, 2 * math.pi * i / 6) for i in range(6)]
        f = [(0, i, i + 1) for i in range(1, 5)]
        k.add("wheel", hub, f if side < 0 else [t[::-1] for t in f])


def details(name, k, belt):
    half, length = k.width / 2, k.length
    nose = half - 0.165  # half width at the very bow
    y = k.lamp
    out = half - 0.005
    bus, truck = name == "bus", name == "light_truck"
    for side in (-1, 1):
        def box(role, x0, x1, *rest, **kw):
            lo, hi = sorted((side * x0, side * x1))
            k.box(role, lo, hi, *rest, **kw)

        # head lamps and indicators on the bow
        box("front", nose - 0.34, nose - 0.02, y - 0.05, y + 0.07, -0.014, 0.08)
        turn = "left" if side < 0 else "right"
        # on the flat bow of bus and truck the lamp stands proud of the paint, so that the two do not flicker
        box(turn, nose - 0.015, nose + 0.085, y - 0.045, y + 0.065, -0.01 if bus or truck else 0.002, 0.11)
        # tail lamps and rear indicators
        if truck:
            box("rear", half - 0.42, half - 0.2, 0.52, 0.64, length - 0.07, length + 0.012)
            box(turn, half - 0.19, half - 0.08, 0.52, 0.64, length - 0.07, length + 0.012)
        elif k.rear == "tall":
            top = belt + (0.16 if bus else 0.06)
            box("rear", nose - 0.11, nose + 0.035, top - 0.24, top, length - 0.08, length + 0.016)
            box(turn, nose - 0.11, nose + 0.035, top - 0.34, top - 0.245, length - 0.08, length + 0.016)
        else:
            box("rear", nose - 0.47, nose - 0.02, y + 0.09, y + 0.2, length - 0.08, length + 0.016)
            box(turn, nose - 0.015, nose + 0.08, y + 0.09, y + 0.2, length - 0.09, length + 0.008)
        # mirrors
        a = k.glass[0]
        if bus:
            box("dark", out - 0.02, half + 0.055, 1.75, 2.15, 0.02, 0.12)
            box("dark", out - 0.2, out, 1.93, 1.97, 0.09, 0.22)  # arm into the cabin wall
        elif truck:
            box("dark", out - 0.08, half + 0.055, 1.2, 1.45, 0.08, 0.15)
            box("dark", out - 0.19, out - 0.06, 1.3, 1.34, 0.12, 0.2)  # arm into the cab wall
        else:
            box("dark", out - 0.09, half + 0.058, belt + 0.01, belt + 0.13, a + 0.2, a + 0.32, top=0.8)
        # door seams
        if not bus and not truck:
            for s in [a + 0.17] + k.pillars[:1] + ([k.pillars[1]] if len(k.pillars) > 1 else []):
                x = side * (out + 0.004)
                lo = k.clearance + 0.1
                if abs(s - (length - k.wheelbase) / 2) > k.tire + 0.1 and abs(
                        s - (length + k.wheelbase) / 2) > k.tire + 0.1:
                    k.quad("dark", [(x, lo, k.z(s)), (x, lo, k.z(s + 0.014)), (x, belt - 0.08, k.z(s + 0.014)),
                                    (x, belt - 0.08, k.z(s))], (side, 0, 0))
        # rocker panel between the wells
        front, back = (length - k.wheelbase) / 2, (length + k.wheelbase) / 2
        if not truck:
            box("dark", out - 0.05, half + 0.012, k.clearance, k.clearance + 0.13,
                front + k.tire + 0.075, back - k.tire - 0.075)
    # bumpers, grille, plates
    bumper = k.clearance + 0.2
    k.box("dark", -nose - 0.03, nose + 0.03, k.clearance + 0.04, bumper + 0.02, -0.022, 0.2)
    if not truck:
        k.box("dark", -nose - 0.03, nose + 0.03, k.clearance + 0.05, bumper + 0.03, length - 0.2, length + 0.022)
    grille = nose - 0.37
    k.box("dark", -grille, grille, y - 0.06, y + 0.07, -0.008, 0.06)
    if name != "police_car":
        k.box("cargo", -0.17, 0.17, k.clearance + 0.09, k.clearance + 0.19, -0.034, 0.02)
        rear_y = 0.5 if truck else (y - 0.06 if k.rear == "tall" else y + 0.06)
        k.box("cargo", -0.17, 0.17, rear_y, rear_y + 0.12, length - 0.04, length + 0.036)


def axles(k):
    """A dark axle from tire to tire: without it the wheels stand free beside the body."""
    end, half = k.width / 2 - 0.14, k.length / 2
    for front, s in ((True, half - k.wheelbase / 2), (False, half + k.wheelbase / 2)):
        # behind the cab of the truck the axle reaches up into the frame of the load box
        top = 0.44 if k.cab and not front else k.tire + 0.04
        k.box("dark", -end, end, k.tire - 0.04, top, s - 0.04, s + 0.04)


def special(name, k, belt):
    half, length = k.width / 2, k.length
    if name == "taxi":
        # company colour is the paint; a lit sign on the roof and a dark waist line set the outline apart
        k.box("sign", -0.27, 0.27, k.roof - 0.01, k.roof + 0.14, 2.05, 2.3, top=0.72)
        k.box("dark", -0.31, 0.31, k.roof - 0.02, k.roof + 0.025, 2.02, 2.33)
    elif name == "police_car":
        for side in (-1, 1):
            x = half + 0.006
            lo, hi = sorted((side * (x - 0.03), side * x))
            k.box("band", lo, hi, 0.52, 0.74, 1.4, 3.2)
            lo, hi = sorted((side * 0.02, side * 0.56))
            role = "beacon_left" if side < 0 else "beacon_right"
            k.box(role, lo, hi, k.roof + 0.015, k.roof + 0.105, 2.32, 2.55, top=0.85)
        k.box("dark", -0.59, 0.59, k.roof - 0.02, k.roof + 0.03, 2.3, 2.57)
    elif name == "van":
        # a dark moulding along the doors tells the delivery van from the tall passenger cars
        for side in (-1, 1):
            lo, hi = sorted((side * (half - 0.03), side * (half + 0.008)))
            k.box("dark", lo, hi, 0.66, 0.73, 1.19, 3.6)
    elif name == "bus":
        k.box("paint", -0.7, 0.7, k.roof - 0.02, 2.93, 2.6, 4.7, top=0.93)
        # doors on the kerb side (left-hand traffic) and the sign of the route above the windscreen
        for s0, s1 in ((0.3, 0.92), (3.3, 4.2)):
            x = -half + 0.0
            k.box("dark", x - 0.014, x + 0.05, 0.42, 2.45, s0, s1)
            for lo, hi in ((s0 + 0.06, (s0 + s1) / 2 - 0.02), ((s0 + s1) / 2 + 0.02, s1 - 0.06)):
                k.quad("glass", [(x - 0.018, 0.75, k.z(lo)), (x - 0.018, 0.75, k.z(hi)),
                                 (x - 0.018, 2.36, k.z(hi)), (x - 0.018, 2.36, k.z(lo))], (-1, 0, 0))
        k.box("dark", -0.66, 0.66, 2.46, 2.68, 0.06, 0.26)
    elif name == "light_truck":
        # load box on a frame behind the cab
        front = k.cab + 0.08
        k.box("cargo", -half + 0.005, half - 0.005, 0.76, k.height, front, length)
        k.box("dark", -half + 0.01, half - 0.01, 0.71, 0.76, front, length)
        k.box("dark", -0.45, 0.45, 0.42, 0.72, k.cab - 0.05, length - 0.04)
        k.box("dark", -half + 0.06, half - 0.06, 0.47, 0.67, length - 0.12, length - 0.01)
        for side in (-1, 1):
            lo, hi = sorted((side * (half - 0.07), side * (half - 0.02)))
            k.box("dark", lo, hi, 0.4, 0.52, k.cab + 0.12, 3.05)
        # the side guards hang on two cross bars through the middle of the frame
        for s in (k.cab + 0.25, 2.9):
            k.box("dark", -half + 0.045, half - 0.045, 0.44, 0.49, s, s + 0.05)
        # doors of the load box
        k.quad("dark", [(-0.008, 0.8, k.z(length) + 0.004), (0.008, 0.8, k.z(length) + 0.004),
                        (0.008, k.height - 0.05, k.z(length) + 0.004),
                        (-0.008, k.height - 0.05, k.z(length) + 0.004)], (0, 0, 1))


def pack(k, role):
    meshes = [shade(v, f, 40.0) for v, f in k.soup[role]]
    v = np.concatenate([m.v for m in meshes])
    n = np.concatenate([m.n for m in meshes])
    f, offset = [], 0
    for m in meshes:
        f.append(m.f + offset)
        offset += len(m.v)
    return v, n, np.concatenate(f)


def write(name, k):
    meshes = {role: pack(k, role) for role in ROLES if k.soup[role]}
    reach = max(float(np.abs(v).max()) for v, _, _ in meshes.values())
    scale = 1 if reach <= REACH else 2
    folder = os.path.join(OUT, name)
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    lines = ["--!strict", "-- Generated by tools/blender/traffic.py. Do not edit.", "return {", "\tversion = 1,",
             f'\tvehicle = "{name}",']
    if scale != 1:
        lines.append(f"\tscale = {scale}, -- positions and pivots are stored this much smaller")
    lines.append("\tparts = {")
    total, size = 0, 0
    for role, (v, n, f) in meshes.items():
        positions = np.rint(v / scale * 1e4)
        if np.abs(positions).max() > 32767:
            raise SystemExit(f"{name}/{role}: reaches {np.abs(v).max():.2f} m, too far for i16")
        data = (positions.astype("<i2").tobytes() + np.rint(n * 127).astype("i1").tobytes()
                + np.zeros((len(v), 2), "<u2").tobytes() + f.astype("<u2").tobytes())
        text = base64.b64encode(data).decode()
        with open(os.path.join(folder, f"{role}_1.luau"), "w", newline="\n") as out:
            out.write(f'--!strict\nreturn "{text}"\n')
        total += len(f)
        size += len(text)
        lines.append(f'\t\t{{ name = "{role}", material = "{MATERIALS[role]}", pivot = {{ x = 0, y = 0, z = 0 }}, '
                     f'vertices = {len(v)}, triangles = {len(f)}, chunks = {{ "{role}_1" }} }},')
    lines += ["\t},", "}", ""]
    with open(os.path.join(folder, "init.luau"), "w", newline="\n") as out:
        out.write("\n".join(lines))
    # wheels are drawn twice
    drawn = total + len(meshes["wheel"][2])
    if drawn > MAX_TRIANGLES:
        raise SystemExit(f"{name}: {drawn} triangles, the limit is {MAX_TRIANGLES}")
    if size > MAX_BYTES:
        raise SystemExit(f"{name}: {size} characters of mesh data, the limit is {MAX_BYTES}")
    print(f"{name}: {drawn} triangles, {size / 1024:.1f} KiB, {len(meshes)} meshes, scale {scale}")


def main():
    stylua = shutil.which("stylua")
    if not stylua:
        raise SystemExit("stylua is not on PATH (tools/setup.sh installs it in .tools/bin)")
    for name, plan in KINDS.items():
        k = Kind(plan)
        lower_body(k)
        belt = greenhouse(k)
        rim(k)
        axles(k)
        details(name, k, belt)
        special(name, k, belt)
        write(name, k)
    subprocess.run([stylua, "--search-parent-directories", OUT], check=True)


if __name__ == "__main__":
    main()
