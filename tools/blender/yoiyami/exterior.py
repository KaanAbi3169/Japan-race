"""Body panels, glass, lamps and trim of the Yoiyami RS, all cut from the skin defined in designs/tsurugane_yoiyami_rs."""

from types import SimpleNamespace

import numpy as np

import designs.tsurugane_yoiyami_rs as design
from exterior import INNER, path, poly
from carkit.mesh import Quality, TiltDomain, join, lathe, loft, panel, plate, rbox, resample, tube, unit
from designs.tsurugane_yoiyami_rs import ARCH_R, ARCH_Z, AXLE, BELT_W, SKIN, STROKE_A, STROKE_B, dome_x, screen_y

FRONT_C = SKIN.front + SKIN.R * np.pi / 2 + SKIN.cx  # unrolled position of the centre line, nose
REAR_C = SKIN.rear - SKIN.R * np.pi / 2 - SKIN.cx
CAR = SimpleNamespace(d=design, skin=SKIN)  # what the shared liners, flanks and covers ask for
HOOD = TiltDomain(SKIN, 0.55)
LID = TiltDomain(SKIN, -0.70)


def uv(v):
    """Continuous body UV: position along the unrolled car, height. Used for liveries and dirt."""
    p = v * [np.sign(v[:, :1].mean()) or 1, 1, 1] if len(v) else v
    q = np.stack([(p[:, 1] + 2.4) / 4.8, np.clip((p[:, 2] + 0.25 * (0.9 - np.abs(p[:, 0]))) / 1.6, 0, 1)], 1)
    return np.clip(q, 0, 1)


def ring(points, step=0.01):
    q = path(points, step)
    return SKIN.ring(q[:, 0], q[:, 1])


def side(points, step=0.01):
    q = path(points, step)
    return SKIN.side(q[:, 0], q[:, 1])


def top(points, step=0.01):
    q = path(points, step)
    return SKIN.top(q[:, 0], q[:, 1])


ARCH_FOOT = 0.322  # m: the last 3 cm of the lip run straight down, else a hanging wheel touches the lower corners


def arch(wy, a0, a1, r=ARCH_R):
    """Arch lip between two angles (degrees, 0 = forward, 90 = up)."""
    a = np.radians(np.linspace(a0, a1, 40))
    along = r * np.cos(a)
    along = np.where(np.sin(a) < 0, np.sign(along) * np.maximum(np.abs(along), ARCH_FOOT), along)
    return SKIN.side(wy + along, ARCH_Z + r * np.sin(a))


def smooth(points, n=60):
    from carkit.surface import Spline

    p = np.array(points, float)
    s = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))])
    q = np.linspace(0, s[-1], n)
    return np.stack([Spline(np.stack([s, p[:, i]], 1))(q) for i in range(p.shape[1])], 1)


# -- shared shut lines (3D, right half) ----------------------------------------------------------------------------------
SILL_Z = 0.150
BUMPER_F_A = 48.0  # angle on the front arch where the bumper joint starts
BUMPER_R_A = 128.0
MAX_ERROR = 6.0  # degrees between the shading normal and the skin before a panel gets extra vertices

LAMP_IN, LAMP_OUT = 2.27, 1.80
L_IN_LO, L_IN_HI = (LAMP_IN, 0.578), (LAMP_IN - 0.03, 0.640)
L_OUT_HI, L_OUT_LO = (LAMP_OUT, 0.700), (LAMP_OUT + 0.035, 0.650)
L_SPLIT = (1.955, 0.6745)  # hood line meets the upper lamp edge

BELT_F, BELT_R = (0.62, 0.880), (-1.16, 0.900)


def belt(y):
    return BELT_F[1] + (BELT_F[0] - y) / (BELT_F[0] - BELT_R[0]) * (BELT_R[1] - BELT_F[1])


def glass_side_x(y, z):
    h = max(z - 0.87, 0)
    return BELT_W(y) - 0.46 * h - 0.52 * h * h


