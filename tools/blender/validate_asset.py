"""Checks a delivered vehicle asset (GLB levels, Luau mesh modules, manifest) against the contract and the vehicle spec.

    python3 tools/blender/validate_asset.py [vehicle id]        needs numpy only; exit code 1 on any failure
    --root DIR                                                  checks another copy of the outputs, for example an old build
"""

import argparse
import base64
import hashlib
import importlib
import json
import os
import re
import struct
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
import cockpit_check  # noqa: E402
import designs.check as design_check  # noqa: E402
import skin_rays  # noqa: E402

MAX_TRIANGLES, MAX_VERTICES, MAX_CHUNK = 20_000, 60_000, 190_000
LOD_BUDGET = {0: 90_000, 1: 32_000, 2: 8_000}
TOLERANCE = 0.01  # relative, overall size
MAX_BINARIES, MAX_ASSETS = 25_000_000, 60_000_000  # bytes in assets/: files of one car, everything
SAG = {0: 0.005, 1: 0.006, 2: 0.065}  # m between a flat painted triangle and the skin; a design may set its own SAG
MATERIALS = set(
    "paint glass black_trim chrome rubber rim brake_disc caliper light_front light_rear light_indicator interior_dark interior_accent seat_fabric metal_dark plate".split()
)
PAINTED = ("body", "door_R", "door_L", "door_rear_R", "door_rear_L", "side_R", "side_L", "hood", "trunk", "bumper_front", "bumper_rear")
# Shading: share of the painted area whose interpolated normal is more than 8 degrees off the skin. A character line
# without mesh rows of its own gave 4 to 11 % (jagged highlights); LOD2 has no rows on purpose and is not checked.
SHADING_ANGLE, SHADING_SHARE = 8.0, 0.01
PROUD = 0.0005  # metres a hidden part may stand outside the painted skin (0.1 mm grid plus chord error)
# Diagonal of the box around a loop of open edges. The narrowest intended opening, an outlet in the rear bumper, measures
# 0.143 m; anything clearly smaller is a missing face.
SMALL_LOOP = 0.120
HIDDEN = ("arch_liners", "interior", "seats", "engine", "intercooler", "headlight_housing", "steering_wheel")
failures = []
checks = 0


def check(ok, message):
    global checks
    checks += 1
    if not ok:
        failures.append(message)
        print("FAIL", message)


def read_spec(vehicle):
    """The binding numbers come from the physics catalogue, not from the generator."""
    design_check.CATALOG = os.path.join(ROOT, "src/vehicles/catalog")
    return design_check.catalogue(vehicle)


def check_geometry(where, v, n, uv, f):
    check(len(f) <= MAX_TRIANGLES, f"{where}: {len(f)} triangles")
    check(len(v) <= MAX_VERTICES, f"{where}: {len(v)} vertices")
    check(np.isfinite(v).all() and np.isfinite(n).all() and np.isfinite(uv).all(), f"{where}: NaN or infinite values")
    check(f.min() >= 0 and f.max() < len(v), f"{where}: index out of range")
    length = np.linalg.norm(n, axis=1)
    check(np.abs(length - 1).max() < 0.03, f"{where}: normal length {length.min():.3f}..{length.max():.3f}")
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    cross = np.cross(b - a, c - a)
    area = np.linalg.norm(cross, axis=1)
    check((area > 1e-9).all(), f"{where}: {(area <= 1e-9).sum()} degenerate triangles")
    facing = np.sum(cross * (n[f[:, 0]] + n[f[:, 1]] + n[f[:, 2]]), 1)
    check((facing < 0).mean() < 0.005, f"{where}: {(facing < 0).sum()} triangles face against their normals")
    key = np.sort(np.unique(np.round(v, 5), axis=0, return_inverse=True)[1].reshape(-1)[f], axis=1)
    check(len(np.unique(key, axis=0)) == len(key), f"{where}: {len(key) - len(np.unique(key, axis=0))} doubled triangles")
    check(uv.min() >= 0 and uv.max() <= 1 and np.ptp(uv, axis=0).min() > 1e-4, f"{where}: UVs missing or outside 0..1")


def check_winding(where, v, n, f):
    """Folded triangles turn against their normals or run along a shared edge in the same direction as the neighbour."""
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    turned = np.sum(np.cross(b - a, c - a) * n[f].sum(1), 1) < 0
    check(not turned.any(), f"{where}: {turned.sum()} triangles face against their normals, first at {((a + b + c) / 3)[turned][:1].round(3).tolist()}")
    points, ids = np.unique(np.round(v * 1e4).astype(int), axis=0, return_inverse=True)
    g = ids.reshape(-1)[f]
    edge = np.concatenate([g[:, [0, 1]], g[:, [1, 2]], g[:, [2, 0]]])
    edge = edge[edge[:, 0] != edge[:, 1]]
    _, inverse, users = np.unique(np.sort(edge, 1), axis=0, return_inverse=True, return_counts=True)
    directed, runs = np.unique(np.c_[edge, users[inverse.reshape(-1)]], axis=0, return_counts=True)
    bad = directed[(runs > 1) & (directed[:, 2] == 2)]
    check(len(bad) == 0, f"{where}: winding flips across {len(bad)} edges, first at {(points[bad[:1, 0]] / 1e4).tolist()}")


