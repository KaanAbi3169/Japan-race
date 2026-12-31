"""Extra parts of the Veltrani Falcetta: raised lamp barbs, feather blades, the lopsided cut-out of the five pipes, and the engine
behind a glazed wall. Numbers come from the design file.
"""

import numpy as np

import details
import designs.kit as kit
from cabin import flank, outward
from cabin_styles import plates_both
from carkit.mesh import Quality, join, lathe, loft, rbox, shade, tube
from exterior import dense, grow

ZERO = np.zeros(3)
BARB_RISE = 0.018  # m the rear edge of a lens stands above the crest: seen from straight ahead the lamps are flat without it
WALL = 0.045  # m the wall behind the seats keeps from the skin beside the feathers, whose dark backs lie 33 mm deep


def barbs(c):
    """Three lenses per side, each a wedge that rises towards the rear, its outer end amber."""
    out, far = {}, Quality.far
    turn = np.radians(35.0)
    base = []
    for i, (cx, cy) in enumerate(c.d.BARBS, 1):
        whole, tip = c.flat(f"headlight_{i}")[0], c.flat(f"indicator_front_{i}")[0]
        n = c.at(f"headlight_{i}")[1]
        for name, kind, take, drop in ((f"headlight_{i}", "light_front", whole, [grow(tip, 0.0012)]), (f"indicator_front_{i}", "light_indicator", tip, [])):
            m = c.cut([take], drop, 0.05, offset=0.001, flange=0.0 if far else 0.046, gap=0.0 if far else 0.0012)
            back = 0.5 - ((m.v[:, 0] - cx) * np.sin(turn) + (m.v[:, 1] - cy) * np.cos(turn)) / 0.040  # 0 at the front edge, 1 at the rear
            m = shade(m.v + np.outer(np.clip(back, 0, 1) * BARB_RISE, n), m.f, 42)
            out[name] = (kind, ZERO, m.both())
        if not far:
            # a dark cap along the raised edge, so the three stay apart when they stand behind each other
            line = np.array(c.d.FEATURES[[f[0] for f in c.d.FEATURES].index(f"headlight_{i}")][3])[9:][:: 1 if Quality.rolled_edges else 2]
            p = c.skin.top(*line.T)
            high = 0.5 - ((line[:, 0] - cx) * np.sin(turn) + (line[:, 1] - cy) * np.cos(turn)) / 0.040
            base.append(tube(p + np.outer(high * BARB_RISE + 0.0005, n), 0.0035, 6))
            base.append(c.cut([whole], (), 0.08, offset=-0.016, flange=0, gap=-0.003))
    if base:
        out["barb_base"] = ("black_trim", ZERO, join(base).both())
    return out


def feathers(c):
    """A blade along the front edge of each opening behind the door, standing off the skin like the feather before it."""
    if Quality.far:
        return {}
    out = []
    count = 9 if Quality.rolled_edges else 6
    for name in (f"feather_{i}" for i in (1, 2, 3)):
        line = np.array(next(q for n, _, _, q, _ in c.d.FEATURES if n == name)[:9], float)
        t = np.linspace(0, 1, count)
        y, z = (np.interp(t, np.linspace(0, 1, 9), k) for k in line.T)
        size = np.sin(np.clip(t * 0.86 + 0.10, 0, 1) * np.pi) ** 0.5  # narrow at both ends
        rows = []
        for a, b, s in zip(y, z, size):
            on = lambda back: c.skin.side(a - back, b)
            normal = c.skin.normal(on(0.02))[0]
            rows.append([on(back)[0] + normal * up for back, up in ((-0.004, -0.004), (-0.003, 0.003), (0.016 * s, 0.012 * s), (0.040 * s, 0.017 * s), (0.041 * s, 0.013 * s), (0.016 * s, 0.006 * s), (0.004, -0.010))])
        out.append(outward(loft(rows, True, True, 40)))
    return {"feather_blades": ("black_trim", ZERO, join(out).both())}