def build_lines():
    k = {}
    k["arch_f_front"] = arch(AXLE, BUMPER_F_A, -29.2)
    k["arch_f_rear"] = arch(AXLE, BUMPER_F_A, 209.2)
    k["arch_r_front"] = arch(-AXLE, -29.2, BUMPER_R_A)
    k["arch_r_rear"] = arch(-AXLE, 209.2, BUMPER_R_A)
    k["sill"] = side([(AXLE - ARCH_FOOT, SILL_Z), (-AXLE + ARCH_FOOT, SILL_Z)])
    k["lamp_low"] = ring([L_IN_LO, (2.10, 0.592), L_OUT_LO])
    k["lamp_in"] = ring([L_IN_LO, L_IN_HI])
    k["lamp_hi_in"] = ring([L_IN_HI, L_SPLIT])
    k["lamp_hi_out"] = ring([L_SPLIT, L_OUT_HI])
    k["lamp_out"] = ring([L_OUT_HI, L_OUT_LO])
    k["nose"] = ring([(FRONT_C, 0.657), (2.42, 0.655, 0.05), L_IN_HI])
    a = k["arch_f_front"][0]
    k["bumper_f"] = np.concatenate([ring([L_OUT_LO, (1.74, 0.628, 0.03), (a[1] + 0.03, a[2] + 0.035)]), a[None]])
    p = k["lamp_hi_in"][-1]
    hood = smooth([(p[0], p[1]), (0.655, 1.60), (0.668, 1.25), (0.668, 0.737)])
    k["hood_side"] = SKIN.top(hood[:, 0], hood[:, 1])
    x = np.linspace(0.668, 0, 40)
    k["hood_rear"] = SKIN.top(x, 0.800 - 0.14 * x**2)
    # windscreen
    ys = np.linspace(0.62, 0.035, 40)
    zs = np.array([0.872 + 0.52 * (screen_y(0.62) - y) for y in ys])
    ws = np.array([glass_side_x(y, z) - 0.068 for y, z in zip(ys, zs)])
    k["ws_side"] = SKIN.top(ws, ys)
    xb = np.linspace(0, ws[0], 30)
    k["ws_base"] = SKIN.top(xb, screen_y(xb) - 0.012 + (ys[0] - screen_y(ws[0]) + 0.012) * (xb / ws[0]) ** 6)
    xt = np.linspace(ws[-1], 0, 30)
    k["ws_top"] = SKIN.top(xt, ys[-1] + 0.10 * (ws[-1] ** 2 - xt**2))
    # rear window
    yr = np.linspace(-1.06, -1.585, 40)
    zr = np.array([0.930 + 0.445 * (y + 1.70 - 0.05) for y in yr])
    wr = np.array([glass_side_x(y, z) - 0.085 for y, z in zip(yr, zr)])
    k["bl_side"] = SKIN.top(wr, yr)
    xt = np.linspace(0, wr[0], 30)
    k["bl_top"] = SKIN.top(xt, yr[0] + 0.12 * (xt**2 - wr[0] ** 2))
    xb = np.linspace(wr[-1], 0, 30)
    k["bl_base"] = SKIN.top(xb, yr[-1] - 0.16 * (wr[-1] ** 2 - xb**2))
    # boot lid
    k["lid_front"] = SKIN.top(xb, yr[-1] - 0.040 - 0.16 * (wr[-1] ** 2 - xb**2))
    c = k["lid_front"][0]
    e = SKIN.ring(-2.24, 0.800)[0]
    s = smooth([(c[0], c[1]), (0.600, -1.90), (0.635, -2.10)], 40)
    a, b = LID.to_domain(SKIN.top(s[-1:, 0], s[-1:, 1]))[0], LID.to_domain(SKIN.ring(-2.24, 0.800))[0]
    over = LID.lift(a + (b - a) * np.linspace(0, 1, 40)[:, None])
    k["lid_side"] = np.concatenate([SKIN.top(s[:-1, 0], s[:-1, 1]), over])
    k["lid_low"] = ring([(-2.24, 0.800), (REAR_C, 0.800)])
    # full width tail panel
    k["tail_hi"] = ring([(-2.24, 0.800), (-2.02, 0.796)])
    k["tail_out"] = ring([(-2.02, 0.796), (-1.99, 0.700)])
    k["tail_low"] = ring([(-1.99, 0.700), (-2.30, 0.690), (REAR_C, 0.690)])
    a = k["arch_r_rear"][-1]
    k["bumper_r"] = np.concatenate([ring([(-1.99, 0.700), (-1.80, 0.665, 0.05), (a[1] - 0.03, a[2] + 0.035)]), a[None]])
    # doors and side glass
    k["door_low"] = side(
        [(BELT_F[0], belt(BELT_F[0])), (0.665, 0.62, 0.2), (0.648, 0.262, 0.05), (-0.50, 0.262, 0.16), (-0.700, 0.52, 0.12), (-0.628, belt(-0.628))]
    )
    k["door_belt"] = side([(-0.628, belt(-0.628)), (BELT_F[0], belt(BELT_F[0]))])
    k["dlo_rear_belt"] = side([(-0.628, belt(-0.628)), BELT_R])
    k["dlo"] = side([BELT_R, (-1.015, 1.093, 0.03), (-0.72, 1.168, 0.2), (-0.30, 1.196, 0.3), (-0.02, 1.178, 0.15), (0.22, 1.085, 0.1), BELT_F])
    return k


