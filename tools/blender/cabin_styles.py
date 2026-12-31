"""Dashboards, seats and door cards that differ from the plain ones of cabin.py. A design picks them by name in CABIN.

    "dash": "chart"   deep tray with a raised edge, one round dial, a small screen, gear lever on the dashboard
            "beam"    straight beam from door to door, two screens in one frame, a line of light below it
            "yard"    upright flat board with bolted plates, three square dials, a long grab bar
            "wing"    thin wing that hangs free above the feet, one large round dial with two small ones
    "seats": "shell"  back and head rest in one piece, a wave as seam
             "rail"   upright channels, head rest as a block
             "rib"    broad and flat, ribs across the cloth
             "feather" hard shell with three pads that lie over each other
    "cards": "net"    door bin behind a rope net
             "rail"   metal strip and line of light that go on from the beam
             "yard"   bolted plate, strap, padded ledge under the window
             "feather" three sheets that lie over each other, a loop to pull

Every function takes the numbers from CABIN and DRIVER of the design and returns lists of meshes per material.
"""

import numpy as np

import cockpit
from cabin import cushion, gauge, outward, tick
from carkit.mesh import Quality, join, lathe, loft, rbox, torus, tube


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
    q = gauge(np.array([0.0, 0.0, 0.0]), r, "speed")
    for out, part in zip((black, chrome, white, red), q):
        out += [m.rotate((1, 0, 0), 14).move(x, yf + 0.004, zc) for m in part]
    cockpit.dial(q[4].rotate((1, 0, 0), 14).move(x, yf + 0.004, zc), "plate")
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
        t = np.radians(k["wheel"]["tilt"])  # behind the plane of the spokes, which turn past them
        chrome.append(rbox((0.010, 0.016, 0.060), (0, 0, 0), 0.003).rotate((1, 0, 0), -k["wheel"]["tilt"]).move(x + s * 0.095, g["steering_wheel"][0] + 0.047 * np.cos(t), g["steering_wheel"][1] - 0.047 * np.sin(t)))
    return dark, accent, black, chrome, white, red


def bolt(c, size=0.007, way="y"):
    """Head of a screw facing the driver (-y) or the middle of the car (-x)."""
    m = lathe([(0.0, size), (-size * 0.55, size * 0.92), (-size * 0.65, size * 0.6), (-size * 0.65, 0.0)] if fine() else [(0.0, size), (-size * 0.6, size * 0.8), (-size * 0.6, 0.0)], 12 if fine() else 13, way, 30)
    return outward(m).move(*c)


def square_dial(edge, source):
    """Square instrument around the origin, facing -y: (black, chrome, white, red, needle)."""
    e, w = edge / 2, 0.007
    black = [rbox((edge - w, 0.004, edge - w), (0, 0, 0), 0.001)]
    chrome = [rbox((edge, 0.012, w) if i < 2 else (w, 0.012, edge - 2 * w), (0, 0, s * (e - w / 2)) if i < 2 else (s * (e - w / 2), 0, 0), 0.002) for i, s in enumerate((-1, 1, -1, 1))]
    white, red = [], []
    for share, kind, hot in cockpit.marks(source):
        t = np.radians(cockpit.angle(share))
        width, long = {"short": (0.0026, 0.007), "long": (0.0042, 0.015), "limit": (0.0048, 0.018)}[kind]
        reach = (e - 0.014) / max(abs(np.cos(t)), abs(np.sin(t)), 0.80)  # the scale follows the square, its corners are cut
        m = tick((width, 0.002, long), (0, -0.0035, reach - long / 2))
        (red if hot else white).append(m.rotate((0, 1, 0), 90 - np.degrees(t)))
    needle = tick((0.0040, 0.0025, e * 0.86), (0, -0.0065, e * 0.30)).rotate((0, 1, 0), 90 - cockpit.angle(0))
    chrome.append(outward(lathe([(-0.010, 0.0), (-0.009, 0.0065), (0.0, 0.0075)], 12, "y", 40)))
    return black, chrome, white, red, cockpit.Needle(source, needle, (0, -0.0065, 0))