def pipes_cutout(c):
    """The rear bumper with an opening that is not the same on both sides: its halves are cut one by one."""
    outline = kit.path(next(q for n, _, _, q, _ in c.d.FEATURES if n == "cutout"), True)[:-1]
    halves, backs = [], []
    for sign in (1, -1):
        q = dense(c.skin.to_domain(c.lift("tail", outline * [sign, 1], "cutout")))
        halves.append(c.painted("bumper_rear", [q]))
        backs.append(c.cut([grow(q, details.SLOT_REACH)], (), 0.08, offset=-0.029, flange=0, gap=0.0))
    pair = lambda q: join([q[0], q[1].mirror()])
    return {"bumper_rear": ("paint", np.array(c.d.PIVOTS["bumper_rear"], float), pair(halves)), "cutout": ("black_trim", ZERO, pair(backs))}


def wall(c):
    """Bulkhead with a window between seats and engine: (dark, glass)."""
    k = c.d.CABIN
    y, (half, z0, z1) = k["back"], k["engine_window"]
    low = k["floor"] - 0.010
    side = lambda z: c.skin.side(0 * z + y, z)[:, 0]
    z = np.linspace(low, z0, 9)
    e = np.where((z > 0.22) & (z < 0.765), WALL, 0.012)
    rows = [loft([[(-x, y, h), (x, y, h)] for x, h in zip(side(z) - e, z)], False, False, 30, (0, 1, 0))]
    reach = float(side(np.array([z0]))[0]) - 0.012
    top = lambda x: float(c.skin.top(abs(x), y)[0, 2]) - 0.012
    for s in (-1, 1):
        x = np.linspace(half, reach, 7)
        rows.append(loft([[(s * a, y, z0), (s * a, y, max(top(a), z0 + 0.001))] for a in x], False, False, 30, (0, 1, 0)))
    rows.append(loft([[(a, y, z1), (a, y, top(a))] for a in np.linspace(-half, half, 9)], False, False, 30, (0, 1, 0)))
    dark = [plates_both(join(rows))]
    # frame around the glass
    f = np.array([(-half, z0), (half, z0), (half, z1), (-half, z1)])
    dark += [tube([(*a, y + 0.004), (*b, y + 0.004)] @ np.array([[1, 0, 0], [0, 0, 1], [0, 1, 0]]), 0.009, 5) for a, b in zip(f, np.roll(f, -1, 0))]
    pane = loft([[(-half, y - 0.006, h), (half, y - 0.006, h)] for h in (z0, z1)], False, False, 30, (0, 1, 0))
    return dark, plates_both(pane)


def bay(c):
    """Dark tub around the engine, up to the skin above the wheels."""
    d = c.d
    x, y0, y1, low, rim = details.liner_wall(d, False) - 0.02, d.CABIN["back"] - 0.012, -1.78, 0.150, 0.800
    out = [
        loft([[(s * x, y, low), (s * x, y, rim)] for y in (y0, y1)], False, False, 30, (-s, 0, 0)) for s in (-1, 1)
    ] + [
        loft([[(-x, y, low), (x, y, low)] for y in (y0, y1)], False, False, 30, (0, 0, 1)),
        loft([[(-x, y1, low), (x, y1, low)], [(-x, y1, rim), (x, y1, rim)]], False, False, 30, (0, 1, 0)),
    ]
    y = np.linspace(y0, y1, 9)
    edge = np.minimum(c.skin.side(y, 0 * y + rim)[:, 0], c.skin.side(y, 0 * y + rim + 0.004)[:, 0]) - 0.014
    out += [loft([[(s * (x - 0.004), a, rim), (s * b, a, rim)] for a, b in zip(y, edge)], False, False, 30, (0, 0, 1)) for s in (-1, 1)]
    return out