def rev(p):
    return p[::-1]


def sym(a, b):
    return (np.array([a, b]), "sym")


def gap(*lines):
    return [(p, "gap") for p in lines]


def body_shell(k, h, trim=False):
    """One piece side frame: front wing, A-pillar, roof, C-pillar, quarter, sill. trim: bare copy for the headliner."""
    outer = [
        *gap(k["arch_f_rear"], k["sill"], k["arch_r_front"], rev(k["bumper_r"]), rev(k["tail_out"]), rev(k["tail_hi"])),
        *gap(rev(k["lid_side"]), rev(np.concatenate([k["bl_side"], k["lid_front"][:1]])), rev(k["bl_top"])),
        sym(k["bl_top"][0], k["ws_top"][-1]),
        *gap(rev(k["ws_top"]), rev(k["ws_side"]), np.array([k["ws_side"][0], k["hood_side"][-1]])),
        *gap(rev(k["hood_side"]), k["lamp_hi_out"], k["lamp_out"], k["bumper_f"]),
    ]
    door = gap(k["door_low"], k["dlo_rear_belt"], k["dlo"])
    if trim:
        return panel(SKIN, [outer, door], h, body_uv=uv, flange=0, gap=-0.003)
    ys = np.linspace(1.85, 0.72, 50)
    lines = []
    for d in (0.010, 0.0, -0.010):
        lines.append(SKIN.side(ys, STROKE_A(ys) + d))
        yb = np.linspace(-0.66, -1.98, 60)
        lines.append(SKIN.side(yb, STROKE_B(yb) + d))
    lines += quarter_lip() + shoulder_rows() + sill_rows(0.92, -0.92) + wing_rows(k)
    for wy in (AXLE, -AXLE):
        a = np.radians(np.linspace(-15, 195, 60))
        for r in (ARCH_R + 0.012, ARCH_R + 0.05, ARCH_R + 0.095):
            y, z = wy + r * np.cos(a), ARCH_Z + r * np.sin(a)
            ok = (z > SILL_Z + 0.02) & (z < 0.76)
            lines.append(SKIN.side(y[ok], z[ok]))
    if not Quality.far:
        return panel(SKIN, [outer, door], h, lines, body_uv=uv, flange=0.022, max_error=MAX_ERROR)
    Quality.far = False  # the distant model has no rows of edges but this one, else the corner of the tail is cut off by 9 cm
    try:
        return panel(SKIN, [outer, door], h, quarter_lip()[2:3], body_uv=uv, flange=0.022)
    finally:
        Quality.far = True


