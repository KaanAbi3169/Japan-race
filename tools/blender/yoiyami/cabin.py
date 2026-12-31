"""Cabin of the Yoiyami RS (right-hand drive). Modelled for the driver's camera: closest parts carry most triangles."""

import numpy as np

from carkit.mesh import Mesh, Quality, join, lathe, loft, panel, plate, rbox, rsection, segments_for, shade, torus, tube, unit
import cockpit
from cabin import EDGE, flank, gauge
from details import liner_foot, liner_top
from details import text
from yoiyami.details import DRIVER, shown
from yoiyami.exterior import BELT_F, CAR, SKIN, belt, body_shell, gap, poly, side
from designs.tsurugane_yoiyami_rs import ARCH_REAR, AXLE, CABIN

WHEEL_HUB = np.array([DRIVER, 0.200, 0.782])
COLUMN_TILT = 21.0  # degrees between the steering axis and the horizontal


def seat(x, side_sign=1):
    """Fixed-back bucket: shell, padded cushions, bolsters and harness slots."""
    dark, cloth, accent = [], [], []
    yaw = 0
    # seat frame: v along the back, starting at the hip point
    hip = np.array([x, -0.42, 0.33])
    rec = np.radians(21)
    up = np.array([0, -np.sin(rec), np.cos(rec)])
    fwd = np.array([0, np.cos(rec), np.sin(rec)])
    ex = np.array([1.0, 0, 0])

    def back_section(s, w, depth, wing, thick):
        """Closed ring: concave front with side wings, shell behind."""
        u = np.array([-1.0, -0.86, -0.66, -0.35, 0, 0.35, 0.66, 0.86, 1.0])
        front = np.array([wing, wing * 0.92, wing * 0.30, 0.0, -0.004, 0.0, wing * 0.30, wing * 0.92, wing]) + thick
        rear = np.array([wing * 0.55, wing * 0.1, -0.02, -0.035, -0.04, -0.035, -0.02, wing * 0.1, wing * 0.55])
        c = hip + up * s + fwd * depth
        a = [c + ex * (uu * w / 2) + fwd * d for uu, d in zip(u, front)]
        b = [c + ex * (uu * w / 2 * 1.02) + fwd * d for uu, d in zip(u[::-1], rear[::-1])]
        return a, b

    spec = [(0.02, 0.44, 0.0, 0.085, 0.05), (0.14, 0.47, -0.005, 0.105, 0.05), (0.28, 0.50, -0.005, 0.120, 0.05), (0.42, 0.53, 0.0, 0.105, 0.05), (0.52, 0.52, 0.0, 0.070, 0.05), (0.59, 0.40, 0.002, 0.045, 0.05), (0.64, 0.28, 0.006, 0.040, 0.05), (0.72, 0.265, 0.012, 0.038, 0.05), (0.79, 0.25, 0.014, 0.034, 0.045), (0.825, 0.20, 0.014, 0.020, 0.030)]
    fr, sh = [], []
    for sp in spec:
        a, b = back_section(*sp)
        fr.append(a)
        sh.append([a[-1], *b, a[0]])
    cloth.append(loft(fr, False, False, 50, fwd))
    dark.append(loft(sh, False, False, 50, -fwd))
    top = [*fr[-1], *sh[-1][1:-1]]
    c = np.mean(top, 0)
    n = len(top)
    cap = shade(np.array([*top, c]), [(i, (i + 1) % n, n) for i in range(n)], 60)
    dark.append(cap if cap.n[:, 2].mean() > 0 else cap.flip())
    # raised centre insert on the backrest
    ins = []
    for s, w in ((0.06, 0.20), (0.20, 0.23), (0.36, 0.25), (0.50, 0.22)):
        c = hip + up * s + fwd * 0.052
        ins.append([c - ex * w / 2, c - ex * w * 0.40 + fwd * 0.014, c + ex * w * 0.40 + fwd * 0.014, c + ex * w / 2])
    accent.append(loft(ins, False, False, 40, fwd))
    # cushion
    cu = []
    for t, w, z, b in ((0.0, 0.43, 0.385, 0.075), (0.14, 0.46, 0.380, 0.085), (0.30, 0.49, 0.395, 0.080), (0.42, 0.49, 0.410, 0.060), (0.49, 0.48, 0.395, 0.035), (0.515, 0.47, 0.345, 0.02)):
        y = -0.455 + t
        u = np.array([-1.0, -0.88, -0.68, -0.4, 0, 0.4, 0.68, 0.88, 1.0])
        d = np.array([b * 0.7, b, b * 0.35, 0, -0.006, 0, b * 0.35, b, b * 0.7])
        cu.append([(x + uu * w / 2, y, z + dd) for uu, dd in zip(u, d)])
    cloth.append(loft(cu, False, False, 55, (0, 0, 1)))
    for s in (-1, 1):
        ring = [[(x + s * 0.252, y, 0.22), (x + s * 0.252, y, z)] for y, z in ((-0.50, 0.40), (-0.455, 0.445), (-0.15, 0.462), (-0.03, 0.452), (0.045, 0.40), (0.065, 0.33))]
        dark.append(loft(ring, False, False, 40, (s, 0, 0)))
        dark.append(rbox((0.035, 0.46, 0.045), (x + s * 0.17, -0.20, 0.215), 0.006))
    ins = []
    for t, w, z in ((0.05, 0.23, 0.381), (0.20, 0.25, 0.388), (0.34, 0.26, 0.402), (0.43, 0.25, 0.411)):
        y = -0.455 + t
        ins.append([(x - w / 2, y, z), (x - w * 0.42, y, z + 0.012), (x + w * 0.42, y, z + 0.012), (x + w / 2, y, z)])
    accent.append(loft(ins, False, False, 40, (0, 0, 1)))
    # harness slots
    for s in (-1, 1):
        c = hip + up * 0.585 + fwd * 0.066 + ex * s * 0.075
        dark.append(rbox((0.055, 0.010, 0.026), (0, 0, 0), 0.004).rotate((1, 0, 0), 21).move(*c))
    # three-point belt, parked
    o = np.sign(x)
    web = [(x + o * 0.275, -0.60, 0.930), (x + o * 0.270, -0.59, 0.700), (x + o * 0.268, -0.575, 0.450), (x + o * 0.270, -0.52, 0.260)]
    accent.append(tube(web, 0.024, 6, True, 60, 0.12, (0, 1, 0)))
    dark.append(rbox((0.03, 0.05, 0.09), (x + o * 0.285, -0.60, 0.950), 0.008))
    dark.append(tube([(x - o * 0.262, -0.40, 0.25), (x - o * 0.258, -0.37, 0.45)], 0.012, 6))
    dark.append(rbox((0.030, 0.028, 0.055), (x - o * 0.258, -0.365, 0.47), 0.006))
    return dark, cloth, accent