def check_loops(where, v, f, design):
    """No small hole in a painted part, mirrors and handles included. SMALL_OPENINGS of a design names the lamps that are that small themselves."""
    lamps = [q for name in getattr(design, "SMALL_OPENINGS", ()) for q in skin_rays.recesses(design, name)]
    points, ids = np.unique(np.round(v * 1e4).astype(int), axis=0, return_inverse=True)
    g = ids.reshape(-1)[f]
    edge = np.sort(np.concatenate([g[:, [0, 1]], g[:, [1, 2]], g[:, [2, 0]]]), 1)
    edge, users = np.unique(edge[edge[:, 0] != edge[:, 1]], axis=0, return_counts=True)
    parent = {int(i): int(i) for i in np.unique(edge[users == 1])}

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for a, b in edge[users == 1]:
        parent[root(int(a))] = root(int(b))
    loops = {}
    for i in parent:
        loops.setdefault(root(i), []).append(i)
    holes = [points[i] / 1e4 for i in loops.values() if np.linalg.norm(np.ptp(points[i], axis=0)) / 1e4 < SMALL_LOOP]
    holes = [h for h in holes if not skin_rays.inside(lamps, to_skin(h)).all()]
    text = ", ".join(f"{(np.ptp(h, 0) * 1000).round().astype(int).tolist()} mm at {h.mean(0).round(3).tolist()}" for h in holes[:3])
    check(not holes, f"{where}: {len(holes)} small open loops, {text}")


def check_shells(where, parts):
    """No closed shell is inside out: its volume, summed over the triangles, would be negative. The engine would then show the inner side of it, which on a
    thin tube looks like a thinner tube and which no other check notices. parts: (v, n, f). Shells with more than 3 % open edges are left out."""
    bad = []
    for name, (v, _, f) in parts.items():
        ids = np.unique(np.round(v * 1e4).astype(int), axis=0, return_inverse=True)[1].reshape(-1)
        g = ids[f]
        group = np.arange(ids.max() + 1)
        while True:  # every point takes the lowest number among its neighbours until nothing changes
            low = group[g].min(1)
            new = group.copy()
            np.minimum.at(new, g.ravel(), np.repeat(low, 3))
            new = new[new]
            if (new == group).all():
                break
            group = new
        shell = np.unique(group[g[:, 0]], return_inverse=True)[1].reshape(-1)
        n = shell.max() + 1
        edge = np.sort(np.concatenate([g[:, [0, 1]], g[:, [1, 2]], g[:, [2, 0]]]), 1)
        _, first, users = np.unique(edge, axis=0, return_index=True, return_counts=True)
        of = np.tile(shell, 3)[first]
        count, edges, free = np.bincount(shell, minlength=n), np.bincount(of, minlength=n), np.bincount(of[users == 1], minlength=n)
        q = v[f]
        centre = np.stack([np.bincount(shell, q.mean(1)[:, i], n) for i in range(3)], 1) / count[:, None]
        q = q - centre[shell][:, None]
        volume = np.bincount(shell, np.sum(np.cross(q[:, 0], q[:, 1]) * q[:, 2], 1), n) / 6
        for i in np.nonzero((count >= 8) & (free < 0.03 * edges) & (volume < -1e-8))[0]:
            bad.append(f"{name}, {count[i]} triangles, {volume[i] * 1e6:.1f} cm3 around {centre[i].round(2).tolist()}")
    check(not bad, f"{where}: {len(bad)} closed shells are inside out: {'; '.join(bad[:4])}")


ROD_DEPTH = 0.006  # m every point of the inner end of a wishbone lies below the skin of the tub


def check_rods(where, parts, materials, design, level):
    """RODS of a car with open front wheels: the inner end of each stands in the tub with its whole face; the outer end stands in what turns and rises with
    the wheel (LOD0, LOD1), at rest, at both ends of the lock and at both ends of the travel (FRONT_TRAVEL)."""
    fixed = [(to_side(v), f) for k, (v, _, f) in parts.items() if materials[k] == "metal_dark" and not k.startswith(("wheel_", "caliper_"))]
    p = np.concatenate([v[f] for v, f in fixed] or [np.zeros((1, 3, 3))])
    skin = getattr(design, "BASE_SKIN", design.SKIN)
    for i, (a, b) in enumerate(getattr(design, "RODS", ())):
        for side, corner in ((1, "FR"), (-1, "FL")):
            a1, b1 = (np.array(q, float) * [side, 1, 1] for q in (a, b))
            e = (b1 - a1) / np.linalg.norm(b1 - a1)
            along = (p - a1) @ e
            away = np.linalg.norm(p - a1 - along[..., None] * e, axis=2)
            own = (away < 0.013).all(1) & (along > -0.15).all(1) & (along < np.linalg.norm(b1 - a1) + 0.02).all(1)
            name = f"{where}: arm {i + 1} of {corner}"
            check(own.any(), f"{name} is missing")
            if not own.any():
                continue
            end = p[own][along[own] < along[own].min() + 0.002]
            out = skin.F(np.abs(end[:, 0]), end[:, 1], end[:, 2]).max()
            check(out <= -ROD_DEPTH, f"{name}: its inner end near {end[0].round(3).tolist()} is {out * 1000:+.1f} mm from the skin of the tub, asked {-ROD_DEPTH * 1000:g}")
            if level > 1:
                continue
            tip = p[own & (along > np.linalg.norm(b1 - a1) - 0.10).any(1)]
            turning = [to_side(v)[f] for k, (v, _, f) in parts.items() if k.startswith(f"caliper_{corner}_")]
            hub = np.array([side * design.TRACK_F / 2, design.AXLE, design.TIRE_FRONT[0]])
            down, up, lock = design.FRONT_TRAVEL
            for lift, turn in ((0, 0), (0, lock), (0, -lock), (down, 0), (up, 0)):
                c, s = np.cos(np.radians(turn)), np.sin(np.radians(turn))
                q = (tip - hub - [0, 0, lift]) @ np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]]) + hub
                check(any(len(crossing(q, t)) or len(crossing(t, q)) for t in turning), f"{name}: its outer end hangs free of the upright at {lift * 1000:+g} mm and {turn:+g} degrees")