def quarter_lip():
    """Rows along the crisp upper edge of the rear quarter, continuing the edge of the boot lid."""
    ts = np.linspace(-2.26, -1.98, 14)
    ws = []
    for t in ts:
        w = np.linspace(0.45, 1.0, 220)
        p = SKIN.lift(np.stack([np.full_like(w, t), w], 1))
        n = SKIN.normal(p)
        score = np.abs(n[:, 2] - 0.70) + 10 * (p[:, 2] > 0.97) + 10 * (p[:, 2] < 0.82)
        ws.append(w[np.argmin(score)])
    ws = np.polyval(np.polyfit(ts, ws, 3), ts)
    return [SKIN.lift(np.stack([ts, ws + d], 1)) for d in (-0.022, -0.012, -0.004, 0.004, 0.012, 0.022)]


def turn_rows(t, low, high, count):
    """`count` rows between two borders (heights w in the unrolled domain), spaced by how far the normal turns."""
    out = []
    share = np.linspace(0, 1, count + 2)[1:-1]
    for ti, a, b in zip(t, low, high):
        w = np.linspace(a, b, 90)
        n = SKIN.normal(SKIN.lift(np.stack([np.full_like(w, ti), w], 1)))
        turn = np.arccos(np.clip(np.sum(n[1:] * n[:-1], 1), -1, 1)) + 1e-5
        total = np.concatenate([[0], np.cumsum(turn)])
        out.append(np.interp(share * total[-1], total, w))
    return [SKIN.lift(np.stack([t, row], 1)) for row in np.array(out).T]


def height_w(t, z):
    """Domain height of the point at true height z."""
    return SKIN.to_domain(SKIN.ring(t, z))[:, 1]


def sill_rows(y0, y1, levels=None):
    """Rows along the kick above the sill (side_x: 0.225 to 0.275)."""
    y = np.linspace(y0, y1, 40)
    return [SKIN.side(y, np.full_like(y, z)) for z in levels or ((0.275, 0.2625, 0.250, 0.2375, 0.225) if Quality.rolled_edges else (0.273, 0.250, 0.227))]


def shoulder_rows():
    """Behind the door: rows over the shoulder up to its flattest point, then through the fillet into the C-pillar."""
    t = np.linspace(-0.64, -1.95, 45)
    low = height_w(t, 0.835)
    crest = []
    for ti, a in zip(t, low):
        w = np.linspace(a, a + 0.22, 160)
        up = SKIN.normal(SKIN.lift(np.stack([np.full_like(w, ti), w], 1)))[:, 2]
        # the first local maximum of the upward component is the top of the shoulder
        i = next((i for i in range(1, len(w) - 1) if up[i] >= up[i - 1] and up[i] > up[i + 1] and up[i] > 0.6), len(w) - 1)
        crest.append(w[i])
    crest = np.array(crest)
    fine = Quality.rolled_edges
    rows = turn_rows(t, low, crest, 4 if fine else 3)
    rows.append(SKIN.lift(np.stack([t, crest], 1)))
    m = t < -1.10
    return rows + turn_rows(t[m], crest[m], crest[m] + 0.11, 5 if fine else 4)


def wing_rows(k):
    """Front wing: rows over the crown between the front stroke and the bonnet line."""
    y = np.linspace(0.74, 1.80, 40)
    edge = SKIN.to_domain(k["hood_side"][::-1])
    return turn_rows(y, height_w(y, STROKE_A(y) + 0.016), np.interp(y, edge[:, 0], edge[:, 1]), 3)


def door(k, h):
    ys = np.linspace(0.64, -0.68, 60)
    lines = [SKIN.side(ys, STROKE_A(ys) + d) for d in (0.010, 0.0, -0.010)]
    lines += [SKIN.side(ys, STROKE_B(ys) + d) for d in (0.010, 0.0, -0.010)]
    lines += sill_rows(0.62, -0.60, None if Quality.rolled_edges else (0.274,))
    top_edge = SKIN.to_domain(SKIN.side(ys, belt(ys)))[:, 1]
    lines += turn_rows(ys, height_w(ys, 0.800), top_edge, 5 if Quality.rolled_edges else 3)
    return panel(SKIN, [gap(k["door_low"], k["door_belt"])], h, lines, body_uv=uv, flange=0.024, max_error=MAX_ERROR)