def steering_wheel():
    """Built around the hub, rim plane = xz, facing the driver (-y), then tilted by the column."""
    R = 0.178
    parts, accent, metal = [], [], []
    a = np.linspace(0, 2 * np.pi, segments_for(48, 16) + 1)[:-1]
    # flat bottom
    r = R - 0.016 * np.clip((-np.sin(a) - 0.80) / 0.2, 0, 1) ** 1.0
    grip = 0.0150 + 0.0022 * np.exp(-(((np.abs(np.cos(a)) - 0.94) / 0.10) ** 2))
    rings = []
    for t, rr, g in zip(a, r, grip):
        e = np.array([np.cos(t), 0, np.sin(t)])
        c = e * rr
        rings.append([c + g * (np.cos(q) * e + np.sin(q) * np.array([0, 1.05, 0])) for q in np.linspace(0, 2 * np.pi, segments_for(10, 5), endpoint=False)])
    rings.append(rings[0])
    m = loft(rings, True, False, 80)
    if np.sum((m.v - unit(m.v * [1, 0, 1]) * R) * m.n) < 0:
        m = m.flip()
    parts.append(m)
    accent.append(rbox((0.022, 0.034, 0.034), (0, 0, R), 0.010))
    for sgn in (-1, 1):
        for dz in (0.0,):
            s = []
            for t, w, d in ((0.045, 0.060, 0.016), (0.09, 0.040, 0.004), (0.135, 0.032, -0.002), (0.172, 0.036, 0.0)):
                s.append([(sgn * t, 0.018 - d + yy, 0.012 - 0.02 * t + zz) for yy, zz in ((-0.010, -w / 2), (-0.013, 0), (-0.010, w / 2), (0.006, w / 2), (0.006, -w / 2))])
            m = loft(s, True, False, 35)
            if np.sum((m.v - m.v.mean(0)) * m.n) < 0:
                m = m.flip()
            parts.append(m)
        parts.append(rbox((0.036, 0.010, 0.040), (sgn * 0.093, 0.000, 0.012), 0.004))
        for i in range(3):
            metal.append(rbox((0.020, 0.006, 0.006), (sgn * 0.093, -0.007, 0.024 - i * 0.012), 0.002))
        parts.append(tube([(sgn * 0.05, 0.038, 0.02), (sgn * 0.13, 0.031, 0.03), (sgn * 0.225, 0.026, 0.035)], [0.010, 0.007, 0.009], 8))
    m = loft([[(-0.020, 0.012, -0.03), (0.020, 0.012, -0.03), (0.020, 0.022, -0.03), (-0.020, 0.022, -0.03)], [(-0.013, 0.004, -0.165), (0.013, 0.004, -0.165), (0.013, 0.014, -0.165), (-0.013, 0.014, -0.165)]], True, True, 30)
    metal.append(m)
    hub = lathe([(-0.018, 0.0), (-0.016, 0.040), (-0.008, 0.054), (0.030, 0.058), (0.060, 0.045)][::1], 24, "y", 40)
    if hub.n[np.argmin(hub.v[:, 1])][1] > 0:
        hub = hub.flip()
    parts.append(hub)
    for i, w in enumerate((0.022, 0.032, 0.042)):
        metal.append(rbox((w, 0.003, 0.0035), (0, -0.0185, 0.008 - i * 0.008), 0.001))
    out = []
    for p in (parts, accent, metal):
        out.append(join(p).rotate((1, 0, 0), -COLUMN_TILT))
    return out