def engine():
    """Ten cylinders in two banks, one plenum, ten runners: seen through the pane in the lid and in the mirror. {material: [mesh]}"""
    fine = Quality.rolled_edges
    metal, bright, accent = [], [], []
    y0 = -1.06
    metal.append(rbox((0.44, 0.60, 0.30), (0, y0, 0.36), 0.02))
    metal.append(rbox((0.34, 0.36, 0.30), (0, y0 - 0.50, 0.38), 0.05))
    for s in (-1, 1):
        bank = lambda m, s=s: m.rotate((0, 1, 0), s * 38).move(s * 0.205, y0, 0.590)
        metal.append(bank(rbox((0.165, 0.60, 0.17), (0, 0, -0.03), 0.015)))
        accent.append(bank(rbox((0.135, 0.585, 0.045), (0, 0, 0.075), 0.014)))
        for q in np.linspace(-0.24, 0.24, 9) if fine else ():
            accent.append(bank(rbox((0.120, 0.008, 0.012), (0, q, 0.101), 0.002)))
        for i in range(5):  # one runner per cylinder
            y = y0 + (i - 2) * 0.112
            bright.append(tube([(s * 0.050, y, 0.800), (s * 0.115, y, 0.805), (s * 0.150, y, 0.765), (s * 0.135, y, 0.690)], 0.021, 9))
        bright.append(tube([(s * 0.50, y0 + 0.30, 0.790), (s * 0.12, y0 + 0.02, 0.855), (0.0, y0 - 0.02, 0.858)], 0.012, 6))
    metal.append(rbox((0.150, 0.600, 0.085), (0, y0, 0.800), 0.025))
    accent.append(rbox((0.060, 0.460, 0.008), (0, y0, 0.844), 0.003))
    bright.append(outward(lathe([(0.0, 0.052), (0.045, 0.052), (0.050, 0.046), (0.030, 0.040), (0.028, 0.0)], 20, "y", 35)).move(0, y0 + 0.300, 0.800))
    return {"metal_dark": metal, "chrome": bright, "interior_accent": accent}


def chassis(c):
    """Axles and silencer; the shared one leads a pipe from the front."""
    d = c.d
    pipes, d.EXHAUST = d.EXHAUST, []
    try:
        out = [details.underbody(d)[1]]
    finally:
        d.EXHAUST = pipes
    out.append(rbox((0.62, 0.20, 0.17), (0, -1.90 + 0.02, 0.36), 0.05))
    return join(out)


def corners(c):
    """Angle strips in the foot wells. The front and the inner side of a wheel well are two sheets each, 2 mm apart, and stood open where they meet."""
    d = c.d
    a = np.radians(np.linspace(135, 185, 12))
    r = kit.arch_radius(a, *d.ARCH_FRONT[1:]) + details.LINER
    y, z = d.AXLE + r * np.cos(a), d.ARCH_FRONT[0] + r * np.sin(a)
    x = details.liner_wall(d, True) - 0.004
    y, z = np.append(y, y[-1]), np.append(z, 0.235)
    return loft([[(x, p + 0.030, q), (x, p - 0.004, q), (x + 0.020, p - 0.004, q)] for p, q in zip(y, z)], False, False, 60, (-1, -1, 0)).both()


def extra(c, lod):
    out = {**barbs(c), **feathers(c), **pipes_cutout(c)}
    if Quality.far:
        return out
    dark, pane = wall(c)
    y = c.d.CABIN["back"]
    dark += bay(c)
    side = flank(c, y - 0.004, y + 0.18, 0.043, c.d.CABIN["belt"])
    sill = flank(c, y + 0.24, c.d.AXLE - c.d.ARCH_FRONT[1] - 0.03, 0.028, c.closed["door_R"][0][:, 2].min() + 0.100)  # behind the lower edge of the cards
    # inner side of the lid, with the pane left out
    dom = c.lids["tail"]
    lid = c.cut(c.flat("trunk", dom), c.flat("glass_engine", dom), 0.075 if Quality.rolled_edges else 0.150, dom, offset=-0.024, flange=0, gap=-0.003, max_error=40).flip()
    out["interior_wall"] = ("interior_dark", ZERO, join([*dark, side, sill, lid.both(), corners(c)]))
    out["glass_wall"] = ("glass", ZERO, pane)
    for material, meshes in engine().items():
        out["engine_" + material.split("_")[-1]] = (material, ZERO, join(meshes))
    if lod == 0:
        out["chassis_metal"] = ("metal_dark", ZERO, chassis(c))
    return out
