"""The Shiranami Isoshigi: an open car without doors, screens and front wheel openings, so it has an assembly of its own.

Panels, lamps, wheels, rear liners and the steering wheel come from the shared scripts. Here are the wave with its hoop, the front wings that turn
with the wheels, arms, blade, rear wing, the bare tub and the list of parts. All numbers of the outer shape come from the design file.
"""

import numpy as np

import cabin as room
import cockpit
import designs.kit as kit
import designs.shiranami_isoshigi as D
import details
from cabin import cushion, outward, tick
from cabin_styles import plates_both
from car import LODS, hubs, tire_sizes
from carkit.mesh import Mesh, Quality, inside, join, lathe, loft, rbox, resample, tube, unit
from exterior import Cutter, dense, grow

ZERO = np.zeros(3)
# Collision, stations (y, half width, lowest, highest point): the slim tub, a slab over each pair of wheels, the wave behind the heads
HULLS = {
    "nose": [(1.74, 0.21, 0.14, 0.36), (1.45, 0.27, 0.14, 0.45)],
    "front": [(1.45, 0.27, 0.14, 0.45), (0.72, 0.39, 0.14, 0.56)],
    "front_wings": [(1.45, 0.85, 0.56, 0.62), (0.80, 0.85, 0.56, 0.62)],
    "centre": [(0.72, 0.40, 0.12, 0.58), (-0.78, 0.68, 0.12, 0.62)],
    "rear": [(-0.78, 0.50, 0.14, 0.66), (-1.62, 0.50, 0.20, 0.72)],
    "rear_wings": [(-0.78, 0.84, 0.62, 0.68), (-1.62, 0.84, 0.62, 0.78)],
    "tail": [(-1.62, 0.80, 0.20, 0.78), (-1.77, 0.62, 0.30, 0.72)],
    "hoop": [(-0.42, 0.44, 0.62, 1.03), (-0.80, 0.44, 0.62, 0.70)],
}


def fine():
    return Quality.rolled_edges


def pick(lod0, lod1, lod2):
    return lod2 if Quality.far else lod0 if fine() else lod1


def solid(m):
    """The mesh with its faces outside: tubes without lids do not know by themselves which side that is."""
    v = m.v - m.v.mean(0)
    return m if np.sum(v[m.f[:, 0]] * np.cross(v[m.f[:, 1]], v[m.f[:, 2]])) > 0 else m.flip()


# -- shapes that are not cut out of the tub ------------------------------------------------------------------------------------
def gradient(f, p, e=4e-4):
    q = np.abs(p) * [1, 0, 0] + p * [0, 1, 1]
    g = np.stack([f(*(q + d).T) - f(*(q - d).T) for d in np.eye(3) * e], 1) / (2 * e)
    return g * np.where(p[:, :1] < 0, [-1, 1, 1], [1, 1, 1])


def settle(p, f, steps=12):
    """Points moved onto f = 0 along its gradient."""
    for _ in range(steps):
        g = gradient(f, p)
        d = f(np.abs(p[:, 0]), p[:, 1], p[:, 2]) / np.maximum(np.sum(g * g, 1), 0.05)
        p = p - g * np.clip(d, -0.02, 0.02)[:, None]
    return p


def sheet(grid, f, keep=None):
    """Rows of points as one smooth mesh whose normals come from f; triangles that turned over or fail `keep` are left out."""
    rows, columns = grid.shape[:2]
    v, a = grid.reshape(-1, 3), np.arange(rows * columns).reshape(rows, columns)
    p, q, r, s = (a[i:rows - 1 + i, j:columns - 1 + j].ravel() for i, j in ((0, 0), (0, 1), (1, 1), (1, 0)))
    short = np.linalg.norm(v[p] - v[r], axis=1) <= np.linalg.norm(v[q] - v[s], axis=1)  # the shorter diagonal
    t = np.where(short[:, None], np.stack([p, q, r], 1), np.stack([p, q, s], 1))
    u = np.where(short[:, None], np.stack([p, r, s], 1), np.stack([q, r, s], 1))
    t = np.concatenate([t, u])
    n = unit(gradient(f, v))
    if keep is not None:
        t = t[keep(v[t])]
    cross = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
    side = np.sum(cross * n[t].sum(1), 1)
    t = np.where((side < 0)[:, None], t[:, ::-1], t)[np.linalg.norm(cross, axis=1) > 1e-8]
    return Mesh(v, t, n)


def fin():
    """Back of the wave. Ribs run from its front edge, which is the line of the hoop, back over the flanks to the ridge; it stands in the deck
    without a seam: where it leaves the deck both have the same normals."""
    ribs, across = pick(26, 17, 7), pick(5, 4, 2)
    along = pick(26, 16, 6)
    t = np.linspace(0, 1, ribs)
    z = 0.668 + (1.030 - 0.668) * t
    front = np.stack([D.HOOP_Y(z) - 0.004, z], 1)
    y = -1.660 + (-0.452 + 1.660) * (1 - (1 - t) ** 1.5)
    back = np.stack([y, D.WAVE_BACK(y)], 1)
    wide = lambda h: 0.085 + 0.20 * np.maximum(1.05 - h, 0)
    grid = []
    for (y0, z0), (y1, z1) in zip(front, back):
        u = np.linspace(0, 1, along) ** 1.25
        ys, zs = y0 + (y1 - y0) * u, z0 + (z1 - z0) * u
        row = [(wide(z0) * k, y0, z0) for k in np.linspace(0, 0.92, across)] + [(wide(h), a, h) for a, h in zip(ys, zs)] + [(wide(z1) * k, y1, z1) for k in np.linspace(0.90, 0, across + 1)]
        grid.append(row)
    g = np.array(grid)
    g = settle(g.reshape(-1, 3), D.wave).reshape(g.shape)
    for _ in range(6):  # evened out where the ribs crowd in the curve between deck and fin, else some triangles fold
        g[1:-1, 1:-1] = 0.5 * g[1:-1, 1:-1] + 0.125 * (g[2:, 1:-1] + g[:-2, 1:-1] + g[1:-1, 2:] + g[1:-1, :-2])
        g = settle(g.reshape(-1, 3), D.wave, 4).reshape(g.shape)
    g[:, [0, -1], 0] = 0.0
    proud = lambda c: D.closed(c[..., 0], c[..., 1], c[..., 2]).max(1) > 0.0012
    clear = lambda c: (D.hoop(c[..., 0], c[..., 1], c[..., 2]) > -0.006).any(1)  # not what ends inside the tube
    m = sheet(g, D.wave, lambda c: proud(c) & clear(c))
    # a short skirt from the open edge into the deck, else a dark line runs around the foot at the coarser levels
    e = np.concatenate([m.f[:, [0, 1]], m.f[:, [1, 2]], m.f[:, [2, 0]]])
    _, at, users = np.unique(np.sort(e, 1), axis=0, return_index=True, return_counts=True)
    e = e[at[users == 1]]
    e = e[(np.abs(m.v[e][:, :, 0]).max(1) > 1e-6) & (m.v[e][:, :, 2].max(1) < 0.80)]
    top = m.v[e]
    foot = top - [0, 0, 0.012]
    k = 4 * np.arange(len(e))[:, None]
    f = np.concatenate([k + [1, 0, 2], k + [1, 2, 3]])
    v = np.concatenate([top, foot], 1).reshape(-1, 3)
    face = unit(np.cross(top[:, 0] - top[:, 1], foot[:, 0] - top[:, 1]))
    skirt = Mesh(v, f, unit(np.concatenate([m.n[e], m.n[e]], 1).reshape(-1, 3) + 0.7 * np.repeat(face, 4, 0)))
    return join([m, skirt]).both()