def dashboard():
    dark, accent, black, chrome, white, red = [], [], [], [], [], []
    prof = [(0.74, 0.852), (0.56, 0.868), (0.44, 0.862), (0.365, 0.838), (0.345, 0.815), (0.350, 0.795), (0.372, 0.770), (0.378, 0.725), (0.372, 0.700), (0.392, 0.640), (0.440, 0.560), (0.60, 0.500)]
    xs = np.array([-0.735, -0.68, -0.55, -0.36, -0.14, 0.0, 0.14, 0.36, 0.55, 0.68, 0.735])
    rings = []
    for x in xs:
        end = np.clip((abs(x) - 0.55) / 0.185, 0, 1) ** 2
        cen = np.exp(-((x / 0.17) ** 4))
        rings.append([(x, y - 0.045 * end * (y < 0.6) + 0.030 * cen * (y < 0.45), z - 0.020 * end - 0.012 * cen * (z > 0.8)) for y, z in prof])
    d = loft(rings, False, False, 34, (0, -1, 0.6))
    dark.append(d)
    # accent spear across the passenger side, interrupted by the vents
    for x0, x1 in ((-0.70, -0.16), (0.60, 0.70)):
        s = []
        for x in np.linspace(x0, x1, 7):
            end = np.clip((abs(x) - 0.55) / 0.185, 0, 1) ** 2
            y = 0.368 - 0.045 * end + 0.030 * np.exp(-((x / 0.17) ** 4))
            s.append([(x, y - 0.003, 0.770 - 0.02 * end), (x, y - 0.009, 0.764 - 0.02 * end), (x, y - 0.009, 0.738 - 0.02 * end), (x, y + 0.004, 0.730 - 0.02 * end)])
        accent.append(loft(s, False, False, 30, (0, -1, 0)))
    # instrument hood
    hood_, face = [], []
    hub = np.array([DRIVER, 0.0, 0.0])
    a = np.radians(np.linspace(-8, 188, 21))
    for y, w, h, z0 in ((0.300, 0.190, 0.098, 0.812), (0.345, 0.194, 0.100, 0.812), (0.460, 0.188, 0.090, 0.810), (0.560, 0.165, 0.050, 0.805)):
        hood_.append([(DRIVER + w * np.sign(np.cos(t)) * abs(np.cos(t)) ** 0.75, y + 0.03 * (1 - np.sin(t)) * (y < 0.4), z0 + h * np.sin(t)) for t in a])
    dark.append(loft(hood_, False, False, 50, (0, 0, 1)))
    inner = [[(DRIVER + (p[0] - DRIVER) * 0.955, p[1], 0.812 + (p[2] - 0.812) * 0.945) for p in ring] for ring in hood_[:3]]
    dark.append(loft([hood_[0], inner[0]], False, False, 20, (0, -1, 0)))
    dark.append(loft(inner, False, False, 50, (0, 0, -1)))
    f = np.array([*inner[1], ])
    f[:, 1] = 0.350  # the face stands in front of the top of the dashboard, which would cover the lower half of the dials
    c = f.mean(0)
    n = len(f)
    plate_ = shade(np.array([*f, c]), [(i, (i + 1) % n, n) for i in range(n)], 30)
    black.append(plate_ if plate_.n[:, 1].mean() < 0 else plate_.flip())
    for x, z, r, source in ((0.0, 0.842, 0.056, "rpm"), (-0.106, 0.836, 0.043, "speed"), (0.106, 0.836, 0.043, "boost")):
        g = gauge(np.array([DRIVER + x, 0.334, z]), r, source)
        cockpit.dial(g[4], "interior_accent")
        black += g[0]
        chrome += g[1]
        white += g[2]
        red += g[3]
    # centre stack: screen, vents, three dials
    black.append(rbox((0.235, 0.016, 0.128), (0, 0, 0), 0.006).rotate((1, 0, 0), -12).move(0, 0.375, 0.892))
    dark.append(rbox((0.250, 0.030, 0.140), (0, 0, 0), 0.010).rotate((1, 0, 0), -12).move(0, 0.386, 0.890))
    for i in range(3):
        red.append(rbox((0.05 + 0.025 * i, 0.002, 0.004), (0, 0, 0), 0.001).rotate((1, 0, 0), -12).move(-0.055 + 0.0125 * i, 0.3645, 0.868 + 0.011 * i))
    white.append(text("YOIYAMI", 0.022, 0.0005, (0, 0, 0), 180, 0, 1).rotate((1, 0, 0), -12).move(0, 0.3645, 0.915))
    for x in (-0.064, 0.064, -0.645, 0.645):
        y = 0.392 if abs(x) < 0.3 else 0.342
        z = 0.785 if abs(x) < 0.3 else 0.782
        w = 0.105 if abs(x) < 0.3 else 0.090
        chrome.append(rbox((w + 0.008, 0.014, 0.052), (x, y, z), 0.005))
        black.append(rbox((w, 0.014, 0.044), (x, y - 0.0015, z), 0.004))
        for i in range(3):
            dark.append(rbox((w - 0.008, 0.012, 0.005), (x, y - 0.006, z + 0.012 * (i - 1)), 0.0015))
    black.append(rbox((0.235, 0.02, 0.085), (0, 0.398, 0.700), 0.006))
    for x in (-0.075, 0.0, 0.075):
        k = lathe([(-0.034, 0.0), (-0.033, 0.021), (-0.004, 0.0245), (0.0, 0.0245)], 20, "y", 35)
        chrome.append((k if k.n[np.argmin(k.v[:, 1])][1] < 0 else k.flip()).move(x, 0.388, 0.702))
        white.append(rbox((0.003, 0.003, 0.014), (x, 0.3535, 0.713), 0.001))
    # upper column shroud
    dark.append(rbox((0.105, 0.20, 0.085), (0, 0, 0), 0.020).rotate((1, 0, 0), -COLUMN_TILT).move(DRIVER, 0.345, 0.728))
    return dark, accent, black, chrome, white, red


