"""Mesh containers, constrained triangulation of skin panels and hard-surface primitives."""

import numpy as np
from mathutils.geometry import delaunay_2d_cdt


SAG = 0.0045  # m a triangle of the game's level may lie off the skin, 3 mm at LOD0


class Quality:
    """Level of detail switches read by the primitives."""

    round = 1.0  # factor on the segment count of round parts
    bevel_from = 0.0  # boxes whose smallest side is below this lose their chamfer
    far = False  # drop character line rows and small trim
    rolled_edges = True  # LOD0 only: rounded shut line edges, extra rows, solid backs of blades and ticks


def segments_for(n, low=6):
    return max(low, int(round(n * Quality.round)))


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


class Mesh:
    """Indexed triangles with one normal and one UV per vertex."""

    def __init__(self, v, f, n=None, uv=None):
        self.v = np.asarray(v, float).reshape(-1, 3)
        self.f = np.asarray(f, int).reshape(-1, 3)
        self.n = None if n is None else np.asarray(n, float).reshape(-1, 3)
        self.uv = None if uv is None else np.asarray(uv, float).reshape(-1, 2)

    def copy(self):
        return Mesh(self.v.copy(), self.f.copy(), self.n.copy(), None if self.uv is None else self.uv.copy())

    def move(self, x=0.0, y=0.0, z=0.0):
        m = self.copy()
        m.v = m.v + [x, y, z]
        return m

    def rotate(self, axis, degrees, center=(0, 0, 0)):
        a = np.radians(degrees)
        u = unit(np.asarray(axis, float))
        k = np.array([[0, -u[2], u[1]], [u[2], 0, -u[0]], [-u[1], u[0], 0]])
        r = np.eye(3) + np.sin(a) * k + (1 - np.cos(a)) * k @ k
        m = self.copy()
        m.v = (m.v - center) @ r.T + center
        m.n = m.n @ r.T
        return m

    def mirror(self):
        m = self.copy()
        m.v = m.v * [-1, 1, 1]
        m.n = m.n * [-1, 1, 1]
        m.f = m.f[:, ::-1]
        return m

    def flip(self):
        m = self.copy()
        m.n = -m.n
        m.f = m.f[:, ::-1]
        return m

    def offset(self, d):
        m = self.copy()
        m.v = m.v + m.n * d
        return m

    def both(self):
        return join([self, self.mirror()])

    def clean(self, name=""):
        """Weld identical vertices, drop slivers and unused vertices. Folded triangles are reported, never repaired."""
        uv = self.uv if self.uv is not None else box_uv(self.v)
        # caps of mirrored halves that meet on the centre plane cancel out
        _, ids = np.unique(np.round(self.v, 5), axis=0, return_inverse=True)
        tri = np.sort(ids.reshape(-1)[self.f], axis=1)
        _, inv, cnt = np.unique(tri, axis=0, return_inverse=True, return_counts=True)
        self = Mesh(self.v, self.f[cnt[inv.reshape(-1)] == 1], self.n, uv)
        key = np.concatenate([np.round(self.v, 5), np.round(self.n, 2), np.round(uv, 3)], 1)
        _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
        f = first[inv.reshape(-1)][self.f]
        a, b, c = self.v[f[:, 0]], self.v[f[:, 1]], self.v[f[:, 2]]
        area = 0.5 * np.linalg.norm(np.cross(b - a, c - a), axis=1)
        longest = np.maximum.reduce([np.linalg.norm(b - a, axis=1), np.linalg.norm(c - b, axis=1), np.linalg.norm(a - c, axis=1)])
        f = f[(area > 2e-8) & (area > longest * 1.2e-4)]
        used = np.unique(f)
        remap = -np.ones(len(self.v), int)
        remap[used] = np.arange(len(used))
        out = Mesh(self.v[used], remap[f], unit(self.n[used]), uv[used])
        for at in out.folds()[:4]:
            print(f"WARNING {name or 'mesh'}: triangle folded over at {np.round(at, 3).tolist()}", flush=True)
        return out

    def folds(self):
        """Centres of the triangles that face against their vertex normals."""
        a, b, c = self.v[self.f[:, 0]], self.v[self.f[:, 1]], self.v[self.f[:, 2]]
        bad = np.sum(np.cross(b - a, c - a) * self.n[self.f].sum(1), 1) < 0
        return ((a + b + c) / 3)[bad]


def join(meshes):
    meshes = [m for m in meshes if m is not None and len(m.f)]
    v, f, n, uv, k = [], [], [], [], 0
    for m in meshes:
        v.append(m.v)
        n.append(m.n)
        uv.append(m.uv if m.uv is not None else box_uv(m.v))
        f.append(m.f + k)
        k += len(m.v)
    return Mesh(np.concatenate(v), np.concatenate(f), np.concatenate(n), np.concatenate(uv))


def box_uv(v):
    """Planar UV along the two largest extents, normalised to 0..1."""
    lo, hi = v.min(0), v.max(0)
    size = np.maximum(hi - lo, 1e-6)
    ax = sorted(np.argsort(-size, kind="stable")[:2])
    return (v[:, ax] - lo[ax]) / size[ax].max()