def hoop():
    """The tube of the wave, from the deck over the heads and back: rings that follow D.hoop exactly, which leans forwards the more the higher it is."""
    half, top, r = D.HOOP
    a = np.linspace(0, np.pi / 2, 721)
    flat = np.stack([half * np.cos(a) ** (2 / 3.2), 0 * a, 0.55 + (top - 0.55) * np.sin(a) ** (2 / 3.2)], 1)
    line = flat + np.stack([0 * a, D.HOOP_Y(flat[:, 2]), 0 * a], 1)
    p = resample(line, pick(0.030, 0.042, 0.13), 1.0)
    x, z = p[:, 0], p[:, 2]
    scale = min(half, top - 0.55)
    ring = lambda x, z: (np.abs(x / half) ** 3.2 + (np.maximum(z - 0.55, 0) / (top - 0.55)) ** 3.2) ** (1 / 3.2) * scale - scale
    around = np.linspace(0, 2 * np.pi, pick(18, 12, 6) + 1)[:-1]
    grid = []
    for q in around:
        want, u, v = r * np.cos(q), x.copy(), z.copy()
        for _ in range(12):  # along the gradient of the outline until the distance is right
            gx, gz = (ring(u + 1e-5, v) - ring(u - 1e-5, v)) / 2e-5, (ring(u, v + 1e-5) - ring(u, v - 1e-5)) / 2e-5
            d = (ring(u, v) - want) / (gx * gx + gz * gz)
            u, v = u - gx * d, v - gz * d
        u[-1] = 0.0
        grid.append(np.stack([u, D.HOOP_Y(kit.smin(v, top, 0.02)) + r * np.sin(q) / 0.8, v], 1))
    foot = np.array(grid)[:, 0]
    grid = np.array([*grid, grid[0]])
    n = np.arange(len(foot))
    lid = Mesh(foot, np.stack([0 * n[1:-1], n[1:-1], n[2:]], 1), np.tile([0, 0, -1.0], (len(foot), 1)))
    if np.cross(foot[1] - foot[0], foot[2] - foot[0])[2] > 0:
        lid.f = lid.f[:, ::-1]
    arch = sheet(np.concatenate([grid[:, :-1], grid[:, ::-1] * [-1, 1, 1]], 1), lambda x, y, z: np.sqrt(ring(x, z) ** 2 + ((y - D.HOOP_Y(kit.smin(z, top, 0.02))) * 0.80) ** 2) - r)
    return join([arch, lid, lid.mirror()])


def slab(rings):
    """Closed loft of rings that hold an upper line and the lower one backwards; the ends are strips between the two, as they are not convex."""
    rings = np.asarray(rings, float)
    side = loft(rings, True, False, 40)
    n = rings.shape[1] // 2
    if np.sum(side.v[side.f[:, 0]] * np.cross(side.v[side.f[:, 1]], side.v[side.f[:, 2]])) < 0:
        side = side.flip()
    ends = [loft([rings[i][:n], rings[i][n:][::-1]], False, False, 40, rings[i].mean(0) - rings[j].mean(0)) for i, j in ((0, 1), (-1, -2))]
    return join([side, *ends])


def blade(stations, thick):
    """Closed wing: stations of (x, y front, y rear, height as a function of y)."""
    u = np.array(pick((0, 0.02, 0.06, 0.15, 0.31, 0.5, 0.69, 0.85, 0.96, 1), (0, 0.03, 0.14, 0.38, 0.60, 0.80, 0.95, 1), (0, 0.5, 1)))
    rings = []
    for x, y1, y0, z in stations:
        y = y1 + (y0 - y1) * u
        t = thick * np.minimum(1, np.sqrt(np.maximum(1 - (2 * u - 1) ** 4, 0)) + 0.35)
        rings.append([(x, a, z(a) + b) for a, b in zip(y, t)] + [(x, a, z(a) - b) for a, b in zip(y[::-1], t[::-1])])
    return slab(rings)


def rear_wing():
    y0, z0, half, chord, curl = D.WING
    y1 = y0 + 0.02
    x = np.linspace(-1, 1, pick(17, 9, 5)) * half
    wing = blade([(a, y1, y1 - chord, lambda y, a=a: z0 + curl * np.clip((y0 - y) / chord, 0, 1) ** 2 - 0.030 * (abs(a) / half) ** 4) for a in x], 0.010)
    out = [wing]
    for s in (-1, 1):
        rows = []
        for z in (0.69, 0.78, z0 + 0.012):
            y = -1.600 - 0.35 * (z - 0.70)
            # a slim section, blunt in front
            rows.append([(s * 0.330 + b * 0.008, y + a * 0.065, z) for a, b in ((1.0, 0.0), (0.80, 0.9), (0.2, 1.0), (-1.0, 0.25), (-1.0, -0.25), (0.2, -1.0), (0.80, -0.9))])
        out.append(outward(loft(rows, True, True, 50)))
    return join(out)


def foil():
    """Blade below the nose, slightly swept."""
    (_, y, z), (half, deep, thick) = D.FOIL
    x = np.linspace(-1, 1, pick(13, 7, 5)) * half
    return blade([(a, y - 0.12 * a * a + deep, y - 0.12 * a * a - deep, lambda q: z + 0 * q) for a in x], thick)