def dash_yard(design):
    """A flat board of bolted plates, made to be worked with gloves. (dark, accent, black, chrome, white, red)"""
    k, g = design.CABIN, design.DRIVER
    dark, accent, black, chrome, white, red = [], [], [], [], [], []
    y1, y0, z = k["shelf"]
    half, x, edge = k["half_width"], g["x"], k["dials"]
    low = z - 0.255
    dark.append(across([(y1, z + 0.004), (y0 + 0.030, z), (y0 + 0.008, z - 0.006), (y0, z - 0.018), (y0, low), (y0 + 0.020, low - 0.018), (y0 + 0.10, low - 0.030), (y0 + 0.30, low - 0.040)], half))

    def panel(out, x0, x1, z0, z1, thick=0.009):
        out.append(rbox((x1 - x0, thick, z1 - z0), ((x0 + x1) / 2, y0 - thick / 2 + 0.002, (z0 + z1) / 2), 0.003))
        for a in (x0 + 0.018, x1 - 0.018):
            for b in (z0 + 0.018, z1 - 0.018):
                chrome.append(bolt((a, y0 - thick + 0.002, b)))

    # three square dials in one housing that stands on the board, engine speed in the middle
    wide = 3 * edge + 0.044
    lean = lambda m: m.rotate((1, 0, 0), -10).move(x, y0 - 0.012, z - 0.044 + k.get("dial_lift", 0.0))
    dark.append(lean(rbox((wide + 0.030, 0.085, edge + 0.040), (0, 0.026, 0), 0.010)))
    black.append(lean(rbox((wide + 0.006, 0.006, edge + 0.016), (0, -0.0175, 0), 0.002)))
    for i, source in enumerate(("speed", "rpm", "coolant")):
        q = square_dial(edge, source)
        for out, part in zip((black, chrome, white, red), q):
            out += [lean(m.move((i - 1) * (edge + 0.014), -0.022, 0)) for m in part]
        cockpit.dial(lean(q[4].move((i - 1) * (edge + 0.014), -0.022, 0)), "plate")
    # passenger side: painted plate with a lid, in front of it the grab bar, long enough for two hands
    panel(accent, -half + 0.150, -0.150, z - 0.232, z - 0.030)
    lid = -(half) / 2
    dark.append(rbox((half - 0.400, 0.010, 0.105), (lid, y0 - 0.010, z - 0.168), 0.004))
    black.append(rbox((0.110, 0.012, 0.018), (lid, y0 - 0.018, z - 0.132), 0.003))
    a, b, out_, up = -half + 0.120, -0.045, y0 - 0.058, z - 0.066
    black.append(tube([(a, y0 + 0.004, up), (a + 0.004, out_ + 0.012, up), (a + 0.022, out_, up), (b - 0.022, out_, up), (b - 0.004, out_ + 0.012, up), (b, y0 + 0.004, up)], 0.0135, 8))
    for q in (a, b):
        chrome.append(outward(lathe([(0.0, 0.026), (-0.006, 0.026), (-0.008, 0.020)], 16, "y", 35)).move(q, y0 + 0.001, up))
    # middle: vent, three large knobs, a row of tumbler switches with guards
    panel(black, -0.135, 0.135, z - 0.245, z - 0.100)
    for i in (-1, 0, 1):
        knob = outward(lathe([(0.0, 0.026), (-0.006, 0.0255), (-0.008, 0.021), (-0.028, 0.019), (-0.031, 0.015), (-0.031, 0.0)], 16, "y", 35))
        dark.append(knob.move(i * 0.078, y0 - 0.007, z - 0.150))
        white.append(tick((0.0036, 0.002, 0.014), (i * 0.078, y0 - 0.0395, z - 0.144)))
    for i in range(4):
        u = (i - 1.5) * 0.050
        chrome.append(tube([(u, y0 - 0.006, z - 0.212), (u, y0 - 0.026, z - 0.206 - (i == 2) * 0.012)], [0.0045, 0.0062], 6))
    for vx, vw in ((-half + 0.072, 0.104), (half - 0.072, 0.104), (0.0, 0.170)):
        vz = z - 0.058
        black.append(rbox((vw, 0.008, 0.062), (vx, y0 - 0.002, vz), 0.003))
        for i in (-1, 0, 1):
            dark.append(rbox((vw - 0.010, 0.012, 0.006), (vx, y0 - 0.008, vz + i * 0.018), 0.0015))
    # driver's side below the dials: plate with the lamp switch
    dark.append(column(design, (0.095, 0.20, 0.085), 0.150))
    dark.append(outward(lathe([(0.0, 0.024), (-0.022, 0.019), (-0.025, 0.0)], 16, "y", 35)).move(half - 0.075, y0 + 0.001, z - 0.145))
    return dark, accent, black, chrome, white, red


