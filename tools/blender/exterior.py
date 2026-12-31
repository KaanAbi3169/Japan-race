"""Panels, glass and seams of any car, cut out of its skin with the outlines of its design file.

The unrolled skin of the right half is one plane (carkit.surface). Every outline becomes a polygon in it, every part is a
boolean of polygons: a door is the door line minus the window, the body is what no other part takes. Lids that cross the
centre line are cut in a tilted top view instead. Nothing in here knows a particular car.
"""

import numpy as np
from mathutils.geometry import delaunay_2d_cdt

import designs.kit as kit
from carkit.mesh import Quality, TiltDomain, inside, join, panel, resample, seg_distance, unit

FAR = 2.2  # height in the unrolled plane above every roof
MAX_ERROR = (6.0, 7.5)  # degrees between the shading normal and the skin before a panel gets extra vertices, LOD0 and below
PILLAR = 0.015  # m of painted metal between a door line and a screen
TURN = (8.0, 18.0)  # degrees between two mesh rows in a fold, LOD0 and below


INNER = 2.2  # mesh spacing of the inner side of rubber and printed borders, times that of the skin


def path(points, step=0.01):
    """2D polyline with optional corner radii: (a, b) or (a, b, r)."""
    pts = [np.array(p[:2], float) for p in points]
    rad = [p[2] if len(p) > 2 else 0 for p in points]
    out = [pts[0]]
    for i in range(1, len(pts) - 1):
        p, r = pts[i], rad[i]
        if r <= 0:
            out.append(p)
            continue
        a, b = pts[i - 1] - p, pts[i + 1] - p
        r = min(r, np.linalg.norm(a) * 0.49, np.linalg.norm(b) * 0.49)
        a, b = p + unit(a) * r, p + unit(b) * r
        for t in np.linspace(0, 1, 7):
            out.append((1 - t) ** 2 * a + 2 * t * (1 - t) * p + t * t * b)
    out.append(pts[-1])
    return resample(np.array(out), step) if len(out) > 2 or step else np.array(out)


def poly(points, step=0.01):
    """Closed variant of `path`: returns the loop without repeating the first point's corner."""
    n = len(points)
    mid = tuple((np.array(points[0][:2]) + np.array(points[-1][:2])) / 2)
    return path([mid, *points, mid], step)


def uv_for(length):
    """Continuous body UV: position along the unrolled car, height. Used for liveries and dirt."""

    def uv(v):
        side = np.sign(v[:, :1].mean()) or 1
        p = v * [side, 1, 1]
        q = np.stack([p[:, 1] / (length * 1.09) + 0.5, (p[:, 2] + 0.25 * (0.9 - np.abs(p[:, 0]))) / 1.6], 1)
        return np.clip(q, 0, 1)

    return uv


# -- polygons ------------------------------------------------------------------------------------------------------------
def dense(q, step=0.012):
    """Closed polygon with extra points on long edges."""
    out = []
    for a, b in zip(q, np.roll(q, -1, 0)):
        n = max(int(np.linalg.norm(b - a) / step), 1)
        out.append(a + (b - a) * np.linspace(0, 1, n, endpoint=False)[:, None])
    return np.concatenate(out)


def grow(q, amount):
    """Closed polygon moved outwards (amount > 0) or inwards. Corners it cannot follow are cut, never crossed."""
    q = dense(np.asarray(q, float), 0.006)
    a, b = q, np.roll(q, -1, 0)
    area = np.sum(a[:, 0] * b[:, 1] - b[:, 0] * a[:, 1])
    e = unit(b - a)
    n = np.stack([e[:, 1], -e[:, 0]], 1) * np.sign(area) * np.sign(amount)
    d = abs(amount)
    out = []
    for i in range(len(q)):
        out.append((a[i] + b[i]) / 2 + n[i] * d)
        m = n[(i + 1) % len(q)]
        turn = n[i] @ m
        if turn < 0.985 and turn > -0.9:  # round the outer corners
            w = [unit(n[i] * (1 - t) + m * t) for t in np.linspace(0, 1, 6)]
            out += [b[i] + v * d for v in w]
    out = np.array(out)
    out = out[seg_distance(a, b, out) > d * 0.985]
    out = region([out], lambda p: inside(out, p))  # drops the small loops where neighbouring points crossed
    out = max((i[0] for i in out), key=lambda q: np.ptp(q, axis=0).prod())
    kept = [out[0]]
    for p in out[1:]:
        if np.linalg.norm(p - kept[-1]) > 0.0025:
            kept.append(p)
    return np.array(kept)