def front_wing():
    """Wing of the right front wheel in the place it has straight ahead: a breaking wave as section, drawn out to a point behind the wheel."""
    k, r, hub = D.CYCLE, D.TIRE_FRONT[0], np.array([D.TRACK_F / 2, D.AXLE, D.TIRE_FRONT[0]])
    half, mid = k["width"] / 2, r + k["gap"] + k["sheet"] / 2
    u = np.array(pick((-0.97, -0.75, -0.45, -0.15, 0.10, 0.30, 0.45, 0.60, 0.75, 0.88, 0.97), (-0.96, -0.55, -0.10, 0.25, 0.45, 0.70, 0.96), (-0.96, 0.2, 0.5, 0.96)))
    crest = lambda w: k["crest"] * (kit.step(-1.0, 0.35, w) - 1.35 * kit.step(0.35, 1.0, w))
    rings = []

    def ring(middle, out, shift, wide, squeeze, thick):
        a = np.concatenate([u, u[::-1]])
        side = np.concatenate([np.full(len(u), 1.0), np.full(len(u), -1.0)])
        edge = np.where(np.abs(a) > 0.95, 0.35, 1.0)  # rounded edges
        x = shift + a * wide * np.where(np.abs(a) > 0.95, 1 / 0.97, 1)
        up = crest(x / half) * squeeze + side * thick * edge
        rings.append(hub + middle + np.outer(x, [1, 0, 0]) + np.outer(up, out))

    for a in np.radians(np.linspace(k["from"], k["to"], pick(22, 10, 6))):
        out = np.array([0, np.cos(a), np.sin(a)])
        first = len(rings) == 0
        ring(out * mid, out, 0.0, half, 1.0, k["sheet"] * (0.6 if first else 1.0))
    y0, z0, _ = D.wing_root()
    a = np.radians(k["to"])
    out = np.array([0, np.cos(a), np.sin(a)])
    for s in np.linspace(0, 1, pick(13, 7, 5))[1:]:
        s = s if s < 1 else 0.992
        y = y0 + (D.WING_TAIL[0] - y0) * s
        _, z, shift, wide = (float(q) for q in D.wing_tail(y))
        b = float(kit.step(0.0, 0.35, s))
        ring(np.array([0, y, z]) - hub * [0, 1, 1], out * (1 - b) + np.array([0, 0, 1.22]) * b, shift, wide, (1 - s) ** 2, k["sheet"] * (1 - 0.62 * s * s))
    return slab(rings)


def wing_stays():
    """The upright inside the front wheel and two bent tubes from it around the shoulder of the tire to the wing; they turn and rise with the wheel."""
    hub, out = np.array([D.TRACK_F / 2, D.AXLE, D.TIRE_FRONT[0]]), []
    for path in D.STAYS:
        k = np.array(path)
        t = np.linspace(0, len(k) - 1, pick(17, 9, 5))
        lat, r, a = (np.interp(t, range(len(k)), q) for q in k.T)
        a = np.radians(a)
        out.append(tube(hub + np.stack([-lat, r * np.cos(a), r * np.sin(a)], 1), 0.0060, pick(8, 9, 4), True, 60))
    out.append(outward(lathe([(-0.060, 0.0), (-0.060, 0.072), (-0.050, 0.080), (-0.050, 0.0)], pick(24, 28, 10), "x", 40)).move(*hub))
    far, near, rows = D.UPRIGHT
    rings, n = [], pick(17, 9, 5)
    for z, half in rows:
        a = np.radians(np.linspace(-half, half, n))
        rings.append([hub + [-far * np.cos(b), far * np.sin(b), z] for b in a] + [hub + [-near * np.cos(b), near * np.sin(b), z] for b in a[::-1]])
    out.append(slab(rings))
    out.append(outward(lathe([(-near - 0.005, 0.0), (-near - 0.005, 0.036), (-0.055, 0.050), (-0.055, 0.0)], pick(24, 16, 8), "x", 40)).move(*hub))
    return join(out)


def rod_root(a, e, r):
    """Where a rod begins: so deep in the tub that its whole end stands at least 8 mm inside the skin."""
    s = unit(np.cross(e, [0, 0, 1.0]))
    t = np.linspace(0, 2 * np.pi, 24)
    rim = r * (np.outer(np.cos(t), s) + np.outer(np.sin(t), np.cross(s, e)))
    for deep in np.arange(0.045, 0.121, 0.005):
        if D.closed(*(a - e * deep + rim).T).max() < -0.008:
            return a - e * deep
    raise ValueError(f"arm from {a.tolist()}: its inner end does not get into the tub")


def arms():
    """Wishbones and push rod between tub and front wheel, with boots at the tub and joints at the wheel."""
    out = []
    for i, (a, b) in enumerate(D.RODS):
        a, b = np.array(a, float), np.array(b, float)
        e = (b - a) / np.linalg.norm(b - a)
        r = 0.0085 if i < 4 else 0.0095
        root = rod_root(a, e, r)
        out.append(tube([root, b], r, pick(10, 13, 4), True, 60))
        if not Quality.far:
            out.append(tube([b - e * 0.030, b - e * 0.012, b], [r, r * 1.15, r * 1.15], pick(10, 13, 4), True, 50))
    return join(out).both()


# -- fittings --------------------------------------------------------------------------------------------------------------------
def round_lamp(c, name):
    """Round lamp: bright ring, deep bowl, one lens, clear cover."""
    q = c.flat(name)[0]
    if Quality.far:
        return {"light": c.cut([q], (), offset=-0.004, flange=0, gap=0)}
    d = getattr(D, "LAMP_DEPTH", 0.05)
    ring, bowl, lens = (grow(q, -m) for m in (0.007, 0.009, 0.020))
    return {
        "frame": c.cut([q], [ring], offset=0.0035, flange=0.014, gap=0.0004),
        "glass": c.cut([ring], (), c.h, offset=-0.003, flange=0, gap=0.0),
        "chrome": join([details.tub(c, bowl, 0.002, d, 0.20), c.cut([bowl], (), c.h, offset=-d + 0.002, flange=0, gap=0.004)]),
        "light": c.cut([lens], (), 0.02, offset=-0.014, flange=0.020, gap=0.0004),
    }


def mesh_bars(c):
    """Upright and level bars in the black opening of the tail."""
    if Quality.far:
        return None
    p = np.array(kit.path(next(f[3] for f in D.FEATURES if f[0] == "rear_mesh")))
    opening = np.concatenate([p, p[::-1] * [-1, 1]])
    out, r, sides = [], 0.0042, pick(6, 6, 3)

    def bar(x, z, count, up):
        """From edge to edge of the opening, a little behind the skin."""
        ok = np.nonzero(inside(opening, np.stack([x, z], 1)))[0]
        if len(ok) < 2:
            return
        k = np.linspace(ok[0], ok[-1], count).astype(int)
        q = c.skin.tail(np.abs(x[k]), z[k])
        q[:, 0] = x[k]
        out.append(tube(q + [0, 0.016, 0], r, sides, True, 60, 1.0, up))

    z0, z1 = p[:, 1].min(), p[:, 1].max()
    for z in np.linspace(z0, z1, 6)[1:-1]:
        x = np.linspace(-0.7, 0.7, 1401)
        bar(x, 0 * x + z, pick(13, 9, 5), (0, 0, 1))
    for x in np.linspace(-0.585, 0.585, pick(20, 14, 5)):
        z = np.linspace(z0 - 0.01, z1 + 0.01, 401)
        bar(0 * z + x, z, 4, (0, 1, 0))
    return join(out)


