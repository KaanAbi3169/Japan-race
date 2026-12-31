"""Dashboards, seats and door cards that differ from the plain ones of cabin.py. A design picks them by name in CABIN.

    "dash": "chart"   deep tray with a raised edge, one round dial, a small screen, gear lever on the dashboard
            "beam"    straight beam from door to door, two screens in one frame, a line of light below it
    "seats": "shell"  back and head rest in one piece, a wave as seam
             "rail"   upright channels, head rest as a block
    "cards": "net"    door bin behind a rope net
             "rail"   metal strip and line of light that go on from the beam

Every function takes the numbers from CABIN and DRIVER of the design and returns lists of meshes per material.
"""

import numpy as np

from cabin import cushion, gauge, outward, tick
from carkit.mesh import Quality, lathe, loft, rbox, torus, tube


def fine():
    return Quality.rolled_edges


def across(profile, half, x0=None, outward=(0, -1, 0.6), angle=34):
    """Sheet with one profile (y, z) from x0 (default -half) to half."""
    a = -half if x0 is None else x0
    return loft([[(x, y, z) for y, z in profile] for x in np.linspace(a, half, 5 if fine() else 3)], False, False, angle, outward)


def block(profile, x0, x1, angle=34):
    """Closed prism between two x with the outline (y, z)."""
    return outward(loft([[(x, y, z) for y, z in profile] for x in (x0, x1)], True, True, angle))


def column(design, size=(0.085, 0.19, 0.075), out=0.155):
    """Cover of the steering column."""
    tilt = design.CABIN["wheel"]["tilt"]
    t = np.radians(tilt)
    c = np.array([design.DRIVER["x"], *design.DRIVER["steering_wheel"]]) + np.array([0, np.cos(t), -np.sin(t)]) * out
    return rbox(size, (0, 0, 0), 0.016).rotate((1, 0, 0), -tilt).move(*c)


def porthole(c, r):
    """Round vent like a ship's window: (dark, black, chrome)."""
    x, y, z = c
    back = lathe([(-0.002, 0.0), (-0.002, r)][::-1], 20, "y", 30)
    back = back if back.n[:, 1].mean() < 0 else back.flip()
    blades = [rbox((2 * np.sqrt(max(r * r - h * h, 0)) - 0.006, 0.008, 0.004), (x, y - 0.006, z + h), 0.001) for h in (-0.5 * r, 0.0, 0.5 * r)]
    return blades, [back.move(x, y, z)], [torus(r, 0.005, 24, 6, "y").move(x, y - 0.004, z)]


