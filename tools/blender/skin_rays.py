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
WELL = 0.30  # m, side of one square of the foot wells; 400 rays across it, 0.75 mm apart
WELL_SPECKS = 40  # of these fine rays, about 0.2 square centimetres in all
ROAD, OTHER = 40, 110  # rays of one picture from outside that may show the road (3.6 square centimetres), or another part, instead of a sheet
OVER = 0.035  # m, thickness of a wall made of two sheets: behind a sheet turned away its other face has to follow within that
DARK = ("black_trim", "interior_dark", "metal_dark", "seat_fabric", "rubber")  # look the same inside the car, where no light falls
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
        for name, depth in getattr(design, "DEPTHS", {}).items():
            here = inside(recesses(design, name), on) & np.isin(kinds[part], ("black_trim", "metal_dark"))
            limit[here] = np.maximum(limit[here], depth)
        if hasattr(design, "OPEN"):  # through the opening one sees the parts named for it, and nothing else
            shown = np.array([k.startswith(design.OPEN["parts"]) for k in names] + [False])[part]
            shown &= in_opening(design, on) & (design.OPEN["hull"].F(*on.T) < -0.01)
            limit[shown] = np.maximum(limit[shown], design.OPEN["depth"])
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


def in_opening(design, p):
    """Points in the opening of an open car. OPEN: hull (skin of the closed body), rim (outline seen from above, right half), z (lowest and
    highest point of what stands in it), parts (names that may be seen in it), depth (m below the drawn skin)."""
    o = design.OPEN
    q, ok = np.array(o["rim"]), (p[:, 2] > o["z"][0]) & (p[:, 2] < o["z"][1])
    x, y, odd = np.maximum(np.abs(p[:, 0]), 1e-4), p[:, 1], np.zeros(len(p), bool)
    for (x0, y0), (x1, y1) in zip(q, np.roll(q, -1, 0)):
        cross = (y0 > y) != (y1 > y)
        if cross.any():
            odd ^= cross & (x < x0 + (y - y0) * (x1 - x0) / (y1 - y0 if y1 != y0 else 1))
    return ok & odd


def through_hull(design, eye, rays, reach=3.0, deep=0.03, steps=80):
    """Rays from an eye above an open car that go through its body: at some point deeper than `deep` below the closed skin."""
    out = np.zeros(len(rays), bool)
    if design.OPEN["hull"].F(np.abs(eye[:1]), eye[1:2], eye[2:3])[0] < 0:
        raise ValueError("the eye lies below the closed skin of this car")
    for t in np.linspace(0, reach, steps)[1:]:
        q = eye + rays * t
        out[~out] = design.OPEN["hull"].F(np.abs(q[~out, 0]), q[~out, 1], q[~out, 2]) < -deep
    return out


def turned(parts, materials, design):
    """Places where the first sheet a ray meets is turned away: the game leaves it out and shows what lies behind. Only for open cars, whose cabin,
    wheels and wings are seen from everywhere: twenty directions from above and the side, five from below, one eye in the cockpit. Glass is left out.
    Tolerance: twice ENOUGH rays in all views together, 1.5 square centimetres.
    Returns [(part, rays, low corner, high corner)]."""
    names = [n for n in parts if materials[n] != "glass"]
    tri = np.concatenate([parts[n][0][parts[n][1]] for n in names])
    who = np.concatenate([np.full(len(parts[n][1]), i) for i, n in enumerate(names)])
    found = {}

    def add(bad, hit, where):
        for k in np.unique(hit[bad]):
            m = bad & (hit == k)
            if m.sum() >= ENOUGH:
                found.setdefault(names[k], []).append(where(np.argwhere(m), m))

    lean = [np.array([a, b, -1.0]) / np.hypot(1, np.hypot(a, b)) for a, b in ((0, 0), (0.5, 0), (-0.5, 0), (0, 0.5), (0, -0.5))]
    for d in [*lean, *directions(), *(directions() * [-1, 1, 1])]:
        use = facing(tri, d)
        frame = np.concatenate([tri.min((0, 1))[None], tri.max((0, 1))[None]])
        box = np.array([[frame[i, 0], frame[j, 1], frame[k, 2]] for i in (0, 1) for j in (0, 1) for k in (0, 1)])[[[0, 0, 0], [1, 1, 1], [2, 2, 2], [3, 3, 3], [4, 4, 4], [5, 5, 5], [6, 6, 6], [7, 7, 7]]]
        views = [picture(np.concatenate([tri[m], box]), np.concatenate([who[m], np.full(8, -1)]), d) for m in (use, ~use)]
        (at, front, _), (_, back, hit) = views
        add(core_of(back > front + OVER), hit, lambda n, m: at(n) + d * back[m][:, None])
    eye = next(iter(eyes(design).values()))
    local = tri - eye
    front = seen_from(local)
    for right, up, look in SIDES:
        turn = np.stack([right, up, look], 1)
        at, near, _ = window_view(local[front], who[front], turn)
        _, back, hit = window_view(local[~front], who[~front], turn)
        far = lambda q: 1 / np.maximum(q, 1e-9)
        add(core_of((back > 0) & (far(back) < far(near) - OVER)), hit, lambda n, m: (np.c_[at(n)[:, :2] / HALF, np.ones(len(n))] / back[m][:, None]) @ turn.T + eye)
    left = summary(found, getattr(design, "KNOWN_TURNED", ()), None)
    return left if sum(q[1] for q in left) > 2 * ENOUGH else []