def deflector():
    """Clear low pane in front of the cockpit, held by a black foot. (glass, black)"""
    y0, z0, h = D.SCREEN
    x = np.linspace(-0.43, 0.43, pick(17, 11, 7))
    deck = D.BASE_SKIN
    foot = np.array([[a, y0 - 0.35 * a * a, 0] for a in x])
    foot[:, 2] = deck.top(np.abs(x), foot[:, 1])[:, 2]
    top = z0 + h - 0.20 * x**2
    at = lambda z: np.stack([x, y0 - 0.55 * (z - z0) - 0.35 * x**2, z], 1)
    low = at(foot[:, 2])
    low[:, 2] = deck.top(np.abs(x), low[:, 1])[:, 2]
    rows = [low - [0, 0, 0.004], at(low[:, 2] + (top - low[:, 2]) * 0.5), at(top)]
    pane = loft(rows, False, False, 40, (0, 1, 0.5))
    if Quality.far:
        return plates_both(pane, 0.004), None
    edge = np.concatenate([rows[2], [rows[1][-1], rows[0][-1]]])
    edge = np.concatenate([[rows[0][0], rows[1][0]], edge])
    black = [tube(edge, 0.0045, pick(6, 6, 4), True, 60), tube(low + [0, 0, 0.002], 0.009, pick(8, 8, 4), True, 60)]
    return plates_both(pane, 0.004), join(black)


def mirrors(c):
    """(housing, glass, stalk, pivot) of the right mirror."""
    shell, glass, _, _ = details.mirror_box(c, D.MIRROR[:3], D.MIRROR[3], False)
    a, b = (np.array(q, float) for q in D.STALKS[0])
    n = c.skin.normal(a)[0]
    end = b + (b - a) * 0.10
    stalk = join([tube([a - (b - a) * 0.06, b, end], 0.0065, pick(8, 8, 4), True, 50), outward(lathe([(-0.004, 0.020), (0.004, 0.018), (0.007, 0.008), (0.007, 0.0)], 16, "z", 40)).move(*(a + n * 0.002))])
    return shell, glass, stalk, a


# -- below -------------------------------------------------------------------------------------------------------------------------
def floor_reach():
    """Distance of the foot of the rear liners from the hub, along the car."""
    return float((kit.arch_radius(np.radians(-32), *D.ARCH_REAR[1:]) + details.LINER) * np.cos(np.radians(32)))


def floor_cover(c):
    """Flat floor over the whole length, as wide as the body and between the rear wheels as wide as their liners allow."""
    u = np.array(sorted(D.UNDER))
    z = lambda y: np.interp(y, u[:, 0], u[:, 1]) + 0.004
    x, wall = np.linspace(0, 1.0, 1001), details.liner_wall(D, False) + 0.004
    reach = floor_reach()
    ends = [float(v(0.0, z(s * 9))[0, 1]) - s * details.INSET for s, v in ((-1, c.skin.tail), (1, c.skin.nose))]
    for _ in range(8):
        ends = [float(v(0.0, z(e))[0, 1]) - s * details.INSET for e, s, v in zip(ends, (-1, 1), (c.skin.tail, c.skin.nose))]
    y0, y1 = ends
    n = pick(9, 7, 4)
    y = np.unique(np.concatenate([
        y0 + (-D.AXLE - reach - y0) * np.linspace(0, 1, n) ** 2, [-D.AXLE - reach + 0.001, -D.AXLE + reach - 0.001], np.linspace(-D.AXLE + reach, 1.55, pick(16, 11, 6)), y1 + (1.55 - y1) * np.linspace(0, 1, n) ** 2,
    ]))
    rows = []
    for a in y:
        free = D.closed(x, 0 * x + a, 0 * x + z(a)) < -details.INSET
        half = x[free].max() if free.any() else 0.02
        if abs(a + D.AXLE) < reach - 0.0005:
            half = min(half, wall)
        rows.append([(q * half, a, z(a)) for q in (-1, 0, 1)])
    return [loft(rows, False, False, 40, (0, 0, -1)), loft(rows, False, False, 40, (0, 0, 1)).offset(0.0015)]


def arch_lip(c):
    """Strip from the folded edge of a rear opening out to its liner, which stands LINER further away: else one sees the flank from behind between them.
    From the sill in front of the wheel over the top to the plate behind it."""
    _, a, b, n = D.ARCH_REAR
    zc = D.ARCH_REAR[0]
    t = np.radians(np.linspace(-34, 172, pick(36, 20, 8)))
    rows = []
    begin = np.interp(np.degrees(t), (10, 30, 60, 150, 172), (-0.003, 0.0, 0.004, 0.004, 0.0))  # laps over the fold, over the tire it stays behind it
    for more in (begin, details.LINER + 0.010):  # ends behind the liner
        r = kit.arch_radius(t, a, b, n) + more
        y, z = r * np.cos(t), zc + r * np.sin(t)
        rows.append([y - D.AXLE, z])
    (y0, z0), (y1, z1) = rows
    low = t < 0  # level strips there, down to the floor cover; below the corner of the opening its edge is upright
    at = np.arcsin(np.clip((np.maximum(z1[low], 0.12) - zc) / b, -1, 1))
    y0[low], z0[low] = a * np.cos(at) + begin[low] - D.AXLE, z1[low]
    p, q = (c.skin.side(y, z) for y, z in ((y0, z0), (y1, z1)))
    p, q = (v - c.skin.normal(v) * deep for v, deep in ((p, 0.023), (q, 0.013)))  # the fold is 20 mm deep, the liner ends 12 mm below the skin
    return plates_both(loft([p, q], False, False, 60, (-1, 0, 0)), 0.002).both()


# -- cockpit ----------------------------------------------------------------------------------------------------------------------
def rim_half(y):
    p = np.array(D.RIM)
    p = p[(p[:, 1] < 0.30) & (p[:, 1] > -0.52)][::-1]
    return np.interp(y, p[:, 1], p[:, 0])


def inner_wall(c, y):
    """x of the inner side of the tub: below the edge of the cockpit, in front of it close to the skin."""
    skin = c.skin.side(y, 0 * y + 0.13)[:, 0] - 0.026  # clear of the folded edges of the panels
    t = kit.step(0.26, 0.52, y)
    return np.minimum((rim_half(y) + 0.004) * (1 - t) + skin * t, skin)