def to_side(v):
    """Contract frame -> modelling frame, both sides of the car."""
    return np.stack([v[:, 0], -v[:, 2], v[:, 1]], 1)


def to_skin(v):
    """Contract frame -> modelling frame of the design, right half."""
    return np.stack([np.abs(v[:, 0]), -v[:, 2], v[:, 1]], 1)


def surfaces(design):
    """What a painted triangle may lie on: the skin; for a car with sheet that stands on the body, also the body alone, which goes on below it."""
    return getattr(design, "SURFACES", (design.SKIN,))


def shading_error(v, n, f, skins):
    """Area share over SHADING_ANGLE and the worst angle, over the triangles that lie on the outer surface."""
    unit = lambda a: a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-12)
    p = to_skin(v)
    m = np.stack([n[:, 0] * np.where(v[:, 0] < 0, -1, 1), -n[:, 2], n[:, 1]], 1)
    q = p[f]
    angle = np.full(len(f), np.inf)
    for skin in skins:
        on = (np.abs(skin.F(*p.T)) < 4e-4)[f].all(1)
        angle[on] = np.minimum(angle[on], np.degrees(np.arccos(np.clip(np.sum(unit(m[f[on]].mean(1)) * skin.normal(q[on].mean(1)), 1), -1, 1))))
    on = np.isfinite(angle)
    q, angle = q[on], angle[on]
    area = np.linalg.norm(np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]), axis=1)
    return area[angle > SHADING_ANGLE].sum() / area.sum(), angle.max(), len(q) / len(f)


def check_sag(where, parts, design, level):
    """Every painted triangle that starts on the skin stays close to it between its corners: no scalloped outlines."""
    limit = getattr(design, "SAG", SAG)[level]
    for name, (v, _, f) in parts.items():
        p = to_skin(v)
        if name not in PAINTED:
            continue
        q, off = p[f], np.full(len(f), np.inf)
        for skin in surfaces(design):
            on = (np.abs(skin.F(*p.T)) < 4e-4)[f].all(1)
            t = q[on]
            s = np.stack([*np.moveaxis((t + np.roll(t, -1, 1)) / 2, 1, 0), t.mean(1)], 1)
            off[on] = np.minimum(off[on], np.abs(skin.F(*s.reshape(-1, 3).T)).reshape(-1, 4).max(1, initial=0))
        s, off = q.mean(1)[np.isfinite(off)], off[np.isfinite(off)]
        if len(off):
            i = int(np.argmax(off))
            check(off[i] <= limit, f"{where} {name}: {off[i] * 1000:.1f} mm off the skin at {s[i].round(2).tolist()}, limit {limit * 1000:.1f}")


def look(job):
    """One side of one level, seen from outside (a process of its own)."""
    where, vehicle, parts, materials, side, level = job
    design = importlib.import_module("designs." + vehicle)
    return [(where, side, *h) for h in skin_rays.holes(parts, materials, design, side, level)]


def check_holes(vehicle, levels):
    """levels: [(name, level, {part: (vertices in car coordinates, normals, triangles)}, {part: material})]"""
    jobs = []
    for where, level, parts, materials in levels:
        seen = {k: (v[:, [0, 2, 1]] * [1, -1, 1], f) for k, (v, _, f) in parts.items()}
        jobs += [(where, vehicle, seen, materials, side, level) for side in (1, -1)]
    with ProcessPoolExecutor(2) as pool:
        for job, found in zip(jobs, pool.map(look, jobs)):
            text = ", ".join(f"{n} behind {c} rays near {at}, {deep * 1000:.0f} mm deep" for _, _, n, c, at, deep in found)
            check(not found, f"{job[0]} {'right' if job[4] > 0 else 'left'}: hole in the skin, {text}")


def look_through(job):
    """One level from below or from one eye in the cabin (a process of its own)."""
    vehicle, parts, materials, level, eye = job
    design = importlib.import_module("designs." + vehicle)
    if eye is None:
        return skin_rays.from_below(parts, materials, design, level)
    if isinstance(eye, str):
        return skin_rays.foot_wells(parts, materials, design, level) if eye == "wells" else skin_rays.turned(parts, materials, design)
    return skin_rays.from_inside(parts, materials, design, eye, level)


