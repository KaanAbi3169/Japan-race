"""Hard parts of the Yoiyami RS: wheels, brakes, aero, lamps, mirrors, underbody, engine bay and cabin."""

import numpy as np

from carkit.mesh import Mesh, Quality, join, segments_for, lathe, loft, panel, plate, rbox, rsection, shade, torus, tube, unit
from details import INSET, LINER, blinds, caliper, disc, liner_wall, text, trays  # noqa: F401
from yoiyami.exterior import (
    CAR, FRONT_C, REAR_C, INTAKE, PLATE_Z, SIDE_INTAKE, SKIN, belt, body_shell, centre_panel, gap, poly, ring_bar, ring_panel, side,
)
from designs.tsurugane_yoiyami_rs import ARCH_R, ARCH_Z, AXLE, SILL_Z, TIRE_R, TIRE_W, UNDER

DRIVER = 0.36  # right-hand drive


GAME_SEGMENTS = 70  # times Quality.round = 32 sides for tire and rim at LOD1


# -- wheels --------------------------------------------------------------------------------------------------------------
def tire(seg=48, grooves=True):
    r, w = TIRE_R, TIRE_W / 2
    p = [(-0.100, 0.224), (-0.110, 0.232), (-w + 0.001, 0.252), (-w, 0.268), (-w + 0.004, 0.290), (-w + 0.014, r - 0.006), (-w + 0.030, r - 0.0008)]
    if grooves:
        for c in (-0.052, -0.017, 0.017, 0.052):
            p += [(c - 0.005, r), (c - 0.0035, r - 0.007), (c + 0.0035, r - 0.007), (c + 0.005, r)]
    side = p[:7]
    if not grooves and not Quality.far:  # game wheel: round first, so more segments and fewer rings
        side = p = [p[i] for i in (0, 3, 5, 6)]
        seg = GAME_SEGMENTS
    return lathe([*p, *((-a, b) for a, b in reversed(side))], seg, "x", 40)


