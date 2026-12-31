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
SHALLOW = 0.16  # m above the lower edge of the body; floor and covers lie lower, a gap shows the roof lining or the sky
SPECKS = 8  # rays of about a million from one eye
NEAR = 0.02  # m, what is closer to the eye is cut away
HALF = 0.6  # half the width of a picture from inside; with STEP that makes 400 pixels for 90 degrees
WHEELS = ("wheel_", "caliper_")  # names of parts that may be seen through the wheel openings from any side; engine and chassis metal may not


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
    limits[[n.startswith(WHEELS) for n in names] + [False]] = np.inf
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


def under(design, y):
    """Height of the lower edge of the body at y."""
    if not hasattr(design, "UNDER"):
        return np.full(len(y), float(design.SILL_Z))
    q = np.array(sorted(design.UNDER))
    return np.interp(y, q[:, 0], q[:, 1])


def facing(tri, d):
    return np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]) @ d > 1e-12


def from_below(parts, materials, design, level):
    """The car seen from the road, straight up and leaning 27 degrees to each of the four sides, back faces culled as in the game. Every ray that
    crosses the lower edge of the body inside its outline has to end on a surface not more than SHALLOW above that edge.

    Left out: 20 mm inside the outline (folded edge of the sheet, shut line of the bumper) and the wheel openings, 50 mm around the liners.
    Tolerance: only rays whose eight neighbours fail as well count, so a slit up to 6 mm wide passes, and ENOUGH of them in one direction.
    Returns [(what is seen instead, rays in all five views, low corner, high corner)]; KNOWN_BELOW of a design names accepted places, see summary.
    """
    names = [*parts, "nothing"]
    tri = np.concatenate([v[f] for v, f in parts.values()])
    who = np.concatenate([np.full(len(f), i) for i, (_, f) in enumerate(parts.values())])
    found = {}
    for lean in ((0, 0), (0.5, 0), (-0.5, 0), (0, 0.5), (0, -0.5)):
        d = np.array([*lean, -1.0]) / np.hypot(1, np.hypot(*lean))
        use = facing(tri, d)
        at, depth, hit = picture(tri[use], who[use], d)
        n = np.argwhere(np.ones(hit.shape, bool))
        o = at(n)
        p = o + d * ((o[:, 2] - design.SILL_Z) / -d[2])[:, None]
        for _ in range(2):  # point where the ray crosses the lower edge
            p = o + d * ((o[:, 2] - under(design, p[:, 1])) / -d[2])[:, None]
        side = np.abs(p) * [1, 0, 0] + p * [0, 1, 1]
        ok = design.SKIN.F(side[:, 0], side[:, 1], side[:, 2] + 0.03) < -0.020
        for arch, wy, track, size in ((design.ARCH_FRONT, design.AXLE, design.TRACK_F, design.TIRE_FRONT), (design.ARCH_REAR, -design.AXLE, design.TRACK_R, design.TIRE_REAR)):
            half = arch[1] if arch else size[0] + 0.12
            ok &= (np.abs(p[:, 1] - wy) > half + 0.074) | (side[:, 0] < track / 2 - size[1] / 2 - (0.30 if wy > 0 else 0.10))
        r = depth.ravel()
        deep = np.where(r > -np.inf, o[:, 2] + d[2] * np.where(r > -np.inf, r, 0) - p[:, 2], np.inf)
        bad = core_of((ok & (deep > SHALLOW)).reshape(hit.shape)).ravel()
        for k in np.unique(hit.ravel()[bad]):
            m = bad & (hit.ravel() == k)
            if m.sum() >= ENOUGH:
                found.setdefault(names[k], []).append(p[m])
    return summary(found, getattr(design, "KNOWN_BELOW", ()), level)


def summary(found, known, level):
    """[(name, rays, low corner, high corner)] of {name: [points]}, most rays first. known: (level, low corner, high corner, most rays) of boxes
    on the right half, mirrored to the left; what lies in one of them is accepted as long as it is not more than that."""
    out = []
    for _, low, high, most in (q for q in known if q[0] == level):
        inside = {k: [np.all((np.abs(p) * [1, 0, 0] + p * [0, 1, 1] >= low) & (np.abs(p) * [1, 0, 0] + p * [0, 1, 1] <= high), axis=1) for p in q] for k, q in found.items()}
        rays = int(sum(m.sum() for q in inside.values() for m in q))
        if rays <= most:
            found = {k: [p[~m] for p, m in zip(q, inside[k])] for k, q in found.items()}
        else:
            out.append((f"known place with {rays} rays instead of {most}", rays, list(low), list(high)))
    for name, p in found.items():
        p = np.concatenate(p)
        if len(p):
            out.append((name, len(p), p.min(0).round(2).tolist(), p.max(0).round(2).tolist()))
    return sorted(out, key=lambda q: -q[1])