def cameras(design):
    """Eyes of players around the car: behind another car (1.1 m), standing (1.6 m) and the camera that follows a car (2.2 m), front, corners, sides, tail."""
    far, out = design.LENGTH / 2, []
    for x, y in ((0.0, far + 2.7), (3.2, far + 2.3), (3.9, 0.9), (3.9, -0.9), (3.2, -far - 2.3), (0.0, -far - 2.7)):
        for z in (1.1, 1.6, 2.2):
            out += [(s * x, y, z) for s in ((1, -1) if x else (1,))]
    return np.array(out)


def from_outside(parts, materials, design, everything=False):
    """The car as players see it, back faces culled as in the game. If the first sheet on a ray is turned away and none that faces the eye follows
    within OVER, the game leaves a sheet out and shows what lies further behind: "the road", or another part of the car. A dark part instead of
    another dark one (DARK) cannot be told apart and does not count.

    Glass is left out, so this looks through the windows as well. Black trim turned away right behind a pane is no fault: that is the side of the
    rubber and of the printed border meant for the cabin. One ray every STEP at the middle of the car; only rays whose eight neighbours
    fail as well count. Tolerance: ROAD or OTHER of them on one part in one picture; everything=True returns what lies below it as well.
    Returns [(sheet left out, seen instead, rays in all pictures, the most in one, that camera, low corner, high corner)], most rays first.
    """
    names = [n for n in parts if materials[n] != "glass"]
    tri = np.concatenate([parts[n][0][parts[n][1]] for n in names])
    who = np.concatenate([np.full(len(parts[n][1]), i) for i, n in enumerate(names)])
    black, dark = (np.array([materials[n] in q for n in names]) for q in (("black_trim",), DARK))
    panes = np.concatenate([parts[n][0][parts[n][1]] for n in parts if materials[n] == "glass"])
    middle = np.array([0.0, 0.0, design.HEIGHT / 2])
    found = {}
    for eye in cameras(design):
        look = middle - eye
        reach = np.linalg.norm(look)
        look /= reach
        right = np.cross(look, Z)
        right /= np.linalg.norm(right)
        turn = np.stack([right, np.cross(right, look), look], 1)
        local = tri - eye
        flat = lambda t: np.concatenate([t[:, :, :2] / t[:, :, 2:] * reach, 1 / t[:, :, 2:]], 2)  # the whole car lies in front of the eye
        t = flat(local @ turn)
        p = flat((panes - eye) @ turn)
        both = np.concatenate([t, p])[:, :, :2]
        low, high = np.append(both.min((0, 1)), 0), np.append(both.max((0, 1)), 0)
        frame = np.array([[low] * 3, [high] * 3])  # both pictures cover the same pixels
        front = seen_from(local)
        (at, near, seen), (_, back, sheet) = (picture(np.concatenate([t[m], frame]), np.concatenate([who[m], [-1, -1]]), Z) for m in (front, ~front))
        away = lambda q: 1 / np.maximum(q, 1e-9)
        _, pane, _ = picture(np.concatenate([p[seen_from(panes - eye)], frame]), np.full(len(p) + 2, -1), Z)
        rubber = black[sheet] & (pane > 0) & (np.abs(away(back) - away(pane)) < OVER)
        bad = core_of((back > 0) & (away(back) < away(near) - OVER) & ~rubber)
        n = np.argwhere(bad)
        p = (np.c_[at(n)[:, :2] / reach, np.ones(len(n))] / back[bad][:, None]) @ turn.T + eye
        a, b = sheet[bad], seen[bad]
        for i in np.unique(a):
            for j in np.unique(b[a == i]):
                m = (a == i) & (b == j)
                if m.sum() >= ENOUGH and not (j >= 0 and dark[i] and dark[j]):
                    found.setdefault((names[i], names[j] if j >= 0 else "the road"), []).append((int(m.sum()), eye, p[m]))
    out = []
    for (name, behind), views in found.items():
        most = max(views, key=lambda q: q[0])
        if not everything and most[0] <= (ROAD if behind == "the road" else OTHER):
            continue
        out.append((name, behind, sum(q[0] for q in views), most[0], most[1].round(1).tolist(), most[2].min(0).round(2).tolist(), most[2].max(0).round(2).tolist()))
    return sorted(out, key=lambda q: -q[2])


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
    """{name: point}. The driver, the cockpit camera of the game, which can look back, and somebody on the rear seat."""
    out = {"driver": np.array([design.DRIVER["x"], *design.DRIVER["eye"]])}
    if not hasattr(design, "OPEN"):
        out["cockpit camera"] = np.array([design.WIDTH * 0.20, -design.LENGTH * 0.03, design.HEIGHT * 0.84])  # as in src/client/CameraRig.luau
    bench = design.CABIN.get("bench")
    if bench:
        x, y = design.CABIN["rear_seats"][:2] if "rear_seats" in design.CABIN else (0.32, bench[1] + 0.12)
        out["rear seat"] = np.array([x, y, min(bench[2] + 0.70, design.SKIN.top(x, y)[0, 2] - 0.10)])
    return out