def hood(k, h):
    outer = [*gap(k["nose"], k["lamp_hi_in"], k["hood_side"], k["hood_rear"]), (HOOD.lift(np.linspace(HOOD.to_domain(k["hood_rear"][-1])[0], HOOD.to_domain(k["nose"][0])[0], 60)), "sym")]
    ys = np.linspace(0.82, 2.0, 50)
    lines = [SKIN.top(dome_x(ys) + d, ys) for d in (-0.022, -0.008, 0.008, 0.022)]
    return panel(SKIN, [outer], h, lines, HOOD, body_uv=uv, flange=0.022, max_error=MAX_ERROR).both()


def lid(k, h):
    outer = [*gap(k["lid_front"][::-1][:-1], k["lid_side"], k["lid_low"]), (LID.lift(np.linspace(LID.to_domain(k["lid_low"][-1])[0], LID.to_domain(k["lid_front"][-1])[0], 80)), "sym")]
    # the crisp ducktail edge needs rows of its own
    x = np.linspace(0, 0.64, 40)
    q = np.stack([x, np.zeros_like(x)], 1)
    tip = LIP(x)
    lines = [LID.lift(q + np.stack([0 * x, tip + d], 1)) for d in (-0.030, -0.018, -0.008, 0.0, 0.008, 0.018, 0.030)]
    return panel(SKIN, [outer], h, lines, LID, body_uv=uv, flange=0.020, max_error=MAX_ERROR).both()


def LIP(x):
    """Tilted-domain position of the rear edge of the boot lid (point where the skin faces 45 degrees up)."""
    out = []
    for xi in np.atleast_1d(x):
        v = np.linspace(-1.70, -1.30, 160)
        p = LID.lift(np.stack([np.full_like(v, xi), v], 1))
        ok = ~np.isnan(p[:, 0])
        n = SKIN.normal(p[ok])
        out.append(v[ok][np.argmin(np.abs(n[:, 2] - 0.70) + 10 * (n[:, 1] > 0) + 10 * (p[ok][:, 1] > -2.0))])
    # even powers only: the mirrored halves must meet without a kink
    x = np.atleast_1d(x)
    basis = np.stack([np.ones_like(x), x**2, x**4], 1)
    return basis @ np.linalg.lstsq(basis, np.array(out), rcond=None)[0]


INTAKE = [(2.31, 0.205, 0.02), (2.19, 0.455, 0.03)]
SIDE_INTAKE = [(2.13, 0.215, 0.02), (1.875, 0.235, 0.02), (1.90, 0.470, 0.02), (1.965, 0.470, 0.02)]
SLIT = [(2.36, 0.535, 0.008), (2.325, 0.575, 0.008)]


def half_open(points):
    """Opening that crosses the centre line: left edge on x = 0."""
    lo, hi = points
    return [
        (ring([(FRONT_C, lo[1]), lo, hi, (FRONT_C, hi[1])], 0.008), "gap"),
    ]


def bumper_front(k, h):
    bottom = ring([(k["arch_f_front"][-1][1], SILL_Z), (FRONT_C, 0.140)])
    outer = [
        *gap(k["arch_f_front"], bottom),
    ]
    # centre line, interrupted by the two central openings
    zs = [0.140, INTAKE[0][1], INTAKE[1][1], SLIT[0][1], SLIT[1][1], 0.657]
    centre = lambda a, b: (ring([(FRONT_C, a), (FRONT_C, b)]), "sym")
    outer += [
        centre(zs[0], zs[1]),
        (ring([(FRONT_C, zs[1]), *INTAKE, (FRONT_C, zs[2])], 0.008), "gap"),
        centre(zs[2], zs[3]),
        (ring([(FRONT_C, zs[3]), *SLIT, (FRONT_C, zs[4])], 0.008), "gap"),
        centre(zs[4], zs[5]),
        *gap(k["nose"], rev(k["lamp_in"]), k["lamp_low"], k["bumper_f"]),
    ]
    q = poly(SIDE_INTAKE, 0.008)
    hole = [(SKIN.ring(q[:, 0], q[:, 1]), "gap")]
    t = np.linspace(FRONT_C, 1.7, 60)
    p = SKIN.ring(t, 0.60)
    zl = 0.612 + 0.030 * (p[:, 0] / 0.6) ** 2
    lines = [SKIN.ring(t, zl + d) for d in (0.010, 0, -0.010)]
    return panel(SKIN, [outer, hole], h, lines, body_uv=uv, flange=0.030, max_error=MAX_ERROR).both()


