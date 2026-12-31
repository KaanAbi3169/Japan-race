"""Checks the design numbers against the vehicle catalogue. No Blender.

    python tools/blender/designs/check.py [id ...]

Per car: length, width, height and wheelbase within 1 cm, wheel data equal to the catalogue, tires free at full
steering lock and full bump, head, shoulders, hip and pedals inside the skin and clear of the front wheels.
For all cars: the side views must differ from each other.
"""

import importlib
import os
import re
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from designs.kit import arch_radius, tire_section  # noqa: E402

CATALOG = os.path.join(HERE, "..", "..", "..", "src", "vehicles", "catalog")
CARS = ("kobune_hiyori_1600", "kobune_tomari", "ridgemark_saltpan_70", "shiranami_isoshigi", "kaltenrode_markgraf_v8", "veltrani_falcetta")
LIP = 0.004  # m sheet folded inwards at the wheel opening
FOLDED = 0.022  # m the edge of the opening is folded inwards in the mesh; a tire behind it is out of its way
ROOF_BUILD = 0.045  # m from the outer skin to the headlining


def catalogue(name):
    with open(os.path.join(CATALOG, name + ".luau")) as f:
        text = f.read()
    num = lambda key, src=text: float(re.search(rf"\b{key} = (?:math\.rad\()?(-?[\d.]+)", src)[1])
    out = {k: num(k) for k in ("wheelbase", "trackFront", "trackRear", "length", "width", "height", "mass", "frontWeight", "maxSteerAngle", "referenceHeight")}
    out["width"] = float(re.search(r"\n\twidth = ([\d.]+),\n\theight", text)[1])  # of the car, not of a tire
    for end in ("front", "rear"):
        fit = re.search(rf'{end}Tire = TireCompounds\.fit\("\w+", ([\d.]+), ([\d.]+)', text)
        out[end + "Tire"] = (float(fit[1]), float(fit[2])) if fit else (num("radius"), num("width"))
        s = text[text.index(end + "Suspension") :]
        share = out["frontWeight"] if end == "front" else 1 - out["frontWeight"]
        static = out["mass"] * 9.81 * share / 2 / num("springRate", s)
        out[end + "Bump"] = num("travel", s) - static
        out[end + "Camber"] = num("camber", s)
        out[end + "CamberGain"] = num("camberGain", s)
    return out


def extent(d):
    """Overall size of the skin: length, width, height."""
    z = np.linspace(d.UNDER[0][1] if hasattr(d, "UNDER") else d.SILL_Z + 0.05, 0.95 * d.HEIGHT, 80)
    x = np.linspace(0, 0.75 * d.WIDTH / 2, 9)
    xx, zz = (q.ravel() for q in np.meshgrid(x, z))
    length = np.nanmax(d.SKIN.nose(xx, zz)[:, 1]) - np.nanmin(d.SKIN.tail(xx, zz)[:, 1])
    y = np.linspace(d.TAIL, d.NOSE, 240)
    yy, zz = (q.ravel() for q in np.meshgrid(y, z))
    width = 2 * np.nanmax(d.SKIN.side(yy, zz)[:, 0])
    xx, yy = (q.ravel() for q in np.meshgrid(x, y))
    return length, width, np.nanmax(d.SKIN.top(xx, yy)[:, 2])


def tire_points(radius, width):
    r = np.concatenate([np.full(9, radius), np.linspace(0.97, 0.70, 8) * radius])
    u = np.concatenate([np.linspace(-1, 1, 9) * tire_section(radius, radius, width), tire_section(np.linspace(0.97, 0.70, 8) * radius, radius, width)])
    a = np.linspace(0, 2 * np.pi, 120, endpoint=False)
    rr, aa = np.meshgrid(r, a)
    uu = np.broadcast_to(u, rr.shape)
    p = np.stack([uu.ravel(), (rr * np.cos(aa)).ravel(), (rr * np.sin(aa)).ravel()], 1)
    return np.concatenate([p, p * [-1, 1, 1]])