def dash_wing(design):
    """A thin wing from door to door, open below. (dark, accent, black, chrome, white, red)"""
    k, g = design.CABIN, design.DRIVER
    dark, accent, black, chrome, white, red = [], [], [], [], [], []
    y1, y0, z = k["shelf"]
    half, x = k["half_width"], g["x"]
    big, small = k["dials"]
    us = np.linspace(-1, 1, 13 if fine() else 9)
    edge = lambda u: y0 + 0.075 * abs(u) ** 1.6  # the front edge sweeps back towards the doors
    lift = lambda u: 0.012 * np.cos(u * np.pi)
    sec = [(0.42, -0.030), (0.18, -0.052), (0.05, -0.050), (0.012, -0.034), (0.0, -0.018), (0.012, -0.003), (0.06, 0.006), (0.20, 0.006)]
    dark.append(outward(loft([[(u * half, edge(u) + a * (1 if a < 0.1 else (y1 - edge(u)) / 0.43), z + b + lift(u)) for a, b in [*sec, (0.43, 0.004)]] for u in us], True, True, 40)))
    accent.append(outward(loft([[(u * (half - 0.004), edge(u) + a, z + b + lift(u)) for a, b in ((0.0095, -0.030), (-0.0035, -0.022), (-0.0035, -0.016), (0.0095, -0.007))] for u in us], False, False, 60, (0, -1, 0))))
    # one large dial in the middle of the driver's view, two small ones a little lower beside it, each in a tube like the valves of a horn
    at = lambda u: edge(u / half) + 0.004
    for dx, r, up, source in ((0.0, big, 0.062, "rpm"), (-big - small - 0.022, small, 0.036, "speed"), (big + small + 0.022, small, 0.036, "coolant")):
        c = np.array([x + dx, at(x + dx) - 0.004, z + up + k.get("dial_lift", 0.0)])
        tube_ = [(0.004, r * 0.97), (-0.010, r + 0.002), (-0.012, r + 0.007), (0.0, r + 0.010), (0.085, r + 0.004), (0.095, r * 0.7), (0.096, 0.0)]
        dark.append(outward(lathe(tube_, 32 if r == big else 24, "y", 38)).move(*c))
        q = gauge(np.zeros(3), r, source)
        for out, part in zip((black, chrome, white, red), q):
            out += [m.rotate((1, 0, 0), 14).move(c[0], c[1] + 0.003, c[2]) for m in part]
        cockpit.dial(q[4].rotate((1, 0, 0), 14).move(c[0], c[1] + 0.003, c[2]), "plate")
        accent.append(torus(r + 0.0085, 0.0032, 28, 5, "y").move(c[0], c[1] - 0.011, c[2]))
    # fixed shift paddles behind the wheel, long and curved like the feathers
    tilt = k["wheel"]["tilt"]
    hub = np.array([x, *g["steering_wheel"]])
    for s in (-1, 1):
        h = np.linspace(-0.055, 0.115, 6)
        rows = [[(s * (0.116 + 0.10 * (q + 0.055) ** 1.0 + a * w), 0.046 + 0.004 * (a == 0), q) for a in (-1, 0, 1)] for q, w in zip(h, (0.009, 0.016, 0.018, 0.017, 0.013, 0.004))]
        accent.append(plates_both(loft(rows, False, False, 40, (0, -1, 0))).rotate((1, 0, 0), -tilt).move(*hub))
        chrome.append(tube([(s * 0.030, 0.060, 0.0), (s * 0.119, 0.052, 0.0)], 0.006, 6).rotate((1, 0, 0), -tilt).move(*hub))
    # a slim sheet hangs from the wing to the bridge between the seats; round vents in the wing
    tw, top = k["tunnel"]
    q = [(y0 + 0.030, z - 0.036), (y0 + 0.005, z - 0.075), (y0 - 0.060, top + 0.120), (y0 - 0.110, top + 0.016), (y0 - 0.085, top + 0.010), (y0 - 0.035, top + 0.115), (y0 + 0.028, z - 0.085), (y0 + 0.055, z - 0.040)]
    dark.append(block(q, -tw * 0.85, tw * 0.85))
    way = np.array([0.0, q[2][0] - q[1][0], q[2][1] - q[1][1]])
    n = np.array([0, way[2], -way[1]]) / np.linalg.norm(way)
    n = n if n[1] < 0 else -n
    turn = np.degrees(np.arctan2(-way[1], -way[2]))
    on = lambda m, u, t, d=0.0015: m.rotate((1, 0, 0), -turn).move(*(np.array([u, *q[1]]) + way * t + n * d))
    black.append(on(rbox((tw * 1.45, 0.004, 0.082), (0, 0, 0), 0.0015), 0, 0.30))
    for i, wide in enumerate((0.60, 0.95, 0.75)):
        (accent if i == 0 else white).append(on(tick((tw * wide, 0.001, 0.004), (0, 0, 0)), -tw * (0.55 - wide * 0.5), 0.18 + i * 0.11, 0.0045))
    for i in (-1, 0, 1):
        chrome.append(on(outward(lathe([(0.0, 0.015), (-0.010, 0.014), (-0.012, 0.0)], 16, "y", 35)), i * tw * 0.5, 0.74, 0.001))
    for vx in (-half + 0.085, -0.185, half - 0.085):
        for out, part in zip((dark, black, accent), porthole((vx, at(vx) - 0.010, z - 0.028), 0.028)):
            out += part
        dark.append(outward(lathe([(-0.002, 0.032), (0.10, 0.026), (0.11, 0.0)], 20, "y", 40)).move(vx, at(vx) - 0.010, z - 0.028))
    dark.append(column(design, (0.070, 0.24, 0.060), 0.175))
    return dark, accent, black, chrome, white, red