X, Y, Z = np.eye(3)
SIDES = ((X, Z, Y), (-X, Z, -Y), (-Y, Z, X), (Y, Z, -X), (X, -Y, Z), (X, Y, -Z))  # right, up and direction of six pictures around an eye


def seen_from(tri):
    """Triangles, relative to the eye, that show it their face."""
    return np.einsum("ij,ij->i", np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), tri[:, 0]) < 0


def window_view(tri, who, turn, zoom=1.0):
    """(function pixels -> points of the picture, 1 / depth, part) of every pixel, 0 and -1 where nothing is. turn: right, up and direction in columns.
    The picture is 90 degrees wide, or as much smaller as `zoom` says."""
    t, w = clipped(tri @ turn * [zoom, zoom, 1], who)
    t = np.concatenate([t[:, :, :2] / t[:, :, 2:] * HALF, 1 / t[:, :, 2:]], 2)
    corners = np.array([(-HALF, -HALF, 0), (HALF, -HALF, 0), (HALF, HALF, 0), (-HALF, HALF, 0.0)])  # so that all pictures cover the same pixels
    at, depth, hit = picture(np.concatenate([t, corners[[[0, 1, 2], [0, 2, 3]]]]), np.concatenate([w, [-1, -1]]), Z)
    size = int(round(2 * HALF / STEP)) + 1
    return at, depth[:size, :size], hit[:size, :size]


def from_inside(parts, materials, design, eye, level):
    """Six square pictures around an eye in the cabin, back faces culled as in the game. A ray must not leave the car without having met a surface.

    A ray leaves if it ends in nothing or on a wheel, and has not gone through a window (glass above the belt). It is listed under the first
    painted panel that it went through from behind, else under the part, else as "a gap". It leaves as well, window or not, if black trim is the first
    sheet it goes through from behind: rubber and printed border of the windows need a side towards the cabin, else the pane looks larger than it is.
    Tolerance: one ray every 0.29 degrees or less; only rays whose eight neighbours leave as well count, so a slit seen up to 0.7 degrees wide
    (12 mm at 1 m) passes, and up to SPECKS of them in all six pictures together: corners where three sheets meet.
    Returns [(panel, rays, low corner, high corner of the places where they cross it)]; KNOWN_INSIDE of a design names accepted places.
    """
    names, tri, who, kinds, window, front, wheels, glass = cabin_view(parts, materials, design, eye)
    belt, open_hull = design.CABIN.get("belt", 0.85), hasattr(design, "OPEN")
    found = {}
    for right, up, look in SIDES:
        turn = np.stack([right, up, look], 1)
        view = lambda use: window_view(tri[use], who[use], turn)
        at, _, first = view(front & ~glass)
        _, pane, _ = view(window)
        _, skin, sheet = view(~front & ~glass)
        out = (first < 0) | wheels[first]
        rubber = core_of(out & (sheet >= 0) & (kinds[sheet] == "black_trim")) & (not open_hull)
        leaves = core_of(out & (open_hull | (pane <= 0))) | rubber
        if not leaves.any():
            continue
        if open_hull:  # over the rim one sees the road, the wheels and the sky; what goes through the body is a hole
            n = np.argwhere(leaves)
            leaves[tuple(n.T)] = through_hull(design, eye, np.c_[at(n)[:, :2] / HALF, np.ones(len(n))] @ turn.T)
            if not leaves.any():
                continue
        _, paint, panel = view(~front & (kinds[who] == "paint"))
        panel = np.where(rubber, -1, panel)
        n = np.argwhere(leaves)
        q = at(n) / HALF
        q[:, 2] = 1
        k = np.where(panel >= 0, panel, sheet)[tuple(n.T)]
        far = np.where(panel >= 0, paint, np.where(sheet >= 0, skin, 0.5))[tuple(n.T)]
        p = (q / far[:, None]) @ turn.T + eye
        keep = (panel[tuple(n.T)] >= 0) | rubber[tuple(n.T)] | (p[:, 2] < belt) | open_hull
        k, p = k[keep], p[keep]
        for i in np.unique(k):
            found.setdefault(names[i] if i >= 0 else "a gap", []).append(p[k == i])
    left = summary(found, getattr(design, "KNOWN_INSIDE", ()), level)
    return left if sum(q[1] for q in left) > SPECKS else []