def shade(v, f, angle=38.0):
    """Area weighted normals, split where neighbouring faces meet at more than `angle` degrees."""
    v = np.asarray(v, float)
    f = np.asarray(f, int)
    raw = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])
    keep = np.linalg.norm(raw, axis=1) > 1e-12
    f, raw = f[keep], raw[keep]
    fn = unit(raw)
    keys = {}
    ids = np.array([keys.setdefault(tuple(k), len(keys)) for k in np.round(v, 6)])
    around = [[] for _ in keys]
    for i, tri in enumerate(f):
        for c in tri:
            around[ids[c]].append(i)
    cos = np.cos(np.radians(angle))
    nv, nn, nf, seen = [], [], np.zeros_like(f), {}
    for i, tri in enumerate(f):
        for j, c in enumerate(tri):
            near = np.array(around[ids[c]])
            sel = near[fn[near] @ fn[i] > cos]
            normal = unit(raw[sel].sum(0))
            key = (ids[c], tuple(np.round(normal, 3)))
            if key not in seen:
                seen[key] = len(nv)
                nv.append(v[c])
                nn.append(normal)
            nf[i, j] = seen[key]
    return Mesh(nv, nf, nn)


# -- skin panels -------------------------------------------------------------------------------------------------------
def resample(points, h, bend=0.0):
    """Arc-length resampling that keeps both ends and spends extra points where the line bends."""
    p = np.asarray(points, float)
    d = np.linalg.norm(np.diff(p, axis=0), axis=1)
    p = p[np.concatenate([[True], d > 1e-7])]
    if len(p) < 2:
        return np.asarray(points, float)[[0, -1]]
    e = np.diff(p, axis=0)
    d = np.linalg.norm(e, axis=1)
    e = e / d[:, None]
    turn = np.concatenate([[0], np.arccos(np.clip(np.sum(e[1:] * e[:-1], 1), -1, 1)), [0]])
    s = np.concatenate([[0], np.cumsum(d + bend * h * (turn[1:] + turn[:-1]) / 2)])
    n = max(1, int(round(s[-1] / h)))
    q = np.linspace(0, s[-1], n + 1)
    return np.stack([np.interp(q, s, p[:, i]) for i in range(p.shape[1])], 1)


def follow(points, p, sag):
    """Adds points of a line to its resampled version `p` until no point is farther than `sag` from it."""
    line, out = np.asarray(points, float), [q for q in p]
    step = np.linalg.norm(np.diff(line, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(step)])
    at = lambda u: np.array([np.interp(u, s, line[:, i]) for i in range(3)])
    where = []
    for q in out:  # arc length of the resampled points, in order
        e = np.diff(line, axis=0)
        u = np.clip(np.sum((q - line[:-1]) * e, 1) / np.maximum(step, 1e-9) ** 2, 0, 1)
        here = s[:-1] + u * step
        k = np.argmin(np.linalg.norm(line[:-1] + e * u[:, None] - q, axis=1) + 10 * (here < (where[-1] if where else 0) - 1e-9))
        where.append(float(here[k]))
    where[0], where[-1] = 0.0, float(s[-1])
    i = 0
    while i < len(out) - 1:
        middle = (where[i] + where[i + 1]) / 2
        q = at(middle)
        if where[i + 1] - where[i] > 0.012 and np.linalg.norm(q - (out[i] + out[i + 1]) / 2) > sag:
            out.insert(i + 1, q)
            where.insert(i + 1, middle)
        else:
            i += 1
    return np.array(out)


def inside(poly, q):
    x, y = q[:, 0], q[:, 1]
    r = np.zeros(len(q), bool)
    a, b = poly, np.roll(poly, -1, 0)
    for (x0, y0), (x1, y1) in zip(a, b):
        if y0 == y1:
            continue
        r ^= ((y0 > y) != (y1 > y)) & (x < (x1 - x0) * (y - y0) / (y1 - y0) + x0)
    return r


def seg_distance(a, b, q):
    """Distance from points q to the closest of the segments a-b."""
    best = np.full(len(q), np.inf)
    for p0, p1 in zip(a, b):
        d = p1 - p0
        t = np.clip(((q - p0) @ d) / max(d @ d, 1e-12), 0, 1)
        best = np.minimum(best, np.linalg.norm(q - p0 - t[:, None] * d, axis=1))
    return best


class TiltDomain:
    """Projection for lids: seen from above, tilted towards the nose (k > 0) or the tail (k < 0)."""

    def __init__(self, skin, k):
        self.skin, self.k = skin, k

    def to_domain(self, p):
        p = np.atleast_2d(p)
        return np.stack([p[:, 0], p[:, 1] - self.k * p[:, 2]], 1)

    def lift(self, q):
        q = np.atleast_2d(q)
        o = np.stack([q[:, 0], q[:, 1], np.zeros(len(q))], 1)
        d = np.tile([0.0, self.k, 1.0], (len(q), 1))
        return self.skin.cast(o, d, 1.6, 0.2)