def plates_both(m, gap=0.002):
    """A sheet seen from both sides: two sheets, else Roblox culls one view."""
    return join([m, m.copy().flip().offset(gap)])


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


def seat_rib(x, design):
    """Broad and flat like the bench of a truck, ribs across the cloth, low wide head rest. (cloth, dark, chrome, accent)"""
    s, rear, front, up, fwd = frame(design)
    w, top, h, flat = s["width"], s["cushion"], s["back"], (0, 0, 1)
    cloth = [cushion([
        ((x, rear, top - 0.045), w * 0.90, 0.09, flat), ((x, rear + 0.03, top - 0.050), w * 0.99, 0.13, flat), ((x, rear + 0.30, top - 0.045), w, 0.140, flat),
        ((x, front - 0.04, top - 0.040), w, 0.140, flat), ((x, front, top - 0.045), w * 0.97, 0.105, flat),
    ], 16, 7.0)]
    foot = np.array([x, rear - 0.005, top - 0.02])
    cloth.append(cushion([(foot + up * t * h, w * b, d, fwd) for t, b, d in ((0.0, 0.92, 0.09), (0.05, 0.99, 0.115), (0.50, 1.0, 0.115), (0.93, 0.99, 0.105), (0.985, 0.95, 0.080), (1.0, 0.90, 0.050))], 16, 7.0))
    head = foot + up * (h + 0.020)
    cloth.append(cushion([(head + up * t * 0.125 + fwd * 0.004, 0.360 * b, d, fwd) for t, b, d in ((0.0, 0.95, 0.055), (0.12, 1.0, 0.080), (0.88, 1.0, 0.080), (1.0, 0.95, 0.055))], 12, 7.0))
    dark, chrome = [base(x, w, rear, front, top, design.CABIN["floor"])], []
    for q in (-0.10, 0.10):
        chrome.append(tube([foot + up * (h - 0.02) + [q, 0, 0], head + up * 0.02 + [q, 0, 0]], 0.0065, 6 if fine() else 4))
    n, r = (4, 0.0042) if fine() else (3, 0.0046)
    for t in np.linspace(0.16, 0.86, 8 if fine() else 6):
        c = foot + up * t * h + fwd * (0.0580 if t < 0.55 else 0.0580 - (t - 0.5) * 0.012)
        dark.append(tube([c - [w * 0.42, 0, 0], c + [w * 0.42, 0, 0]], r, n))
    for y in np.linspace(rear + 0.17, front - 0.05, 6 if fine() else 5):
        dark.append(tube([(x - w * 0.42, y, top + 0.0255), (x + w * 0.42, y, top + 0.0255)], r, n))
    return cloth, dark, chrome, []