def tub(c):
    """Bare sheet metal: walls, floor and bulkheads, seen from inside only. (dark, black, chrome)"""
    k = D.CABIN
    low, y0, y1 = k["floor"], k["back"], k["front"]
    y = np.unique([*np.linspace(y0, y1, pick(22, 13, 5)), 0.30, 0.44])
    x = inner_wall(c, y)
    top = c.skin.top(x - 0.004, y)[:, 2] - 0.010
    dark, black, chrome = [], [], []
    wall = [[(a, b, low + (h - low) * t) for t in np.linspace(0, 1, pick(4, 3, 2))] for a, b, h in zip(x, y, top)]
    dark.append(loft(wall, False, False, 30, (-1, 0, 0)).both())
    dark.append(loft([[(-a, b, low), (0, b, low), (a, b, low)] for a, b in zip(x, y)], False, False, 30, (0, 0, 1)))
    for i, s in ((0, 1), (-1, -1)):  # bulkheads behind the seats and in front of the pedals
        q = np.linspace(-1, 1, 9) * (x[i] + 0.004)
        h = c.skin.top(np.abs(q), 0 * q + y[i])[:, 2] - 0.010
        dark.append(loft([[(a, y[i], low - 0.002), (a, y[i], b)] for a, b in zip(q, h)], False, False, 30, (0, s, 0)))
    if Quality.far:
        return dark, black, chrome
    # underside of the deck in front of the opening, else one looks past the rim at the back of the painted sheet
    u = np.linspace(D.RIM[0][1] + 0.012, y1, pick(12, 7, 3))
    wide = inner_wall(c, u) + 0.004
    across = np.linspace(-1, 1, pick(13, 9, 5))
    dark.append(loft([[(a, b, h) for a, h in zip(across * w, c.skin.top(np.abs(across * w), 0 * across + b)[:, 2] - 0.010)] for b, w in zip(u, wide)], False, False, 40, (0, 0, -1)))
    # rubber edge around the opening
    r = np.array(D.RIM)
    edge = np.concatenate([r, r[::-1][1:-1] * [-1, 1]])
    ring = np.concatenate([edge, edge[:1]])
    p = c.skin.top(np.abs(ring[:, 0]), ring[:, 1]) * [1, 1, 1]
    p[:, 0] = ring[:, 0]
    p = resample(p, pick(0.040, 0.085, 0.2), 1.2)[:-1]
    t = unit(np.roll(p, -1, 0) - np.roll(p, 1, 0))
    n = np.array([0, 0, 1.0])
    s = unit(np.cross(t, n))
    a = np.linspace(0, 2 * np.pi, pick(8, 6, 4), endpoint=False)
    rings = [[q - [0, 0, 0.003] + 0.0095 * (np.cos(w) * u + np.sin(w) * n) for w in a] for q, u in zip(p, s)]
    rings.append(rings[0])
    m = loft(rings, True, False, 70)
    black.append(solid(m))
    # tubes along the walls, weld beads in the corners, bolt heads
    side = lambda u, z, d=0.016: (float(inner_wall(c, np.array([u]))[0]) - d, u, z)
    sides = pick(8, 7, 4)
    for line in ([side(-0.60, 0.42), side(-0.10, 0.30), side(0.36, 0.42)], [side(-0.60, 0.150), side(-0.10, 0.28), side(0.40, 0.150)], [side(-0.60, 0.150), side(0.0, 0.140), side(0.45, 0.140), side(0.90, 0.140)]):
        dark.append(tube(line, 0.012, sides, True, 60).both())
    if fine():
        for u, v in zip(y[:-1], y[1:]):
            dark.append(solid(tube([side(u, low + 0.003, 0.002), side(v, low + 0.003, 0.002)], 0.004, 4, False, 60)).both())
    for q in (*np.linspace(-0.40, 0.40, pick(9, 5, 3)),):
        for z in (0.19, 0.55):
            chrome.append(lathe([(0.0, 0.006), (0.004, 0.005), (0.004, 0.0)], 8 / min(1, Quality.round), "y", 30, (q, y0 + 0.0005, z)))
    chrome[:] = [outward(m) for m in chrome]
    # grip strips under the feet
    for s in (-1, 1):
        black.append(rbox((0.190, 0.360, 0.004), (s * D.DRIVER["x"] * 0.88, 0.560, low + 0.003), 0.001))
        for i in range(pick(9, 5, 0)):
            black.append(rbox((0.180, 0.010, 0.004), (s * D.DRIVER["x"] * 0.88, 0.400 + i * 0.32 / pick(8, 4, 1), low + 0.007), 0.001))
    return dark, black, chrome