def crossings(line, border):
    """Where a 2D polyline cuts a closed 2D polygon: [(line segment, border edge, position on the edge, point)]."""
    out = []
    p, r = line[:-1], np.diff(line, axis=0)
    for j in range(len(border)):
        q, s = border[j], border[(j + 1) % len(border)] - border[j]
        den = r[:, 0] * s[1] - r[:, 1] * s[0]
        with np.errstate(divide="ignore", invalid="ignore"):
            t = ((q[0] - p[:, 0]) * s[1] - (q[1] - p[:, 1]) * s[0]) / den
            u = ((q[0] - p[:, 0]) * r[:, 1] - (q[1] - p[:, 1]) * r[:, 0]) / den
        for i in np.nonzero((np.abs(den) > 1e-14) & (t >= 0) & (t < 1) & (u >= 0) & (u < 1))[0]:
            out.append((int(i), j, float(u[i]), q + s * u[i]))
    return out


def anchor_lines(dom, chain, kinds, lines, h):
    """Border vertices exactly where the character lines cross the border, so a fold runs up to the shut line."""
    q = dom.to_domain(chain)
    e = np.roll(chain, -1, 0) - chain
    e = unit(e)
    corner = np.sum(e * np.roll(e, 1, 0), 1) < 0.985
    new = [[] for _ in chain]
    for line in lines:
        for _, j, u, point in crossings(line, q):
            new[j].append((u, point))
    points, sorts, fixed = [], [], []
    for i in range(len(chain)):
        points.append(chain[i])
        sorts.append(kinds[i])
        fixed.append(bool(corner[i]))
        for _, point in sorted(new[i], key=lambda x: x[0]):
            points.append(dom.lift(point)[0])
            sorts.append(kinds[i])
            fixed.append(None)
    # an anchor replaces plain neighbours and gives way to corners
    drop = set()
    n = len(points)
    for i in range(n):
        if fixed[i] is not None:
            continue
        for k in (i - 1, (i + 1) % n):
            k %= n
            d = np.linalg.norm(points[i] - points[k])
            if fixed[k] is None:
                if k > i and d < 0.002:
                    drop.add(i)
            elif fixed[k]:
                if d < 0.004:
                    drop.add(i)
            elif d < 0.22 * h and sorts[k] == sorts[k - 1]:
                drop.add(k)
    keep = [i for i in range(n) if i not in drop]
    return np.array([points[i] for i in keep]), [sorts[i] for i in keep]


def smooth_along(values, points, kinds, width):
    """Average of per-vertex directions along a closed chain, not across the ends of a shut line."""
    n = len(points)
    step_ = np.linalg.norm(np.roll(points, -1, 0) - points, axis=1)
    out = values.copy()
    for i in range(n):
        total, weight = values[i].copy(), 1.0
        for sign in (1, -1):
            j, d = i, 0.0
            while True:
                edge = j if sign > 0 else (j - 1) % n
                d += step_[edge]
                if kinds[edge] != "gap" or d > 2 * width:
                    break
                j = (j + sign) % n
                if j == i:
                    break
                w = np.exp(-((d / width) ** 2))
                total += w * values[j]
                weight += w
        out[i] = total / weight
    return unit(out)


def welded(vq, tri, v, n, border):
    """Takes out the slivers that are left, at crossings of two rows, by joining their middle corner with the nearest one."""
    for _ in range(200):
        c = vq[tri]
        side = np.linalg.norm(np.roll(c, -1, 1) - np.roll(c, 1, 1), axis=2)
        e1, e2 = c[:, 1] - c[:, 0], c[:, 2] - c[:, 0]
        height = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) / np.maximum(side.max(1), 1e-9)
        for t in np.nonzero((height < 0.0004) | (height < 0.006) & against(v, tri, n))[0]:
            top = int(np.argmax(side[t]))
            b = int(tri[t][top])
            if b in border:
                continue
            mate = min((int(tri[t][(top + k) % 3]) for k in (1, 2)), key=lambda x: np.linalg.norm(vq[x] - vq[b]))
            new = np.where(tri == b, mate, tri)
            new = new[(new[:, 0] != new[:, 1]) & (new[:, 1] != new[:, 2]) & (new[:, 2] != new[:, 0])]
            if len(tri) - len(new) == 2:
                tri = new
                break
        else:
            break
    return tri


def crossed(a, b, c, d):
    """Matrix: does segment a-b cross segment c-d. Touching ends do not count."""
    side = lambda p, q, r: (q[..., 0] - p[..., 0]) * (r[..., 1] - p[..., 1]) - (q[..., 1] - p[..., 1]) * (r[..., 0] - p[..., 0])
    a, b, c, d = a[:, None], b[:, None], c[None], d[None]
    return (side(a, b, c) * side(a, b, d) < -1e-16) & (side(c, d, a) * side(c, d, b) < -1e-16)