def seat_feather(x, design):
    """Hard shell with raised sides, on it three pads that lie over each other like the feathers behind the door. (cloth, dark, chrome, accent)"""
    s, rear, front, up, fwd = frame(design)
    w, top, h, flat = s["width"], s["cushion"], s["back"], (0, 0, 1)
    foot = np.array([x, rear - 0.005, top - 0.02])
    cloth = [cushion([
        ((x, rear + 0.02, top - 0.030), w * 0.70, 0.06, flat), ((x, rear + 0.08, top - 0.040), w * 0.76, 0.08, flat), ((x, rear + 0.30, top - 0.022), w * 0.78, 0.085, flat),
        ((x, front - 0.04, top + 0.004), w * 0.78, 0.090, flat), ((x, front + 0.01, top - 0.010), w * 0.70, 0.055, flat),
    ], 16, 4.0)]
    for t0, t1, wide, out in ((0.02, 0.40, 0.72, 0.030), (0.34, 0.70, 0.78, 0.040), (0.64, 0.985, 0.62, 0.050)):  # each covers the upper edge of the one below
        m = t0 + (t1 - t0) * 0.55
        cloth.append(cushion([(foot + up * t * h + fwd * o, w * b, d, fwd) for t, b, d, o in ((t0, wide * 0.80, 0.030, out + 0.014), (t0 + 0.04, wide, 0.052, out + 0.010), (m, wide * 1.02, 0.056, out), (t1, wide * 0.86, 0.030, out - 0.014))], 16, 4.0))
    dark, accent = [], []
    # shell: a hollow section swept from the front edge of the cushion up to the head rest; both faces are sheets of their own
    path_ = [np.array([x, front - 0.01, top - 0.075]), np.array([x, rear + 0.20, top - 0.095]), np.array([x, rear + 0.05, top - 0.085]), *(foot + up * t * h - fwd * 0.030 for t in (0.10, 0.35, 0.62, 0.80, 0.93, 1.02))]
    if not fine():
        path_ = [path_[i] for i in (0, 1, 2, 3, 5, 6, 8)]
    size = {i: q for i, q in enumerate(((0.44, 0.060), (0.49, 0.085), (0.49, 0.100), (0.49, 0.110), (0.50, 0.110), (0.49, 0.095), (0.37, 0.060), (0.32, 0.040), (0.25, 0.012)))}
    size = [size[i] for i in (range(9) if fine() else (0, 1, 2, 3, 5, 6, 8))]
    p = np.array(path_)
    along = np.gradient(p, axis=0)
    rows = []
    for c, d, (b, side) in zip(p, along, size):
        n = np.cross([1.0, 0, 0], d / np.linalg.norm(d))
        n = n if n @ (fwd + np.array(flat)) > 0 else -n
        rows.append([c + [u * b * w / 0.5, 0, 0] + n * v * side for u, v in ((-0.52, 1.0), (-0.50, 0.62), (-0.42, 0.10), (0.0, 0.0), (0.42, 0.10), (0.50, 0.62), (0.52, 1.0))])
    m = loft(rows, False, False, 50, (0, 0.6, 0.8))
    dark.append(plates_both(m, 0.006))
    r = np.array(rows)
    for e in (0, -1):  # rounded lip of the shell in colour
        accent.append(tube(r[2:, e], 0.0045, 5 if fine() else 4))
    dark.append(rbox((w * 0.62, 0.36, max(top - 0.10 - design.CABIN["floor"], 0.03)), (x, (rear + front) / 2, (top - 0.10 + design.CABIN["floor"]) / 2), 0.01))
    return cloth, dark, [], accent


def seats(design):
    """All seats of a design with a seat style. (cloth, dark, chrome, accent)"""
    k = design.CABIN
    make = {"shell": seat_shell, "rail": seat_rail, "rib": seat_rib, "feather": seat_feather}[k["seats"]]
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
    if not fine():  # the coarse card cuts straight across the hollow side of the rail
        q = np.min([c.skin.side(y, 0 * y + h)[:, 0] for h in np.linspace(z - 0.10, z + 0.05, 7)], axis=0) - 0.066
    strip = lambda up, down, d: loft([[(p + 0.02, u, z + up), (p - d, u, z + up - 0.003), (p - d, u, z + down + 0.003), (p + 0.02, u, z + down)] for p, u in zip(q, y)], False, False, 30, (-1, 0, 0))
    return [], [strip(-0.017, -0.026, 0.003)], [strip(0.010, -0.010, 0.006)]


def card_plate(c, y, z0, z1, thick, out=0.0565, steps=5):
    """Flat plate in front of a door card. It stays clear of the card wherever the skin bulges or the coarse card cuts a corner."""
    z = np.linspace(z0, z1, 7)
    x = np.array([np.nanmin(c.skin.side(0 * z + u, z)[:, 0]) for u in y]) - out - thick
    rows = [[(p + 0.050, u, z1), (p + 0.004, u, z1), (p, u, z1 - 0.004), (p, u, z0 + 0.004), (p + 0.004, u, z0), (p + 0.050, u, z0)] for p, u in zip(x, y)]
    m = loft(rows, False, False, 30, (-1, 0, 0))
    ends = [loft([[(x[e] + a, y[e], z1 - 0.001), (x[e] + a, y[e], z0 + 0.001)] for a in (0.003, 0.050)], False, False, 30, (0, s, 0)) for e, s in ((0, -1), (-1, 1))]
    return [m, *ends], x


