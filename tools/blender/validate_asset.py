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

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
MAX_TRIANGLES, MAX_VERTICES, MAX_CHUNK = 20_000, 60_000, 190_000
LOD_BUDGET = {0: 90_000, 1: 32_000, 2: 8_000}
TOLERANCE = 0.01  # relative, overall size
MAX_BINARIES = 25_000_000
MATERIALS = set(
    "paint glass black_trim chrome rubber rim brake_disc caliper light_front light_rear light_indicator interior_dark interior_accent seat_fabric metal_dark plate".split()
)
PAINTED = ("body", "door_R", "door_L", "hood", "trunk", "bumper_front", "bumper_rear")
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
    text = open(os.path.join(ROOT, "src/vehicles/catalog", vehicle + ".luau")).read()
    get = lambda k: float(re.search(rf"\b{k} = ([\d.]+)", text).group(1))
    return {k: get(k) for k in ("wheelbase", "trackFront", "trackRear", "length", "width", "height", "radius")} | {"tireWidth": get("width")} | {
        "width": float(re.search(r"\n\twidth = ([\d.]+),\n\theight", text).group(1))
    }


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


def check_loops(where, v, f):
    """No small hole in a painted part, mirrors and handles included."""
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
    text = ", ".join(f"{(np.ptp(h, 0) * 1000).round().astype(int).tolist()} mm at {h.mean(0).round(3).tolist()}" for h in holes[:3])
    check(not holes, f"{where}: {len(holes)} small open loops, {text}")


def to_skin(v):
    """Contract frame -> modelling frame of yoiyami_design, right half."""
    return np.stack([np.abs(v[:, 0]), -v[:, 2], v[:, 1]], 1)


def shading_error(v, n, f, skin):
    """Area share over SHADING_ANGLE and the worst angle, over the triangles that lie on the outer surface."""
    unit = lambda a: a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-12)
    p = to_skin(v)
    m = np.stack([n[:, 0] * np.where(v[:, 0] < 0, -1, 1), -n[:, 2], n[:, 1]], 1)
    t = f[(np.abs(skin.F(*p.T)) < 4e-4)[f].all(1)]
    q = p[t]
    angle = np.degrees(np.arccos(np.clip(np.sum(unit(m[t].mean(1)) * skin.normal(q.mean(1)), 1), -1, 1)))
    area = np.linalg.norm(np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]), axis=1)
    return area[angle > SHADING_ANGLE].sum() / area.sum(), angle.max(), len(t) / len(f)


def check_skin(where, parts, skin, shading):
    """parts: name -> (vertices in car coordinates, normals, triangles)."""
    worst = (0, "")
    for name, (v, n, f) in parts.items():
        if name in PAINTED:
            check_winding(f"{where} {name}", v, n, f)
            if shading:
                share, angle, on = shading_error(v, n, f, skin)
                check(on > 0.3, f"{where} {name}: only {on:.0%} of the triangles lie on the skin")
                check(share <= SHADING_SHARE, f"{where} {name}: shading is more than {SHADING_ANGLE:g} degrees off the skin on {share:.2%} of the area, worst {angle:.1f}")
                worst = max(worst, (share, f"{name}, {angle:.1f} degrees"))
        if name.startswith(HIDDEN):
            # corners, edge midpoints and centres, so that a long triangle cannot cut through between its corners
            q = v[f]
            q = np.concatenate([q.reshape(-1, 3), ((q + np.roll(q, 1, 1)) / 2).reshape(-1, 3), q.mean(1)])
            out = skin.F(*to_skin(q).T)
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


def check_wheel(where, v, spec):
    """v relative to the hub."""
    r = np.hypot(v[:, 1], v[:, 2]).max()
    check(abs(r - spec["radius"]) < 0.003, f"{where}: tire radius {r:.4f}, spec {spec['radius']}")
    check(abs(np.ptp(v[:, 0]) - spec["tireWidth"]) < 0.004, f"{where}: tire width {np.ptp(v[:, 0]):.4f}, spec {spec['tireWidth']}")
    check(np.abs(v.max(0) + v.min(0)).max() < 0.004, f"{where}: pivot is not at the hub centre")