def region(polygons, keep):
    """Boundary loops of the points for which keep(points) holds: [[outer, hole, ...], ...], one entry per island."""
    pts, edges, at = [], [], 0
    for q in polygons:
        n = len(q)
        pts.append(q)
        edges += [(at + i, at + (i + 1) % n) for i in range(n)]
        at += n
    v, _, f, *_ = delaunay_2d_cdt([tuple(p) for p in np.concatenate(pts)], edges, [], 0, 2e-5)
    v = np.array([tuple(p) for p in v])
    f = np.array([t for t in f if len(t) == 3], int)
    c = v[f]
    area = (c[:, 1, 0] - c[:, 0, 0]) * (c[:, 2, 1] - c[:, 0, 1]) - (c[:, 1, 1] - c[:, 0, 1]) * (c[:, 2, 0] - c[:, 0, 0])
    f = np.where(area[:, None] < 0, f[:, ::-1], f)
    f = f[(np.abs(area) > 1e-10)]
    f = f[keep(v[f].mean(1))]
    owner = {}
    for i, t in enumerate(f):
        for a, b in zip(t, np.roll(t, -1)):
            owner[(int(a), int(b))] = i
    follow = {}
    for a, b in owner:
        if (b, a) not in owner:
            follow.setdefault(a, []).append(b)
    loops = []
    while follow:
        start = next(iter(follow))
        loop, here, came = [], start, None
        while True:
            ways = follow[here]
            if len(ways) > 1 and came is not None:  # two corners touch: take the sharpest turn, stay on this island
                back = v[came] - v[here]
                ways.sort(key=lambda w: (np.arctan2(*(v[w] - v[here])[::-1]) - np.arctan2(*back[::-1])) % (2 * np.pi), reverse=True)
            nxt = ways.pop(0)
            if not ways:
                del follow[here]
            loop.append(here)
            came, here = here, nxt
            if here == start:
                break
        q = v[loop]
        r = np.roll(q, -1, 0)
        size = np.sum(q[:, 0] * r[:, 1] - r[:, 0] * q[:, 1]) / 2
        if abs(size) > 2e-5:
            loops.append((size, q))
    islands = [[q] for size, q in loops if size > 0]
    for size, q in loops:
        if size < 0:
            home = [i for i in islands if inside(i[0], q[:1] + (q[1:2] - q[:1]) * 0.5)[0]]
            min(home, key=lambda i: np.ptp(i[0], axis=0).prod()).append(q)
    return islands


def thickness(q):
    """Mean width of a narrow polygon."""
    r = np.roll(q, -1, 0)
    return abs(np.sum(q[:, 0] * r[:, 1] - r[:, 0] * q[:, 1])) / np.linalg.norm(r - q, axis=1).sum()


def e_x(p):
    """Share of x in the direction of a closed line at each point."""
    e = np.roll(p, -1, 0) - np.roll(p, 1, 0)
    return e[:, 0] / np.maximum(np.linalg.norm(e, axis=1), 1e-9)