def look_around(job):
    vehicle, parts, materials = job
    return skin_rays.from_outside(parts, materials, importlib.import_module("designs." + vehicle), everything=True)


def check_open(vehicle, design, levels, runtime):
    """Nothing to look through: from the cameras of players around the car (LOD0 and the modules), from the road into the car (all levels), from two eyes in the cabin out of it and, finer, at the foot wells (LOD0 and
    the modules). An open car shows no sheet from behind either."""
    jobs, names, around, glb = [], [], [], {q[1]: q for q in levels if q[0] != "modules"}
    for where, level, parts, materials in levels:
        if where == "modules":  # its wheels lie at the origin, the GLB of the same level has them in place
            own = {k: v for k, v in parts.items() if not k.startswith("wheel_")}
            parts, materials = [own | {k: v for k, v in q.items() if k.startswith("wheel_")} for own, q in ((own, glb[level][2]), ({k: materials[k] for k in own}, glb[level][3]))]
        elif level == runtime:
            continue
        seen = {k: (v[:, [0, 2, 1]] * [1, -1, 1], f) for k, (v, _, f) in parts.items()}
        for name, eye in [("from below", None), *(skin_rays.eyes(design).items() if level < 2 else ())]:
            jobs.append((vehicle, seen, materials, level, eye))
            names.append(f"{where} {name}" if eye is None else f"{where} from the eye of the {name}")
        if level < 2:
            around.append((where, (vehicle, seen, materials)))
            jobs.append((vehicle, seen, materials, level, "wells"))
            names.append(f"{where} foot wells")
            if hasattr(design, "OPEN"):
                jobs.append((vehicle, seen, materials, level, "turned"))
                names.append(f"{where} sheets seen from behind")
    with ProcessPoolExecutor(2) as pool:
        for name, found in zip(names, pool.map(look_through, jobs)):
            text = "; ".join(f"{n} {part} x {a[0]} to {b[0]}, y {a[1]} to {b[1]}, z {a[2]} to {b[2]}" for part, n, a, b in found[:5])
            check(not found, f"{name}: {sum(q[1] for q in found)} rays go through the car, {text}")
        for (where, _), found in zip(around, pool.map(look_around, [job for _, job in around])):
            for part, instead, rays, most, eye, low, high in found:
                text = f"{where} from {eye}: {instead} shows instead of {part}, {most} rays (all pictures {rays}) x {low[0]} to {high[0]}, y {low[1]} to {high[1]}, z {low[2]} to {high[2]}"
                small = most <= (skin_rays.ROAD if instead == "the road" else skin_rays.OTHER)
                check(small, text)
                if small:
                    print("NOTE below the tolerance,", text)
            check(True, f"{where} from outside")


def check_skin(where, parts, design, shading, paint):
    """parts: name -> (vertices in car coordinates, normals, triangles). paint: names of the painted parts."""
    worst, skin = (0, ""), design.SKIN
    for name, (v, n, f) in parts.items():
        if name in PAINTED:
            check_winding(f"{where} {name}", v, n, f)
            if shading and name in paint:
                share, angle, on = shading_error(v, n, f, surfaces(design))
                check(on > 0.3, f"{where} {name}: only {on:.0%} of the triangles lie on the skin")
                check(share <= SHADING_SHARE, f"{where} {name}: shading is more than {SHADING_ANGLE:g} degrees off the skin on {share:.2%} of the area, worst {angle:.1f}")
                worst = max(worst, (share, f"{name}, {angle:.1f} degrees"))
        if name.startswith(HIDDEN):
            # corners, edge midpoints and centres, so that a long triangle cannot cut through between its corners
            q = v[f]
            q = np.concatenate([q.reshape(-1, 3), ((q + np.roll(q, 1, 1)) / 2).reshape(-1, 3), q.mean(1)])
            out = skin.F(*to_skin(q).T)
            if hasattr(design, "OPEN"):
                out[skin_rays.in_opening(design, to_skin(q))] = 0  # what stands in the open cockpit
            i = int(np.argmax(out))
            check(out[i] <= PROUD, f"{where} {name}: stands {out[i] * 1000:.1f} mm out of the skin at {q[i].round(3).tolist()}")
    if shading:
        print(f"{where}: worst painted panel has {worst[0]:.2%} of its area shaded wrongly ({worst[1]} at most)")


def read_glb(path):
    data = open(path, "rb").read()
    magic, _, size = struct.unpack_from("<III", data)
    check(magic == 0x46546C67 and size == len(data), f"{path}: not a complete GLB")
    n = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20 : 20 + n])
    blob = data[20 + n + 8 :]
    kinds = {5121: "u1", 5123: "<u2", 5125: "<u4", 5126: "<f4"}
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}

    def accessor(i):
        a = doc["accessors"][i]
        view = doc["bufferViews"][a["bufferView"]]
        at = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        return np.frombuffer(blob, kinds[a["componentType"]], a["count"] * width[a["type"]], at).reshape(a["count"], -1)

    parts = {}
    for node in doc["nodes"]:
        if "mesh" not in node:
            continue
        prims = doc["meshes"][node["mesh"]]["primitives"]
        check(len(prims) == 1, f"{path}: {node['name']} has {len(prims)} materials")
        check("rotation" not in node and "scale" not in node, f"{path}: {node['name']} has an unapplied transform")
        p = prims[0]
        at = p["attributes"]
        check("TEXCOORD_0" in at and "NORMAL" in at, f"{path}: {node['name']} lacks UVs or normals")
        parts[node["name"]] = (
            doc["materials"][p["material"]]["name"],
            np.array(node.get("translation", [0, 0, 0]), float),
            accessor(at["POSITION"]).astype(float),
            accessor(at["NORMAL"]).astype(float),
            accessor(at["TEXCOORD_0"]).astype(float),
            accessor(p["indices"]).astype(int).reshape(-1, 3),
        )
    return parts