def console():
    dark, accent, black, chrome = [], [], [], []
    s = []
    for y, z, w in ((0.44, 0.640, 0.25), (0.34, 0.560, 0.235), (0.24, 0.505, 0.225), (0.10, 0.490, 0.215), (-0.16, 0.490, 0.205), (-0.20, 0.545, 0.200), (-0.46, 0.560, 0.195), (-0.50, 0.540, 0.190), (-0.505, 0.20, 0.190)):
        s.append([(-w / 2 - 0.02, y, 0.18), (-w / 2, y, z - 0.012), (-w / 2 + 0.012, y, z), (w / 2 - 0.012, y, z), (w / 2, y, z - 0.012), (w / 2 + 0.02, y, 0.18)])
    dark.append(loft(s, False, False, 38, (0, 0, 1)))
    accent.append(rbox((0.165, 0.23, 0.030), (0, -0.330, 0.566), 0.012))
    black.append(rbox((0.150, 0.300, 0.008), (0, 0.075, 0.4955), 0.003))
    # gear lever
    c = np.array([0.0, 0.130, 0.498])
    boot = lathe([(0.0, 0.052), (0.012, 0.044), (0.022, 0.040), (0.032, 0.029), (0.042, 0.026), (0.058, 0.013)], 14, "z", 70)
    dark.append(boot.move(*c))
    chrome.append(torus(0.053, 0.004, 24, 6, "z").move(*c))
    chrome.append(tube([c + [0, 0, 0.05], c + [0, -0.006, 0.105]], 0.0065, 8))
    k = lathe([(-0.030, 0.0), (-0.028, 0.012), (-0.010, 0.0215), (0.010, 0.0245), (0.026, 0.0190), (0.031, 0.0100), (0.032, 0.0)], 18, "z", 70)
    chrome.append(k.move(*(c + [0, -0.008, 0.132])))
    # handbrake
    dark.append(tube([(0.045, -0.155, 0.505), (0.045, -0.02, 0.535), (0.045, 0.045, 0.552)], [0.013, 0.015, 0.014], 10))
    chrome.append(lathe([(0, 0.008), (0.012, 0.007), (0.012, 0)], 10, "y").move(0.045, 0.045, 0.552))
    for y in (-0.055, -0.120):
        chrome.append(torus(0.036, 0.0025, 24, 5, "z").move(-0.035, y, 0.501))
    for i in range(3):
        chrome.append(rbox((0.018, 0.012, 0.010), (-0.030 + 0.030 * i, 0.262, 0.516), 0.003))
    return dark, accent, black, chrome


