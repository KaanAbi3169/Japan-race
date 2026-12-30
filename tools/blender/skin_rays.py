"""Looks at the finished car from outside and finds holes: places where the first thing a ray meets is the cabin.

All triangles are drawn with a depth buffer from ten directions; every pixel is a ray. Where the first hit lies too far below the skin, measured
along the normal of the skin, there is a hole. Each part of the skin is judged from the directions within 40 degrees of its normal. numpy only.
"""

import numpy as np

STEP = 0.003  # m between two rays
INSIDE = ("interior_dark", "interior_accent", "seat_fabric")
LINING = 0.012  # m below the skin; glass lies 5 to 8 mm deep, the lining of the cabin 24 mm
SHEET = {0: 0.008, 1: 0.010, 2: 0.070}  # m, paint and black trim; deeper is the folded edge of a panel seen through a hole. LOD2 is that coarse
DEEP = 0.060  # m, lamps and everything else
OPENING = 0.035  # m, black trim inside an opening of the design; without outlines a design says BLACK_DEPTH
ENOUGH = 8  # rays whose eight neighbours are deep as well, so a shut line up to 6 mm wide does not count
WHEELS = ("rubber", "rim", "brake_disc", "caliper", "metal_dark")


def directions():
    """Directions out of the right half of the car, so that one of them is within 40 degrees of every normal of the skin."""
    out = []
    for up, around in ((0.0, 5), (45.0, 4)):
        for a in np.radians(np.linspace(-90, 90, around)):
            e = np.radians(up)
            out.append((np.cos(a) * np.cos(e), np.sin(a) * np.cos(e), np.sin(e)))
    return np.array([*out, (0.0, 0.0, 1.0)])


def picture(tri, who, d):
    """Depth buffer seen against direction d: (function pixels -> points, distance along d or -inf, part index)"""
    a = np.array([-d[1], d[0], 0.0]) if abs(d[2]) < 0.99 else np.array([1.0, 0, 0])
    a /= np.linalg.norm(a)
    b = np.cross(d, a)
    q = np.stack([tri @ a, tri @ b], 2)
    r = tri @ d
    lo = q.reshape(-1, 2).min(0) - STEP
    size = np.ceil((q.reshape(-1, 2).max(0) - lo) / STEP).astype(int) + 2
    g = (q - lo) / STEP
    depth, hit = np.full(size, -np.inf), np.full(size, -1)
    first, last = np.ceil(g.min(1) - 1e-9).astype(int), np.floor(g.max(1) + 1e-9).astype(int)
    e, k = g[:, 1] - g[:, 0], g[:, 2] - g[:, 0]
    det = e[:, 0] * k[:, 1] - e[:, 1] * k[:, 0]
    use = np.nonzero((last >= first).all(1) & (np.abs(det) > 1e-9))[0]
    for i in use:
        s = np.s_[first[i, 0] : last[i, 0] + 1, first[i, 1] : last[i, 1] + 1]
        x = np.arange(first[i, 0], last[i, 0] + 1)[:, None] - g[i, 0, 0]
        y = np.arange(first[i, 1], last[i, 1] + 1)[None] - g[i, 0, 1]
        u = (x * k[i, 1] - y * k[i, 0]) / det[i]
        w = (y * e[i, 0] - x * e[i, 1]) / det[i]
        z = r[i, 0] + u * (r[i, 1] - r[i, 0]) + w * (r[i, 2] - r[i, 0])
        m = (u >= -1e-6) & (w >= -1e-6) & (u + w <= 1 + 1e-6) & (z > depth[s])
        depth[s][m] = z[m]
        hit[s][m] = who[i]
    return (lambda n: (lo[0] + n[:, :1] * STEP) * a + (lo[1] + n[:, 1:] * STEP) * b), depth, hit