def knot(q, moved, kinds, least):
    """First place where a closed line crosses itself, nearly stands still or runs back: (first point, last point, average them)."""
    n = len(q)
    ahead = np.roll(moved, -1, 0) - moved
    for i in range(n):
        if kinds[i] == "sym" and kinds[i - 1] == "sym" and ahead[i] @ ahead[i - 1] < 0:
            return i, i + 1, False
        a, b = np.linalg.norm(ahead[i]), np.linalg.norm(ahead[i - 1])
        if max(a, b) < 0.012 and ahead[i] @ ahead[i - 1] < -0.3 * a * b and "sym" not in (kinds[i - 1], kinds[i]):
            return i, i + 1, False
        if a < least and "sym" not in (kinds[i - 1], kinds[i], kinds[(i + 1) % n]):
            return i, i + 1, True
    hits = np.argwhere(crossed(q, np.roll(q, -1, 0), q, np.roll(q, -1, 0)))
    best = None
    for i, j in hits.tolist():
        size = (j - i) % n
        if 2 <= size <= 8 and "sym" not in [kinds[k % n] for k in range(i, i + size + 1)] and (best is None or size < best[1] - best[0] + 1):
            best = i + 1, i + size, True
    return best


def edge_direction(inward, kinds, i):
    """Mitred directions out of the part at the start and the end of border edge i."""
    j = (i + 1) % len(kinds)
    first = kinds[i - 1] == "gap" and inward[i - 1] @ inward[i] > 0.3
    last = kinds[j] == "gap" and inward[j] @ inward[i] > 0.3
    return unit(inward[i] + (inward[i - 1] if first else 0)), unit(inward[i] + (inward[j] if last else 0))


def untwist(depth, v, sides, n, kinds, flange, r):
    """Shortens the flange where its inner edge would run backwards, in tight corners on a crease."""
    for _ in range(8):
        tight = set()
        for i, kind in enumerate(kinds):
            j = (i + 1) % len(kinds)
            if kind == "gap":
                a = v[i] - sides[i][0] * r * 0.7 - n[i] * r - depth[i] * flange
                b = v[j] - sides[i][1] * r * 0.7 - n[j] * r - depth[j] * flange
                if (b - a) @ (v[j] - v[i]) < 0.15 * np.sum((v[j] - v[i]) ** 2):
                    tight |= {i, j}
        if not tight:
            break
        for i in tight:
            depth[i] *= 0.6


def kind_of(chains, i):
    """Kind of the border edge at a vertex, None for vertices inside the panel."""
    for start, count, kinds, *_ in chains:
        if start <= i < start + count:
            return "sym" if "sym" in (kinds[i - start], kinds[i - start - 1]) else kinds[i - start]
    return None


def against(v, tri, n):
    """Triangles that face against the normals, whichever way the whole sheet is wound."""
    face = np.sum(np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]]) * n[tri].sum(1), 1)
    return face * np.sign(face.sum()) < 0