PLATE_Z = (0.455, 0.640)
# three slanted outlets behind the rear wheels, echoing the lamp strokes
REAR_VENTS = [
    [(t, 0.330 + 0.028 * i, 0.006), (t + 0.024, 0.330 + 0.028 * i, 0.006), (t - 0.020, 0.505, 0.006), (t - 0.044, 0.505, 0.006)]
    for i, t in enumerate((-1.905, -1.965, -2.025))
]


def bumper_rear(k, h):
    bottom = ring([(REAR_C, 0.300), (-2.345, 0.300, 0.04), (-2.250, 0.190, 0.05), (k["arch_r_rear"][0][1], SILL_Z)])
    centre = lambda a, b: (ring([(REAR_C, a), (REAR_C, b)]), "sym")
    outer = [
        *gap(k["tail_low"]),
        centre(0.690, PLATE_Z[1]),
        (ring([(REAR_C, PLATE_Z[1]), (REAR_C + 0.235, PLATE_Z[1], 0.02), (REAR_C + 0.205, PLATE_Z[0], 0.02), (REAR_C, PLATE_Z[0])], 0.008), "gap"),
        centre(PLATE_Z[0], 0.300),
        *gap(bottom, k["arch_r_rear"], rev(k["bumper_r"])),
    ]
    holes = []
    for q in REAR_VENTS:
        q = poly(q, 0.008)
        holes.append([(SKIN.ring(q[:, 0], q[:, 1]), "gap")])
    return panel(SKIN, [outer, *holes], h, body_uv=uv, flange=0.030).both()


def glass_outlines(k):
    """Door glass and quarter glass inside the black window surround (side view)."""
    m = 0.017
    d = [(0.485, belt(0.485) + m, 0.02), (0.235, 1.045, 0.10), (-0.03, 1.150, 0.12), (-0.30, 1.178, 0.3), (-0.517, 1.168, 0.015), (-0.592, belt(-0.592) + m, 0.012)]
    q = [(-0.645, belt(-0.645) + m, 0.010), (-0.572, 1.163, 0.012), (-0.74, 1.146, 0.1), (-0.995, 1.080, 0.03), (-1.122, belt(-1.122) + m, 0.012)]
    return d, q


def loop_side(points):
    q = poly(points, 0.01)
    return SKIN.side(q[:, 0], q[:, 1])