class Cutter:
    """All outlines of one design and the parts between them."""

    def __init__(self, design, h):
        self.d, self.h, self.skin = design, h, getattr(design, "BASE_SKIN", design.SKIN)
        self.error = MAX_ERROR[0 if Quality.rolled_edges else 1]
        s = self.skin
        self.front = s.front + s.R * np.pi / 2 + s.cx  # unrolled position of the centre line at the nose
        self.rear = s.rear - s.R * np.pi / 2 - s.cx
        self.uv = uv_for(design.LENGTH)
        self.lids = {"nose": TiltDomain(s, 0.55), "tail": TiltDomain(s, -0.70), "screen": TiltDomain(s, 0.55), "back": TiltDomain(s, -0.55)}
        self.kind = {}
        self.lines, self.maps = None, {}
        self.chains = {}  # outlines from centre line to centre line, 3D
        self.closed = {}  # outlines around something, 3D
        self.ends = {}  # upper shut line of a painted bumper, from the wheel opening to the centre line, 3D
        self.seams = []  # lines where two sheets of the body meet without a gap, 3D
        opened = {}
        for name, kind, view, points, close in design.FEATURES:
            if kind == "crease":
                continue
            self.kind.setdefault(name, kind)
            points = getattr(design, "OUTLINES", {}).get((name, view), points)
            p = self.lift(view, kit.path(points, close), name)
            if close:
                self.closed.setdefault(name, []).append(p[:-1])
            else:
                opened.setdefault(name, []).append(p)
        for name, tops in getattr(design, "DOOR_TOPS", {}).items():
            line = getattr(design, "DOOR_LINES", {}).get(name) or next(q for n, _, _, q, _ in design.FEATURES if n == name)
            opened.pop(name)
            self.closed[name] = [self.lift("side", kit.path([*line, *tops], True), name)[:-1]]
        for name, lines in getattr(design, "LINES", {}).items():
            opened.pop(name, None)
            (self.ends if name.startswith("bumper") else self.chains)[name] = self.joined([self.lift(view, kit.path(q), name) for view, q in lines])
        for name, lines in opened.items():
            self.chains[name] = lines[0] if len(lines) == 1 else np.concatenate([lines[0], lines[1][::-1]])
        for screen in (n for n in self.names("glass") if n in self.chains):
            q = resample(self.chains[screen], 0.004, 1.0)
            for door in (n for n in self.names("gap") if n.startswith("door") and n in self.closed):
                p = resample(np.concatenate([self.closed[door][0], self.closed[door][0][:1]]), 0.004, 1.0)
                gap = np.linalg.norm(p[:, None] - q[None], axis=2)
                if gap.min() < PILLAR:
                    at = p[int(np.argmin(gap.min(1)))]
                    raise ValueError(f"{door} comes within {gap.min() * 1000:.1f} mm of {screen} near {at.round(3).tolist()}; the painted pillar between them needs {PILLAR * 1000:.0f} mm, else it is missing in the mesh. Move DOOR_TOPS")

    # -- outlines ----------------------------------------------------------------------------------------------------------
    def lift(self, view, q, name=""):
        """Points of a view of the design file -> skin."""
        q = np.asarray(q, float)
        p = getattr(self.skin, view)(q[:, 0], q[:, 1])
        gone = np.isnan(p[:, 0])
        # an outline drawn in two views may run past the corner of the car in either of them
        if gone.any() and len({f[2] for f in self.d.FEATURES if f[0] == name}) > 1 and not gone.all():
            return p[~gone]
        if gone.any():
            raise ValueError(f"outline {name} leaves the skin in the {view} view near {q[np.isnan(p[:, 0])][0].round(3).tolist()}")
        return p

    def joined(self, lines):
        """Lines drawn in different views end to end; what lies between them follows the skin around the edge of the car."""
        out = [lines[0]]
        for q in lines[1:]:
            a, b = self.skin.to_domain(np.array([out[-1][-1], q[0]]))
            n = int(np.linalg.norm(b - a) / 0.004)
            out += [self.skin.lift(a + (b - a) * np.linspace(0, 1, n + 2)[1:-1, None])] if n else []
            out.append(q)
        return np.concatenate(out)

    def names(self, *kinds):
        return [n for n, k in self.kind.items() if k in kinds]

    def flat(self, name, domain=None):
        """Polygons of an outline in the unrolled plane or in the tilted top view."""
        key = (name, getattr(domain, "k", None))
        if key not in self.maps:
            out = [dense((domain or self.skin).to_domain(p)) for p in self.closed.get(name, [])]
            if name in self.ends:
                out.append(self._end(name))
            if name in self.chains:
                out.append(dense(self._lid(name, domain) if domain else self._across(name)))
            self.maps[key] = out
        return self.maps[key]

    def _lid(self, name, domain):
        q = domain.to_domain(self.chains[name])
        q[[0, -1], 0] = 0.0
        return q

    def _across(self, name):
        """A chain is closed beyond the centre line, which is an edge of the unrolled plane."""
        q = self.skin.to_domain(self.chains[name])
        ends = []
        for p, (t, w) in ((self.chains[name][0], q[0]), (self.chains[name][-1], q[-1])):
            if self.skin.rear < p[1] < self.skin.front:
                ends.append([(t, FAR)])
            else:
                s = 0.1 if p[1] > 0 else -0.1
                ends.append([(t + s, w), (t + s, FAR)])
        if len(ends[0]) == 2 and len(ends[1]) == 2 and abs(ends[0][0][0] - ends[1][0][0]) < 0.05:
            ends = [ends[0][:1], ends[1][:1]]  # both ends on the same face: a slot, not a lid
        return np.array([*q, *ends[1], *ends[0][::-1]])

    def _end(self, name):
        """Everything of the shell that lies below the shut line of a bumper, between wheel opening and centre line."""
        q = self.skin.to_domain(self.ends[name])
        beyond = self.front + 0.1 if self.ends[name][-1, 1] > 0 else self.rear - 0.1
        area = dense(np.array([*q, (beyond, q[-1, 1]), (beyond, -1.0), (q[0, 0], -1.0)]))
        shell = self.shell()
        return max((i[0] for i in region([area, shell], lambda p: inside(area, p) & inside(shell, p))), key=lambda q: np.ptp(q, axis=0).prod())

    def shell(self):
        """Unrolled outline of the right half: lower edge of the body, centre lines of nose, roof and tail."""
        if "" not in self.maps:
            self.maps[""] = self._shell()
        return self.maps[""]

    def _shell(self):
        s, u = self.skin, np.array(sorted(self.d.UNDER))
        t = np.linspace(self.rear, self.front, 260)
        z = np.interp(np.clip(t, u[0, 0], u[-1, 0]), u[:, 0], u[:, 1])
        for _ in range(3):
            z = np.interp(s.ring(t, z)[:, 1], u[:, 0], u[:, 1])
        low = np.stack([t, s.to_domain(s.ring(t, z))[:, 1]], 1)
        y = np.linspace(s.front, s.rear, 200)
        roof = np.stack([y, s.top(0 * y, y)[:, 2] + s.cx * s.TILT], 1)
        return dense(np.concatenate([low, [(self.front, FAR - 0.2), (s.front, FAR - 0.2)], roof, [(s.rear, FAR - 0.2), (self.rear, FAR - 0.2)]]))

    def wheel(self, front):
        d = self.d
        arch, y = (d.ARCH_FRONT, d.AXLE) if front else (d.ARCH_REAR, -d.AXLE)
        q = kit.arch_line(y, arch, 0.12, 120)
        low = min(p[1] for p in d.UNDER) - 0.03
        if low < 0.12:  # a car this low: the opening has to go through the lower edge, else a strip of sheet crosses the wheel
            q = np.concatenate([q, [(q[-1, 0], low), (q[0, 0], low)]])
        return dense(self.skin.to_domain(self.skin.side(q[:, 0], q[:, 1])))

    def wheels(self):
        return [self.wheel(f) for f in (True, False) if (self.d.ARCH_FRONT if f else self.d.ARCH_REAR) is not None]

    # -- cutting -----------------------------------------------------------------------------------------------------------
    def cut(self, take, drop=(), h=None, domain=None, rows=(), kind="gap", **options):
        """Part inside one of the polygons `take` and outside all of `drop`. None if nothing is left.

        kind: what the edges are (carkit.mesh.panel), a pair for the outer edge and the holes.
        """
        dom = domain or self.skin
        bounds = []
        if not domain and any(p[:, 0].max() > self.front or p[:, 0].min() < self.rear for p in take):
            # outlines drawn across the centre line run past it; the mirrored half brings the rest
            bounds = [dense(np.array([(self.rear, -1.0), (self.front, -1.0), (self.front, FAR + 1), (self.rear, FAR + 1)]), 0.1)]
        keep = lambda q: np.any([inside(p, q) for p in take], axis=0) & np.all([np.ones(len(q), bool), *(inside(p, q) for p in bounds)], axis=0) & ~np.any([np.zeros(len(q), bool), *(inside(p, q) for p in drop)], axis=0)
        parts = []
        for island in region([*take, *drop, *bounds], keep):
            if len(island) == 1 and options.get("gap", 0.0028) > 0 and thickness(island[0]) < 0.008:
                continue  # what is left of a strip beside a door edge, eaten up by the gaps
            loops = [self.segments(dom.lift(q), kind if isinstance(kind, str) else kind[min(i, 1)]) for i, q in enumerate(island)]
            parts.append(panel(self.skin, loops, h or self.h, rows, dom, unfold=True, **options))
        return join(parts) if parts else None

    def segments(self, p, kind):
        """Closed 3D line -> pieces between its corners, those on the centre line marked."""
        p = p[np.linalg.norm(p - np.roll(p, 1, 0), axis=1) > 2e-4]
        n = len(p)
        centre = np.abs(p[:, 0]) < 6e-4
        near = np.abs(p[:, 0]) < 4e-3  # the lift may leave the centre line a little where the skin is creased
        centre |= near & np.roll(centre, 1) & (np.roll(centre, -1) | np.roll(centre, -2)) & (np.abs(e_x(p)) < 0.5)
        on = centre & np.roll(centre, -1)  # edge i -> i + 1
        e = np.roll(p, -1, 0) - p
        length = np.linalg.norm(e, axis=1)
        e = e / length[:, None]
        turn = np.arccos(np.clip(np.sum(e * np.roll(e, 1, 0), 1), -1, 1))
        tight = turn > (length + np.roll(length, 1)) / 2 / 0.07  # curve of less than 7 cm radius
        ends = set(np.nonzero((turn > 0.5) | (on != np.roll(on, 1)))[0])
        first = next((i for i in range(n) if not tight[i]), 0)
        run = []
        for i in [*range(first, n), *range(first + 1)]:
            if tight[i] and not on[i]:
                run.append(i)
                continue
            if len(run) > 1:  # a rounded corner keeps its start, its end and, if it is large or close, points between
                arc = turn[run].sum() > 0.35
                far = length[run].sum()
                count = 2 + (0 if Quality.far else 3 if Quality.rolled_edges else 2 if far > 0.045 else 1 if far > 0.03 else 0)
                ends |= {run[int(round(k))] for k in np.linspace(0, len(run) - 1, count)} if arc else set()
            run = []
        ends = np.array(sorted(ends), int)
        if len(ends) < 2:
            ends = np.array([0, n // 2])
        # an edge that crosses a fold gets a point whenever the skin has turned by 25 degrees
        normal, more = self.skin.normal(p), []
        for a, b in zip(ends, np.roll(ends, -1)):
            last, ids = a, np.arange(a, b if b > a else b + n) % n
            for i in ids if not on[a] and not Quality.far else ():
                if normal[i] @ normal[last] < 0.906:
                    more.append(i)
                    last = i
        ends = np.array(sorted({*ends.tolist(), *more}), int)
        out = []
        for a, b in zip(ends, np.roll(ends, -1)):
            ids = np.arange(a, b + 1 if b > a else b + n + 1) % n
            q = p[ids]
            if any(np.linalg.norm(q[len(q) // 2] - s, axis=1).min() < 1e-3 for s in self.seams):
                # both sheets get their corners at the same points of the seam
                stations = self.seams[0][:: max(int(self.h * 0.8 / 0.004), 1)]
                at = [i for i in range(1, len(q) - 1) if np.linalg.norm(stations - q[i], axis=1).min() < 2e-4]
                at = [0, *at, len(q) - 1]
                out += [(q[i : j + 1], "sym" if on[a] else "raw") for i, j in zip(at, at[1:])]
                continue
            if on[a]:
                q = q * [0, 1, 1]
            out.append((q, "sym" if on[a] else kind))
        return out

    def rows(self):
        """Lines that become mesh edges: folds of the design and rings around the wheel openings."""
        if self.lines is not None:
            return self.lines
        d, out = self.d, []
        fine = Quality.rolled_edges
        for view, points, offsets in getattr(d, "ROWS", []):
            q = np.asarray(points, float)
            for o in offsets:
                r = q + ([o, 0] if view == "top" else [0, o])
                p = getattr(self.skin, view)(r[:, 0], r[:, 1])
                p = p[~np.isnan(p[:, 0])]
                if len(p) > 1:
                    out.append(p)
        for low_view, low, high_view, high, *upright in getattr(d, "FOLDS", []):
            out += self.turning(self.lift(low_view, kit.path(low), "fold"), self.lift(high_view, kit.path(high), "fold"), bool(upright))
        for arch, wy in ((d.ARCH_FRONT, d.AXLE), (d.ARCH_REAR, -d.AXLE)):
            if arch is None:
                continue
            a = np.linspace(-0.2, np.pi + 0.2, 70)
            r = kit.arch_radius(a, *arch[1:])
            for o in (*((0.012, 0.030, 0.050) if fine else (0.012, 0.045)), *getattr(d, "ARCH_ROWS", ())):
                y, z = wy + (r + o) * np.cos(a), arch[0] + (r + o) * np.sin(a)
                ok = z > d.SILL_Z + 0.03
                out.append(self.skin.side(y[ok], z[ok]))
        self.lines = out
        return out

    def turning(self, low, high, upright=False):
        """Rows between two curves on the skin, one whenever the normal has turned by the angle in TURN.

        upright: the curves climb a pillar instead of running along the car, so they are compared at equal height.
        """
        turned = (lambda q: q[:, ::-1]) if upright else (lambda q: q)
        a, b = turned(self.skin.to_domain(low)), turned(self.skin.to_domain(high))
        a, b = a[np.argsort(a[:, 0])], b[np.argsort(b[:, 0])]
        t = np.linspace(max(a[0, 0], b[0, 0]), min(a[-1, 0], b[-1, 0]), 60)
        w = np.linspace(np.interp(t, *a.T), np.interp(t, *b.T), 70, axis=1)
        p = self.skin.lift(turned(np.stack([np.repeat(t, 70), w.ravel()], 1)))
        if np.isnan(p).any():
            raise ValueError(f"fold between {low[0].round(3).tolist()} and {high[0].round(3).tolist()}: both lines have to run along the car or around its corners, not across the roof")
        n = self.skin.normal(p).reshape(60, 70, 3)
        turn = np.arccos(np.clip(np.sum(n[:, 1:] * n[:, :-1], 2), -1, 1)) + 1e-4
        total = np.concatenate([np.zeros((60, 1)), np.cumsum(turn, 1)], 1)
        count = int(np.ceil(np.degrees(np.median(total[:, -1])) / TURN[0 if Quality.rolled_edges else 1]))
        share = np.array([0.02, *np.linspace(0, 1, count + 1)[1:-1], 0.98])
        rows = np.array([np.interp(share * q[-1], q, v) for q, v in zip(total, w)]).T
        fine = np.linspace(t[0], t[-1], 240)
        return [self.skin.lift(turned(np.stack([fine, np.interp(fine, t, r)], 1))) for r in rows]

    # -- parts -------------------------------------------------------------------------------------------------------------
    def openings(self):
        """Polygons that are taken out of the painted body."""
        d = self.d
        out = {"arches": self.wheels()}
        overlay = getattr(d, "OVERLAYS", ())
        for name, kind in self.kind.items():
            if name in overlay or kind == "plate" or kind == "chrome" or (kind == "paint" and Quality.far):
                continue
            out[name] = self.flat(name)
            if kind == "glass" and name in self.closed:
                out[name] = [grow(q, d.SEAL) for q in out[name]]
        if hasattr(d, "COWL"):
            out["cowl"] = [self._cowl()]
        if hasattr(d, "ROOF_PANEL"):
            out["roof"] = self.roof()
        return out

    def roof(self):
        """Middle of the roof, cut in the plan view: the unrolled plane has a cut there."""
        y1, x, y0 = self.d.ROOF_PANEL
        p = self.lift("top", path([(0, y1), (x, y1), (x, y0), (0, y0)], 0.004), "roof")
        self.seams = [p]
        q = self.skin.to_domain(p)
        return [np.array([*q, (q[-1, 0], FAR), (q[0, 0], FAR)])]

    def roof_panel(self, **options):
        """The sheet that closes the hole of `roof`, edge on edge."""
        dom = TiltDomain(self.skin, 0.0)
        self.roof()
        q = dom.to_domain(self.seams[0])
        q[[0, -1], 0] = 0.0
        return self.cut([dense(q)], [], self.h, dom, **options)

    def _cowl(self):
        p = self.lift("top", kit.path(self.d.COWL), "cowl")
        q = self.skin.to_domain(p)
        return dense(np.array([*q, (q[-1, 0], FAR), (q[0, 0], FAR)]))

    def hatches(self):
        """Lids that stand upright and carry a screen: cut in the unrolled plane, lined inside like a door."""
        return getattr(self.d, "HATCHES", ())

    def notched(self, name, domain=None):
        """Polygons that a lid leaves free around lamps it would otherwise cut through."""
        # measured in the unrolled plane for both sides of the seam; the tilted plane of a lid squeezes distances
        free = []
        for other, m, *down in getattr(self.d, "NOTCHES", {}).get(name, ()):
            for q in self.flat(other):
                free += [grow(q, m) - [0, s] for s in np.linspace(0, down[0] if down else 0, 4 if down else 1)]
        return [dense(domain.to_domain(self.skin.lift(q))) for q in free] if domain else free

    def body(self):
        o = self.openings()
        drop, back = [], []
        for name, polygons in o.items():
            free = self.notched(name)
            if free:
                back.append((polygons, free))
            else:
                drop += polygons
        shell = self.shell()
        h, rows = self.h, self.rows()
        if not back:
            m = self.cut([shell], drop, h, rows=rows, body_uv=self.uv, flange=0.020, max_error=self.error)
            return join([m, self.roof_panel(body_uv=self.uv, max_error=self.error)]) if o.get("roof") else m
        every = [shell, *drop, *(q for a, b in back for q in (*a, *b))]

        def keep(q):
            some = lambda ps: np.any([inside(p, q) for p in ps], axis=0)
            ok = inside(shell, q) & ~some(drop)
            for polygons, free in back:
                ok &= ~(some(polygons) & ~some(free))
            return ok

        parts = [panel(self.skin, [self.segments(self.skin.lift(q), "gap") for q in i], h, rows, body_uv=self.uv, flange=0.020, max_error=self.error, unfold=True) for i in region(every, keep)]
        return join(parts)

    def painted(self, name, more=()):
        """Door, lid or bumper with everything that is let into it cut out, and the polygons `more`."""
        domain = {"hood": self.lids["nose"], "trunk": self.lids["tail"]}.get(name)
        if name in self.hatches():
            domain = None
        take = self.flat(name, domain)
        drop = [*self.notched(name, domain), *more]
        if not domain:
            drop += self.wheels()
        for other, kind in self.kind.items():
            if other == name or other in getattr(self.d, "OVERLAYS", ()) or kind in ("gap", "plate", "chrome") or (kind == "paint" and Quality.far):
                continue
            if domain and other not in getattr(self.d, "IN_LIDS", ()):
                continue
            for q in self.flat(other, domain):
                q = grow(q, self.d.SEAL) if kind == "glass" and other in self.closed else q
                if any(inside(t, q).any() for t in take) and np.ptp(q, axis=0).prod() < max(np.ptp(t, axis=0).prod() for t in take):
                    drop.append(q)
        if name in self.ends:  # its line may run on below a lid, whose edge is the seam there
            drop += [q for lid in ("hood", "trunk") if lid in self.kind for q in self.flat(lid)]
        m = self.cut(take, drop, self.h, domain, self.rows(), body_uv=self.uv, flange=0.020, max_error=self.error)
        return m

    def windows(self):
        """{name: (glass, seal)} of the side windows, right side. The seal has a second sheet that only the cabin sees, else its inside is see-through."""
        out = {}
        for name in self.names("glass"):
            if name in self.closed:
                q = self.flat(name)
                wide = [grow(p, self.d.SEAL + 0.0015) for p in q]
                seal = None if Quality.far else self.cut(wide, q, self.h * 1.4, offset=-0.0015, flange=0.010, gap=0.0, kind=("open", "gap"))
                if seal:
                    seal = join([seal, self.cut(wide, q, self.h * INNER, offset=-0.0125, flange=0.0, gap=-0.004, kind="open").flip()])
                out[name] = (self.cut(wide if Quality.far else q, (), self.h * 1.8, offset=-0.008, flange=0.0, gap=-0.004), seal)
        return out

    def screens(self):
        """{name: (glass, printed border)} of windscreen and rear window, both halves."""
        out = {}
        for name in self.names("glass"):
            if name in self.chains:
                dom = self.lids["screen" if self.chains[name][0][1] > 0 else "back"]
                q = self._lid(name, dom)
                both = np.concatenate([q, (q * [-1, 1])[::-1][1:-1]])
                small = grow(both, -self.d.FRIT)
                inner = self.cut([dense(q)], [], self.h * 1.8, dom, offset=-0.005, flange=0.0, gap=0.004)
                right = region([dense(q), small], lambda p: inside(dense(q), p) & ~inside(small, p))

                def frame(under):  # the coarse print cuts the corners of the opening more than the sheet around it: with `under` it goes on below that
                    if not under:
                        return [self.segments(dom.lift(k), "gap") for k in right[0]]
                    wide, half = grow(both, under), np.array([(0.0, -9.0), (9.0, -9.0), (9.0, 9.0), (0.0, 9.0)])
                    more = region([wide, small, half], lambda p: inside(wide, p) & inside(half, p) & ~inside(small, p))
                    return [self.segments(dom.lift(k), "gap") for k in more[0]]

                under = 0.0 if Quality.rolled_edges else getattr(self.d, "FRIT_UNDER", 0.0)
                border = panel(self.skin, frame(under), self.h * 1.4, (), dom, offset=-0.003, flange=0.010)
                if not Quality.far:  # the same print seen from the cabin, below the glass
                    under = max(under, getattr(self.d, "FRIT_INSIDE", 0.0))
                    border = join([border, panel(self.skin, frame(under), self.h * INNER, (), dom, offset=-0.009, flange=0.0, gap=-0.004).flip()])
                out[name] = (inner.both(), border.both())
        return out

    def scuttle(self):
        """Black strip between bonnet and windscreen."""
        dom = TiltDomain(self.skin, 0.2)
        q = dom.to_domain(self.lift("top", kit.path(self.d.COWL), "cowl"))
        q[[0, -1], 0] = 0.0
        drop = [self._lid(n, dom) for n in ("hood", "glass_windshield")]
        sheet = lambda h, offset: self.cut([dense(q)], [dense(k) for k in drop], h, dom, offset=offset, flange=0.0, gap=-0.012).both()
        if Quality.far:
            return sheet(self.h, -0.010)
        return join([sheet(self.h, -0.010), sheet(self.h * INNER, -0.013).flip()])  # the second one is seen through rear window and windscreen

    def lining(self, h):
        """Inner side of roof, pillars and window frames, above the belt."""
        o = self.openings()
        doors = [n for n in o if n.startswith("door") or n in self.hatches()]
        m = self.cut([self.shell()], [q for n, qs in o.items() if n not in doors for q in qs], h, rows=self.rows(), max_error=40, flange=0, gap=-0.003, offset=-0.024).flip()
        if o.get("roof"):
            m = join([m, self.roof_panel(flange=0, offset=-0.024).flip()])
        c = m.v[m.f]
        s = self.skin
        front = max(s.front - 0.35, self.chains["glass_windshield"][0, 1] + 0.06)
        # every triangle that reaches above belt and parcel shelf, else its lower edge is a row of teeth with daylight between them
        low = min([self.d.CABIN["belt"], *self.d.CABIN.get("bench", ())[4:]]) - 0.02
        # where the rear screen meets the body, or what the design says if REAR is the upper end of a long slope
        end = getattr(self.d, "LINED", self.d.REAR[0] + 0.02 if getattr(self.d, "REAR", None) and not self.hatches() else None)
        keep = (c[:, :, 2].max(1) > low) & (c[:, :, 1].max(1) < front) & (c[:, :, 1].min(1) > end if end else True)
        # the lowest ones may not cut the corner of a hollow shoulder; the side trim stands behind them
        mid = np.concatenate([c[:, None].mean(2), (c + np.roll(c, 1, 1)) / 2], 1)
        proud = self.skin.F(*mid.reshape(-1, 3).T).reshape(-1, 4).max(1) > -0.004
        keep &= ~(proud & (c[:, :, 2].min(1) <= self.d.CABIN["belt"] - 0.05))
        m.f = m.f[keep]
        return m.both()

    def inner(self, name, belt, offset, h):
        """Inner panel of a door below the belt."""
        y = np.linspace(self.skin.front - 0.05, self.skin.rear + 0.05, 80)
        a, b = self.skin.side(y, 0 * y + belt), self.skin.side(y, 0 * y + 0.05)
        ok = ~np.isnan(a[:, 0]) & ~np.isnan(b[:, 0])
        low = dense(self.skin.to_domain(np.concatenate([a[ok], b[ok][::-1]])))
        q, wheels = self.flat(name)[0], self.wheels()
        islands = region([q, low, *wheels], lambda p: inside(q, p) & inside(low, p) & ~np.any([inside(w, p) for w in wheels], axis=0))
        loops = [self.segments(self.skin.lift(k), "gap") for k in islands[0]]
        return panel(self.skin, loops, h, offset=-offset, flange=0, gap=0.010).flip()

    def overlay(self, name, height, h=None, flange=0.008):
        """Part that is glued on, split where it crosses a door edge: {"" or door name: mesh}."""
        q = self.flat(name)
        doors = {n: self.flat(n) for n in self.names("gap") if n.startswith("door") and not Quality.far}
        out = {}
        for door, line in doors.items():
            if any(inside(line[0], p).any() for p in q):
                keep = lambda x, line=line: np.any([inside(p, x) for p in q], axis=0) & inside(line[0], x)
                out[door] = self.islands([*q, *line], keep, h, height, flange)
        out[""] = self.cut(q, [p for line in doors.values() for p in line], h, offset=height, flange=flange + height, gap=0.002)
        return {k: m for k, m in out.items() if m is not None}

    def islands(self, polygons, keep, h, offset, flange, gap=0.002):
        # a crumb of a corner, cut off between two lamps, is dropped
        crumb = lambda i: len(i) == 1 and np.ptp(i[0], axis=0).max() < 0.014
        parts = [panel(self.skin, [self.segments(self.skin.lift(q), "gap") for q in i], h or self.h, offset=offset, flange=flange + max(offset, 0), gap=gap, unfold=True) for i in region(polygons, keep) if not crumb(i)]
        return join(parts) if parts else None

    def at(self, name):
        """Middle of an outline on the skin and the normal there."""
        p = self.closed[name][0] if name in self.closed else self.chains[name]
        c = (p.min(0) + p.max(0)) / 2
        q = self.skin.lift(self.skin.to_domain(c[None]))
        return q[0], self.skin.normal(q)[0]


def border(p, h=0.02):
    """Closed 3D line resampled for lamp walls."""
    return resample(np.concatenate([p, p[:1]]), h, 1.0)[:-1]


def exterior(design, h):
    """({name: (material, mesh)}, cutter) of everything that lies in the skin."""
    c = Cutter(design, h)
    parts = {"body": ("paint", c.body().both())}
    for name in c.names("gap"):
        m = c.painted(name)
        if name in ("hood", "trunk") or name.startswith("bumper"):
            parts[name] = ("paint", m.both())
        else:
            parts[name] = ("paint", m)
            parts[name[:-1] + "L"] = ("paint", m.mirror())
    for name in c.names("black_trim"):
        if name.startswith("bumper"):
            parts[name] = ("black_trim", c.painted(name).both())
    seals = []
    for name, (glass, seal) in c.windows().items():
        if name.endswith("_R"):
            parts[name], parts[name[:-1] + "L"] = ("glass", glass), ("glass", glass.mirror())
        else:
            parts[name] = ("glass", glass.both())
        seals.append(seal.both() if seal else None)
    for name, (glass, rim) in c.screens().items():
        parts[name] = ("glass", glass)
        seals.append(rim)
    if hasattr(design, "COWL"):
        seals.append(c.scuttle())
    parts["body_trim"] = ("black_trim", join(seals))
    return parts, c
