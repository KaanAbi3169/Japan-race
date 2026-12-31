"""What the driver needs from the moving cockpit, checked on the finished triangles: needles and scales in sight past the wheel, needles on the
marks of their dials, pedals that go forward and never touch floor or bulkhead, a wheel that turns freely. numpy only.

Frame of the contract: x right, y up, z back. parts: {name: (v, n, f)} in car coordinates, pivots: {name: pivot}, rows: the cockpit table.
"""

import numpy as np

PEDALS = ("throttle", "brake", "clutch")
DIALS = ("rpm", "speed", "boost", "coolant")
CLEAR = 0.005  # m between a pedal pad and floor or bulkhead
COLUMN = 0.06  # m from the steering axis: the column goes into its cover


def turn(v, pivot, axis, angle):
    a = np.asarray(axis, float) / np.linalg.norm(axis)
    k = np.array([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])
    r = np.eye(3) + np.sin(angle) * k + (1 - np.cos(angle)) * k @ k
    return (v - pivot) @ r.T + pivot


def crosses(p, q, tri):
    """For pairs of segments p-q and triangles: does the segment go through the triangle, and where."""
    d = q - p
    e1, e2 = tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]
    h = np.cross(d, e2)
    det = (e1 * h).sum(1)
    ok = np.abs(det) > 1e-12
    inv = np.where(ok, 1 / np.where(ok, det, 1), 0)
    s = p - tri[:, 0]
    u = (s * h).sum(1) * inv
    g = np.cross(s, e1)
    v = (d * g).sum(1) * inv
    t = (e2 * g).sum(1) * inv
    return ok & (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6) & (t > 1e-4) & (t < 1 - 1e-4), p + d * t[:, None]


def blocked(origin, points, tri, margin=0.004):
    """Which points are not seen from origin."""
    lo, hi = np.minimum(points.min(0), origin), np.maximum(points.max(0), origin)
    tri = tri[((tri.max(1) >= lo) & (tri.min(1) <= hi)).all(1)]
    out = np.zeros(len(points), bool)
    for i, p in enumerate(points):
        d = p - origin
        end = p - d / np.linalg.norm(d) * margin
        out[i] = crosses(np.broadcast_to(origin, (len(tri), 3)), np.broadcast_to(end, (len(tri), 3)), tri)[0].any()
    return out


def distance(points, tri):
    """Shortest distance of each point to any of the triangles."""
    best = np.full(len(points), np.inf)
    if not len(tri):
        return best
    a, b, c = tri[:, 0], tri[:, 1], tri[:, 2]
    n = np.cross(b - a, c - a)
    size = np.linalg.norm(n, axis=1)
    n = n / np.maximum(size, 1e-12)[:, None]
    for i, p in enumerate(points):
        h = ((p - a) * n).sum(1)
        q = p - n * h[:, None]
        inside = size > 1e-12
        for u, v in ((a, b), (b, c), (c, a)):
            inside &= (np.cross(v - u, q - u) * n).sum(1) >= 0
        d = np.where(inside, np.abs(h), np.inf)
        for u, v in ((a, b), (b, c), (c, a)):
            e = v - u
            t = np.clip(((p - u) * e).sum(1) / np.maximum((e * e).sum(1), 1e-12), 0, 1)
            d = np.minimum(d, np.linalg.norm(p - u - e * t[:, None], axis=1))
        best[i] = d.min()
    return best


def samples(tri, n=4):
    w = np.array([(i, j, n - i - j) for i in range(n + 1) for j in range(n + 1 - i)], float) / n
    return np.unique((w @ tri).reshape(-1, 3).round(5), axis=0)


def pieces(tri):
    """The separate shapes of a triangle soup."""
    _, ids = np.unique(tri.reshape(-1, 3).round(4), axis=0, return_inverse=True)
    ids = ids.reshape(-1, 3)
    root = list(range(ids.max() + 1))

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i

    for a, b, c in ids:
        root[find(b)] = find(a)
        root[find(c)] = find(a)
    who = np.array([find(a) for a in ids[:, 0]])
    return [np.unique(tri[who == w].reshape(-1, 3).round(5), axis=0) for w in np.unique(who)]