def glazing(k, h):
    """Returns black surround, door glass, quarter glass, screen, rear window and their black borders."""
    d, q = glass_outlines(k)
    dl, ql = loop_side(d), loop_side(q)
    # In the game only the folds along the belt and below the screen stay: the driver would see the paint behind them.
    edge = 0.010 if Quality.rolled_edges else 0.0
    rim = "gap" if Quality.rolled_edges else "open"
    belt_line, window = [(k["dlo_rear_belt"], "gap")], [(k["dlo"], rim)]
    q_front = np.linspace(0.60, 0.25, 12)  # along the middle of the corner at the mirror, where the skin turns from the shoulder into the pillar
    corner = [SKIN.side(q_front, np.interp(q_front, [0.235, 0.485, 0.62], [1.062, 0.922, 0.881]))]
    surround = panel(SKIN, [[*belt_line, *window, *gap(rev(k["door_belt"]))], [(dl, rim)], [(ql, rim)]], h, corner, offset=-0.003, flange=0.008 if Quality.rolled_edges else 0.014)
    inner_h = h / 1.3 * INNER  # second sheets that only the cabin sees, else rubber and printed borders are see-through from there
    if not Quality.far:
        lines = [(k["dlo_rear_belt"], "open"), (k["dlo"], "open"), (rev(k["door_belt"]), "open")]
        surround = join([surround, panel(SKIN, [lines, [(dl, "open")], [(ql, "open")]], inner_h, offset=-0.0125, flange=0.0, gap=-0.008).flip()])
    door_glass = panel(SKIN, [gap(dl)], h * 1.5, offset=-0.008, flange=0.003, gap=-0.003)
    quarter = panel(SKIN, [gap(ql)], h * 1.5, offset=-0.008, flange=0.003, gap=-0.012 if Quality.far else -0.003)
    out = {"surround": surround, "door": door_glass, "quarter": quarter}
    for name, tilt, a, sides, b, c in (
        ("screen", 0.55, k["ws_base"], k["ws_side"], k["ws_top"], 0.034),
        ("rear", -0.55, rev(k["bl_base"]), rev(k["bl_side"]), rev(k["bl_top"]), 0.034),
    ):
        dom = TiltDomain(SKIN, tilt)
        outer = [*gap(a, sides, b), sym(b[-1], a[0])]
        # inner edge of the printed border
        lo, hi = a[:, :2], b[:, :2]
        s = np.sign(b[-1][1] - a[0][1])
        cos = 0.86
        a2 = np.stack([lo[:, 0] * (1 - c / lo[-1, 0]), lo[:, 1] + s * c * cos * (1.5 if name == "screen" else 1.2)], 1)
        b2 = np.stack([hi[:, 0] * (1 - c / hi[0, 0]), hi[:, 1] - s * c * cos * 1.2], 1)
        n = len(sides)
        s2 = np.stack([sides[:, 0] - c, sides[:, 1]], 1)
        lim = (s2[:, 1] - a2[-1, 1]) * s > 0.004
        lim &= (b2[0, 1] - s2[:, 1]) * s > 0.004
        s2 = np.concatenate([a2[-1:], s2[lim], b2[:1]])
        a3, s3, b3 = (SKIN.top(r[:, 0], r[:, 1]) for r in (a2, s2, b2))
        inner = [*gap(a3, s3, b3), sym(b3[-1], a3[0])]
        out[name] = panel(SKIN, [inner], h * 1.5, [], dom, gap=-0.002, flange=0.0, offset=-0.004).both()
        base = "gap" if name == "screen" else rim
        frame = [(a, base), (sides, rim), (b, rim), sym(b[-1], b3[-1]), (rev(b3), "raw"), (rev(s3), "raw"), (rev(a3), "raw"), sym(a3[0], a[0])]
        border = [panel(SKIN, [frame], h, [], dom, offset=-0.003, flange=0.010 if base == "gap" else edge, gap=0.0028 if Quality.rolled_edges else 0.0012)]
        if not Quality.far:
            border.append(panel(SKIN, [[(p, "sym" if kind == "sym" else "raw") for p, kind in frame]], inner_h, [], dom, offset=-0.009, flange=0.0).flip())
        out[name + "_border"] = join(border).both()
    return out


def cowl(k, h):
    """Black scuttle between bonnet and windscreen."""
    outer = [
        *gap(rev(k["hood_rear"]), np.array([k["hood_side"][-1], k["ws_side"][0]]), rev(k["ws_base"])),
        sym(k["ws_base"][0], k["hood_rear"][-1]),
    ]
    return panel(SKIN, [outer], h, [], TiltDomain(SKIN, 0.2), offset=-0.010, flange=0.0, gap=-0.010).both()  # reaches under bonnet and glass


def rear_scuttle(k, h):
    """The same between rear window and boot lid, almost flush."""
    outer = [
        *gap(rev(k["lid_front"]), np.array([k["lid_front"][0], k["bl_base"][0]]), k["bl_base"]),
        sym(k["bl_base"][-1], k["lid_front"][-1]),
    ]
    return panel(SKIN, [outer], h, [], TiltDomain(SKIN, -0.4), offset=-0.0055, flange=0.0, gap=-0.012).both()