def check_size(where, parts, spec, tolerance):
    v = np.concatenate([parts[n][2] + parts[n][1] for n in ("body", "hood", "trunk", "bumper_front", "bumper_rear")])
    for axis, key in ((2, "length"), (0, "width")):
        got = np.ptp(v[:, axis])
        check(abs(got - spec[key]) <= spec[key] * tolerance, f"{where}: body {key} {got:.3f} m, spec {spec[key]}")
    check(abs(v[:, 1].max() - spec["height"]) <= spec["height"] * tolerance, f"{where}: height {v[:, 1].max():.3f} m, spec {spec['height']}")
    check(abs(v[:, 0].max() + v[:, 0].min()) < 0.002, f"{where}: body is not symmetric")
    everything = np.concatenate([p[2] + p[1] for p in parts.values()])
    check(everything[:, 1].min() > -0.002, f"{where}: geometry below the ground plane")


def check_wheel(where, v, size):
    """v relative to the hub. size: radius and width of the tire."""
    radius, width = size
    r = np.hypot(v[:, 1], v[:, 2]).max()
    check(abs(r - radius) < 0.003, f"{where}: tire radius {r:.4f}, spec {radius}")
    check(abs(np.ptp(v[:, 0]) - width) < 0.004, f"{where}: tire width {np.ptp(v[:, 0]):.4f}, spec {width}")
    check(np.abs(v.max(0) + v.min(0)).max() < 0.004, f"{where}: pivot is not at the hub centre")


def panels(design):
    """Moving and fixed painted panels the design asks for."""
    names = {"body", "hood", "trunk"} | set(design.PIVOTS)
    for f in getattr(design, "FEATURES", ()):
        if f[1] == "gap":
            names.add(f[0])
    names |= {n[:-1] + "L" for n in names if n.endswith("_R")}
    return names


def check_panels(where, design, found):
    """found: name -> material. Doors, lids and body exist and are painted; a black bumper is allowed."""
    for name in sorted(panels(design)):
        check(name in found, f"{where} {name}: the design has it, the mesh does not")
        if name in found and not name.startswith("bumper"):
            check(found[name] == "paint", f"{where} {name}: material {found[name]}, not paint")


def check_glb(level, path, spec, entry, design, tires):
    parts = read_glb(path)
    where = f"LOD{level}"
    check_panels(where, design, {k: p[0] for k, p in parts.items()})
    total = sum(len(p[5]) for p in parts.values())
    check(total == entry["triangles"], f"{where}: {total} triangles, manifest says {entry['triangles']}")
    check(total <= LOD_BUDGET[level], f"{where}: {total} triangles exceed the budget {LOD_BUDGET[level]}")
    for name, (material, _, v, n, uv, f) in parts.items():
        check(material in MATERIALS, f"{where} {name}: unknown material {material}")
        if material == "paint":
            check_loops(f"{where} {name}", v + parts[name][1], f, design)
        check_geometry(f"{where} {name}", v, n, uv, f)
    check_size(where, parts, spec, TOLERANCE)
    check_skin(where, {k: (p[2] + p[1], p[3], p[5]) for k, p in parts.items()}, design, level < 2, {k for k, p in parts.items() if p[0] == "paint"})
    for corner, (sx, sz, track) in {"FL": (-1, -1, "trackFront"), "FR": (1, -1, "trackFront"), "RL": (-1, 1, "trackRear"), "RR": (1, 1, "trackRear")}.items():
        want = np.array([sx * spec[track] / 2, tires[sz > 0][0], sz * spec["wheelbase"] / 2])
        _, pivot, v, *_ = parts[f"wheel_{corner}_tire"]
        check(np.abs(pivot - want).max() < 1e-3, f"{where} wheel {corner}: hub {pivot.round(4)}, spec {want.round(4)}")
        check_wheel(f"{where} wheel {corner}", v, tires[sz > 0])
    # nothing but the wheel itself in the outer half of a wheel at rest (axles end in the inner half), corners, edge midpoints and centres of the triangles
    for corner in ("FL", "FR", "RL", "RR"):
        hub, (radius, width) = parts[f"wheel_{corner}_tire"][1], tires[corner[0] == "R"]
        for name, (_, pivot, v, _, _, f) in parts.items():
            if name.startswith(("wheel_", "caliper_")):
                continue
            q = (v + pivot - hub)[f]
            q = np.concatenate([q.reshape(-1, 3), ((q + np.roll(q, 1, 1)) / 2).reshape(-1, 3), q.mean(1)])
            hit = (q[:, 0] * np.sign(hub[0]) > 0) & (np.abs(q[:, 0]) < width / 2 - 0.005) & (np.hypot(q[:, 1], q[:, 2]) < radius - 0.005)
            check(not hit.any(), f"{where} {name}: reaches into wheel {corner} at {(q[hit][:1] + hub).round(3).tolist()}")
    for name in sorted(n for n in panels(design) if n.startswith("door") and n in parts):
        _, pivot, v, *_ = parts[name]
        sign = 1 if name.endswith("R") else -1
        check(pivot[0] * sign > 0.6 and -0.08 < v[:, 2].min() < 0.08, f"{where} {name}: hinge pivot is not at the leading edge")
    print(f"{where}: {len(parts)} parts, {total} triangles, {sum(len(p[2]) for p in parts.values())} vertices")
    return parts