def holes(parts, materials, design, side, level):
    """[(part behind the hole, number of rays, middle, greatest depth in m)]. parts: name -> (vertices x right, y forward, z up, triangles)"""
    skin, names = design.SKIN, list(parts)
    tri = np.concatenate([v[f] * [side, 1, 1] for v, f in parts.values()])
    who = np.concatenate([np.full(len(f), i) for i, (_, f) in enumerate(parts.values())])
    near = tri[:, :, 0].max(1) > -0.02  # the other half has its own turn
    tri, who = tri[near], who[near]
    boxes = recesses(design)
    kinds = np.array([materials[n] for n in names] + ["none"])
    limits = np.full(len(kinds), DEEP)
    limits[np.isin(kinds, INSIDE)] = LINING
    limits[np.isin(kinds, ("paint", "black_trim"))] = SHEET[level]
    limits[np.isin(kinds, WHEELS)] = np.inf
    limits[-1] = 0
    found = {}
    for d in directions():
        at, depth, hit = picture(tri, who, d)
        n = np.argwhere(hit >= 0)
        p = at(n) + d * depth[hit >= 0][:, None]
        ok = (p[:, 0] > 0.004) & (p[:, 2] > design.SILL_Z)
        n, p = n[ok], p[ok]
        maybe = np.zeros(hit.shape, bool)
        maybe[tuple(n[-skin.F(*p.T) > np.minimum(limits[hit[tuple(n.T)]], 0.5) * 0.7].T)] = True
        maybe = ring(core_of(maybe))
        keep = maybe[tuple(n.T)]
        n, p = n[keep], p[keep]
        # a ray that meets nothing at all: every fourth one
        some = hit >= 0
        between = [np.logical_or.accumulate(some, k) & np.flip(np.logical_or.accumulate(np.flip(some, k), k), k) for k in (0, 1)]
        e = np.argwhere(core_of(~some) & between[0] & between[1])
        e = e[(e % 3 == 0).all(1)]
        n, p = np.concatenate([n, e]), np.concatenate([p, at(e) - d * 2.6])
        far = np.abs(skin.F(*p.T)) > 0.15
        on = np.full((len(n), 3), np.nan)
        for m, origin, reach, steps in ((~far, p, 0.6, 24), (far, at(n), 2.9, 110)):
            if m.any():
                on[m] = skin.cast(origin[m], np.broadcast_to(d, (int(m.sum()), 3)), reach, 0.0 if reach < 1 else -2.6, steps)
        ok = ~np.isnan(on[:, 0]) & (on[:, 0] > 0.01)
        n, p, on = n[ok], p[ok], on[ok]
        cos = skin.normal(on) @ d
        part = hit[tuple(n.T)]
        below = np.sum((on - p) * d, 1) * cos
        limit = limits[part]
        black, sheet = kinds[part] == "black_trim", np.isin(kinds[part], ("paint", "black_trim"))
        limit[sheet & inside(boxes, on)] = max(OPENING, SHEET[level])
        limit[black] = np.maximum(limit[black], getattr(design, "BLACK_DEPTH", 0))
        bad = (below > limit) & (cos > 0.76) & ~free(design, on)
        for a, b in getattr(design, "KNOWN_GAPS", ()):
            bad &= ~np.all((on >= a) & (on <= b), axis=1)
        none = bad & (part < 0)
        if none.sum() >= 2:
            found.setdefault("nothing", []).append((on[none], below[none]))
        deep = np.zeros(hit.shape, bool)
        deep[tuple(n[bad].T)] = True
        core = core_of(deep)[tuple(n.T)] & bad
        for k in np.unique(part[core]):
            m = core & (part == k)
            found.setdefault(names[k], []).append((on[m], below[m]))
    out = []
    for name, seen in found.items():
        on, below = max(seen, key=lambda q: len(q[0]))
        if len(on) >= ENOUGH or name == "nothing":
            out.append((name, len(on), on.mean(0).round(2).tolist(), float(below.max())))
    return out


def core_of(m):
    """Pixels whose eight neighbours are set as well."""
    return np.logical_and.reduce([np.roll(m, (a, b), (0, 1)) for a in (-1, 0, 1) for b in (-1, 0, 1)])


def ring(m):
    """Pixels that are set or have such a neighbour."""
    return np.logical_or.reduce([np.roll(m, (a, b), (0, 1)) for a in (-1, 0, 1) for b in (-1, 0, 1)])


def recesses(design):
    """Boxes around the outlines of the design that are openings: lamps, black trim, the strip below the windscreen."""
    out = []
    lines = [(f[2], f[3]) for f in getattr(design, "FEATURES", ()) if f[1] == "black_trim" or f[1].startswith("light")]
    if hasattr(design, "COWL"):
        lines.append(("top", design.COWL))
    for view, points in lines:
        q = np.array([c[:2] for c in points], float)
        on = getattr(design.SKIN, view)(q[:, 0], q[:, 1])
        on = on[~np.isnan(on[:, 0])]
        if len(on):
            out.append((on.min(0) - 0.02, on.max(0) + 0.02))
    return out


def inside(boxes, p):
    return np.any([np.zeros(len(p), bool), *(np.all((p >= a) & (p <= b), axis=1) for a, b in boxes)], axis=0)


def free(design, p):
    """Below the car and in the wheel openings one may look deep into it."""
    x, y, z = np.abs(p[:, 0]), p[:, 1], p[:, 2]
    low = np.full(len(p), design.SILL_Z)
    if hasattr(design, "UNDER"):
        q = np.array(sorted(design.UNDER))
        low = np.maximum(low, np.interp(y, q[:, 0], q[:, 1]))
    out = z < low + 0.03
    for arch, wy, size in ((design.ARCH_FRONT, design.AXLE, design.TIRE_FRONT), (design.ARCH_REAR, -design.AXLE, design.TIRE_REAR)):
        za, a, b = arch[:3] if arch else (size[0], size[0] + 0.12, size[0] + 0.12)
        out |= ((y - wy) / (a + 0.03)) ** 2 + (np.maximum(z - za, 0) / (b + 0.03)) ** 2 < 1
    return out