def clipped(tri, who):
    """Triangles cut to the pyramid x, y within +-z in front of z = NEAR."""
    planes = np.array([(1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1), (0, 0, 1.0)])
    off = np.array([0, 0, 0, 0, -NEAR])
    dist = tri @ planes.T + off
    outside = (dist < 0).all(1).any(1)
    whole = (dist >= 0).all((1, 2))
    out, own = [tri[whole]], [who[whole]]
    for t, w in zip(tri[~outside & ~whole], who[~outside & ~whole]):
        poly = list(t)
        for n, c in zip(planes, off):
            e = [n @ q + c for q in poly]
            poly = [q for i in range(len(poly)) for q in (
                ([poly[i]] if e[i] >= 0 else []) + ([poly[i] + (poly[(i + 1) % len(poly)] - poly[i]) * e[i] / (e[i] - e[(i + 1) % len(poly)])] if e[i] * e[(i + 1) % len(poly)] < 0 else [])
            )]
            if not poly:
                break
        if len(poly) > 2:
            out.append(np.array([(poly[0], poly[i], poly[i + 1]) for i in range(1, len(poly) - 1)]))
            own.append(np.full(len(poly) - 2, w))
    return np.concatenate(out), np.concatenate(own)


def eyes(design):
    """{name: point}. The camera of the game sits in the driver's eye and can look back; the other eye belongs to somebody on the rear seat."""
    out = {"driver": np.array([design.DRIVER["x"], *design.DRIVER["eye"]])}
    bench = design.CABIN.get("bench")
    if bench:
        x, y = design.CABIN["rear_seats"][:2] if "rear_seats" in design.CABIN else (0.32, bench[1] + 0.12)
        out["rear seat"] = np.array([x, y, min(bench[2] + 0.70, design.SKIN.top(x, y)[0, 2] - 0.10)])
    return out


def from_inside(parts, materials, design, eye, level):
    """Six square pictures around an eye in the cabin, back faces culled as in the game. A ray must not leave the car without having met a surface.

    A ray leaves if it ends in nothing or on a wheel, and has not gone through a window (glass above the belt). It is listed under the first
    painted panel that it went through from behind, else under the part, else as "a gap". Not counted: rubber and border of the windows above the
    belt, single sheets that only face outwards; there the pane looks 10 to 24 mm larger than it is.
    Tolerance: one ray every 0.29 degrees or less; only rays whose eight neighbours leave as well count, so a slit seen up to 0.7 degrees wide
    (12 mm at 1 m) passes, and up to SPECKS of them in all six pictures together: corners where three sheets meet.
    Returns [(panel, rays, low corner, high corner of the places where they cross it)]; KNOWN_INSIDE of a design names accepted places.
    """
    names = list(parts)
    tri = np.concatenate([v[f] for v, f in parts.values()]) - eye
    who = np.concatenate([np.full(len(f), i) for i, (_, f) in enumerate(parts.values())])
    kinds = np.array([materials[n] for n in names])
    glass = kinds[who] == "glass"
    window = glass & (tri[:, :, 2].min(1) + eye[2] > min(design.CABIN.get("belt", 0.85), eye[2] - 0.1) - 0.10)
    front = np.einsum("ij,ij->i", np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), tri[:, 0]) < 0
    wheels = np.array([n.startswith(WHEELS) for n in names])
    found = {}
    x, y, z = np.eye(3)
    for right, up, look in ((x, z, y), (-x, z, -y), (-y, z, x), (y, z, -x), (x, -y, z), (x, y, -z)):
        turn = np.stack([right, up, look], 1)

        def view(use):
            """1 / depth and part of every pixel, 0 and -1 where nothing is."""
            t, w = clipped(tri[use] @ turn, who[use])
            t = np.concatenate([t[:, :, :2] / t[:, :, 2:] * HALF, 1 / t[:, :, 2:]], 2)
            corners = np.array([(-HALF, -HALF, 0), (HALF, -HALF, 0), (HALF, HALF, 0), (-HALF, HALF, 0.0)])  # so that all pictures cover the same pixels
            at, depth, hit = picture(np.concatenate([t, corners[[[0, 1, 2], [0, 2, 3]]]]), np.concatenate([w, [-1, -1]]), z)
            size = int(round(2 * HALF / STEP)) + 1
            return at, depth[:size, :size], hit[:size, :size]

        at, _, first = view(front & ~glass)
        _, pane, _ = view(window)
        leaves = core_of(((first < 0) | wheels[first]) & (pane <= 0))
        if not leaves.any():
            continue
        _, skin, sheet = view(~front & ~glass)
        _, paint, panel = view(~front & (kinds[who] == "paint"))
        n = np.argwhere(leaves)
        q = at(n) / HALF
        q[:, 2] = 1
        k = np.where(panel >= 0, panel, sheet)[tuple(n.T)]
        far = np.where(panel >= 0, paint, np.where(sheet >= 0, skin, 0.5))[tuple(n.T)]
        p = (q / far[:, None]) @ turn.T + eye
        keep = (panel[tuple(n.T)] >= 0) | (p[:, 2] < design.CABIN.get("belt", 0.85))
        k, p = k[keep], p[keep]
        for i in np.unique(k):
            found.setdefault(names[i] if i >= 0 else "a gap", []).append(p[k == i])
    left = summary(found, getattr(design, "KNOWN_INSIDE", ()), level)
    return left if sum(q[1] for q in left) > SPECKS else []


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
        n = arch[3] if arch else 2.0  # the corners of a squarer opening belong to it as well
        out |= (np.abs(y - wy) / (a + 0.03)) ** n + (np.maximum(z - za, 0) / (b + 0.03)) ** n < 1
    return out