def ring_panel(points, h, offset, flange=0.004, kind="gap", mirror=True, gap_=0.0):
    q = poly(points, 0.008)
    m = panel(SKIN, [[(SKIN.ring(q[:, 0], q[:, 1]), kind)]], h, offset=offset, flange=flange, gap=gap_)
    return m.both() if mirror else m


def centre_panel(points, h, offset, flange=0.004, c=FRONT_C):
    """Panel across the centre line. points run from the centre outwards and back."""
    p = ring([(c, points[0][1]), *points, (c, points[-1][1])], 0.008)
    return panel(SKIN, [[(p, "gap"), sym(p[-1], p[0])]], h, offset=offset, flange=flange, gap=0.0).both()


def ring_bar(points, width, thick, inset, sides=4, n=40, mirror=True, taper=False):
    """Blade that follows the skin at a given inset."""
    q = resample(np.array(points, float), 0.035 / Quality.round)
    p = SKIN.ring(q[:, 0], q[:, 1])
    nn = SKIN.normal(p)
    p = p - nn * inset
    up = np.array([0, 0, 1.0])
    rings = []
    for i, (c, m) in enumerate(zip(p, nn)):
        m = unit(m * [1, 1, 0])
        s = 1.0 if not taper else 0.35 + 0.65 * np.sin(np.pi * min(1, (i + 0.6) / len(p) * 1.0 + 0.0) * 0.5)
        rings.append([c + m * width / 2 + up * thick * 0.25 * s, c - m * width / 2 + up * thick / 2 * s, c - m * width / 2 - up * thick / 2 * s, c + m * width / 2 - up * thick * 0.25 * s])
    if Quality.rolled_edges:
        m = loft(rings, True, True, 30)
    else:  # the back of the blade is never seen
        m = loft([[r[2], r[3], r[0], r[1]] for r in rings], False, False, 30)
        if np.sum((m.v - np.array(rings).mean(1).repeat(1, 0)[np.argmin(np.linalg.norm(m.v[:, None] - np.array(rings).mean(1)[None], axis=2), 1)]) * m.n) < 0:
            m = m.flip()
    return m.both() if mirror else m


def exterior(h=0.032):
    """All skin parts: {part name: (material, mesh)}."""
    k = build_lines()
    parts = {}

    def add(name, material, *meshes):
        parts[name] = (material, join(list(meshes)))

    add("body", "paint", body_shell(k, h).both())
    d = door(k, h)
    add("door_R", "paint", d)
    add("door_L", "paint", d.mirror())
    add("hood", "paint", hood(k, h * 1.1))
    add("trunk", "paint", lid(k, h * 0.6 if Quality.far else min(h, 0.045)))
    add("bumper_front", "paint", bumper_front(k, h))
    add("bumper_rear", "paint", bumper_rear(k, h))
    g = glazing(k, h * 1.3)
    add("glass_windshield", "glass", g["screen"])
    add("glass_rear", "glass", g["rear"])
    add("glass_door_R", "glass", g["door"])
    add("glass_door_L", "glass", g["door"].mirror())
    add("glass_quarter", "glass", g["quarter"].both())
    add("body_trim", "black_trim", g["surround"].both(), g["screen_border"], g["rear_border"], cowl(k, h * 1.3), rear_scuttle(k, h * 1.3))
    lamp = [*gap(rev(k["lamp_in"]), k["lamp_low"], rev(k["lamp_out"]), rev(k["lamp_hi_out"]), rev(k["lamp_hi_in"]))]
    add("headlight_glass", "glass", panel(SKIN, [lamp], h, offset=-0.002, flange=0.004, gap=0.0025).both())
    add("headlight_housing", "black_trim", panel(SKIN, [lamp], h, offset=-0.075, flange=0, gap=0.002).both())
    tail = [*gap(rev(k["tail_out"]), rev(k["tail_hi"]), k["lid_low"]), sym(k["lid_low"][-1], k["tail_low"][-1]), *gap(rev(k["tail_low"]))]
    add("tail_panel", "black_trim", panel(SKIN, [tail], h, offset=-0.012, flange=0.004, gap=0.0025).both())
    return parts, k