def tire_clearance(d, cat, end, steer, lift, lip=LIP):
    """(distance to the edge of the opening where the tire crosses the skin, distance below the skin elsewhere)."""
    front = end == "front"
    radius, width = d.TIRE_FRONT if front else d.TIRE_REAR
    width = getattr(d, "DRAWN_TIRE_" + end.upper(), width)
    wy = d.AXLE if front else -d.AXLE
    track = d.TRACK_F if front else d.TRACK_R
    cz, a, b, n = d.ARCH_FRONT if front else d.ARCH_REAR
    p = tire_points(radius, width)
    lean = -np.radians(cat[end + "Camber"] - np.degrees(np.radians(cat[end + "CamberGain"]) * lift))
    x = p[:, 0] - np.sin(lean) * p[:, 2]
    c, s = np.cos(np.radians(steer)), np.sin(np.radians(steer))
    q = np.stack([track / 2 + x * c + p[:, 1] * s, wy + p[:, 1] * c - x * s, radius + lift + p[:, 2]], 1)
    q = q[q[:, 2] > d.SILL_Z]
    t = np.arctan2(q[:, 2] - cz, q[:, 1] - wy)
    room = arch_radius(t, a, b, n) - np.hypot(q[:, 1] - wy, q[:, 2] - cz)
    x, y, z = q.T
    depth = -d.skin(x, y, z)  # positive = inside the skin
    crossing = depth < lip + 0.002
    # behind the lip the wheel well has to be hollow; 8 mm of depth keep the tire off the painted sheet
    edge = room[crossing].min() if crossing.any() else np.inf
    outside = room < 0
    return edge, depth[outside].min() if outside.any() else np.inf


def drawn_lift(d, cat):
    """How far the drawn wheels may rise above their place in the design: {"front": [(steering angle in rad, m)...], "rear": ...}.

    The physics lets a wheel travel up to its bump stop. The picture stops where the tire would come within 3 mm of the
    folded edge of the opening (`EDGE_ROOM`: more where the sheet leans and the fold hangs down), or within 8 mm of the painted sheet where it fits behind the edge. Camber is not drawn, so it is left out here.
    """
    flat = {**cat, "frontCamber": 0, "frontCamberGain": 0, "rearCamber": 0, "rearCamberGain": 0}
    out, room = {}, getattr(d, "EDGE_ROOM", 0.003)
    for end in ("front", "rear"):
        if (d.ARCH_FRONT if end == "front" else d.ARCH_REAR) is None:
            continue  # open wheels
        rows = []
        for steer in np.linspace(0, cat["maxSteerAngle"], 5) if end == "front" else (0,):
            free = lambda h: all(e >= room and q >= 0.008 for e, q in (tire_clearance(d, flat, end, a, h, FOLDED) for a in {-steer, steer}))
            lo, hi = 0.0, cat[end + "Bump"]
            if free(hi):
                lo = hi
            elif free(lo):
                for _ in range(12):
                    mid = (lo + hi) / 2
                    lo, hi = (mid, hi) if free(mid) else (lo, mid)
            rows.append((round(float(np.radians(steer)), 4), round(float(np.floor(lo * 1000) / 1000), 3)))
        out[end] = rows
    return out


def pedal_gap(d, cat):
    """Distance between the driver's feet (10 cm either side of the pedal) and the steered inner front wheel."""
    radius, width = d.TIRE_FRONT
    s = np.radians(cat["maxSteerAngle"])
    p = tire_points(radius, width)
    best = np.inf
    for a in (-s, s):
        x = d.TRACK_F / 2 + p[:, 0] * np.cos(a) + p[:, 1] * np.sin(a)
        y = d.AXLE + p[:, 1] * np.cos(a) - p[:, 0] * np.sin(a)
        dx = np.maximum(np.abs(x - d.DRIVER["x"]) - 0.13, 0)
        best = min(best, np.hypot(dx, np.maximum(y - d.DRIVER["pedal"][0], 0) + np.minimum(y - d.DRIVER["pedal"][0], 0) * (dx > 0)).min())
    return best