def pedals():
    metal, dark = [], []
    for source, x, w, h, y in (("throttle", DRIVER + 0.105, 0.052, 0.150, 0.70), ("brake", DRIVER - 0.005, 0.066, 0.072, 0.675), ("clutch", DRIVER - 0.110, 0.062, 0.072, 0.670)):
        pad = rbox((w, 0.010, h), (0, 0, 0), 0.004).rotate((1, 0, 0), -28).move(x, y, 0.335)
        ribs = [rbox((w * 0.8, 0.006, 0.008), (0, -0.006, (i - 1) * h * 0.28), 0.002).rotate((1, 0, 0), -28).move(x, y, 0.335) for i in range(3)]
        arm = tube([(x, y + 0.01, 0.35), (x, y + 0.07, 0.56)], 0.008, 6)
        cockpit.pedal(source, "chrome", shown([pad], (0, 1, 0)), (x, y + 0.07, 0.56))
        cockpit.pedal(source, "interior_dark", [*ribs, arm], (x, y + 0.07, 0.56), "_arm")
    metal.append(rbox((0.075, 0.012, 0.20), (0, 0, 0), 0.004).rotate((1, 0, 0), -40).move(DRIVER - 0.215, 0.70, 0.31))
    return metal, dark


def doors(k):
    """Door card for the right door (moves with the door)."""
    dark, accent, chrome = [], [], []
    low = panel(SKIN, [gap(k["door_low"], k["door_belt"])], 0.075 if Quality.rolled_edges else 0.120, offset=-0.072, flange=0, gap=0.012).flip()
    dark.append(low)
    y = np.linspace(-0.55, 0.42, 9)
    x = SKIN.side(y, 0.62 + 0 * y)[:, 0] - 0.072
    s = []
    for yy, xx, t in zip(y, x, np.linspace(0, 1, 9)):
        d = 0.058 * np.sin(np.pi * min(1, 0.12 + t * 1.3) ** 0.8) + 0.012
        z = 0.640 + 0.055 * t
        s.append([(xx + 0.012, yy, z + 0.012), (xx - d * 0.8, yy, z + 0.008), (xx - d, yy, z - 0.004), (xx - d, yy, z - 0.026), (xx + 0.012, yy, z - 0.060)])
    dark.append(loft(s, False, False, 35, (-1, 0, 0)))
    s = []
    for yy in np.linspace(-0.58, 0.46, 9):
        xx = SKIN.side(yy, 0.80)[0][0] - 0.0745
        s.append([(xx, yy, 0.835), (xx - 0.006, yy, 0.828), (xx - 0.006, yy, 0.752), (xx, yy, 0.745)])
    accent.append(loft(s, False, False, 35, (-1, 0, 0)))
    xx = SKIN.side(0.28, 0.72)[0][0] - 0.085
    chrome.append(tube([(xx, 0.34, 0.735), (xx - 0.022, 0.31, 0.733), (xx - 0.024, 0.25, 0.728), (xx - 0.004, 0.22, 0.726)], 0.007, 6, True, 60, 1.6))
    xx = SKIN.side(0.40, 0.42)[0][0] - 0.078
    sp = torus(0.078, 0.005, 26, 6, "x").move(xx, 0.44, 0.42)
    chrome.append(sp)
    # window ledge closing the gap between card and glass
    s = []
    for yy in np.linspace(-0.62, 0.60, 10):
        a = SKIN.side(yy, 0.876)[0][0]
        s.append([(a - 0.010, yy, 0.877), (a - 0.075, yy, 0.878), (SKIN.side(yy, 0.834)[0][0] - 0.0765, yy, 0.834)])  # down behind the accent, or daylight shows above it
    dark.append(loft(s, False, False, 40, (-0.5, 0, 1)))
    return dark, shown(accent, (1, 0, 0)), shown(chrome, (1, 0, 0))