CABIN = ("interior_dark", "interior_accent", "seat_fabric")


def in_tire(tri, hub, radius, width):
    """First point of triangles inside the cylinder of a tire, None if they are clear of it. Exact: every triangle is clipped to the tire's width."""
    q = tri - hub
    near = (q[:, :, 0].max(1) > -width / 2) & (q[:, :, 0].min(1) < width / 2) & np.all((q[:, :, 1:].max(1) > -radius) & (q[:, :, 1:].min(1) < radius), axis=1)
    for t in q[near]:
        poly = list(t)
        for s in (1, -1):
            out = []
            for a, b in zip(poly, poly[1:] + poly[:1]):
                u, w = width / 2 - s * a[0], width / 2 - s * b[0]
                if u >= 0:
                    out.append(a)
                if u * w < 0:
                    out.append(a + (b - a) * u / (u - w))
            poly = out
        if len(poly) < 3:
            continue
        p = np.array(poly)[:, 1:]
        d = np.roll(p, -1, 0) - p
        f = np.clip(-np.sum(p * d, 1) / np.maximum(np.sum(d * d, 1), 1e-15), 0, 1)
        foot = p + d * f[:, None]
        cross = p[:, 0] * d[:, 1] - p[:, 1] * d[:, 0]
        i = np.argmin(np.hypot(*foot.T))
        if np.hypot(*foot[i]) < radius or (np.abs(np.sum(cross)) > 1e-9 and (np.all(cross > 0) or np.all(cross < 0))):
            return np.array(poly).mean(0) + hub
    return None


def crossing(a, b):
    """Points where edges of the triangles a pass through the triangles b."""
    out = []
    for p0, p1, p2 in b:
        near = np.all((a.max(1) > np.minimum(np.minimum(p0, p1), p2)) & (a.min(1) < np.maximum(np.maximum(p0, p1), p2)), axis=1)
        if not near.any():
            continue
        o = a[near].reshape(-1, 3)
        d = np.roll(a[near], -1, 1).reshape(-1, 3) - o
        e1, e2 = p1 - p0, p2 - p0
        h = np.cross(d, e2)
        det = h @ e1
        ok = np.abs(det) > 1e-14
        inv = 1 / np.where(ok, det, 1)
        s = o - p0
        u, q = np.sum(s * h, 1) * inv, np.cross(s, e1)
        v, t = np.sum(d * q, 1) * inv, (q @ e2) * inv
        hit = ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t >= 0) & (t <= 1)
        out += list((o + d * t[:, None])[hit])
    return np.array(out).reshape(-1, 3)


def check_contacts(where, parts, materials, design, tires, spec):
    """At rest no part of the cabin stands in a tire, and no tail pipe goes through painted sheet or a bumper. parts: (v, n, f) in car coordinates."""
    cabin = {k: p[0][p[2]] for k, p in parts.items() if materials[k] in CABIN}
    known = getattr(design, "KNOWN_CONTACTS", ())
    for corner, sx, sz, track in (("FL", -1, -1, "trackFront"), ("FR", 1, -1, "trackFront"), ("RL", -1, 1, "trackRear"), ("RR", 1, 1, "trackRear")):
        radius, width = tires[sz > 0]
        hub = np.array([sx * spec[track] / 2, radius, sz * spec["wheelbase"] / 2])
        for name, tri in cabin.items():
            deep = max([0.0, *(q[3] for q in known if q[:2] == (where, name) and corner in q[2])])  # m, a tire smaller by that on all sides is clear
            at = in_tire(tri, hub, radius - 0.001 - deep, width - 0.002 - 2 * deep)
            check(at is None, f"{where} {name}: stands {'more than %.0f mm deep ' % (deep * 1000) if deep else ''}in the tire {corner}, triangle around {None if at is None else at.round(3).tolist()}")
    for x, height, r in getattr(design, "EXHAUST", ()):
        tail = -design.TAIL
        pipes = np.concatenate([p[0][p[2]] for k, p in parts.items() if materials[k] == "chrome"] or [np.zeros((0, 3, 3))])
        c = pipes.mean(1)
        pipes = pipes[(np.abs(c[:, 0] - x) < r * 1.3) & (np.abs(c[:, 1] - height) < r * 1.3 + 0.045) & (c[:, 2] > tail - 0.35)]
        check(len(pipes) > 0 or where == "LOD2", f"{where}: tail pipe at x {x} is missing")
        for name, (v, _, f) in parts.items():
            if len(pipes) and (name.startswith("bumper") or materials[name] == "paint"):
                tri = v[f]
                hits = np.concatenate([crossing(pipes, tri), crossing(tri, pipes)])
                check(not len(hits), f"{where}: tail pipe at x {x} goes through {name}, {len(hits)} crossings, first at {hits[:1].round(3).tolist()}")