def panel(skin, loops, h=0.03, lines=(), domain=None, gap=0.0028, flange=0.018, offset=0.0, body_uv=None, max_error=None, unfold=False):
    """Triangulated cut-out of the skin.

    loops: outer boundary first, then holes. A loop is a list of (points, kind) segments, end to start:
      gap   shut line: pulled back by `gap`, rolled over and folded inwards by `flange`
      open  shut line without the fold, for edges nobody can look behind
      sym   on the centre plane, left open so the mirrored half joins it
      raw   open edge
    lines: polylines that must become mesh edges (character lines). They end on the border where they cross it.
    max_error: degrees; triangles whose shading normal is further off the skin get extra vertices.
    unfold: triangles that face against the skin get them too, and slivers are taken out by moving one of their corners.
    """
    dom = domain or skin
    pts2, edges, polys = [], [], []
    chains = []
    count = 0
    sag = (0.003 if Quality.rolled_edges else 0.025 if Quality.far else SAG) if unfold and max_error else None
    rows = []
    for line in () if Quality.far else lines:
        q = resample(line, h * 0.9)
        q = dom.to_domain(follow(line, q, sag) if sag else q)
        q = q[~np.isnan(q).any(1)]
        if len(q) < 2:
            continue
        # reach for a border just beyond the ends
        head, tail = (q[0] + unit(q[0] - q[1]) * 0.35 * h)[None], (q[-1] + unit(q[-1] - q[-2]) * 0.35 * h)[None]
        rows.append(np.concatenate([head, q, tail]))
    for li, loop in enumerate(loops):
        p3, kinds = [], []
        for points, kind in loop:
            p = resample(points, h * 0.85, 1.6 if Quality.rolled_edges else 0.7)
            if sag:
                p = follow(points, p, min(sag, 0.003))  # both sides of a seam have to agree
            p3.append(p[:-1])
            kinds += [kind] * (len(p) - 1)
        p3 = np.concatenate(p3)
        if rows:
            p3, kinds = anchor_lines(dom, p3, kinds, rows, h)
        for turn in range(200):
            n = len(p3)
            q = dom.to_domain(p3)
            normal = skin.normal(p3)
            tangent = unit(np.roll(p3, -1, 0) - p3)
            inward = unit(np.cross(normal, tangent))
            # pick the sign so that `inward` points into the material
            start = (p3 + np.roll(p3, -1, 0)) / 2 if unfold else p3  # beside a corner the start of an edge says nothing
            probe = dom.to_domain(start + inward * (0.001 if unfold else 0.004))
            sign = 1.0 if np.mean(inside(q, probe)) > 0.5 else -1.0
            if li > 0:
                sign = -sign
            inward *= sign
            # each vertex is pushed by both adjacent edges (mitre)
            g = np.array([gap if k in ("gap", "open") else 0.0 for k in kinds])
            a, b, ga, gb = np.roll(inward, 1, 0), inward, np.roll(g, 1), g
            dot = np.sum(a * b, 1)
            den = np.maximum(1 - dot * dot, 0.05)
            wa = np.where(dot > 0.97, ga * 0.5, (ga - gb * dot) / den)
            wb = np.where(dot > 0.97, gb * 0.5, (gb - ga * dot) / den)
            moved = p3 + a * wa[:, None] + b * wb[:, None]
            for i in range(n):
                if kinds[i] == "sym" or kinds[i - 1] == "sym":
                    moved[i, 0] = 0.0
            q = dom.to_domain(moved)
            tangle = knot(q, moved, kinds, 0.003 if gap > 0.002 else 0.0012) if unfold and turn < 199 else None
            if tangle is None:
                break
            # the gap is wider than a small detail of the outline: its points become one
            a, b, middle = tangle
            ids = [k % n for k in range(a, b + 1)]
            kinds[ids[0]] = kinds[ids[-1]]
            p3[ids[0]] = p3[ids].mean(0) if middle else p3[ids[-1]]
            rest = [k for k in range(n) if k not in ids[1:]]
            p3, kinds = p3[rest], [kinds[k] for k in rest]
        pts2.append(q)
        edges += [(count + i, count + (i + 1) % n) for i in range(n)]
        polys.append(q)
        chains.append((count, n, kinds, inward, sign))
        count += n
    lo, hi = polys[0].min(0), polys[0].max(0)
    border_a = np.concatenate(polys)
    border_b = np.concatenate([np.roll(p, -1, 0) for p in polys])
    edge_a, edge_b = border_a, border_b
    for q in rows:
        # rows are tested against the panel border only: neighbouring rows may be much closer than h
        ok = inside(polys[0], q) & (seg_distance(edge_a, edge_b, q) > 0.10 * h)
        for hole in polys[1:]:
            ok &= ~inside(hole, q)
        ok[[0, -1]] = False
        i = 0
        while i < len(q):
            if not ok[i]:
                i += 1
                continue
            j = i
            while j + 1 < len(q) and ok[j + 1]:
                j += 1
            run = q[i : j + 1]
            ids = list(range(count, count + len(run)))
            pts2.append(run)
            count += len(run)
            for end, beyond, front in ((run[0], q[i - 1], True), (run[-1], q[j + 1], False)):
                # join the border vertex that anchors this row
                way = unit(beyond - end)
                d = edge_a - end
                along = d @ way
                off = np.abs(d @ np.array([-way[1], way[0]]))
                hit = np.nonzero((along > 0) & (along < 1.1 * h) & (off < 0.12 * along + 0.0035))[0]
                if len(hit):
                    k = int(hit[np.argmin(along[hit] + 2 * off[hit])])
                    if sag:
                        middle = dom.lift(np.stack([end, edge_a[k]])).mean(0)
                        if not abs(skin.F(abs(middle[0]), *middle[1:])) < sag:
                            continue  # the last piece would cut through a corner of the car
                    ids = [k, *ids] if front else [*ids, k]
            edges += list(zip(ids[:-1], ids[1:]))
            border_a = np.concatenate([border_a, run[:-1]])
            border_b = np.concatenate([border_b, run[1:]])
            i = j + 1
    # staggered interior grid
    row = h * 0.866
    grid = []
    for i, y in enumerate(np.arange(lo[1] + row * 0.5, hi[1], row)):
        xs = np.arange(lo[0] + (h * 0.5 if i % 2 else 0) + h * 0.25, hi[0], h)
        grid.append(np.stack([xs, np.full_like(xs, y)], 1))
    grid = np.concatenate(grid) if grid else np.zeros((0, 2))
    ok = inside(polys[0], grid)
    for hole in polys[1:]:
        ok &= ~inside(hole, grid)
    grid = grid[ok]
    grid = grid[seg_distance(border_a, border_b, grid) > 0.55 * h]
    pts2.append(grid)

    def triangulate():
        q = np.concatenate(pts2)
        lines = edges
        if unfold:  # a row that runs over the border would split it, and the flange would not know
            border = sum(map(len, polys))
            ids = np.array(edges)
            over = crossed(q[ids[border:, 0]], q[ids[border:, 1]], q[ids[:border, 0]], q[ids[:border, 1]]).any(1)
            lines = edges[:border] + [x for x, bad in zip(edges[border:], over) if not bad]
        out = delaunay_2d_cdt([tuple(p) for p in q], lines, [], 0, 1e-6)
        vq = np.array([tuple(p) for p in out[0]])
        tri = np.array([t for t in out[2] if len(t) == 3], int)
        center = vq[tri].mean(1)
        ok = inside(polys[0], center)
        for hole in polys[1:]:
            ok &= ~inside(hole, center)
        tri = tri[ok]
        e1, e2 = vq[tri[:, 1]] - vq[tri[:, 0]], vq[tri[:, 2]] - vq[tri[:, 0]]
        if not unfold:  # ears() has to see them
            tri = tri[np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) > 1e-9]
        v = dom.lift(vq)
        if np.isnan(v).any():
            bad = np.isnan(v[:, 0])
            raise ValueError(f"panel leaves the skin near {vq[bad][:3]}")
        return vq, tri, v, [min(o) if o else -1 for o in out[3]]

    def ears():
        """Moves the middle of three border or row points that lie almost in a line; True if there was one.

        If it lies deeper than the others such a sliver faces sideways, and below 0.4 mm it is lost in the export.
        """
        n, border = skin.normal(v), sum(map(len, polys))
        c = vq[tri]
        side = np.linalg.norm(np.roll(c, -1, 1) - np.roll(c, 1, 1), axis=2)  # side opposite to each corner
        top = np.argmax(side, 1)
        e1, e2 = c[:, 1] - c[:, 0], c[:, 2] - c[:, 0]
        height = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) / np.maximum(side.max(1), 1e-9)
        bad = np.nonzero((height < 0.0004) | (height < 0.006) & against(v, tri, n))[0]
        offsets = np.cumsum([0] + [len(q) for q in pts2])
        moved_any, done = False, set()
        for t in bad:
            b, p, q = tri[t][top[t]], tri[t][(top[t] + 1) % 3], tri[t][(top[t] + 2) % 3]
            source = origin[b]
            if source < 0 or source in done or kind_of(chains, source) == "sym":
                continue
            along = unit(vq[q] - vq[p])
            foot = vq[p] + along * ((vq[b] - vq[p]) @ along)
            if source < border:
                target = foot + unit(foot - vq[b]) * 1e-4  # across the line: the sliver is outside then
            else:
                target = min((vq[p], vq[q]), key=lambda x: np.linalg.norm(x - vq[b]))  # merged by the triangulation
            k = int(np.searchsorted(offsets, source, "right")) - 1
            pts2[k][source - offsets[k]] = target
            done.add(source)
            moved_any = True
        return moved_any

    vq, tri, v, origin = triangulate()
    for turn in range((12 if sag else 4) if max_error and (sag or not Quality.far) else 0):
        n = skin.normal(v)
        mid = v[tri].mean(1)
        error = np.degrees(np.arccos(np.clip(np.sum(unit(n[tri].mean(1)) * skin.normal(mid), 1), -1, 1)))
        if sag:
            turned = against(v, tri, n)
            # distance of the flat triangle from the skin: a hollow in the outline of a corner is seen before its shading
            e = v[tri]
            middle = np.concatenate([(e + np.roll(e, -1, 1)) / 2, e.mean(1)[:, None]], 1)
            q = middle.reshape(-1, 3)
            deep = np.abs(skin.F(np.abs(q[:, 0]), q[:, 1], q[:, 2])).reshape(-1, 4)
            error = error * (not Quality.far)
            error = np.where(deep.max(1) > sag, np.maximum(error, max_error + deep.max(1) * 1e4), error)
            error = np.where(turned, 180.0, error if turn < 6 else 0.0)
        bad = np.nonzero(error > max_error)[0]
        extra = []
        for t in bad[np.argsort(-error[bad])]:
            c = vq[tri[t]]
            length = np.linalg.norm(c - np.roll(c, -1, 0), axis=1)
            i = int(np.argmax(length))
            if sag and deep[t].max() > sag and length[int(np.argmax(deep[t, :3]))] > 0.4 * length[i]:
                i = int(np.argmax(deep[t, :3]))
            p = (c[i] + c[(i + 1) % 3]) / 2
            if seg_distance(edge_a, edge_b, p[None])[0] < 0.004:
                p = c.mean(0)
                if unfold and seg_distance(edge_a, edge_b, p[None])[0] < 0.002:
                    continue  # it would split the edge, and the flange would not know
            near = [np.linalg.norm(p - o) for o in extra]
            if min(near, default=1) > 0.15 * h and np.linalg.norm(vq - p, axis=1).min() > 0.004:
                extra.append(p)
        if not extra:
            break
        pts2.append(np.array(extra))
        vq, tri, v, origin = triangulate()
    for _ in range(14 if unfold else 0):
        if not ears():
            break
        edge_a = np.concatenate(polys)
        edge_b = np.concatenate([np.roll(p, -1, 0) for p in polys])
        vq, tri, v, origin = triangulate()
    if unfold:
        tri = welded(vq, tri, v, skin.normal(v), {i for i, o in enumerate(origin) if 0 <= o < sum(map(len, polys))})
    where = {}
    for i, o in enumerate(origin):
        if 0 <= o:
            where.setdefault(o, i)
    n = skin.normal(v)
    for start, cnt, kinds, _, _ in chains:
        for i in range(cnt):
            if kinds[i] == "sym" or kinds[i - 1] == "sym":
                k = where[start + i]
                v[k, 0] = 0.0
                n[k, 0] = 0.0
    n = unit(n)
    face = np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]])
    # the triangulation has one orientation, so a single vote decides; folds stay visible to Mesh.folds()
    if np.sum(face * n[tri[:, 0]]) < 0:
        tri = tri[:, ::-1]
    base = Mesh(v + n * offset, tri, n)
    sheet = {(a, b) for t in tri.tolist() for a, b in zip(t, t[1:] + t[:1])}
    if offset < -0.02:
        # deeper than the radius of a crease the surface overlaps itself; the reversed sheet between the crossing ones goes
        a, b, c = (base.v[base.f[:, i]] for i in range(3))
        base.f = base.f[np.sum(np.cross(b - a, c - a) * n[base.f].sum(1), 1) > 0]
    parts = [base]
    for start, cnt, kinds, inward, sign in chains:
        ids = [where[start + i] for i in range(cnt)]
        # Across a crisp fold the skin normal turns faster than the flange is deep; the smoothed direction keeps its
        # inner edge from running backwards.
        depth = smooth_along(n[ids], v[ids], kinds, flange) if flange > 0 else None
        if unfold and flange > 0:
            untwist(depth, base.v[ids], np.array([edge_direction(inward, kinds, i) for i in range(cnt)]), n[ids], kinds, flange, min(0.0022, gap if gap > 0 else 0.0022))
        for i in range(cnt):
            if kinds[i] != "gap" or flange <= 0:
                continue
            j = (i + 1) % cnt
            ia, ib = ids[i], ids[j]
            pa, pb, na, nb = base.v[ia], base.v[ib], n[ia], n[ib]
            # mitred edge directions keep neighbouring flange strips closed
            ba = unit(inward[i] + (inward[i - 1] if kinds[i - 1] == "gap" and inward[i - 1] @ inward[i] > 0.3 else 0))
            nx = kinds[j] == "gap" and inward[j] @ inward[i] > 0.3
            bb = unit(inward[i] + (inward[j] if nx else 0))
            r = min(0.0022, gap if gap > 0 else 0.0022)
            strip = []
            for p, nn, bn, dn in ((pa, na, ba, depth[i]), (pb, nb, bb, depth[j])):
                e = p - bn * r * 0.7 - nn * r
                strip.append([(p, nn), (e, unit(nn - bn)), (e - dn * flange, -bn)])
            vv = [strip[0][0], strip[1][0], strip[0][1], strip[1][1], strip[0][2], strip[1][2]]
            fv = np.array([x[0] for x in vv])
            fn = np.array([x[1] for x in vv])
            ff = np.array([[0, 2, 1], [1, 2, 3], [2, 4, 3], [3, 4, 5]])
            if not Quality.rolled_edges:
                fv[2:4], fn[2:4], ff = fv[4:6], fn[4:6], ff[:2]
            t = np.cross(fv[ff[0, 1]] - fv[ff[0, 0]], fv[ff[0, 2]] - fv[ff[0, 0]])
            turned = t @ (na - inward[i]) < 0
            if unfold and ((ia, ib) in sheet) != ((ib, ia) in sheet):
                turned = (ib, ia) in sheet  # follows the neighbour even where the strip is twisted
            if turned:
                ff = ff[:, ::-1]
            parts.append(Mesh(fv, ff, fn))
    m = join(parts)
    if body_uv is not None:
        m.uv = body_uv(m.v)
    return m