def cabin_view(parts, materials, design, eye):
    names = list(parts)
    tri = np.concatenate([v[f] for v, f in parts.values()]) - eye
    who = np.concatenate([np.full(len(f), i) for i, (_, f) in enumerate(parts.values())])
    kinds = np.array([materials[n] for n in names])
    glass = kinds[who] == "glass"
    window = glass & (tri[:, :, 2].min(1) + eye[2] > min(design.CABIN.get("belt", 0.85), eye[2] - 0.1) - 0.10)
    return names, tri, who, kinds, window, seen_from(tri), np.array([n.startswith(WHEELS) for n in names]), glass


def foot_wells(parts, materials, design, level):
    """The foot wells of both front seats from the driver's eye, eight times finer than from_inside: a slit 3 mm wide at the pedals counts. Ten
    pictures of 0.3 m by 0.3 m around the plane of the pedals, from door to door and from the floor up. Rays leave as in from_inside.
    Returns [(sheet that they go through from behind, rays, low corner, high corner of the places)]; KNOWN_WELLS of a design names accepted places."""
    eye = np.array([design.DRIVER["x"], *design.DRIVER["eye"]])
    names, tri, who, _, window, front, wheels, glass = cabin_view(parts, materials, design, eye)
    y, z = design.DRIVER["pedal"]
    found = {}
    for x in np.arange(-2, 3) * WELL:
        for up in (z - 0.10 + WELL / 2, z - 0.10 + 1.5 * WELL):
            look = np.array([x, y + 0.05, up]) - eye
            far = np.linalg.norm(look)
            look /= far
            right = np.cross(look, Z)
            right /= np.linalg.norm(right)
            turn = np.stack([right, np.cross(right, look), look], 1)
            zoom = far / (WELL / 2)
            # what lies outside the pyramid, by its corners
            t = tri @ turn * [zoom, zoom, 1]
            near = ~np.any([(t @ e < 0).all(1) for e in ((1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1), (0, 0, 1))], axis=0)
            view = lambda use: window_view(tri[near & use], who[near & use], turn, zoom)
            at, _, first = view(front & ~glass)
            _, pane, _ = view(window)
            leaves = core_of(((first < 0) | wheels[first]) & (pane <= 0))
            if hasattr(design, "OPEN") and leaves.any():
                n = np.argwhere(leaves)
                leaves[tuple(n.T)] = through_hull(design, eye, np.c_[at(n)[:, :2] / HALF / zoom, np.ones(len(n))] @ turn.T)
            if not leaves.any():
                continue
            _, skin, sheet = view(~front & ~glass)
            n = np.argwhere(leaves)
            q = np.c_[at(n)[:, :2] / HALF / zoom, np.ones(len(n))]
            k = sheet[tuple(n.T)]
            p = (q / np.where(k >= 0, skin[tuple(n.T)], 1 / far)[:, None]) @ turn.T + eye
            for i in np.unique(k):
                found.setdefault(names[i] if i >= 0 else "a gap", []).append(p[k == i])
    left = summary(found, getattr(design, "KNOWN_WELLS", ()), level)
    return left if sum(q[1] for q in left) > WELL_SPECKS else []


def core_of(m):
    """Pixels whose eight neighbours are set as well."""
    return np.logical_and.reduce([np.roll(m, (a, b), (0, 1)) for a in (-1, 0, 1) for b in (-1, 0, 1)])


def ring(m):
    """Pixels that are set or have such a neighbour."""
    return np.logical_or.reduce([np.roll(m, (a, b), (0, 1)) for a in (-1, 0, 1) for b in (-1, 0, 1)])


def recesses(design, only=None):
    """Boxes around the outlines of the design that are openings: lamps, black trim, the strip below the windscreen. only: name of one of them."""
    out = []
    lines = [(f[2], f[3]) for f in getattr(design, "FEATURES", ()) if (f[1] == "black_trim" or f[1].startswith("light")) and only in (None, f[0])]
    if hasattr(design, "COWL") and only is None:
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