def check_glb(level, path, spec, entry, skin):
    parts = read_glb(path)
    where = f"LOD{level}"
    total = sum(len(p[5]) for p in parts.values())
    check(total == entry["triangles"], f"{where}: {total} triangles, manifest says {entry['triangles']}")
    check(total <= LOD_BUDGET[level], f"{where}: {total} triangles exceed the budget {LOD_BUDGET[level]}")
    for name, (material, _, v, n, uv, f) in parts.items():
        check(material in MATERIALS, f"{where} {name}: unknown material {material}")
        if material == "paint":
            check_loops(f"{where} {name}", v + parts[name][1], f)
        check_geometry(f"{where} {name}", v, n, uv, f)
    check_size(where, parts, spec, TOLERANCE)
    check_skin(where, {k: (p[2] + p[1], p[3], p[5]) for k, p in parts.items()}, skin, level < 2)
    for corner, (sx, sz, track) in {"FL": (-1, -1, "trackFront"), "FR": (1, -1, "trackFront"), "RL": (-1, 1, "trackRear"), "RR": (1, 1, "trackRear")}.items():
        want = np.array([sx * spec[track] / 2, spec["radius"], sz * spec["wheelbase"] / 2])
        _, pivot, v, *_ = parts[f"wheel_{corner}_tire"]
        check(np.abs(pivot - want).max() < 1e-3, f"{where} wheel {corner}: hub {pivot.round(4)}, spec {want.round(4)}")
        check_wheel(f"{where} wheel {corner}", v, spec)
    for name, sign in (("door_L", -1), ("door_R", 1)):
        _, pivot, v, *_ = parts[name]
        check(pivot[0] * sign > 0.6 and v[:, 2].min() > -0.08, f"{where} {name}: hinge pivot is not at the leading edge")
    print(f"{where}: {len(parts)} parts, {total} triangles, {sum(len(p[2]) for p in parts.values())} vertices")
    return parts


def check_modules(folder, spec, manifest, reference, skin):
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
            check_loops(where, p + pivot, f)
        shell[name] = (material, pivot, p, n, uv, f)
        twin = reference.get(name.replace("wheel_", "wheel_FR_"))
        check(twin is not None, f"{where}: no counterpart in the GLB")
        if twin is not None:
            same = np.abs(np.stack([twin[2].min(0) - p.min(0), twin[2].max(0) - p.max(0)])).max()
            check(same < 2e-4, f"{where}: bounds differ from the GLB by {same * 1000:.2f} mm")
        triangles, vertices = triangles + nt, vertices + nv
    check(used == {f[:-5] for f in os.listdir(folder) if f.endswith(".luau")}, "modules: unused or missing files")
    check(triangles == manifest["runtime"]["stored_triangles"], f"modules: {triangles} triangles differ from the manifest")
    check_size("modules", {k: v for k, v in shell.items() if not k.startswith("wheel")}, spec, TOLERANCE)
    check_skin("modules", {k: (p[2] + p[1], p[3], p[5]) for k, p in shell.items() if not k.startswith("wheel")}, skin, True)
    check_wheel("modules shared wheel", shell["wheel_tire"][2], spec)
    size = sum(os.path.getsize(os.path.join(folder, f)) for f in os.listdir(folder))
    print(f"modules: {len(shell)} parts, {triangles} triangles stored, {vertices} vertices, {size / 1024:.0f} KiB")


def check_collision(manifest):
    for shape in manifest["collision"]["shapes"]:
        v = np.array(shape["vertices"], float)
        check(4 <= len(v) <= 32 and np.linalg.matrix_rank(v - v[0]) == 3, f"collision {shape['name']}: not a solid hull")
        check(v[:, 1].min() >= 0.1 and np.abs(v[:, 0]).max() <= 0.89 and np.abs(v[:, 2]).max() <= 2.26, f"collision {shape['name']}: outside the car")


def main():
    global ROOT
    ap = argparse.ArgumentParser()
    ap.add_argument("vehicle", nargs="?", default="tsurugane_yoiyami_rs")
    ap.add_argument("--root", default=ROOT)
    args = ap.parse_args()
    vehicle, ROOT = args.vehicle, args.root
    spec = read_spec(vehicle)
    manifest = json.load(open(os.path.join(ROOT, "assets/manifests", vehicle + ".json")))
    skin = importlib.import_module(vehicle.split("_")[1] + "_design").SKIN  # styling surface, numpy only
    levels = {}
    for entry in manifest["lods"]:
        levels[entry["level"]] = check_glb(entry["level"], os.path.join(ROOT, entry["file"]), spec, entry, skin)
    check(set(levels) == {0, 1, 2}, "three levels of detail expected")
    check_modules(os.path.join(ROOT, manifest["runtime"]["modules"]), spec, manifest, levels[manifest["runtime"]["lod"]], skin)
    check_collision(manifest)
    for path, digest in manifest["sha256"].items():
        full = os.path.join(ROOT, path)
        check(os.path.exists(full) and hashlib.sha256(open(full, "rb").read()).hexdigest() == digest, f"checksum of {path}")
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(os.path.join(ROOT, "assets")) for f in fs)
    check(size < MAX_BINARIES, f"assets folder holds {size / 1e6:.1f} MB")
    print(f"assets folder: {size / 1e6:.1f} MB")
    print(f"RESULT {checks - len(failures)}/{checks} checks passed")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