def rim(seg=48, detail=True):
    lip = [(0.099, 0.2255), (0.1045, 0.2235), (0.1045, 0.2195), (0.099, 0.2155), (0.080, 0.2100), (0.020, 0.2060), (-0.100, 0.2000), (-0.104, 0.2230), (-0.099, 0.2255)]
    parts = [lathe(lip, seg, "x", 45), lathe([(-0.099, 0.222), (0.095, 0.2235)], max(16, seg // 2), "x")]
    if not detail:  # the outside of the barrel is hidden by the tire
        parts = [lathe(lip[:7], GAME_SEGMENTS, "x", 45)]
    radii = [0.040, 0.075, 0.120, 0.165, 0.200, 0.2125]
    front = [0.046, 0.050, 0.062, 0.077, 0.0905, 0.094]
    depth = [0.030, 0.030, 0.026, 0.022, 0.020, 0.022]
    width = [0.021, 0.0205, 0.0180, 0.0175, 0.0200, 0.0280]
    if not detail:
        idx = [0, 2, 5]
        radii, front, depth, width = ([a[i] for i in idx] for a in (radii, front, depth, width))
    for g in range(5):
        for s in (-1, 0, 1):
            sections = []
            for r, x, d, w in zip(radii, front, depth, width):
                ang = np.radians(g * 72 + 90) + np.radians(s * (13.5 + 3.5 * (r - 0.04) / 0.17)) * (0.62 + 0.38 * min(1, r / 0.12))
                e, t = np.array([0, np.cos(ang), np.sin(ang)]), np.array([0, -np.sin(ang), np.cos(ang)])
                ax = np.array([1.0, 0, 0])
                xf = x - (0.004 if s else 0.0)
                c = e * r
                hw = w * (0.5 if s == 0 else 0.42)
                sections.append([c + ax * xf + t * hw * 0.55, c + ax * (xf - 0.004) + t * hw, c + ax * (xf - d) + t * hw * 0.8, c + ax * (xf - d) - t * hw * 0.8, c + ax * (xf - 0.004) - t * hw, c + ax * xf - t * hw * 0.55])
            m = loft(sections, True, False, 30)
            if np.sum((m.v - m.v.mean(0)) * m.n) < 0:
                m = m.flip()
            parts.append(m)
    parts.append(lathe([(0.010, 0.078), (0.040, 0.076), (0.048, 0.070), (0.050, 0.036), (0.056, 0.032), (0.057, 0.026), (0.054, 0.024), (0.054, 0.0)], 30 if detail else 26, "x", 35))
    if detail:
        for g in range(5):
            a = np.radians(g * 72 + 90 + 36)
            parts.append(lathe([(0.048, 0.0085), (0.062, 0.0080), (0.065, 0.0055), (0.065, 0.0)], 6, "x", 30, (0, 0.056 * np.cos(a), 0.056 * np.sin(a))))
    return join(parts)


def rim_far(seg=48):
    """Distant wheel face: dished disc with five wide spokes."""
    parts = [lathe([(0.099, 0.2255), (0.1045, 0.2195), (0.080, 0.2100), (0.010, 0.2060)], seg, "x", 45)]
    parts.append(lathe([(0.012, 0.2060), (0.012, 0.0)], seg, "x"))
    for g in range(5):
        a = np.radians(g * 72 + 90)
        e, t = np.array([0, np.cos(a), np.sin(a)]), np.array([0, -np.sin(a), np.cos(a)])
        ax = np.array([1.0, 0, 0])
        m = loft([[e * r + ax * (x - 0.02) - t * w, e * r + ax * x, e * r + ax * (x - 0.02) + t * w] for r, x, w in ((0.0, 0.056, 0.034), (0.212, 0.094, 0.062))], False, False, 30, (1, 0, 0))
        parts.append(m)
    return join(parts)


# -- lamps ---------------------------------------------------------------------------------------------------------------
def headlamps():
    """Three stacked-back projector modules under one light blade."""
    chrome, glow, dark, amber = [], [], [], []
    for t, z in ((2.205, 0.602), (2.075, 0.618), (1.955, 0.636)):
        p = SKIN.ring(t, z)[0]
        n = unit(SKIN.normal(p)[0] * [1, 1, 0])
        ang = np.degrees(np.arctan2(-n[0], n[1])) * 0.72
        c = p - np.array([n[0], n[1], 0]) * 0.060
        s = 0.0200
        # small lens deep in a black bowl, thin bright bezel around it
        fine = Quality.rolled_edges
        lens = [(-0.004, s * 0.50), (0.001, s * 0.42), (0.004, s * 0.22), (0.005, 0)]
        bowl = [(0.018, s * 0.98), (0.008, s * 0.84), (-0.003, s * 0.62), (-0.006, s * 0.48)]
        glow.append(lathe(lens if fine else lens[::2] + lens[-1:], 28, "y", 60).rotate((0, 0, 1), ang).move(*c))
        dark.append(lathe(bowl if fine else bowl[::3], 32, "y", 60).rotate((0, 0, 1), ang).move(*c))
        chrome.append(lathe([(0.010, s * 1.10), (0.019, s * 1.08), (0.018, s * 0.98)], 32, "y", 35).rotate((0, 0, 1), ang).move(*c))
        dark.append(rbox((0.085, 0.030, 0.046), (0, -0.018, 0), 0.006).rotate((0, 0, 1), ang).move(*c))
    glow.append(ring_bar([(2.225, 0.6335), (2.06, 0.6560), (1.835, 0.6880)], 0.020, 0.0085, 0.022, mirror=False))
    amber.append(ring_bar([(1.900, 0.6500), (1.840, 0.6600)], 0.018, 0.014, 0.024, mirror=False))
    chrome.append(ring_bar([(2.235, 0.5830), (2.10, 0.5960), (1.850, 0.6480)], 0.030, 0.0050, 0.030, mirror=False))
    return {"light": join(glow).both(), "chrome": join(chrome).both(), "dark": join(dark).both(), "amber": join(amber).both()}


def bell_line(t):
    """Height of the lit line: climbs from the inner end, crests before the corner, then drops down the flank."""
    inner, crest, outer = -2.560, -2.165, -2.020
    a = np.clip((t - inner) / (crest - inner), 0, 1)
    b = np.clip((t - crest) / (outer - crest), 0, 1)
    return 0.722 + 0.058 * a * a * (3 - 2 * a) - 0.068 * b**1.8


def bell_strip(t0, t1, drop, w0, w1, h, offset=-0.006):
    """Slim lens along the bell line, `drop` below it, its half width running from w0 to w1."""
    t = np.linspace(t0, t1, 26)
    z = bell_line(t) - drop
    slope = np.gradient(z, t)
    normal = unit(np.stack([-slope, np.ones_like(t)], 1))
    w = np.linspace(w0, w1, len(t))[:, None]
    line = np.stack([t, z], 1)
    loop = np.concatenate([line - normal * w, (line + normal * w)[::-1]])
    return ring_panel([tuple(q) for q in loop], min(h, 0.055), offset, 0.010)


def tail_lamps(h):
    """One slim lamp per side whose lit line repeats the bell curve of the shoulder. No rings, nothing across the centre."""
    return {
        "red": bell_strip(-2.545, -2.024, 0.0, 0.0035, 0.0085, h),
        "amber": bell_strip(-2.265, -2.075, 0.0260, 0.0050, 0.0060, h),
        "white": bell_strip(-2.430, -2.285, 0.0260, 0.0040, 0.0050, h),
    }


# -- aero and trim ---------------------------------------------------------------------------------------------------------
def skirt_strip(t0, t1, z0, z1, out, inset, n=40):
    """Blade that follows the plan shape of the skin between two unrolled positions."""
    n = segments_for(n, 6)
    t = np.linspace(t0, t1, n)
    p = SKIN.ring(t, 0.165)
    nn = unit(SKIN.normal(p) * [1, 1, 0])
    rings = []
    for i, (c, m) in enumerate(zip(p, nn)):
        c = np.array([c[0], c[1], 0])
        e = np.array([0, 0, 1.0])
        o = out if np.isscalar(out) else out[0] + (out[1] - out[0]) * i / (n - 1)
        rings.append([c - m * inset + e * z0, c + m * (o - 0.006) + e * z0, c + m * o + e * (z0 + 0.005), c + m * (o - 0.002) + e * (z0 + 0.010), c + m * 0.002 + e * z1, c - m * inset + e * z1])
        if not Quality.rolled_edges:
            rings[-1] = [rings[-1][q] for q in (0, 2, 3, 4)]
    m = loft(rings, Quality.rolled_edges, True, 30)  # in the game without the side inside the car
    if not Quality.rolled_edges:  # but closed at the ends, which stand in the wheel openings
        ends = [loft([[r[0], r[1]], [r[3], r[2]]], False, False, 30, p[i] - p[j]) for r, i, j in ((rings[0], 0, 1), (rings[-1], -1, -2))]
    if np.sum((m.n[:, 2]) * (m.v[:, 2] - (z0 + z1) / 2)) < 0:
        m = m.flip()
    return m if Quality.rolled_edges else join([m, *ends])


DIFFUSER = [(-1.72, 0.165), (-1.90, 0.185), (-2.06, 0.235), (-2.155, 0.300)]  # y, z
DIFFUSER_W = 0.47


def aero(k, h):
    out = []
    front_end = k["arch_f_front"][-1][1]
    out.append(skirt_strip(front_end + 0.012, FRONT_C, 0.112, 0.152, 0.030, 0.10).both())
    out.append(skirt_strip(AXLE - 0.336, -AXLE + 0.336, 0.118, 0.158, (0.004, 0.022), 0.06, 40 if Quality.rolled_edges else 24).both())
    # canards / winglets at the splitter ends
    # diffuser: tray, side walls and fins
    rings = []
    for y, z in DIFFUSER:
        w = DIFFUSER_W
        rings.append([(-w, y, z), (w, y, z)])
    tray = loft(rings, False, False, 60, (0, 0, -1))
    out.append(tray)
    back = [[(-0.44, -2.150, 0.308), (0.44, -2.150, 0.308)], [(-0.36, -2.170, 0.262), (0.36, -2.170, 0.262)]]
    for x in (-0.285, -0.17, -0.057, 0.057, 0.17, 0.285):
        o = [(-1.80, 0.170), (-2.175, 0.262), (-2.185, 0.170), (-2.10, 0.135), (-1.82, 0.135)]
        out.append(plate(o, 0.010, 0).move(x=x))
    out.append(rbox((0.92, 0.016, 0.022), (0, -2.140, 0.296), 0.005))
    return join(out)


def louvres(h):
    """Three gills on the C-pillar, parallel to the slashed window edge."""
    if Quality.far:
        return None
    strips = []
    for i in range(3):
        d = -0.040 * (i + 1) - 0.006
        z0, z1 = 0.925 + 0.004 * i, 1.052 - 0.026 * i
        f = lambda z: -1.16 + (z - 0.900) * (0.145 / 0.193)
        pts = [(f(z0) + d, z0, 0.004), (f(z0) + d + 0.022, z0, 0.004), (f(z1) + d + 0.022, z1, 0.004), (f(z1) + d, z1, 0.004)]
        q = poly(pts, 0.008)
        strips.append(panel(SKIN, [[(SKIN.side(q[:, 0], q[:, 1]), "gap")]], h, offset=0.0018, flange=0.004, gap=0.0))
    return join(strips).both()


def grille(k, h):
    """Dark liner behind the openings, three blades per opening and the visible intercooler."""
    dark, metal = [], []
    liner = [(1.70, 0.17), (FRONT_C - 0.001, 0.17), (FRONT_C - 0.001, 0.60), (1.70, 0.60)]
    q = poly(liner, 0.03)
    q[:, 0] = np.minimum(q[:, 0], FRONT_C)
    pts = SKIN.ring(q[:, 0], q[:, 1])
    dark.append(panel(SKIN, [[(pts, "raw")]], 0.09, offset=-0.105, flange=0).both())
    if Quality.far:
        dark += [ring_bar([(t - 0.02, z), (FRONT_C, z)], 0.045, 0.014, 0.030) for z, t in ((0.290, 2.27), (0.370, 2.23))]
        return join(dark), rbox((0.60, 0.05, 0.20), (0, 1.9, 0.325), 0.01)
    for z, t in ((0.268, 2.285), (0.330, 2.255), (0.392, 2.225)):
        dark.append(ring_bar([(t - 0.02, z), (FRONT_C, z)], 0.045, 0.011, 0.030))
    dark.append(ring_bar([(2.33, 0.555), (FRONT_C, 0.555)], 0.030, 0.007, 0.016))
    for z in (0.285, 0.345, 0.405):
        dark.append(ring_bar([(2.11 - (z - 0.215) * 0.60, z), (1.875, z)], 0.030, 0.008, 0.030))
    for t in (2.42, 2.57):
        dark.append(join([rbox((0.010, 0.030, 0.262), (0, 0, 0), 0.003).move(*(SKIN.ring(t, 0.33)[0] - [0, 0.052, 0]))]))
        dark.append(dark[-1].mirror())
    c = SKIN.ring(FRONT_C, 0.33)[0]
    metal.append(rbox((0.60, 0.05, 0.20), (0, c[1] - 0.125, 0.325), 0.01))
    for i in range(9):
        metal.append(rbox((0.58, 0.008, 0.006), (0, c[1] - 0.098, 0.245 + i * 0.020), 0.002))
    return join(dark), join(shown(metal, (0, -1, 0)))


def rear_vent_liner():
    q = poly([(-1.86, 0.31), (-2.10, 0.31), (-2.10, 0.53), (-1.86, 0.53)], 0.03)
    return panel(SKIN, [[(SKIN.ring(q[:, 0], q[:, 1]), "raw")]], 0.09, offset=-0.028, flange=0).both()


def plate_recess():
    q = poly([(REAR_C - 0.001, PLATE_Z[0] - 0.02), (REAR_C + 0.25, PLATE_Z[0] - 0.02), (REAR_C + 0.25, PLATE_Z[1] + 0.02), (REAR_C - 0.001, PLATE_Z[1] + 0.02)], 0.03)
    q[:, 0] = np.maximum(q[:, 0], REAR_C)
    return panel(SKIN, [[(SKIN.ring(q[:, 0], q[:, 1]), "raw")]], 0.09, offset=-0.028, flange=0).both()


def mirror_right():
    """Door mirror: sculpted shell on a slim arm, glass on the rear face. Pivot at the arm root."""
    c = np.array([0.935, 0.535, 0.945])
    sections = []
    for y, sx, sz, dz in ((0.075, 0.035, 0.020, -0.004), (0.066, 0.100, 0.060, -0.002), (0.040, 0.155, 0.094, 0.0), (0.0, 0.186, 0.114, 0.002), (-0.030, 0.192, 0.118, 0.002), (-0.040, 0.186, 0.112, 0.002)):
        r = rsection(sx, sz, 18, 3.0)
        # the outer end is lower than the inner end and swept back
        x = r[:, 0]
        sections.append(np.stack([c[0] + x + 0.012 * (0.04 - y) * 0, c[1] + y - 0.16 * (x + 0.09), c[2] + dz + r[:, 1] * (1 - 0.9 * np.clip(x, 0, 1)) - 0.05 * x], 1))
    # the front ring gets a lid; the rear one stays open behind the mirror glass
    nose, m = np.array(sections[0]), len(sections[0])
    lid = shade(nose, [(0, i, i + 1) for i in range(1, m - 1)], 50)
    if lid.n[:, 1].mean() < 0:
        lid = lid.flip()
    shell = loft(sections, True, False, 50)
    if np.sum((shell.v - shell.v.mean(0)) * shell.n) < 0:
        shell = shell.flip()
    shell = join([shell, lid])
    r = rsection(0.176, 0.102, 18, 3.0)
    x = r[:, 0]
    g = np.stack([c[0] + x, c[1] - 0.034 - 0.16 * (x + 0.09), c[2] + 0.002 + r[:, 1] * (1 - 0.9 * np.clip(x, 0, 1)) - 0.05 * x], 1)
    n = len(g)
    face = shade(np.concatenate([g, [g.mean(0)]]), [(i, (i + 1) % n, n) for i in range(n)], 60)
    if face.n[:, 1].mean() > 0:
        face = face.flip()
    root = SKIN.side(0.545, 0.905)[0]
    arm = tube([root + [-0.012, 0, -0.002], root + [0.035, 0.004, 0.000], [c[0] - 0.045, c[1] + 0.012, c[2] - 0.044]], [0.026, 0.020, 0.018], 10, True, 60, 0.45)
    sail = panel(SKIN, [[(SKIN.side(*poly([(0.600, belt(0.6) + 0.002), (0.500, belt(0.5) + 0.002), (0.455, 0.930)], 0.01).T), "gap")]], 0.05, offset=0.004, flange=0.008, gap=0.0)
    ind = tube([[c[0] + 0.02, c[1] + 0.036, c[2] - 0.006], [c[0] + 0.07, c[1] + 0.022, c[2] - 0.008], [c[0] + 0.092, c[1] - 0.004, c[2] - 0.010]], 0.0045, 6)
    return {"shell": shell, "glass": face, "arm": join([arm, sail]), "indicator": ind, "root": root}


def handle(k):
    """Flush pull handle in a recess on the rear stroke."""
    y0, z = -0.42, 0.742
    q = poly([(y0 - 0.085, z - 0.017, 0.012), (y0 + 0.085, z - 0.022, 0.012), (y0 + 0.085, z + 0.010, 0.012), (y0 - 0.085, z + 0.015, 0.012)], 0.01)
    cup = panel(SKIN, [[(SKIN.side(q[:, 0], q[:, 1]), "gap")]], 0.03, offset=0.0012, flange=0.003, gap=0.0)
    p = SKIN.side(np.linspace(y0 - 0.072, y0 + 0.072, 7), np.linspace(z + 0.004, z - 0.002, 7))
    n = SKIN.normal(p)
    lift = np.array([0.004, 0.013, 0.016, 0.017, 0.016, 0.013, 0.004])[:, None]
    bar = tube(p + n * lift, [0.008, 0.010, 0.0105, 0.0105, 0.0105, 0.010, 0.008], 8, True, 60, 0.75, (1, 0, 0))
    return cup, bar


def wipers():
    if Quality.far:
        return None
    out = []
    for x0, x1, y0 in ((0.52, -0.04, 0.0), (-0.10, -0.62, 0.0)):
        a = np.linspace(x0, x1, 10)
        yb = 0.755 - 0.20 * a**2 - 0.10 * a**4 - 0.055 - 0.02 * np.linspace(0, 1, 10)
        p = SKIN.top(np.abs(a), yb) * [1, 1, 1]
        p[:, 0] = a
        n = SKIN.normal(np.abs(p) * [1, np.sign(1), 1])
        blade = p + np.array([0, 0.006, 0.012])
        out.append(tube(blade, 0.0045, 4, True, 30, 1.6))
        root = np.array([x0 + 0.03, 0.755 - 0.20 * x0**2 + 0.012, blade[0, 2] - 0.012])
        mid = blade[5] + [0, 0.004, 0.012]
        out.append(tube([root, (root + mid) / 2 + [0, 0, 0.014], mid], [0.010, 0.008, 0.005], 6, True, 50, 0.6))
        out.append(lathe([(0.0, 0.016), (0.012, 0.014), (0.012, 0)], 10, "z", 40, tuple(root - [0, 0, 0.008])))
    return join(out)


def exhaust():
    """Four tail pipes. They reach forward until the diffuser has swallowed them; the dark end wall has as many corners as the pipe."""
    tips, inner = [], []
    for x, z, r in CAR.d.EXHAUST:
        prof = [(-0.255, 0.037), (-0.10, 0.037), (0.0, 0.044), (0.022, r), (0.026, 0.0435), (0.022, 0.0405), (-0.08, 0.034)]
        if not Quality.rolled_edges:
            prof = [(-0.255, 0.037), (-0.08, 0.037), (0.024, r), (0.024, 0.0410), (-0.06, 0.036)]
        tips.append(lathe(prof, 26, "y", 35).rotate((0, 0, 1), 180).move(x, -2.185, z))
        end = prof[-1]
        inner.append(lathe([(end[0] + 0.004, end[1] + 0.001), (end[0] + 0.004, 0.0)], 26, "y").rotate((0, 0, 1), 180).move(x, -2.185, z))
    return join(tips), join(inner)


def spoiler():
    """Low blade standing on the ducktail."""
    x = np.linspace(-0.60, 0.60, segments_for(29, 9))
    rings = []
    for xi in x:
        a = abs(xi)
        yc = -2.135 + 0.055 * (a / 0.6) ** 2 + 0.05 * (a / 0.6) ** 8
        base = SKIN.top(a, yc)[0][2]
        lift = 0.030 * (1 - (a / 0.6) ** 6) + 0.003
        c = np.array([xi, yc, base + lift])
        rings.append([c + [0, 0.050, -0.010], c + [0, 0.020, 0.004], c + [0, -0.045, 0.016], c + [0, -0.050, 0.012], c + [0, -0.045, 0.006], c + [0, 0.020, -0.008]])
    m = loft(rings, True, True, 40)
    if np.sum((m.v - [0, -2.1, m.v[:, 2].mean()]) * m.n * [0, 0, 1]) < 0:
        m = m.flip()
    posts = [rbox((0.012, 0.055, 0.045), (sx, -2.105 + 0.055 * (sx / 0.6) ** 2, SKIN.top(abs(sx), -2.105)[0][2] + 0.008), 0.004) for sx in (-0.42, -0.14, 0.14, 0.42)]
    return join([m, *posts])


def plates():
    zf, zr = 0.505, (PLATE_Z[0] + PLATE_Z[1]) / 2 - 0.004
    f = SKIN.ring(FRONT_C, zf)[0]
    r = SKIN.ring(REAR_C, zr)[0]
    white, black = [], []
    yf, yr = f[1] + 0.010, r[1] + 0.010
    tilt_r = -4
    white.append(rbox((0.330, 0.006, 0.165), (0, yr, zr), 0.0025))
    if Quality.rolled_edges:
        black.append(text("REDLINE 330", 0.034, 0.0008, (0, yr - 0.0035, zr + 0.052), 180, 0, 1))
    black.append(text("RS 24-07", 0.088, 0.0008, (0, yr - 0.0035, zr - 0.020), 180, 0, 1))
    # the front plate sits on a bracket over the lower intake
    yf2 = SKIN.ring(FRONT_C, 0.36)[0][1] + 0.012
    white.append(rbox((0.330, 0.006, 0.165), (0, yf2, 0.335), 0.0025))
    if Quality.rolled_edges:
        black.append(text("REDLINE 330", 0.034, 0.0008, (0, yf2 + 0.0035, 0.387), 0, 0, 1))
    black.append(text("RS 24-07", 0.088, 0.0008, (0, yf2 + 0.0035, 0.315), 0, 0, 1))
    return join(white), join(black)


def badges():
    p = SKIN.ring(REAR_C + 0.0, 0.850)[0]
    n = SKIN.normal(p)[0]
    out = [text("T S U R U G A N E", 0.034, 0.0030, (0, p[1] - 0.009, 0.848), 180, -float(np.degrees(np.arctan2(n[2], -n[1]))), 1)]
    out += bell_emblem()
    return join(out)


def bell_emblem():
    """Temple bell on the nose: crown knob, domed body with a flared mouth, a separate lip band and the clapper."""
    z0, slope = 0.617, -0.21
    z = np.linspace(-0.032, 0.034, 30)
    # a flat base that clears the crease in the nose
    base = np.max(SKIN.ring(FRONT_C, z0 + z)[:, 1] - slope * z) + 0.0005
    out = []
    for rows in (
        [(0.0345, 0.0020), (0.0320, 0.0048), (0.0285, 0.0048), (0.0260, 0.0026)],
        [(0.0255, 0.0070), (0.0235, 0.0120), (0.0180, 0.0152), (0.0080, 0.0170), (-0.0040, 0.0186), (-0.0125, 0.0220), (-0.0165, 0.0262)],
        [(-0.0190, 0.0276), (-0.0232, 0.0286)],
        [(-0.0255, 0.0070), (-0.0285, 0.0066), (-0.0310, 0.0030)],
    ):
        rings = []
        for q, w in rows:
            ring = [(-w, -0.014), (w, -0.014), (w, 0.001), (w * 0.62, 0.0055), (-w * 0.62, 0.0055), (-w, 0.001)]
            rings.append([(x, base + slope * q + d, z0 + q) for x, d in ring])
        m = loft(rings, True, True, 32)
        out.append(m)
    return out


# -- hidden structure --------------------------------------------------------------------------------------------------------
def wheel_wells(seg=24):
    """Liners, hollow above the wheel, with a second sheet towards the cabin."""
    seg, out = segments_for(seg, 11), []  # an odd number at LOD1: one corner stands above the tire, where it needs the room
    for wy, inner in ((AXLE, liner_wall(CAR.d, True)), (-AXLE, liner_wall(CAR.d, False))):
        r = ARCH_R + LINER
        low = np.arcsin((ARCH_Z - SILL_Z) / r)  # ends at the lower edge of the body, not folded in along it
        a = np.linspace(-low, np.pi + low, seg)
        y, z = wy + r * np.cos(a), ARCH_Z + r * np.sin(a)
        outer = np.minimum(0.845, SKIN.side(y, z)[:, 0] - 0.010)  # stays behind the painted side
        n = len(a)
        v = [(inner, *q) for q in zip(y, z)] + list(zip(outer, y, z)) + [(inner, wy, 0.25)]
        f = [(i, i + 1, n + i + 1) for i in range(n - 1)] + [(i, n + i + 1, n + i) for i in range(n - 1)] + [(i, 2 * n, i + 1) for i in range(n - 1)]
        m = shade(v, f, 40)
        out += [m, m.copy().flip().offset(0.002)]  # apart, else they count as one sheet folded over
    return join(out).both()


def shown(meshes, away):
    """The meshes without the triangles that face `away`, for parts that stand on something: nobody sees those."""
    m = join(meshes)
    a, b, c = m.v[m.f].transpose(1, 0, 2)
    m.f = m.f[unit(np.cross(b - a, c - a)) @ np.array(away, float) < 0.5]
    return [m]


def rear_cover():
    """Cover below the tail: beside the diffuser at the height of the lower edge of the bumper, with a step up to it, behind it up into the bumper."""
    u, q = np.array(sorted(UNDER)), np.array(DIFFUSER[::-1])
    blade = lambda y: np.interp(y, *q.T) + 0.003  # hidden above the blade itself
    low = lambda y: np.minimum(np.interp(y, *u.T) + 0.022, blade(y))
    x = np.linspace(0, 1.0, 1001)

    def half(y, z):
        free = SKIN.F(x, 0 * x + y, 0 * x + z) < -INSET
        return x[free].max() if free.any() else 0.02

    start, wall = -(AXLE + ARCH_R + 0.012), liner_wall(CAR.d, False) + 0.004
    rows = [(wall, -AXLE + ARCH_R + 0.03, 0.160), (wall, start + 0.004, float(low(start)))]
    even = np.linspace(start, -2.155, 5 if Quality.far else 9)
    rows += [(half(y, float(low(y))), y, float(low(y))) for y in even]
    side = [[(DIFFUSER_W - 0.002, y, z), (max(w, DIFFUSER_W), y, z)] for w, y, z in rows]
    step = [[(DIFFUSER_W - 0.002, y, float(blade(y)) if y < -1.72 else z), (DIFFUSER_W - 0.002, y, z)] for w, y, z in rows if y < -1.70]
    across = [[(0.0, y, z), (DIFFUSER_W, y, z)] for w, y, z in rows if y > -1.72]
    out = [loft(side, False, False, 30, (0, 0, -1)), loft(step, False, False, 30, (-1, 0, 0)), loft([*across, [(0.0, -1.73, 0.168), (DIFFUSER_W, -1.73, 0.168)]], False, False, 30, (0, 0, -1))]
    # from the end of the diffuser into the bumper
    a = np.linspace(0, DIFFUSER_W, 4 if Quality.far else 7)
    end = SKIN.tail(a, 0 * a + 0.313)[:, 1] + INSET
    out.append(loft([[(p, -2.150, 0.299) for p in a], [(p, e, 0.313) for p, e in zip(a, end)]], False, False, 30, (0, 0, -1)))
    return [m.both() for m in out]


def underbody():
    floor, nose, over = trays(CAR.d, (1,))
    # the only upper side to be seen: through the intakes, behind their lower edge. From side to side, without the row of corners in the middle
    y = np.unique(over.v[:, 1].round(4))
    y = y[y > AXLE + ARCH_R + 0.010]
    y = y if Quality.rolled_edges else y[:9:2]  # few rows: a dent splits every edge longer than 25 cm, which takes time
    rows = [over.v[np.abs(over.v[:, 1] - u) < 1e-4] for u in y]
    over = loft([[q[q[:, 0].argmin()], q[q[:, 0].argmax()]] for q in rows], False, False, 40, (0, 0, 1))
    out = [floor, nose, *rear_cover(), rbox((1.61, 1.84, 0.016), (0, 0.0, 0.156), 0.004)]
    if not Quality.far:
        edge, wall = CAR.d.TRAY - 0.002, liner_wall(CAR.d, True)  # from the floor up to the foot of the front liners, which stand further out
        out += [loft([[(edge, y, 0.151), (wall, y, 0.255)] for y in (AXLE - 0.36, AXLE + 0.36)], False, False, 30, (1, 0, 0)).both()]
        out += [rbox((0.10, 1.55, 0.030), (s * 0.62, 0.0, 0.148), 0.008) for s in (1, -1)]
    metal = [
        # below the floor, up through the cover behind the axle, silencer, one pipe across to the tails
        tube([(0.05, 0.9, 0.150), (0.05, -1.62, 0.150), (0.05, -1.78, 0.185), (0.05, -1.90, 0.290)], 0.032, 8),
        rbox((0.52, 0.16, 0.11), (0, -1.945, 0.290), 0.03),
        tube([(-0.47, -1.945, 0.262), (0.47, -1.945, 0.262)], 0.030, 8),
    ]
    for y, z in ((AXLE, 0.20), (-AXLE, 0.21)):
        for s in (1, -1):
            end = 0.53 if y > 0 else 0.66  # the front ones stop short of the turned wheel
            metal.append(tube([(0.30 * s, y + 0.13, z), (end * s, y, z - 0.01), (0.30 * s, y - 0.14, z)], 0.018, 6))
            metal.append(tube([(0.495 * s, y - 0.03, z), (0.495 * s, y - 0.03, 0.62)], 0.030, 8))  # clear of the wheel at full lock
    for s in (1, -1):
        metal.append(tube([(0.10 * s, -AXLE, 0.316), (0.66 * s, -AXLE, 0.316)], 0.018, 8))
    metal.append(rbox((0.20, 0.26, 0.20), (0, -AXLE, 0.30), 0.03))
    up = lambda x, y, z: loft([[(a, b, z) for a in x] for b in y], False, False, 30, (0, 0, 1))
    seen = [over, up((-0.36, 0.36), (1.12, 1.38), 0.171), up((0.47, 0.63), (-1.17, -1.08), 0.172).both()]  # and beside the rear liners
    return join([*shown(out, (0, 0, 1)), *([] if Quality.far else [*seen, *blinds(CAR.d)])]), join(metal)


def engine_bay():
    dark, metal, accent, chrome = [], [], [], []
    dark.append(rbox((1.30, 0.02, 0.52), (0, 0.800, 0.52), 0.004))  # bulkhead
    dark.append(rbox((0.02, 0.90, 0.40), (0.435, 1.30, 0.46), 0.004))  # inside the liners
    dark.append(rbox((0.02, 0.90, 0.40), (-0.435, 1.30, 0.46), 0.004))
    metal.append(rbox((0.34, 0.52, 0.34), (0, 1.22, 0.45), 0.02))
    accent.append(rbox((0.225, 0.46, 0.070), (0, 1.20, 0.665), 0.018))
    for i in range(3):
        chrome.append(rbox((0.012, 0.34, 0.006), (0.045 * (i - 1), 1.19, 0.702), 0.002))
    metal.append(lathe([(-0.05, 0.03), (-0.04, 0.075), (0.02, 0.078), (0.04, 0.045), (0.08, 0.040)], 18, "y", 40, (-0.27, 1.36, 0.56)))
    chrome.append(tube([(-0.27, 1.45, 0.56), (-0.26, 1.62, 0.55), (-0.30, 1.75, 0.46)], 0.032, 10))
    chrome.append(tube([(0.30, 1.75, 0.46), (0.32, 1.62, 0.58), (0.24, 1.48, 0.62), (0.21, 1.32, 0.62)], 0.032, 10))
    metal.append(rbox((0.08, 0.40, 0.09), (0.215, 1.20, 0.60), 0.03))
    dark.append(rbox((0.66, 0.05, 0.36), (0, 1.80, 0.44), 0.01))
    dark.append(rbox((0.20, 0.15, 0.17), (0.38, 0.93, 0.62), 0.015))
    dark.append(rbox((0.22, 0.22, 0.14), (-0.37, 1.60, 0.60), 0.03))
    for s in (1, -1):
        metal.append(lathe([(0.0, 0.075), (0.03, 0.070), (0.03, 0.022), (0.05, 0.018), (0.05, 0)], 16, "z", 35, (0.50 * s, 1.24, 0.655)))
    metal.append(tube([(-0.50, 1.24, 0.712), (-0.40, 1.21, 0.742), (0.40, 1.21, 0.742), (0.50, 1.24, 0.712)], 0.013, 8))
    return {"dark": join(dark), "metal": join(metal), "accent": join(accent), "chrome": join(chrome)}