def bucket(x):
    """Fixed shell with thin pads and a belt with six points. (cloth, dark, accent, chrome)"""
    s, (hy, _) = D.CABIN["seat"], D.DRIVER["hip"]
    w, top, h, low = s["width"], s["cushion"], s["back"], D.CABIN["floor"]
    a = np.radians(s["recline"])
    up, fwd, flat = np.array([0, -np.sin(a), np.cos(a)]), np.array([0, np.cos(a), np.sin(a)]), np.array([0, 0, 1.0])
    rear, front = hy - 0.130, hy + 0.350
    foot = np.array([x, rear, top - 0.012])
    # hollow section swept from the knees to the head rest: (point, share of the width, height of the sides)
    line = [((x, front, top + 0.004), 0.90, 0.030), ((x, front - 0.10, top - 0.010), 0.97, 0.052), ((x, rear + 0.16, top - 0.026), 1.0, 0.085), ((x, rear + 0.050, top - 0.022), 1.0, 0.120), *((foot + up * t * h - fwd * 0.026, b, d) for t, b, d in ((0.07, 1.0, 0.130), (0.30, 1.0, 0.120), (0.52, 1.04, 0.105), (0.68, 1.02, 0.095), (0.76, 0.80, 0.060), (0.83, 0.60, 0.042), (0.94, 0.56, 0.038), (1.0, 0.46, 0.016)))]
    line = [line[i] for i in pick(range(12), (0, 2, 3, 4, 6, 7, 8, 9, 11), (0, 3, 5, 7, 11))]
    p = np.array([q[0] for q in line], float)
    along = unit(np.gradient(p, axis=0))
    rows = []
    for c, d, (_, b, side) in zip(p, along, line):
        n = np.cross([1.0, 0, 0], d)
        n = n if n @ (fwd + flat) > 0 else -n
        rows.append([c + [u * b * w, 0, 0] + n * v * side for u, v in ((-0.5, 1.0), (-0.485, 0.55), (-0.40, 0.10), (0.0, 0.0), (0.40, 0.10), (0.485, 0.55), (0.5, 1.0))])
    dark = [plates_both(loft(rows, False, False, 50, (0, 0.6, 0.8)), 0.005)]
    r = np.array(rows)
    if Quality.far:
        return [], dark, [], []
    border = np.concatenate([r[:, 0], r[-1, 1:-1], r[::-1, -1], r[0, 1:-1][::-1]])
    dark.append(solid(tube(np.concatenate([border, border[:1]]), 0.0045, pick(6, 6, 3), False, 70)))
    cloth = [
        cushion([((x, rear + 0.075, top - 0.002), w * 0.66, 0.022, flat), ((x, rear + 0.10, top - 0.006), w * 0.74, 0.034, flat), ((x, rear + 0.28, top + 0.002), w * 0.76, 0.034, flat), ((x, front - 0.05, top + 0.012), w * 0.70, 0.030, flat), ((x, front - 0.025, top + 0.012), w * 0.62, 0.014, flat)], 10, 5.0),
        cushion([(foot + up * t * h + fwd * o, w * b, d, fwd) for t, b, d, o in ((0.12, 0.60, 0.014, -0.004), (0.15, 0.70, 0.032, -0.004), (0.40, 0.74, 0.034, -0.002), (0.62, 0.70, 0.032, -0.004), (0.65, 0.60, 0.014, -0.006))], 10, 5.0),
        cushion([(foot + up * t * h + fwd * -0.004, w * b, d, fwd) for t, b, d in ((0.80, 0.36, 0.014), (0.82, 0.42, 0.036), (0.93, 0.42, 0.036), (0.955, 0.36, 0.014))], 8, 5.0),
    ]
    dark.append(rbox((w * 0.70, 0.34, max(top - 0.050 - low, 0.01)), (x, (rear + front) / 2 + 0.01, (top - 0.040 + low) / 2), 0.004))
    # belts: over the shoulders, across the hips, between the legs, all to one buckle
    buckle = np.array([x, hy + 0.040, top + 0.062])
    accent, chrome = [], []

    def strap(points, wide):
        q = np.array(points, float)
        d = unit(np.gradient(q, axis=0))
        rings = []
        for m, e in zip(q, d):
            n = np.cross(e, [1.0, 0, 0]) if abs(e[0]) < 0.8 else np.cross(e, [0, 1.0, 0])
            n = unit(n if n @ (flat + fwd) > 0 else -n)
            b = unit(np.cross(n, e))
            rings.append([m + b * i * wide / 2 + n * j * 0.0015 for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
        accent.append(outward(loft(rings, True, True, 40)))

    on = lambda t, o, q: foot + up * t * h + fwd * o + [q, 0, 0]
    for e in (-1, 1):
        strap([on(0.79, -0.018, e * 0.068), on(0.765, 0.006, e * 0.066), on(0.62, 0.018, e * 0.064), on(0.40, 0.022, e * 0.055), on(0.24, 0.026, e * 0.040), buckle + [e * 0.020, -0.010, 0.030], buckle + [e * 0.010, 0, 0.004]], 0.044)
        strap([(x + e * w * 0.43, rear + 0.070, top + 0.050), (x + e * w * 0.36, rear + 0.11, top + 0.050), (x + e * w * 0.20, rear + 0.145, top + 0.056), buckle + [e * 0.020, 0, -0.002]], 0.044)
    strap([buckle + [0, 0.010, -0.004], (x, hy + 0.095, top + 0.036), (x, hy + 0.150, top + 0.024)], 0.050)
    chrome.append(outward(lathe([(-0.004, 0.026), (0.005, 0.025), (0.008, 0.018), (0.008, 0.0)], 18, "z", 35)).rotate((1, 0, 0), -30).move(*buckle))
    return cloth, dark, accent, chrome


def controls(c):
    """Crossbeam with a small display, shift lamps, four switches, master switch, pedals, extinguisher. (dark, accent, black, chrome, white)"""
    dark, accent, black, chrome, white = [], [], [], [], []
    x, (hy, hz), tilt = D.DRIVER["x"], D.DRIVER["steering_wheel"], np.radians(D.CABIN["wheel"]["tilt"])
    y, z = 0.430, 0.535
    half = float(inner_wall(c, np.array([y]))[0]) + 0.003
    dark.append(solid(tube([(-half, y, z), (half, y, z)], 0.021, pick(14, 14, 5), False, 60)))
    if Quality.far:
        return dark, accent, black, chrome, white
    axis = np.array([0, np.cos(tilt), -np.sin(tilt)])
    hub = np.array([x, hy, hz])
    dark.append(tube([hub + axis * 0.10, hub + axis * 0.235, hub + axis * 0.50], [0.026, 0.026, 0.017], pick(12, 12, 4), True, 60))
    dark.append(rbox((0.030, 0.050, 0.070), (x, y - 0.012, z - 0.028), 0.004))
    # display: a flat box on the beam, leaning back towards the eye
    place = lambda m: m.rotate((1, 0, 0), -16).move(x, y - 0.058, z + 0.042)
    black.append(place(rbox((0.150, 0.018, 0.078), (0, 0, 0), 0.005)))
    mark = lambda size, x0, z0: white.append(place(tick((size[0], 0.002, size[1]), (x0, -0.0105, z0))))
    mark((0.112, 0.0035), 0, 0.017)  # scale of the engine speed, its bar, gear, speed, two small numbers
    mark((0.078, 0.0090), -0.017, 0.008)
    for size, x0, z0 in (((0.004, 0.026), -0.046, -0.017), ((0.016, 0.004), -0.040, -0.006), ((0.016, 0.004), -0.040, -0.028), ((0.004, 0.026), -0.030, -0.017)):
        mark(size, x0, z0)
    mark((0.030, 0.0120), 0.004, -0.012)
    mark((0.022, 0.0050), 0.042, -0.009)
    mark((0.022, 0.0050), 0.042, -0.024)
    for i in range(8):
        (white if i < 5 else accent).append(place(rbox((0.0095, 0.004, 0.006), (-0.049 + i * 0.014, -0.0095, 0.029), 0.001)))
    # switches on a small plate in the middle
    place = lambda m: m.rotate((1, 0, 0), -16).move(-0.015, y - 0.036, z + 0.022)
    black.append(place(rbox((0.190, 0.010, 0.060), (0, 0, 0), 0.003)))
    for i in range(4):
        q = -0.075 + i * 0.026
        chrome.append(place(outward(lathe([(-0.011, 0.0), (-0.010, 0.0065), (-0.004, 0.0065)], 10, "y", 35, (q, 0, -0.006)))))
        chrome.append(place(tube([(q, -0.010, -0.006), (q, -0.027, 0.006 if i % 2 else -0.016)], [0.0026, 0.0038], pick(6, 6, 4), True, 50)))
    accent.append(place(outward(lathe([(-0.032, 0.0), (-0.031, 0.012), (-0.022, 0.014), (-0.020, 0.008), (-0.004, 0.008)], 16, "y", 35, (0.058, 0, 0.0)))))
    black.append(place(outward(lathe([(-0.0085, 0.0), (-0.008, 0.021), (-0.004, 0.022)], 18, "y", 35, (0.058, 0, 0.0)))))
    # pedals hang from a bar, a foot rest for the passenger
    py, pz = D.DRIVER["pedal"]
    wall = float(inner_wall(c, np.array([py + 0.03]))[0]) + 0.003
    dark.append(solid(tube([(-wall, py + 0.040, pz + 0.170), (wall, py + 0.040, pz + 0.170)], 0.011, pick(8, 8, 4), False, 60)))
    for source, dx, wide, high in (("throttle", 0.056, 0.038, 0.110), ("brake", -0.020, 0.056, 0.060), ("clutch", -0.098, 0.056, 0.060)):
        pad = rbox((wide, 0.010, high), (0, 0, 0), 0.003).rotate((1, 0, 0), -24).move(x + dx, py - 0.030, pz)
        arm = tube([(x + dx, py - 0.022, pz + 0.005), (x + dx, py + 0.038, pz + 0.170)], 0.0065, 6)
        cockpit.pedal(source, "black_trim", [pad, arm], (x + dx, py + 0.038, pz + 0.170))
    dark.append(rbox((0.240, 0.012, 0.110), (0, 0, 0), 0.004).rotate((1, 0, 0), -38).move(-x * 0.85, py - 0.060, 0.175))
    # extinguisher between the seats
    e = np.array([0.0, 0.060, D.CABIN["floor"] + 0.050])
    accent.append(outward(lathe([(-0.150, 0.0), (-0.148, 0.024), (-0.138, 0.036), (0.118, 0.036), (0.140, 0.026), (0.148, 0.013), (0.150, 0.0)], 20, "y", 40)).move(*e))
    chrome.append(outward(lathe([(0.146, 0.012), (0.172, 0.011), (0.174, 0.0)], 12, "y", 40)).move(*e))
    black.append(rbox((0.018, 0.070, 0.010), (0, e[1] + 0.180, e[2] + 0.020), 0.002))
    for q in (-0.09, 0.07):
        black.append(outward(lathe([(-0.010, 0.0375), (0.010, 0.0375)], 20, "y", 40)).move(e[0], e[1] + q, e[2]))
        black.append(rbox((0.050, 0.020, 0.018), (0, e[1] + q, D.CABIN["floor"] + 0.008), 0.002))
    return dark, accent, black, chrome, white


# -- assembly --------------------------------------------------------------------------------------------------------------------
class Outlines(Cutter):
    def wheel(self, front):
        """The tail draws in so far that the opening runs out of its side into its rear face: every point of the lower edge is put on the skin."""
        q = kit.arch_line(-D.AXLE, D.ARCH_REAR, 0.12, 120)
        low, (y0, y1) = 0.065, (q[-1, 0], q[0, 0])
        down = [np.stack([np.full(8, y), z], 1) for y, z in ((y0, np.linspace(q[-1, 1], low, 9)[1:]), (y1, np.linspace(low, q[0, 1], 9)[:-1]))]
        q = np.concatenate([q, down[0], np.stack([np.linspace(y0, y1, 90)[1:-1], np.full(88, low)], 1), down[1]])
        p = self.skin.side(q[:, 0], q[:, 1])
        x = details.liner_wall(D, False) + 0.012  # inside the wheel the tail goes on
        narrow = np.isnan(p[:, 0]) | (p[:, 0] < x)
        p[narrow] = self.skin.tail(np.full(narrow.sum(), x), q[narrow, 1])
        return dense(self.skin.to_domain(p[~np.isnan(p[:, 0])]))


def outlines(h):
    """The panels' outlines on the closed tub. The two lids beside the wave and the thin skins of the tub are closed here."""
    c = Outlines(D, h)
    c.closed["trunk"] = [c.chains.pop("trunk")]
    c.closed["side_R"] = [c.joined([c.chains.pop("side_R"), c.lift("top", kit.path(D.SIDE_TOP), "side_R")])]
    c.kind["cockpit"] = "opening"
    c.chains["cockpit"] = c.lift("top", D.RIM, "cockpit")
    c.kind["under_fin"] = "opening"
    c.chains["under_fin"] = c.lift("top", kit.path(D.UNDER_FIN), "under_fin")
    return c


def build(lod):
    """{name: (material, pivot, mesh in car coordinates)}"""
    c = outlines({**LODS, **D.LODS}[lod][0])
    far, out = Quality.far, {}
    pivots = {k: np.array(v, float) for k, v in D.PIVOTS.items()}
    pivots |= {"side_L": pivots["side_R"] * [-1, 1, 1]}

    def add(name, material, mesh, pivot=ZERO):
        if mesh is not None and len(mesh.f):
            if name in out:
                material, pivot, old = out[name]
                mesh = join([old, mesh])
            out[name] = (material, np.asarray(pivot, float), mesh)

    def pair(name, material, mesh, pivot):
        """name with R in it, and its mirror image."""
        add(name, material, mesh, pivot)
        add(name.replace("R", "L", 1), material, mesh.mirror(), np.asarray(pivot) * [-1, 1, 1])

    # painted sheet
    add("body", "paint", join([c.body().both(), fin(), hoop(), rear_wing()]))
    for name in ("hood", "trunk", "bumper_front", "bumper_rear"):
        add(name, "paint", c.painted(name).both(), pivots[name])
    add("bumper_front", "paint", foil())
    side = c.painted("side_R", c.flat("cockpit"))
    pair("side_R", "paint", side, pivots["side_R"])

    # lamps, openings, plates
    for name, make in (("headlight", round_lamp), ("taillight", details.tail_lamp), ("indicator_rear", details.small_lamp)):
        for stem, mesh in make(c, name).items():
            add(name if stem == "light" else f"{name}_{stem}", {"frame": "black_trim" if name == "taillight" else "chrome", "glass": "glass", "chrome": "chrome", "light": c.kind[name]}[stem], mesh.both())
    for name in () if far else ("taillight", "indicator_rear"):  # behind the folded edge around a rear lamp, else daylight shows through the gap beside it
        q = c.flat(name)[0]
        add("taillight_frame", "black_trim", c.cut([grow(q, 0.012)], (), offset=-0.0205, flange=0, gap=0).both())
    for name in ("intake_side", "nose_inlet", "rear_mesh"):
        add(name, "black_trim", details.slot(c, name))
    add("rear_mesh", "black_trim", mesh_bars(c))
    q, wave = c.flat("number_roundel")[0], c.flat("roundel_wave")
    glue = dict(flange=0.008, gap=0.0, h=None if far or fine() else 0.035)  # seen from the side in every view: rounder than the sheet
    if not far:
        add("roundel_edge", "black_trim", c.cut([grow(q, 0.004)], [grow(q, -0.001)], offset=0.0050, **glue).both())
        add("roundel_wave", "black_trim", c.cut(wave, (), offset=0.0080, **glue).both())
    add("roundel", "plate", c.cut([q], (), offset=0.0055, **glue).both())
    white, black = details.plates(c, D.PLATE_TEXT)
    p = np.array(D.PLATE_FRONT)
    middle = (p.min(0) + p.max(0)) / 2
    front = details.number_plate(D.PLATE_TEXT, middle[0], middle[1], middle[2])
    add("plates", "plate", join([white, front[0]]))
    if not far:
        add("plate_text", "black_trim", join([black, *front[1]]))
        stays = [tube([(middle[0] + s * 0.110, middle[1] - 0.008, 0.105), (middle[0] + s * 0.110, middle[1] - 0.012, middle[2] + 0.02)], 0.006, pick(6, 6, 4)) for s in (-1, 1)]
        add("plate_stays", "metal_dark", join(stays))
    pane, black = deflector()
    add("deflector", "glass", pane)
    add("deflector_edge", "black_trim", black)

    # what turns with the front wheels but does not spin, and the arms
    hub = hubs(D)
    pair("caliper_FR_wing", "paint", front_wing(), hub["FR"])
    if not far:
        pair("caliper_FR_stays", "metal_dark", wing_stays(), hub["FR"])
    add("arms", "metal_dark", arms())
    shell, glass, stalk, root = mirrors(c)
    pair("mirror_R", "paint", shell, root)
    pair("mirror_R_glass", "chrome", glass, root)
    pair("mirror_R_stalk", "black_trim", stalk, root)

    # wheels
    style = {**D.WHEEL, "nuts": 0, "lock": True}  # one central nut
    sets = {}
    for end, size in zip("FR", tire_sizes(D)):
        tire, rim, disc = details.wheel(size, style, 72 if far else 48)
        if not far:
            seat, cup, back = inner_side(size, style)
            rim, disc = join([rim, seat, cup]), join([disc, back])
        sets[end] = (tire, rim, disc)
    for name, at in hub.items():
        for stem, material, mesh in zip(("tire", "rim", "disc"), ("rubber", "rim", "brake_disc"), sets[name[0]]):
            if mesh is not None:
                add(f"wheel_{name}_{stem}", material, (mesh.mirror() if name[1] == "L" else mesh).move(*at), at)
        if not far:
            cal = details.caliper(style["rim"] * at[2] * 0.74, 180.0)
            cal.v[:, 0] = cal.v[:, 0] * 0.75 - 0.030  # around the disc, clear of the arms inside and the spokes outside
            add(f"caliper_{name}", "caliper", (cal.mirror() if name[1] == "L" else cal).move(*at), at)

    # cockpit
    dark, black, chrome = tub(c)
    lists = {"interior": ("interior_dark", dark), "interior_trim": ("black_trim", black), "interior_metal": ("chrome", chrome), "interior_accent": ("interior_accent", []), "interior_marks": ("plate", []), "interior_seats": ("seat_fabric", []), "interior_seat_shells": ("black_trim", [])}
    for x in (D.DRIVER["x"], -D.DRIVER["x"]):
        for key, part in zip(("interior_seats", "interior_seat_shells", "interior_accent", "interior_metal"), bucket(x)):
            lists[key][1].extend(part)
    for key, part in zip(("interior", "interior_accent", "interior_trim", "interior_metal", "interior_marks"), controls(c)):
        lists[key][1].extend(part)
    for name, (material, parts) in lists.items():
        if parts:
            add(name, material, join(parts))
    at = np.array([D.DRIVER["x"], *D.DRIVER["steering_wheel"]])
    if not far:
        keep, Quality.round = Quality.round, max(Quality.round, 0.8)  # the largest thing in the driver's view
        dark, metal = room.steering_wheel(D)
        Quality.round = keep
        add("steering_wheel", "interior_dark", dark.move(*at), at)
        add("steering_wheel_metal", "chrome", metal.move(*at), at)

    # hidden
    liner = details.wheel_wells(c)
    v = np.abs(liner.v) * [1, 0, 0] + liner.v * [0, 1, 1]
    side = lambda: np.cross(liner.v[liner.f[:, 1]] - liner.v[liner.f[:, 0]], liner.v[liner.f[:, 2]] - liner.v[liner.f[:, 0]])
    was = side()
    liner.v[:, 1] = np.maximum(liner.v[:, 1], D.tail_y(v[:, 0], v[:, 2]) + 0.012)  # the tail draws in below, behind the wheels
    behind = liner.v[:, 1] < -D.AXLE - 0.12
    low = np.interp(liner.v[:, 1], *np.array(sorted(D.UNDER)).T) + 0.006
    liner.v[behind, 2] = np.maximum(liner.v[:, 2], low)[behind]  # and its lower edge rises
    foot = ~behind & (liner.v[:, 2] < D.SILL_Z + 0.003)
    liner.v[foot, 2] = low[foot] - 0.004  # in front of the wheel it stands on the floor cover
    liner.f = liner.f[np.sum(side() * was, 1) > 0]  # what that turned over lies on its neighbour
    lips = arch_lip(c)
    # behind the lower corner of the tail the liner stops short of the sheet: a plate from the edge of the opening to the inner wall
    q = c.skin.lift(c.wheel(False))
    q = q[(q[:, 1] < -D.AXLE - 0.25) & (q[:, 2] > 0.135) & (q[:, 2] < 0.36)]
    q = q[np.argsort(q[:, 2])]
    q = q[np.linspace(0, len(q) - 1, pick(8, 6, 3)).astype(int)]
    q = q - c.skin.normal(q) * 0.013  # behind the folded edge
    wall = details.liner_wall(D, False)
    # and from its foot back to the floor cover, which begins further behind
    y = np.array([-D.AXLE - floor_reach() - 0.006, q[0, 1]])
    z = np.interp(y, *np.array(sorted(D.UNDER)).T) + 0.006
    x = np.linspace(wall, 1.0, 500)
    half = [x[D.closed(x, 0 * x + a, 0 * x + b) < -details.INSET].max() for a, b in zip(y, z)]
    q = np.concatenate([np.c_[half, y, z][:1], q])
    add("arch_liners", "interior_dark", join([liner, lips, plates_both(loft([[p, (wall, p[1], p[2])] for p in q], False, False, 60, (0, 1, 0.5)), 0.002).both()]))
    tips, core = details.exhaust(D)
    add("exhaust_tips", "chrome", tips)
    add("underbody", "black_trim", join([*floor_cover(c), core]))
    return {n: (m, p, mesh.clean(n)) for n, (m, p, mesh) in out.items()}


def inner_side(size, style):
    """Back of an open wheel: bead seat, inside of the rim and the inner face of the disc, which other cars hide under their wings and floors."""
    radius, width = size
    rim, half = style["rim"] * radius, width * 0.42
    ring = lambda profile, seg: lathe(profile, seg, "x", 45)
    seg = pick(48, 52, 24)
    seat = ring([(-0.45 * width, rim * 0.985), (-0.86 * width / 2, rim + 0.001)][::-1], seg)
    seat = seat if seat.n[:, 0].mean() < 0 else seat.flip()
    cup = ring([(-half, rim - 0.002), (-half * 0.9, rim - 0.018), (half * 0.45, rim - 0.018)], seg)
    inward = -np.sum(cup.n[:, 1:] * cup.v[:, 1:])
    cup = cup if inward > 0 else cup.flip()
    r = rim * 0.74
    back = ring([(-0.0481, r), (-0.0481, 0.0)], seg)
    back = back if back.n[:, 0].mean() < 0 else back.flip()
    return seat, cup, back