def shell(k):
    """Floor, bulkhead, headliner, pillars, rear bench and parcel shelf."""
    dark, cloth, black = [], [], []
    liner = body_shell(k, 0.075 if Quality.rolled_edges else 0.110, trim=True).offset(-0.024).flip()
    keep = liner.v[liner.f][:, :, 2].min(1) > 0.80
    keep &= liner.v[liner.f][:, :, 1].max(1) < 0.72
    keep &= liner.v[liner.f][:, :, 1].min(1) > -1.70
    dark.append(Mesh(liner.v, liner.f[keep], liner.n, liner.uv).both())
    down = (0, 0, -1)
    dark += shown([rbox((1.52, 1.55, 0.02), (0, -0.05, 0.185), 0.004)], down)
    s = [[(x, 0.90, 0.60), (x, 0.88, 0.42), (x, 0.80, 0.27), (x, 0.70, 0.197)] for x in (-0.76, 0.76)]
    dark.append(loft(s, False, False, 30, (0, -1, 0)))
    # both go on to the skin: the floor at the sills, the bulkhead beside the foot wells, down to the liners of the wheels
    toe = AXLE - liner_foot(ARCH_REAR, 0.195) + 0.010
    y = np.linspace(-toe, toe, 9 if Quality.rolled_edges else 6)
    dark.append(loft([[(0.74, u, 0.194), (q, u, 0.194)] for u, q in zip(y, SKIN.side(y, 0 * y + 0.194)[:, 0] - EDGE)], False, False, 30, (0, 0, 1)).both())
    q = np.array([(0.905, 0.72), (0.90, 0.60), (0.89, 0.51), (0.88, 0.42), (0.853, 0.37)])
    dark.append(loft([[(0.74, *p), (x, *p)] for p, x in zip(q, SKIN.side(*q.T)[:, 0] - EDGE)], False, False, 30, (0, -1, 0)).both())
    dark.append(flank(CAR, 0.605, 0.93, 0.040, 0.780))
    dark.append(flank(CAR, -0.86, -0.45, 0.040, 0.880))
    # inner sills and rear quarter trim
    for sg in (-1, 1):
        dark += shown([rbox((0.08, 1.60, 0.13), (sg * 0.745, 0.0, 0.225), 0.02)], down)
        s = []
        for y in np.linspace(-0.62, -1.40, 7):
            p = SKIN.side(y, 0.886)[0]
            s.append([(sg * (p[0] - EDGE), y, 0.876), (sg * (p[0] - 0.040), y, 0.874), (sg * (p[0] - 0.095), y, 0.868), (sg * (0.66 - 0.10 * (-0.62 - y)), y, 0.60), (sg * (0.66 - 0.10 * (-0.62 - y)), y, 0.20)])
        dark.append(loft(s, False, False, 40, (-sg, 0, 0.3)))
        dark.append(rbox((0.10, 0.05, 0.70), (sg * 0.710, -0.655, 0.515), 0.02))
    # rear bench
    b = [(-0.70, 0.36), (-0.74, 0.40), (-1.02, 0.36), (-1.06, 0.42), (-1.20, 0.80), (-1.23, 0.855), (-1.28, 0.865)]
    s = []
    for x in np.linspace(-0.60, 0.60, 13):
        u = abs(x)
        dip = -0.035 * np.exp(-(((u - 0.29) / 0.14) ** 4))
        lift = 0.03 * np.exp(-((u / 0.07) ** 2))
        s.append([(x, y, z + (dip + lift) * (0.42 < z + 0.1 and y > -1.21)) for y, z in b])
    cloth.append(loft(s, False, False, 40, (0, 0.3, 1)))
    # from the dashboard up to the lower edge of the windscreen's border, else the camera of the game looks through there at the bonnet
    foot = k["ws_base"][np.argsort(k["ws_base"][:, 0])]
    x = np.array([-1.09, *np.linspace(-1, 1, 9), 1.09]) * foot[-1, 0]  # past the corners to the trim of the doors
    y = np.interp(np.abs(x), *foot[:, :2].T) - np.where(np.abs(x) > foot[-1, 0] + 0.001, 0.050, 0.011)
    dark.append(loft([[(a, b, 0.825), (a, b, c)] for a, b, c in zip(x, y, SKIN.top(np.abs(x), y)[:, 2] - 0.010)], False, False, 40, (0, -1, 0)))
    # shelf behind it from skin to skin, its rear edge turned up to the strip between window and boot lid and to the haunches beside it
    z = lambda y: 0.863 + (-1.27 - y) * 0.092
    y = np.array([-1.27, -1.36, -1.45, -1.55, -1.645])
    half = SKIN.side(y, z(y))[:, 0] - EDGE
    cloth.append(loft([[(-x, u, z(u)), (x, u, z(u))] for u, x in zip(y, half)], False, False, 40, (0, 0, 1)))
    x = np.linspace(-1, 1, 11) * half[-1]
    top = np.minimum(SKIN.top(np.abs(x), 0 * x - 1.648)[:, 2] - 0.012, 0.96)
    cloth.append(loft([[(a, -1.645, z(-1.645) - 0.002), (a, -1.648, max(b, z(-1.645)))] for a, b in zip(x, top)], False, False, 40, (0, 1, 0)))
    dark.append(rbox((0.205, 0.026, 0.056), (0, 0.120, 1.112), 0.010))  # mirror
    m = rbox((0.190, 0.004, 0.044), (0, 0.1055, 1.112), 0.002)
    dark.append(tube([(0, 0.130, 1.125), (0, 0.150, 1.160)], 0.008, 6))
    for sg in (-1, 1):
        dark.append(rbox((0.34, 0.13, 0.012), (0, 0, 0), 0.005).rotate((1, 0, 0), -6).move(sg * 0.27, -0.045, 1.178))
    return dark, cloth, m