def check_modules(folder, spec, manifest, reference, design, tires):
    """Independent decoder for the chunked base64 format, compared with the GLB of the same level."""
    text = open(os.path.join(folder, "init.luau")).read()
    check("version = 1," in text and f'vehicle = "{manifest["id"]}"' in text, "modules: header")
    pattern = r'name = "(\w+)",\s*material = "(\w+)",\s*pivot = \{ x = (\S+), y = (\S+), z = (\S+) \},\s*vertices = (\d+),\s*triangles = (\d+),\s*chunks = \{ (.*?) \}'
    used, triangles, vertices, shell = {"init"}, 0, 0, {}
    for name, material, x, y, z, nv, nt, chunks in re.findall(pattern, text):
        where = f"module {name}"
        nv, nt, pivot = int(nv), int(nt), np.array([float(x), float(y), float(z)])
        check(material in MATERIALS, f"{where}: unknown material {material}")
        pieces = []
        for chunk in re.findall(r'"(\w+)"', chunks):
            used.add(chunk)
            source = open(os.path.join(folder, chunk + ".luau")).read()
            match = re.fullmatch(r'return "([A-Za-z0-9+/=]+)"\n', source)
            check(match is not None and len(match.group(1)) < MAX_CHUNK, f"{where}: chunk {chunk} malformed or too long")
            pieces.append(match.group(1) if match else "")
        joined = "".join(pieces)
        data = base64.b64decode(joined, validate=True)
        check(base64.b64encode(data).decode() == joined, f"{where}: base64 round trip")
        check(len(data) == nv * 13 + nt * 6, f"{where}: {len(data)} bytes, expected {nv * 13 + nt * 6}")
        p = np.frombuffer(data, "<i2", nv * 3, 0).reshape(-1, 3) * 1e-4
        n = np.frombuffer(data, "i1", nv * 3, nv * 6).reshape(-1, 3) / 127
        uv = np.frombuffer(data, "<u2", nv * 2, nv * 9).reshape(-1, 2) / 65535
        f = np.frombuffer(data, "<u2", nt * 3, nv * 13).reshape(-1, 3).astype(int)
        check_geometry(where, p, n, uv, f)
        if material == "paint":
            check_loops(where, p + pivot, f, design)
        shell[name] = (material, pivot, p, n, uv, f)
        twin = reference.get(re.sub("^wheel_(front_|rear_)?", lambda m: "wheel_RR_" if m[1] == "rear_" else "wheel_FR_", name))
        check(twin is not None, f"{where}: no counterpart in the GLB")
        if twin is not None:
            same = np.abs(np.stack([twin[2].min(0) - p.min(0), twin[2].max(0) - p.max(0)])).max()
            check(same < 2e-4, f"{where}: bounds differ from the GLB by {same * 1000:.2f} mm")
        triangles, vertices = triangles + nt, vertices + nv
    check(used == {f[:-5] for f in os.listdir(folder) if f.endswith(".luau")}, "modules: unused or missing files")
    rows = check_cockpit(text, manifest, shell)
    check(triangles == manifest["runtime"]["stored_triangles"], f"modules: {triangles} triangles differ from the manifest")
    check_size("modules", {k: v for k, v in shell.items() if not k.startswith("wheel")}, spec, TOLERANCE)
    check_skin("modules", {k: (p[2] + p[1], p[3], p[5]) for k, p in shell.items() if not k.startswith("wheel")}, design, True, {k for k, p in shell.items() if p[0] == "paint"})
    shared = [("wheel_tire", 0)] if tires[0] == tires[1] else [("wheel_front_tire", 0), ("wheel_rear_tire", 1)]
    for name, axle in shared:
        check(name in shell, f"modules: {name} is missing")
        if name in shell:
            check_wheel(f"modules {name}", shell[name][2], tires[axle])
    check_panels("modules", design, {k: p[0] for k, p in shell.items()})
    size = sum(os.path.getsize(os.path.join(folder, f)) for f in os.listdir(folder))
    print(f"modules: {len(shell)} parts, {triangles} triangles stored, {vertices} vertices, {size / 1024:.0f} KiB")
    return {k: (p[2] + p[1], p[3], p[5]) for k, p in shell.items()}, {k: p[0] for k, p in shell.items()}, {k: p[1] for k, p in shell.items()}, rows