def occupant(d):
    """Room between the driver and the inner lining: head, shoulders, hip."""
    g = d.DRIVER
    ey, ez = g["eye"]
    skin, body = getattr(d, "skin", d.SKIN.F), getattr(d, "body", d.SKIN.F)  # the hero has one surface for both
    r, top = (0.140, 0.145) if g.get("helmet") else (0.100, 0.115)
    out = {}
    a = np.linspace(0, np.pi, 13)
    head = [(g["x"] + sx * r * np.sin(t), ey - 0.08 + r * np.cos(t) * 1.05, ez + top * abs(np.sin(t)) ** 0.7) for t in a for sx in (0, 0.7, 1.0)]
    head = np.array([p for p in head]).T
    if g.get("helmet"):
        # open car: the head has to stay 5 cm below the line from the hoop to the scuttle
        y0, z0, h = d.SCREEN
        hy, hz = float(d.HOOP_Y(d.HOOP[1])), d.HOOP[1] + d.HOOP[2]
        line = z0 + h + (head[1] - y0) / (hy - y0) * (hz - z0 - h)
        out["head below hoop line"] = float((line - head[2]).min())
        out["head in front of hoop"] = float((head[1] - np.array([d.HOOP_Y(min(z, d.HOOP[1])) for z in head[2]])).min() - d.HOOP[2])
    else:
        out["head to lining"] = float((-skin(*head)).min() - ROOF_BUILD)
    sy, sz = g["hip"][0] + 0.78 * (ey - g["hip"][0]) - 0.03, g["hip"][1] + 0.70 * (ez - g["hip"][1])
    if g.get("helmet"):  # the cockpit is open, measure to the outer side of the tub
        out["shoulder to side"] = float(d.side_x(sy, 0.50) - g["x"] - 0.23 - 0.03)
    else:
        out["shoulder to side"] = float(-skin(np.array(g["x"] + 0.23), np.array(sy), np.array(sz)) - 0.03)
    out["hip to side"] = float(-body(np.array(g["x"] + 0.20), np.array(g["hip"][0]), np.array(g["hip"][1])) - 0.05) if not g.get("helmet") else float(d.side_x(g["hip"][0], g["hip"][1] + 0.1) - g["x"] - 0.20 - 0.03)
    return out


def profile(d, n=200):
    """Height of the side view over the length, both scaled to 1, so size cannot hide a similar shape."""
    y = np.linspace(d.TAIL + 0.01, d.NOSE - 0.01, n)
    x = np.linspace(0, 0.9, 16)
    xx, yy = np.meshgrid(x, y)
    z = np.nan_to_num(d.SKIN.top(xx.ravel(), yy.ravel())[:, 2], nan=0).reshape(n, -1).max(1)
    return z / d.HEIGHT