# -- primitives --------------------------------------------------------------------------------------------------------
def rbox(size, center=(0, 0, 0), bevel=0.008):
    """Box with one chamfer; the flat faces own the normals, so the chamfers shade as rounded edges."""
    s = np.asarray(size, float) / 2
    if s.min() * 2 < Quality.bevel_from:
        c = np.array([(i, j, k) for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)], float) * s + center
        q = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
        return shade(c, [t for a, b, c_, d in q for t in ((a, b, c_), (a, c_, d))], 30)
    b = min(bevel, s.min() * 0.95)
    v, n, f = [], [], []
    ids = {}
    for ax in range(3):
        for sg in (-1, 1):
            u, w = [a for a in range(3) if a != ax]
            for su in (-1, 1):
                for sw in (-1, 1):
                    p = np.zeros(3)
                    p[ax], p[u], p[w] = sg * s[ax], su * (s[u] - b), sw * (s[w] - b)
                    corner = [0, 0, 0]
                    corner[ax], corner[u], corner[w] = sg, su, sw
                    ids[(ax, tuple(corner))] = len(v)
                    v.append(p)
                    e = np.zeros(3)
                    e[ax] = sg
                    n.append(e)
    corners = [(i, j, k) for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)]

    def add(q, out):
        q = list(q)
        a, bb, c = (np.asarray(v[i]) for i in q[:3])
        if np.cross(bb - a, c - a) @ np.asarray(out, float) < 0:
            q.reverse()
        for i in range(1, len(q) - 1):
            f.append((q[0], q[i], q[i + 1]))

    for ax in range(3):
        u, w = [a for a in range(3) if a != ax]
        for sg in (-1, 1):
            ring = []
            for su, sw in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                c = [0, 0, 0]
                c[ax], c[u], c[w] = sg, su, sw
                ring.append(ids[(ax, tuple(c))])
            e = np.zeros(3)
            e[ax] = sg
            add(ring, e)
        for su in (-1, 1):
            for sw in (-1, 1):
                c0, c1 = [0, 0, 0], [0, 0, 0]
                c0[ax], c0[u], c0[w] = -1, su, sw
                c1[ax], c1[u], c1[w] = 1, su, sw
                c0, c1 = tuple(c0), tuple(c1)
                e = np.zeros(3)
                e[u], e[w] = su, sw
                add([ids[(u, c0)], ids[(u, c1)], ids[(w, c1)], ids[(w, c0)]], e)
    for c in corners:
        add([ids[(0, c)], ids[(1, c)], ids[(2, c)]], c)
    return Mesh(np.asarray(v) + center, f, n)