def dial(marks, pivot, axis, length):
    """(centre, angles of the marks in degrees) of the dial around a needle. Every mark points at the centre, whatever the pivot says."""
    right = np.array([1.0, 0, 0])
    up = np.cross(axis, right)
    found = []
    for v in marks:
        d = v.mean(0) - pivot
        q = np.stack([(v - v.mean(0)) @ right, (v - v.mean(0)) @ up], 1)
        if abs(d @ axis) < 0.012 and np.hypot(d @ right, d @ up) < 1.6 * length and len(q) >= 3:
            w, e = np.linalg.eigh(q.T @ q)
            if w[1] > 3 * w[0]:
                found.append((np.array([d @ right, d @ up]), e[:, 1]))
    if len(found) < 5:
        return None, []
    at = np.array([f[0] for f in found])
    normal = np.array([(-f[1][1], f[1][0]) for f in found])  # the centre lies on each mark's line
    off = (at * normal).sum(1)
    centre = np.zeros(2)
    weight = np.ones(len(found))
    for _ in range(25):
        centre = np.linalg.lstsq(normal * weight[:, None], off * weight, rcond=None)[0]
        weight = 1 / np.maximum(np.abs(normal @ centre - off), 0.0005)
    own = (np.abs(normal @ centre - off) < 0.003) & (np.linalg.norm(at - centre, axis=1) < 1.4 * length)
    angles = np.degrees(np.arctan2(*(at[own] - centre).T[::-1]))
    return pivot + right * centre[0] + up * centre[1], angles