def card_yard(c, name, y0, y1):
    """Bolted plate in the colour of the dashboard, a strap to pull, a padded ledge from the card to the window. (dark, accent, chrome)"""
    dark, accent, chrome = [], [], []
    belt = c.d.CABIN["belt"]
    y = np.linspace(y0 + 0.10, y1 - 0.12, 5)
    lo, hi = 0.690, 0.845
    accent, x = card_plate(c, y, lo, hi, 0.010)
    at = lambda u: float(np.interp(u, y, x))
    for u in (*(np.linspace(y[0] + 0.03, y[-1] - 0.03, 4)),):
        for q in (lo + 0.020, hi - 0.020):
            chrome.append(bolt((at(u) + 0.001, u, q), 0.0075, "x"))
    a, b = y[0] + 0.30, y[0] + 0.56  # strap
    m = (a + b) / 2
    dark.append(tube([(at(u) - d, u, 0.768) for u, d in ((a, -0.004), (a + 0.03, 0.018), (m, 0.028), (b - 0.03, 0.018), (b, -0.004))], 0.004, 6 if fine() else 4, True, 60, 4.0, (0, 0, 1)))
    line = c.closed[name][0]
    near = line[np.abs(line[:, 2] - belt) < 0.03][:, 1]
    rows = []
    for u in np.linspace(near.min() + 0.006, near.max() - 0.006, 7):
        q, glass = c.skin.side(u, belt)[0, 0], float(np.nan_to_num(c.skin.side(min(u, 0.42), 1.050)[0, 0], nan=0.78))
        rows.append([(q - 0.014, u, belt + 0.004), (glass - 0.020, u, belt + 0.008), (glass - 0.046, u, belt + 0.004), (glass - 0.056, u, belt - 0.012), (glass - 0.048, u, belt - 0.030), (min(q - 0.062, glass - 0.030), u, belt - 0.060)])
    dark.append(loft(rows, False, False, 40, (-0.6, 0, 1)))
    return dark, accent, chrome


def card_feather(c, name, y0, y1):
    """Three sheets that lie over each other, a loop to pull, a padded ledge to the window. (dark, accent, chrome)"""
    dark, accent = [], []
    belt = c.d.CABIN["belt"]
    for i, (z0, z1, a, b) in enumerate(((0.300, 0.440, 0.10, 0.62), (0.410, 0.550, 0.16, 0.74), (0.520, 0.650, 0.22, 0.86))):
        y = np.linspace(y0 + (y1 - y0) * a, y0 + (y1 - y0) * b, 5)
        m, x = card_plate(c, y, z0, z1, 0.006 + 0.008 * i, steps=5)
        (accent if i == 2 else dark).extend(m)
    u = y[1:4]
    q = float(x.min())
    dark.append(tube([(q + 0.004, u[0], 0.605), (q - 0.022, u[0] + 0.03, 0.600), (q - 0.030, u[1], 0.590), (q - 0.022, u[2] - 0.03, 0.600), (q + 0.004, u[2], 0.605)], 0.005, 6 if fine() else 4, True, 60, 3.0))
    line = c.closed[name][0]
    near = line[np.abs(line[:, 2] - belt) < 0.03][:, 1]
    rows = []
    for v in np.linspace(near.min() + 0.006, near.max() - 0.006, 7):
        q, glass = c.skin.side(v, belt)[0, 0], float(np.nan_to_num(c.skin.side(v, belt + 0.085)[0, 0], nan=0.74))
        rows.append([(q - 0.020, v, belt + 0.004), (min(glass, q) - 0.045, v, belt + 0.010), (min(glass, q) - 0.066, v, belt + 0.004), (min(glass, q) - 0.072, v, belt - 0.014), (min(q - 0.060, glass - 0.040), v, belt - 0.050)])
    dark.append(loft(rows, False, False, 40, (-0.6, 0, 1)))
    return dark, accent, []


DASH = {"chart": dash_chart, "beam": dash_beam, "yard": dash_yard, "wing": dash_wing}
CARDS = {"net": card_net, "rail": card_rail, "yard": card_yard, "feather": card_feather}