def lathe(profile, segments, axis="x", angle=38.0, center=(0, 0, 0)):
    """Revolve (axial, radius) pairs. Walking the profile, the outside is on the left."""
    p = np.asarray(profile, float)
    segments = segments_for(segments)
    if segments >= 10:
        segments = 4 * int(round(segments / 4))  # keeps the bounding box centred on the axis
    a = np.linspace(0, 2 * np.pi, segments, endpoint=False)
    v = np.stack([np.repeat(p[:, 0], segments), np.outer(p[:, 1], np.cos(a)).ravel(), np.outer(p[:, 1], np.sin(a)).ravel()], 1)
    f = []
    for i in range(len(p) - 1):
        for j in range(segments):
            k = (j + 1) % segments
            q = [i * segments + j, i * segments + k, (i + 1) * segments + k, (i + 1) * segments + j]
            if p[i, 1] > 1e-6:
                f.append((q[0], q[1], q[2]))
            if p[i + 1, 1] > 1e-6:
                f.append((q[0], q[2], q[3]))
    m = shade(v, f, angle)
    if axis == "y":
        m = Mesh(m.v[:, [2, 0, 1]], m.f, m.n[:, [2, 0, 1]])
    elif axis == "z":
        m = Mesh(m.v[:, [1, 2, 0]], m.f, m.n[:, [1, 2, 0]])
    return m.move(*center)