def main(names):
    bad = 0

    def say(ok, text):
        nonlocal bad
        bad += not ok
        print(("ok    " if ok else "FAIL  ") + text)

    for name in names:
        d, cat = importlib.import_module("designs." + name), catalogue(name)
        print("==", name)
        got = dict(zip(("length", "width", "height"), extent(d)), wheelbase=2 * d.AXLE)
        for k, v in got.items():
            say(abs(v - cat[k]) <= 0.01, f"{k} {v:.3f} (catalogue {cat[k]:.3f})")
        same = (d.TRACK_F, d.TRACK_R, d.TIRE_FRONT, d.TIRE_REAR) == (cat["trackFront"], cat["trackRear"], cat["frontTire"], cat["rearTire"])
        say(same, "track and tires equal to the catalogue")
        for end in ("front", "rear"):
            r, w = cat[end + "Tire"]
            over = cat["track" + end.capitalize()] / 2 + w / 2 - 0.85 * r * np.sin(-np.radians(cat[end + "Camber"])) - cat["width"] / 2
            if over > -LIP:
                print(f"note  {end} catalogue tire ends {over * 1000:+.0f} mm from half the catalogue width; drawn {getattr(d, 'DRAWN_TIRE_' + end.upper(), w):.3f} m wide")
            if end == "front" and d.ARCH_FRONT is None:
                m = d.HALF_WIDTH(d.AXLE)
                s = np.radians(cat["maxSteerAngle"])
                p = tire_points(r, w)
                x = d.TRACK_F / 2 + p[:, 0] * np.cos(s) + p[:, 1] * np.sin(s)
                y = d.AXLE + p[:, 1] * np.cos(s) - p[:, 0] * np.sin(s)
                gap = min((x - d.HALF_WIDTH(yy)).min() for yy in [y])
                say(gap > 0.03, f"front wheel at full lock to the tub {gap * 1000:.0f} mm (tub half width {m:.2f})")
                if hasattr(d, "wing_tail"):
                    yy = np.linspace(d.wing_root()[0], d.WING_TAIL[0], 30)
                    _, zz, shift, half = d.wing_tail(yy)
                    best = np.inf
                    for a in (-s, s):
                        for u in (shift - half, shift, shift + half):
                            wx, wy = d.TRACK_F / 2 + u * np.cos(a) + (yy - d.AXLE) * np.sin(a), d.AXLE + (yy - d.AXLE) * np.cos(a) - u * np.sin(a)
                            for h in (0, cat["frontBump"]):
                                best = min(best, (wx - d.side_x(wy, zz + h)).min())
                    say(best > 0.03, f"tail of the front wing at full lock to the tub {best * 1000:.0f} mm")
                continue
            lock, lift = cat["maxSteerAngle"] if end == "front" else 0, cat[end + "Bump"]
            swing = min(lock, 8)
            for label, lock, need, cases in (
                ("ride height + 20 mm of roll", lock, 0.004, [(s, h) for s in (-lock, 0, lock) for h in (0, 0.02)]),
                (f"full bump {lift * 1000:.0f} mm", swing, 0.004, [(s, lift) for s in (-swing, 0, swing)]),
            ):
                e, q = np.min([tire_clearance(d, cat, end, *c) for c in cases], axis=0)
                say(e >= need and q >= 0.008, f"{end} tire, {label}, lock {lock:.0f} deg: {e * 1000:.0f} mm inside the opening, {q * 1000:.0f} mm below the skin")
            if end == "front":
                s, free = cat["maxSteerAngle"], 0
                while free < lift and min(min(tire_clearance(d, cat, end, a, free + 0.002)) for a in (-s, s)) >= 0.002:
                    free += 0.002
                print(f"note  at full lock the front wheel is free up to {free * 1000:.0f} of {lift * 1000:.0f} mm bump")
        for k, v in occupant(d).items():
            say(v >= 0.02 if "head" in k else v >= 0, f"{k} {v * 1000:.0f} mm")
        g = pedal_gap(d, cat)
        say(g >= 0.05, f"feet to steered wheel {g * 1000:.0f} mm")
    if len(names) == len(CARS):
        import designs.tsurugane_yoiyami_rs as hero

        for k in ("TAIL", "NOSE"):
            assert hasattr(hero, k)
        p = {"tsurugane_yoiyami_rs": profile(hero), **{n: profile(importlib.import_module("designs." + n)) for n in names}}
        keys = list(p)
        pairs = sorted((float(np.sqrt(np.mean((p[a] - p[b]) ** 2))), a, b) for i, a in enumerate(keys) for b in keys[i + 1 :])
        print("== side views, scaled to equal length and height, root mean square difference of the height")
        for v, a, b in pairs[:5]:
            say(v >= 0.04, f"{v * 100:.1f} % {a} / {b}")
    print("failed:", bad)
    return bad


if __name__ == "__main__":
    sys.exit(1 if main(sys.argv[1:] or CARS) else 0)