def dash_chart(design):
    """The shelf of a chart table. (dark, accent, black, chrome, white, red)"""
    k, g = design.CABIN, design.DRIVER
    dark, accent, black, chrome, white, red = [], [], [], [], [], []
    y1, y0, z = k["shelf"]
    half, x = k["half_width"], g["x"]
    tray = z - 0.018  # floor of the tray, 40 mm below its edge
    prof = [(y1, z + 0.004), (y1 - 0.05, tray), (y0 + 0.050, tray), (y0 + 0.044, z + 0.016), (y0 + 0.034, z + 0.022), (y0 + 0.010, z + 0.022), (y0, z + 0.012), (y0, z - 0.034), (y0 + 0.010, z - 0.046), (y0 + 0.052, z - 0.054), (y0 + 0.075, z - 0.200), (y0 + 0.105, z - 0.232), (y0 + 0.28, z - 0.285)]
    dark.append(across(prof, half))
    accent.append(across([(y0 - 0.0015, z + 0.006), (y0 - 0.0045, z + 0.002), (y0 - 0.0045, z - 0.024), (y0 - 0.0015, z - 0.028)], half - 0.012, outward=(0, -1, 0), angle=50))
    face = lambda h: y0 + 0.052 + (h - 0.054) * (0.023 / 0.146)  # the panel below the shelf at depth h under its top
    # one dial in a short drum on the edge of the shelf
    r = k["dial"]
    zc, yf = z + 0.040 + r * 0.62, y0 + 0.030
    drum = [(0.004, r * 0.97), (-0.012, r + 0.004), (-0.014, r + 0.011), (-0.004, r + 0.016), (0.10, r + 0.010), (0.13, r * 0.55), (0.132, 0.0)]
    dark.append(outward(lathe(drum, 30, "y", 38)).move(x, yf, zc))
    q = gauge(np.array([0.0, 0.0, 0.0]), r, 0.09, 13)
    for out, part in zip((black, chrome, white, red), q):
        out += [m.rotate((1, 0, 0), 14).move(x, yf + 0.004, zc) for m in part]
    # small screen beside it, on a foot
    sx, sz = x - r - 0.115, z + 0.074
    black.append(rbox((0.150, 0.014, 0.094), (sx, yf + 0.010, sz), 0.006))
    dark.append(rbox((0.060, 0.030, 0.050), (sx, yf + 0.030, z + 0.022), 0.006))
    white.append(rbox((0.058, 0.002, 0.016), (sx - 0.024, yf + 0.0025, sz + 0.022), 0.0005))
    for i, w in enumerate((0.110, 0.084, 0.096)):
        (accent if i == 1 else white).append(rbox((w, 0.002, 0.004), (sx - 0.055 + w / 2, yf + 0.0025, sz - 0.006 - i * 0.013), 0.0004))
    # the lever stands in a bulge of the panel, high beside the wheel
    lx, w = 0.0, 0.085
    y = lambda h, d=0.0: face(h) - d
    bulge = [(y(0.050, -0.03), z - 0.050), (y(0.060, 0.045), z - 0.066), (y(0.150, 0.085), z - 0.135), (y(0.215, 0.070), z - 0.215), (y(0.260, -0.02), z - 0.275), (y(0.260, -0.10), z - 0.275), (y(0.06, -0.10), z - 0.050)]
    dark.append(block(bulge, lx - w, lx + w))
    a, b = np.array([lx, y(0.105, 0.066), z - 0.102]), np.array([0.0, -0.78, 0.63])
    gaiter = outward(lathe([(-0.012, 0.0), (-0.012, 0.042), (0.004, 0.040), (0.010, 0.030), (0.022, 0.028), (0.034, 0.014)], 16, "z", 60)).rotate((1, 0, 0), 51)
    black.append(gaiter.move(*a))
    chrome.append(tube([a, a + b * k["lever"] * 0.6, a + b * k["lever"]], 0.006, 7))
    knob = outward(lathe([(-0.024, 0.0), (-0.020, 0.012), (0.0, 0.0215), (0.016, 0.018), (0.024, 0.0)], 16, "z", 70))
    accent.append(knob.rotate((1, 0, 0), 51).move(*(a + b * k["lever"])))
    # round knobs above the lever, portholes at the ends and in the middle
    for i in (-1, 0, 1):
        black.append(outward(lathe([(0.004, 0.017), (-0.014, 0.0155), (-0.017, 0.012), (-0.017, 0.0)], 16, "y", 35)).move(lx - 0.215 + i * 0.046, face(0.16), z - 0.160))
        white.append(rbox((0.002, 0.002, 0.010), (lx - 0.215 + i * 0.046, face(0.16) - 0.0175, z - 0.153), 0.0004))
    for vx in (-half + 0.080, -0.215, 0.165, half - 0.080):
        for out, part in zip((dark, black, chrome), porthole((vx, face(0.104) - 0.003, z - 0.104), 0.036)):
            out += part
    # passenger side: open pocket behind a net
    px, pw = -(half + 0.215) / 2 - 0.075, 0.220
    black.append(rbox((pw, 0.006, 0.090), (px, face(0.150) - 0.002, z - 0.152), 0.002))
    accent.append(rbox((pw + 0.012, 0.010, 0.008), (px, face(0.108) - 0.006, z - 0.104), 0.003))
    dark += net([(px + u * pw / 2, face(0.150) - 0.010 + v * 0.007, z - 0.152 - v * 0.044) for v in (-1, 1) for u in (-1, 1)], 7, 0.0022)
    for hx in (-0.125, -0.62):  # hooks for shopping bags
        chrome.append(tube([(hx, face(0.215) - 0.001, z - 0.205), (hx, face(0.215) - 0.020, z - 0.214), (hx, face(0.215) - 0.024, z - 0.200)], 0.0035, 6))
    dark.append(column(design))
    return dark, accent, black, chrome, white, red