def cabin(k):
    """{suffix: (material, mesh)} plus the steering wheel and door cards."""
    dark, accent, black, chrome, white, red, cloth = [], [], [], [], [], [], []
    a = shell(k)
    dark += a[0]
    cloth += a[1]
    chrome.append(a[2])
    a = dashboard()
    dark += a[0]
    accent += a[1]
    ahead = (0, 1, 0)
    black += shown(a[2], ahead)
    chrome += shown(a[3], ahead)
    white += shown(a[4], ahead)
    red += shown(a[5], ahead)
    a = console()
    dark += a[0]
    accent += shown(a[1], (0, 0, -1))
    black += shown(a[2], (0, 0, -1))
    chrome += shown(a[3], (0, 0, -1))
    a = pedals()
    chrome += shown(a[0], ahead)
    dark += a[1]
    seats_dark = []
    for x in (DRIVER, -DRIVER):
        d, c, ac = seat(x)
        seats_dark += shown(d, (0, 0, -1))
        cloth += c
        accent += ac
    return {
        "interior": ("interior_dark", join(dark)),
        "interior_seat_shells": ("interior_dark", join(seats_dark)),
        "interior_seats": ("seat_fabric", join(cloth)),
        "interior_accent": ("interior_accent", join(accent)),
        "interior_trim": ("black_trim", join(black)),
        "interior_metal": ("chrome", join(chrome)),
        "interior_gauge_marks": ("plate", join(white)),
        "interior_gauge_needles": ("interior_accent", join(red)),
    }


def cabin_far():
    """Silhouettes behind the glass for the distant model."""
    dark = [rbox((1.46, 1.55, 0.02), (0, -0.13, 0.30), 0.004), rbox((1.44, 0.34, 0.16), (0, 0.52, 0.77), 0.004), rbox((1.10, 0.06, 0.50), (0, -1.15, 0.60), 0.004)]
    for x in (-DRIVER, DRIVER):
        dark.append(rbox((0.46, 0.12, 0.62), (0, 0, 0), 0.004).rotate((1, 0, 0), 21).move(x, -0.52, 0.66))
        dark.append(rbox((0.26, 0.09, 0.18), (0, 0, 0), 0.004).rotate((1, 0, 0), 21).move(x, -0.66, 1.04))
    return join(dark)