def loft(sections, closed=True, caps=True, angle=38.0, outward=None):
    """Skin a list of equally sized point rings."""
    s = np.asarray(sections, float)
    m, n = s.shape[0], s.shape[1]
    v = s.reshape(-1, 3)
    f = []
    for i in range(m - 1):
        for j in range(n if closed else n - 1):
            k = (j + 1) % n
            a, b, c, d = i * n + j, i * n + k, (i + 1) * n + k, (i + 1) * n + j
            f += [(a, b, c), (a, c, d)]
    if caps and closed:
        for ring, flipped in ((0, True), (m - 1, False)):
            for j in range(1, n - 1):
                t = (ring * n, ring * n + j, ring * n + j + 1)
                f.append(t[::-1] if flipped else t)
    f = np.asarray(f)
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    nn = np.cross(b - a, c - a)
    if outward is None:
        flip = np.sum(np.sum(a * np.cross(b, c), 1)) < 0 if closed and caps else False
    else:
        flip = np.sum(nn @ np.asarray(outward, float)) < 0
    return shade(v, f[:, ::-1] if flip else f, angle)


def tube(path, radius, sides=8, caps=True, angle=60.0, flat=1.0, up=(0, 0, 1)):
    """Sweep a (possibly flattened) circle along a polyline."""
    p = np.asarray(path, float)
    sides = segments_for(sides, 4)
    r = np.broadcast_to(np.asarray(radius, float), (len(p),))
    t = unit(np.gradient(p, axis=0))
    up = np.asarray(up, float)
    rings = []
    a = np.linspace(0, 2 * np.pi, sides, endpoint=False)
    for q, d, rr in zip(p, t, r):
        s = np.cross(d, up)
        s = unit(s if np.linalg.norm(s) > 1e-3 else np.cross(d, [1.0, 0, 0]))
        u = np.cross(s, d)
        rings.append(q + rr * (np.outer(np.cos(a), s) + flat * np.outer(np.sin(a), u)))
    return loft(rings, True, caps, angle)


def torus(radius, minor, segments=40, sides=8, axis="y", flat=1.0):
    a = np.linspace(0, 2 * np.pi, segments_for(sides, 3) + 1)
    return lathe([(minor * flat * np.sin(t), radius + minor * np.cos(t)) for t in a], segments, axis, 80)


def plate(outline, thickness, axis=2, bevel=0.0):
    """Extrude a 2D outline symmetrically along `axis`."""
    o = np.asarray(outline, float)
    u, w = [i for i in range(3) if i != axis]
    def ring(d, inset):
        c = o.mean(0)
        q = o + (c - o) / np.maximum(np.linalg.norm(o - c, axis=1, keepdims=True), 1e-9) * inset
        r = np.zeros((len(o), 3))
        r[:, u], r[:, w], r[:, axis] = q[:, 0], q[:, 1], d
        return r
    t = thickness / 2
    rings = [ring(-t, 0), ring(t, 0)] if bevel <= 0 else [ring(-t, bevel), ring(-t + bevel, 0), ring(t - bevel, 0), ring(t, bevel)]
    return loft(rings, True, True, 30)


def rsection(w, h, n=16, power=3.2):
    """Superellipse ring in 2D."""
    a = np.linspace(0, 2 * np.pi, n, endpoint=False) + np.pi / n
    c, s = np.cos(a), np.sin(a)
    return np.stack([w / 2 * np.sign(c) * np.abs(c) ** (2 / power), h / 2 * np.sign(s) * np.abs(s) ** (2 / power)], 1)