def net(corners, count, r):
    """Diagonal ropes between four corners (lower or upper left, right, then the other edge)."""
    if not fine():
        return []
    a, b, c, d = (np.array(q, float) for q in corners)
    at = lambda u, v: (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
    out = []
    slope = 1.6 / count
    for s in (1, -1):
        for u in np.arange(-slope, 1, 1.0 / count):
            p, q = (u, 0.0), (u + slope, 1.0)
            if p[0] < 0:
                p = (0.0, -u / slope)
            if q[0] > 1:
                q = (1.0, (1 - u) / slope)
            if q[1] - p[1] > 0.15:
                out.append(tube([at(*(p if s > 0 else (1 - p[0], p[1]))), at(*(q if s > 0 else (1 - q[0], q[1])))], r, 4))
    return out


def dash_beam(design):
    """A level beam at the height of the waist rail. (dark, accent, black, chrome, white, red)"""
    k, g = design.CABIN, design.DRIVER
    dark, accent, black, chrome, white, red = [], [], [], [], [], []
    y1, y0, z = k["shelf"]
    rail, half, x = k["rail"], k["half_width"], g["x"]
    h = z - rail
    prof = [(y1, z + 0.004), (y0 + 0.055, z), (y0 + 0.020, z - 0.006), (y0 + 0.004, z - 0.018), (y0, z - 0.030), (y0, rail - 0.030), (y0 + 0.010, rail - 0.038), (y0 + 0.085, rail - 0.040), (y0 + 0.100, rail - 0.060), (y0 + 0.120, rail - 0.200), (y0 + 0.150, rail - 0.235), (y0 + 0.30, rail - 0.280)]
    dark.append(across(prof, half))
    # satin strip with two grooves, below it the line of light
    chrome.append(across([(y0 - 0.001, rail + 0.010), (y0 - 0.005, rail + 0.007), (y0 - 0.005, rail - 0.007), (y0 - 0.001, rail - 0.010)], half - 0.008, outward=(0, -1, 0), angle=50))
    accent.append(across([(y0 + 0.012, rail - 0.040), (y0 + 0.013, rail - 0.047), (y0 + 0.030, rail - 0.047)], half - 0.020, outward=(0, -1, -1), angle=50))
    # one straight frame for both screens, standing on the beam
    cx, w, tall = k["screens"]
    sy, sz = y0 + 0.012, z - 0.012 + tall / 2
    lean = lambda m: m.rotate((1, 0, 0), -9).move(cx, sy, sz)
    dark.append(lean(rbox((w, 0.026, tall), (0, 0.004, 0), 0.007)))
    chrome.append(lean(rbox((w + 0.004, 0.012, tall + 0.004), (0, 0.012, 0), 0.004)))
    left, right = (-w / 2 + 0.012, x - cx - 0.155), (x - cx - 0.147, w / 2 - 0.012)  # middle screen, driver's screen
    for a, b in (left, right):
        black.append(lean(rbox((b - a, 0.004, tall - 0.024), ((a + b) / 2, -0.0105, 0), 0.0015)))
    put = lambda out, size, u, v: out.append(lean(tick((size[0], 0.001, size[1]), (u, -0.0135, v))))
    c = (right[0] + right[1]) / 2
    for i in range(19):  # speed and engine speed as two level scales, like a line map
        u = c - 0.108 + i * 0.012
        put(white, (0.0024, 0.013 if i % 3 == 0 else 0.007), u, 0.030)
        put(red if i > 15 else white, (0.0024, 0.013 if i % 3 == 0 else 0.007), u, -0.030)
    put(accent, (0.040, 0.004), c - 0.088, 0.018)
    put(accent, (0.026, 0.004), c - 0.095, -0.018)
    put(white, (0.050, 0.020), c, 0.0)
    c, m = (left[0] + left[1]) / 2, left[1] - left[0]
    for i in range(4):
        put(accent if i == 0 else white, (m * (0.70 if i == 0 else (0.42, 0.55, 0.34)[i - 1]), 0.005), c - m * 0.02 * i, 0.030 - i * 0.019)
    # vents: one slit under the strip from end to end, divided only by thin posts
    vy, vz = y0 - 0.001, (rail + 0.010 + z - 0.030) / 2 + 0.002
    black.append(across([(vy, vz + h * 0.20), (vy, vz - h * 0.20)], half - 0.035, outward=(0, -1, 0)))
    dark.append(rbox((2 * half - 0.075, 0.006, 0.003), (0, vy - 0.002, vz), 0.001))
    for u in np.linspace(-half + 0.040, half - 0.040, 9):
        dark.append(rbox((0.004, 0.006, h * 0.40), (u, vy - 0.002, vz), 0.001))
    # middle console: a plate that runs down to the tunnel
    tw, top = k["tunnel"]
    pw = tw * 1.05
    q = [(y0 + 0.090, rail - 0.046), (y0 + 0.055, rail - 0.110), (y0 - 0.060, top + 0.058), (y0 - 0.130, top + 0.026), (y0 - 0.130, top - 0.08), (y0 + 0.30, top - 0.08), (y0 + 0.30, rail - 0.046)]
    dark.append(block(q, -pw, pw))
    d = np.array([0.0, q[2][0] - q[1][0], q[2][1] - q[1][1]])
    n = np.array([0, d[2], -d[1]]) / np.linalg.norm(d)
    n = n if n[1] < 0 else -n
    turn = np.degrees(np.arctan2(-d[1], -d[2]))
    on = lambda m, u, s: m.rotate((1, 0, 0), -turn).move(*(np.array([u, *q[1]]) + d * s + n * 0.002))
    black.append(on(rbox((pw * 1.70, 0.006, 0.040), (0, 0, 0), 0.002), 0, 0.17))
    for i in range(5):
        chrome.append(on(rbox((pw * 0.27, 0.010, 0.012), (0, 0, 0), 0.002), (i - 2) * pw * 0.32, 0.42))
        put_ = tick((pw * 0.10, 0.001, 0.003), (0, -0.0056, 0))
        white.append(on(put_, (i - 2) * pw * 0.32, 0.42))
    # passenger side: lid with a straight handle strip
    lx = -(half + pw) / 2 - 0.01
    dark.append(rbox((half - pw - 0.09, 0.016, 0.115), (lx, y0 + 0.108, rail - 0.132), 0.005))
    chrome.append(rbox((half - pw - 0.13, 0.006, 0.006), (lx, y0 + 0.098, rail - 0.086), 0.002))
    dark.append(column(design, (0.095, 0.17, 0.070), 0.150))
    for s in (-1, 1):
        chrome.append(rbox((0.010, 0.022, 0.060), (x + s * 0.095, g["steering_wheel"][0] + 0.052, g["steering_wheel"][1] + 0.010), 0.003))
    return dark, accent, black, chrome, white, red


# -- seats ---------------------------------------------------------------------------------------------------------------
def frame(design, hip=None, recline=None):
    s, (hy, _) = design.CABIN["seat"], design.DRIVER["hip"]
    hy = hy if hip is None else hip
    a = np.radians(s["recline"] if recline is None else recline)
    return s, hy - 0.16, hy + 0.37, np.array([0, -np.sin(a), np.cos(a)]), np.array([0, np.cos(a), np.sin(a)])


def base(x, w, y0, y1, top, floor):
    return rbox((w * 0.78, 0.40, max(top - floor - 0.10, 0.04)), (x, (y0 + y1) / 2, (floor + top - 0.10) / 2), 0.02)


def seat_shell(x, design):
    """Cushion and one-piece back that narrows into the head rest; the only seam is a wave. (cloth, dark, chrome, accent)"""
    s, rear, front, up, fwd = frame(design)
    w, top, h, flat = s["width"], s["cushion"], s["back"], (0, 0, 1)
    cloth = [cushion([
        ((x, rear, top - 0.040), w * 0.82, 0.07, flat), ((x, rear + 0.05, top - 0.050), w * 0.95, 0.12, flat), ((x, rear + 0.27, top - 0.045), w * 0.98, 0.14, flat),
        ((x, front - 0.08, top - 0.026), w, 0.15, flat), ((x, front - 0.015, top - 0.045), w * 0.94, 0.11, flat), ((x, front + 0.012, top - 0.060), w * 0.82, 0.05, flat),
    ], 16, 3.0)]
    foot = np.array([x, rear - 0.005, top - 0.02])
    shape = ((0.0, 0.76, 0.085), (0.07, 0.93, 0.115), (0.34, 1.0, 0.120), (0.56, 0.95, 0.105), (0.70, 0.74, 0.092), (0.79, 0.53, 0.090), (0.92, 0.50, 0.092), (0.985, 0.42, 0.065), (1.0, 0.32, 0.035))
    if not fine():
        shape = tuple(shape[i] for i in (0, 1, 2, 3, 5, 6, 8))
    cloth.append(cushion([(foot + up * t * h, w * b, d, fwd) for t, b, d in shape], 16, 2.9))
    accent = []
    for side, depth in ((1, 0.0575), (-1, 0.0575)):  # front and back of the seat back
        u = np.linspace(-0.44, 0.44, 13 if fine() else 9)
        t = 0.46 + 0.055 * np.sin(u * 2 * np.pi / 0.88)
        reach = depth * (1 - np.abs(u / 0.5) ** 2.9) ** (1 / 2.9) + 0.0015
        accent.append(tube([foot + up * a * h + fwd * side * b + [q * w, 0, 0] for q, a, b in zip(u, t, reach)], 0.004, 5 if fine() else 3))
    dark = [base(x, w, rear, front, top, design.CABIN["floor"])]
    return cloth, dark, [], accent


def seat_rail(x, design, hip=None, recline=None, lift=0.0):
    """Upright channels between thin dark seams, square shoulders, head rest as a block. (cloth, dark, chrome, accent)"""
    s, rear, front, up, fwd = frame(design, hip, recline)
    w, top, h, flat = s["width"], s["cushion"] + lift, s["back"], (0, 0, 1)
    cloth = [cushion([
        ((x, rear, top - 0.040), w * 0.86, 0.08, flat), ((x, rear + 0.04, top - 0.055), w * 0.98, 0.13, flat), ((x, rear + 0.30, top - 0.045), w, 0.145, flat),
        ((x, front - 0.03, top - 0.035), w, 0.145, flat), ((x, front + 0.005, top - 0.045), w * 0.96, 0.105, flat),
    ], 16, 6.0)]
    foot = np.array([x, rear - 0.005, top - 0.02])
    cloth.append(cushion([(foot + up * t * h, w * b, d, fwd) for t, b, d in ((0.0, 0.88, 0.095), (0.06, 0.98, 0.125), (0.50, 1.0, 0.125), (0.92, 0.97, 0.105), (0.985, 0.92, 0.080), (1.0, 0.86, 0.045))], 16, 6.0))
    head = foot + up * (h + 0.022)
    cloth.append(cushion([(head + up * t * 0.150 + fwd * 0.006, 0.300 * b, d, fwd) for t, b, d in ((0.0, 0.95, 0.060), (0.10, 1.0, 0.085), (0.90, 1.0, 0.085), (1.0, 0.95, 0.060))], 12, 7.0))
    dark, chrome = [base(x, w, rear, front, top, design.CABIN["floor"])], []
    for q in (-0.07, 0.07):
        chrome.append(tube([foot + up * (h - 0.02) + [q, 0, 0], head + up * 0.02 + [q, 0, 0]], 0.0055, 6 if fine() else 4))
    for q in np.linspace(-0.33, 0.33, 5):  # the seams
        t = np.linspace(0.10, 0.93, 5 if fine() else 2)
        dark.append(tube([foot + up * a * h + fwd * (0.0632 if a < 0.6 else 0.0632 - (a - 0.5) * 0.024) + [q * w, 0, 0] for a in t], 0.0032, 4 if fine() else 3))
        dark.append(tube([(x + q * w, rear + 0.20, top + 0.0265), (x + q * w, front - 0.03, top + 0.0385)], 0.0032, 4 if fine() else 3))
    return cloth, dark, chrome, []


def seats(design):
    """All seats of a design with a seat style. (cloth, dark, chrome, accent)"""
    k = design.CABIN
    make = {"shell": seat_shell, "rail": seat_rail}[k["seats"]]
    out = [[], [], [], []]
    places = [(x, {}) for x in (design.DRIVER["x"], -design.DRIVER["x"])]
    if k.get("rear_seats"):  # x, y of the hip, angle of the back, how much higher than the front seats
        x, y, recline, lift = k["rear_seats"]
        places += [(s * x, {"hip": y, "recline": recline, "lift": lift}) for s in (1, -1)]
        gap = x - k["seat"]["width"] / 2 - 0.006
        out[1].append(rbox((2 * gap, 0.46, 0.13), (0, y + 0.13, k["seat"]["cushion"] + lift - 0.03), 0.012))
        back, top = k["bench"][3:]  # wall between the seats and the boot
        wide = design.TRACK_R - design.TIRE_REAR[1] - 0.14
        out[1].append(rbox((wide, 0.016, top - k["floor"] - 0.02), (0, back - 0.004, (top + k["floor"]) / 2 - 0.02), 0.003))
    for x, more in places:
        for o, part in zip(out, make(x, design, **more)):
            o += part
    return out


# -- doors ---------------------------------------------------------------------------------------------------------------
def card_net(c, name, y0, y1):
    """Bin behind a net, closed above by a rope, a coloured strip higher up. (dark, accent, chrome)"""
    dark, accent = [], []
    y = np.linspace(y0 + (y1 - y0) * 0.16, y1 - 0.13, 5 if fine() else 3)
    side = lambda z, d: c.skin.side(y, 0 * y + z)[:, 0] - d
    lo, hi = 0.335, 0.500
    a, b = side(lo, 0.058), side(hi, 0.058)
    dark.append(loft([[(q, u, lo), (q - 0.045, u, lo + 0.006), (q - 0.050, u, lo + 0.030)] for q, u in zip(a, y)], False, False, 40, (-1, 0, 0.3)))
    accent.append(tube([(q - 0.052, u, hi) for q, u in zip(b, y)], 0.006, 6 if fine() else 4))
    dark += net([(a[0] - 0.050, y[0], lo + 0.026), (a[-1] - 0.050, y[-1], lo + 0.026), (b[0] - 0.052, y[0], hi), (b[-1] - 0.052, y[-1], hi)], 12, 0.0025)
    for e in (0, -1):
        dark.append(loft([[(q, y[e] + s * 0.003, z) for q, z in ((a[e], lo), (a[e] - 0.050, lo + 0.015), (b[e] - 0.054, hi + 0.004), (b[e], hi + 0.004))] for s in (-1, 1)], True, True, 20))
    q = side(0.76, 0.0565)
    accent.append(loft([[(p, u, 0.800), (p - 0.004, u, 0.796), (p - 0.004, u, 0.752), (p, u, 0.748)] for p, u in zip(q, y)], False, False, 30, (-1, 0, 0)))
    return dark, accent, []


def card_rail(c, name, y0, y1):
    """Metal strip at the height of the rail with the line of light below it. (dark, accent, chrome)"""
    z = c.d.CABIN["rail"]
    y = np.linspace(y0 + (0.05 if name == "door_R" else 0.22), y1 - 0.05, 5)
    q = c.skin.side(y, 0 * y + z)[:, 0] - 0.066
    strip = lambda up, down, d: loft([[(p + 0.02, u, z + up), (p - d, u, z + up - 0.003), (p - d, u, z + down + 0.003), (p + 0.02, u, z + down)] for p, u in zip(q, y)], False, False, 30, (-1, 0, 0))
    return [], [strip(-0.017, -0.026, 0.003)], [strip(0.010, -0.010, 0.006)]


DASH = {"chart": dash_chart, "beam": dash_beam}
CARDS = {"net": card_net, "rail": card_rail}