def check_cockpit(text, manifest, shell):
    """The moving parts: the table of the module is the one of the manifest, every row names a part with its own pivot, pedals and needles are all listed."""
    rows = manifest.get("cockpit", [])
    entry = r'part = "(\w+)",\s*source = "(\w+)",\s*axis = \{ (\S+), (\S+), (\S+) \},\s*rest = (\S+),\s*stop = (\S+),\s*zero = (\S+),\s*full = (\S+),'
    keys = ("rest", "stop", "zero", "full")
    read = [{"part": m[0], "source": m[1], "axis": [float(c) for c in m[2:5]], **{k: float(c) for k, c in zip(keys, m[5:])}} for m in re.findall(entry, text)]
    found = [(r["part"], r["source"]) for r in read]
    check(read == rows, "cockpit: module and manifest differ")
    check({p for p, _ in found} == {n for n in shell if n.startswith(("cockpit_", "steering_wheel"))}, "cockpit: moving parts and table differ")
    for r in rows:
        where = f"cockpit {r['part']}"
        check(r["source"] in ("rpm", "speed", "boost", "coolant", "throttle", "brake", "clutch", "steer"), f"{where}: unknown source")
        check(abs(np.linalg.norm(r["axis"]) - 1) < 1e-3, f"{where}: axis is not a unit vector")
        check(r["full"] > r["zero"] and r["stop"] != r["rest"], f"{where}: no range")
        if r["part"] in shell:
            pivot, p = shell[r["part"]][1], shell[r["part"]][2]
            check(np.abs(pivot).max() > 0.05 and np.linalg.norm(p, axis=1).min() < 0.25, f"{where}: pivot is away from the part")
    return read


def check_collision(manifest, spec, design):
    everything = []
    for shape in manifest["collision"]["shapes"]:
        v = np.array(shape["vertices"], float)
        check(4 <= len(v) <= 32 and np.linalg.matrix_rank(v - v[0]) == 3, f"collision {shape['name']}: not a solid hull")
        check(v[:, 1].min() >= 0.1 and np.abs(v[:, 0]).max() <= spec["width"] / 2 + 0.005 and v[:, 2].min() >= -design.NOSE - 0.005 and v[:, 2].max() <= -design.TAIL + 0.005 and v[:, 1].max() <= spec["height"] + 0.005, f"collision {shape['name']}: outside the car")
        everything.append(v)
    v = np.concatenate(everything)
    # together they fill the car: nothing shifted, nothing forgotten
    check(v[:, 2].min() <= -design.NOSE + 0.30 and v[:, 2].max() >= -design.TAIL - 0.30, "collision: hulls do not reach nose and tail")
    check(abs(v[:, 0].min() + v[:, 0].max()) < 0.002, "collision: not symmetric")


def main():
    global ROOT
    ap = argparse.ArgumentParser()
    ap.add_argument("vehicle", nargs="?", default="tsurugane_yoiyami_rs")
    ap.add_argument("--root", default=ROOT)
    args = ap.parse_args()
    vehicle, ROOT = args.vehicle, args.root
    spec = read_spec(vehicle)
    manifest = json.load(open(os.path.join(ROOT, "assets/manifests", vehicle + ".json")))
    design = importlib.import_module("designs." + vehicle)  # styling surface, numpy only
    tires = [(s[0], getattr(design, "DRAWN_TIRE_" + end.upper(), s[1])) for end, s in (("front", spec["frontTire"]), ("rear", spec["rearTire"]))]
    levels = {}
    for entry in manifest["lods"]:
        levels[entry["level"]] = check_glb(entry["level"], os.path.join(ROOT, entry["file"]), spec, entry, design, tires)
    check(set(levels) == {0, 1, 2}, "three levels of detail expected")
    *shell, pivots, rows = check_modules(os.path.join(ROOT, manifest["runtime"]["modules"]), spec, manifest, levels[manifest["runtime"]["lod"]], design, tires)
    seen = [(f"LOD{k}", k, {n: (p[2] + p[1], p[3], p[5]) for n, p in parts.items()}, {n: p[0] for n, p in parts.items()}) for k, parts in sorted(levels.items())]
    seen.append(("modules", manifest["runtime"]["lod"], *shell))
    for where, level, parts, materials in seen:
        check_contacts(where, parts, materials, design, tires, spec)
        check_shells(where, parts)
        check_rods(where, parts, materials, design, level)
        check_sag(where, {k: p for k, p in parts.items() if not k.startswith("wheel")}, design, level)
    for where, level, parts, materials in seen:
        if where in ("LOD0", "modules"):  # what the game shows near and what it moves
            cockpit_check.check(where, parts, materials, pivots, rows, manifest["driver"]["eye"], check)
    check_holes(vehicle, [q for q in seen if q[0] != f"LOD{manifest['runtime']['lod']}"])  # the modules are that level
    check_open(vehicle, design, seen, manifest["runtime"]["lod"])
    check_collision(manifest, spec, design)
    for path, digest in manifest["sha256"].items():
        full = os.path.join(ROOT, path)
        check(os.path.exists(full) and hashlib.sha256(open(full, "rb").read()).hexdigest() == digest, f"checksum of {path}")
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(os.path.join(ROOT, "assets")) for f in fs if f.startswith(vehicle))
    check(size < MAX_BINARIES, f"files of this car in assets hold {size / 1e6:.1f} MB")
    total = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(os.path.join(ROOT, "assets")) for f in fs)
    check(total < MAX_ASSETS, f"assets hold {total / 1e6:.1f} MB")
    print(f"assets: {size / 1e6:.1f} MB for this car, {total / 1e6:.1f} MB in all")
    print(f"RESULT {checks - len(failures)}/{checks} checks passed")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