def check(where, parts, materials, pivots, rows, eye, report):
    """report(ok, message)."""
    moving = {r["part"] for r in rows}
    static = np.concatenate([v[f] for k, (v, n, f) in parts.items() if k not in moving and materials[k] != "glass" and not k.startswith("wheel")])
    soup = {k: parts[k][0][parts[k][2]] for k in moving if k in parts}
    steer = [r for r in rows if r["source"] == "steer" and r["part"] in soup]
    if not steer:
        return
    wheel = np.concatenate([soup[r["part"]] for r in steer])
    hub, column = np.asarray(pivots[steer[0]["part"]], float), np.asarray(steer[0]["axis"], float)
    column = column / np.linalg.norm(column)
    eye = np.asarray(eye, float)
    occluders = np.concatenate([static, wheel])

    for r in rows:
        if r["source"] not in DIALS or r["part"] not in soup:
            continue
        name = f"{where} {r['part']}"
        pivot, axis = np.asarray(pivots[r["part"]], float), np.asarray(r["axis"], float)
        axis = axis / np.linalg.norm(axis)
        v = soup[r["part"]].reshape(-1, 3) - pivot
        length = np.linalg.norm(v, axis=1).max()
        tip = v[np.linalg.norm(v, axis=1) > 0.95 * length].mean(0)
        tip = tip - axis * (tip @ axis)
        tip /= np.linalg.norm(tip)
        at = [turn(tip, 0, axis, r["rest"] + (r["stop"] - r["rest"]) * s) for s in np.linspace(0, 1, 37)]
        needle = np.array([pivot + d * length * f + axis * 0.0014 for d in at for f in (0.55, 0.75, 0.97)])
        scale = np.array([pivot + d * length * f - axis * 0.002 for d in at for f in (1.05, 1.16)])
        hidden = blocked(eye, needle, occluders, 0.0008).sum()
        report(not hidden, f"{name}: {hidden} of {len(needle)} places of the outer half of the needle are hidden from the eye")
        hidden = blocked(eye, scale, occluders, 0.0008).sum()
        report(not hidden, f"{name}: {hidden} of {len(scale)} places of the scale are hidden from the eye")
        near = static[(np.abs(static - pivot).max(2) < 2 * length).all(1)]
        centre, angles = dial(pieces(near) if len(near) else [], pivot, axis, length)
        report(centre is not None, f"{name}: no scale around the needle")
        if centre is None:
            continue
        away = np.linalg.norm(centre - pivot - axis * ((centre - pivot) @ axis))
        report(away < 0.003, f"{name}: pivot is {away * 1000:.1f} mm beside the centre of its dial")
        a = np.sort(angles % 360)
        gap = np.diff(np.append(a, a[0] + 360))
        i = int(np.argmax(gap))
        zero, full = a[i], a[(i + 1) % len(a)]  # anticlockwise the gap leads from the zero to the full scale
        sweep = (zero - full) % 360
        report(abs(sweep - 270) < 6, f"{name}: the scale covers {sweep:.0f} degrees")
        up = np.cross(axis, [1.0, 0, 0])
        for share, d in ((0.0, at[0]), (0.5, at[18]), (1.0, at[36])):
            off = (np.degrees(np.arctan2(d @ up, d[0])) - (zero - sweep * share) + 180) % 360 - 180
            report(abs(off) < 3, f"{name}: at {share:g} of its travel the needle is {off:.0f} degrees off its mark")

    for source in PEDALS:
        own = [r for r in rows if r["source"] == source and r["part"] in soup]
        if not own:
            continue
        low = min(soup[r["part"]][:, :, 1].min() for r in own)
        pads = [(r, soup[r["part"]][(soup[r["part"]][:, :, 1] < low + 0.06).all(1)]) for r in own]
        pads = [(r, t) for r, t in pads if len(t)]
        ahead, gap, behind = 0.0, np.inf, 0
        for r, tri in pads:
            pivot = np.asarray(pivots[r["part"]], float)
            points = samples(tri, 3)
            swept = np.concatenate([turn(points, pivot, r["axis"], r["rest"] + (r["stop"] - r["rest"]) * t) for t in np.linspace(0, 1, 13)])
            lo, hi = swept.min(0) - 0.03, swept.max(0) + 0.03
            near = static[((static.max(1) >= lo) & (static.min(1) <= hi)).all(1)]
            gap = min(gap, distance(swept, near).min())
            seat = np.array([pivot[0], pivot[1] - 0.05, pivot[2] + 0.30])  # in the foot well, on the driver's side of the pedal
            behind += int(blocked(seat, swept[::3], static, 0.001).sum())
            ahead = min(ahead, turn(points, pivot, r["axis"], r["stop"] - r["rest"]).mean(0)[2] - points.mean(0)[2])
        name = f"{where} pedal {source}"
        report(ahead < -0.01, f"{name}: the pad does not go forward")
        report(gap >= CLEAR and not behind, f"{name}: {gap * 1000:.1f} mm from floor or bulkhead over its travel, {behind} places behind them")

    edges = lambda t: np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
    rel = wheel.reshape(-1, 3) - hub
    h = rel @ column
    reach = np.linalg.norm(rel - np.outer(h, column), axis=1).max()
    q = static - hub
    qh = q @ column
    qr = np.linalg.norm(q - qh[..., None] * column, axis=2)
    around = static[(qh.max(1) >= h.min()) & (qh.min(1) <= h.max()) & (qr.min(1) <= reach) & (qr.max(1) >= COLUMN)]
    hits = []
    lo, hi = around.min(1), around.max(1)
    around_edges = edges(around)
    for angle in range(0, 360, 3):
        w = turn(wheel.reshape(-1, 3), hub, column, np.radians(angle)).reshape(-1, 3, 3)
        bad = 0
        for seg, tri in ((edges(w), around), (around_edges, w)):
            a, b = seg.min(1), seg.max(1)
            tl, th = (lo, hi) if tri is around else (w.min(1), w.max(1))
            for k in range(0, len(seg), 256):
                i, j = np.nonzero(((a[k : k + 256, None] <= th[None]) & (b[k : k + 256, None] >= tl[None])).all(2))
                if len(i):
                    hit, at = crosses(seg[k + i, 0], seg[k + i, 1], tri[j])
                    d = at[hit] - hub
                    bad += int((np.linalg.norm(d - np.outer(d @ column, column), axis=1) > COLUMN).sum())
        if bad:
            hits.append(angle)
    report(not hits, f"{where} steering wheel: touches the cabin at {len(hits)} of 120 angles, first {hits[:4]} degrees")
