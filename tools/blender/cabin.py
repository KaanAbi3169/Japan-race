"""Cabin of any car, right-hand drive, from the CABIN and DRIVER numbers of the design file. Seen from the driver's eye."""

import numpy as np

import cockpit
from carkit.mesh import Quality, join, lathe, loft, plate, rbox, rsection, segments_for, shade, torus, tube, unit
from details import LINER, liner_foot, liner_top, liner_wall

EDGE = 0.008  # m between the skin and the edge of a sheet that closes the cabin towards it


def tick(size, center):
    """Printed mark facing the driver (-y): a thin box at LOD0, its front face only in the game."""
    if Quality.rolled_edges:
        return plate([(-size[0] / 2, -size[2] / 2), (size[0] / 2, -size[2] / 2), (size[0] / 2, size[2] / 2), (-size[0] / 2, size[2] / 2)], size[1], 1).move(*center)
    x, y, z = np.array(size) / 2
    c = np.array(center, float)
    v = np.array([(-x, -y, -z), (x, -y, -z), (x, -y, z), (-x, -y, z)]) + c
    return shade(v, [(0, 1, 2), (0, 2, 3)])


def gauge(c, r, source):
    """Dial facing the driver, slightly tilted back: (dark, ring, white, red, needle). The needle moves (cockpit.Needle), at its zero."""
    dark = [lathe([(-0.002, 0.0), (-0.002, r)][::-1], 28, "y", 30)]
    if dark[0].n[:, 1].mean() > 0:
        dark = [dark[0].flip()]
    ring = [torus(r, 0.0035, 28, 5, "y")]
    white, red = [], []
    for share, kind, hot in cockpit.marks(source):
        width, long = {"short": (0.0022, 0.12), "long": (0.0038, 0.22), "limit": (0.0042, 0.26)}[kind]
        m = tick((width, 0.002, r * long), (0, -0.004, r * (0.93 - long / 2)))
        (red if hot else white).append(m.rotate((0, 1, 0), 90 - cockpit.angle(share)))
    needle = tick((0.0032, 0.0025, r * 0.78), (0, -0.008, r * 0.34)).rotate((0, 1, 0), 90 - cockpit.angle(0))
    ring.append(lathe([(-0.014, 0.0), (-0.012, r * 0.14), (-0.004, r * 0.15)], 12, "y", 40))
    if ring[-1].n[np.argmin(ring[-1].v[:, 1])][1] > 0:
        ring[-1] = ring[-1].flip()
    place = lambda ms: [m.rotate((1, 0, 0), -14).move(*c) for m in ms]
    moving = cockpit.Needle(source, needle, (0, -0.008, 0)).rotate((1, 0, 0), -14).move(*c)
    return place(dark), place(ring), place(white), place(red), moving


def outward(m):
    """Closed shape with its normals pointing away from its middle."""
    return m if np.sum((m.v - m.v.mean(0)) * m.n) > 0 else m.flip()


def cushion(stations, across=16, power=4.0):
    """Soft block along stations (middle, width, thickness, direction of the thickness)."""
    rings = []
    if not Quality.rolled_edges and len(stations) > 5:
        stations = [q for i, q in enumerate(stations) if i != 1]
    for c, w, t, n in stations:
        r = rsection(w, t, segments_for(across * 2, 12), power)
        n = unit(np.asarray(n, float))
        rings.append([np.asarray(c, float) + [a, 0, 0] + n * b for a, b in r])
    return outward(loft(rings, True, True, 62))


def seat(x, design):
    """Front seat: cushion, back, separate head rest, seams of the middle panel. (cloth, dark, chrome)"""
    s, (hy, hz), floor = design.CABIN["seat"], design.DRIVER["hip"], design.CABIN["floor"]
    w, top = s["width"], s["cushion"]
    cloth, dark, chrome = [], [], []
    rear, front = hy - 0.16, hy + 0.37
    flat = (0, 0, 1)
    cloth.append(cushion([
        ((x, rear, top - 0.035), w * 0.80, 0.07, flat), ((x, rear + 0.05, top - 0.050), w * 0.96, 0.12, flat), ((x, rear + 0.27, top - 0.040), w, 0.14, flat),
        ((x, front - 0.06, top - 0.030), w, 0.14, flat), ((x, front - 0.01, top - 0.045), w * 0.97, 0.10, flat), ((x, front + 0.01, top - 0.055), w * 0.90, 0.05, flat),
    ]))
    a = np.radians(s["recline"])
    up, fwd = np.array([0, -np.sin(a), np.cos(a)]), np.array([0, np.cos(a), np.sin(a)])
    foot = np.array([x, rear - 0.005, top - 0.02])
    h = s["back"]
    cloth.append(cushion([(foot + up * t * h, w * b, d, fwd) for t, b, d in ((0.0, 0.80, 0.09), (0.10, 0.96, 0.12), (0.45, 1.0, 0.125), (0.80, 0.92, 0.105), (0.96, 0.82, 0.08), (1.0, 0.72, 0.045))]))
    if s.get("headrest"):
        base = foot + up * (h + 0.036)
        cloth.append(cushion([(base + up * t * 0.15 + fwd * 0.004, 0.25 * b, d, fwd) for t, b, d in ((0.0, 0.86, 0.045), (0.12, 1.0, 0.075), (0.80, 0.98, 0.075), (1.0, 0.86, 0.045))], 12))
        for q in (-0.055, 0.055):
            chrome.append(tube([foot + up * (h - 0.02) + [q, 0, 0], base + up * 0.02 + [q, 0, 0]], 0.0055, 6))
    if Quality.rolled_edges:  # piping between the middle panel and the bolsters
        for q in (-0.30, 0.30):
            dark.append(tube([foot + up * t * h + fwd * (0.0625 if 0.2 < t < 0.7 else 0.055) + [q * w, 0, 0] for t in np.linspace(0.16, 0.86, 7)], 0.0035, 5))
            dark.append(tube([(x + q * w, y, top + 0.032) for y in np.linspace(rear + 0.24, front - 0.07, 4)], 0.0035, 5))
    dark.append(rbox((w * 0.80, 0.42, top - floor - 0.10), (x, (rear + front) / 2, (floor + top - 0.10) / 2), 0.02))
    o = np.sign(x)
    dark.append(outward(lathe([(-0.02, 0.0), (-0.02, 0.030), (0.015, 0.034), (0.022, 0.028), (0.022, 0.0)], 16, "x", 40, (x + o * (w / 2 + 0.012), rear + 0.03, top - 0.05))))
    return cloth, dark, chrome


def bench(design):
    """Rear seat across the car with a rounded back."""
    y0, y1, z, y2, top = design.CABIN["bench"]
    half = design.CABIN["half_width"] - 0.03
    floor = design.CABIN["floor"]
    inner = design.TRACK_R / 2 - design.TIRE_REAR[1] / 2 - 0.07
    prof = [(y0 - 0.015, floor), (y0, z - 0.09), (y0 - 0.02, z - 0.015), (y0 - 0.08, z + 0.004), (y1 + 0.05, z - 0.030), (y1 - 0.005, z + 0.015), (y2 + 0.045, top - 0.07), (y2 + 0.012, top - 0.012), (y2 - 0.03, top)]
    xs = np.array([-1, -0.90, -0.52, -0.10, -0.035, 0.035, 0.10, 0.52, 0.90, 1.0])
    rings = []
    for u in xs:
        soft = 0.016 * (1 - np.exp(-((abs(u) / 0.05) ** 2))) * (1 - abs(u) ** 6)
        edge = 0.03 * (abs(u) > 0.95)
        lim = [min(half, inner) if y < -design.AXLE + design.ARCH_REAR[1] + 0.03 else half for y, _ in prof]
        rings.append([(u * w, y + (soft if i >= 5 else 0) - edge * (i > 4), q + (soft if 1 < i < 5 else 0) - edge * (1 < i < 5)) for i, ((y, q), w) in enumerate(zip(prof, lim))])
    return loft(rings, False, False, 50, (0, 0.4, 1))


def steering_wheel(design):
    """Around the hub, rim plane xz, facing the driver (-y), then tilted by the column: (dark, metal)."""
    w = design.CABIN["wheel"]
    radius, grip = w["radius"], w["grip"]
    parts = [torus(radius, grip, 48, 9, "y")]
    if w.get("flat"):  # level lower edge, this far below the hub
        v = parts[0].v
        v[:, 2] = np.where(v[:, 2] < -w["flat"], -w["flat"] + (v[:, 2] + w["flat"]) * 0.30, v[:, 2])
        if w.get("flat_top"):
            v[:, 2] = np.where(v[:, 2] > w["flat_top"], w["flat_top"] + (v[:, 2] - w["flat_top"]) * 0.30, v[:, 2])
    n = w["spokes"]
    angles = {2: (-8, 188), 3: (0, 180, 270), 4: (10, 170, 235, 305)}[n]
    for t in np.radians(angles):
        e, s = np.array([np.cos(t), 0, np.sin(t)]), np.array([-np.sin(t), 0, np.cos(t)])
        rings = []
        for r, b, back in ((0.030, 0.034, 0.024), (radius * 0.5, 0.024, 0.014), (radius - 0.004, 0.015, 0.0)):
            c = e * r + np.array([0, back, 0])
            rings.append([c - s * b + [0, 0.004, 0], c - s * b * 0.7 + [0, -0.006, 0], c + s * b * 0.7 + [0, -0.006, 0], c + s * b + [0, 0.004, 0]])
        parts.append(outward(loft(rings, True, False, 40)))
    # padded cover: a flat rounded box, a round one or a square one
    wide, high, power = {"round": (0.130, 0.130, 2.0), "square": (0.150, 0.150, 7.0)}.get(w.get("hub"), (0.150, 0.088, 5.0))
    rings = []
    for y, k in ((0.034, 0.94), (0.004, 1.0), (-0.008, 0.90), (-0.011, 0.70)):
        rings.append([(a, y, b - 0.006) for a, b in rsection(wide * k, high * k, segments_for(28, 12), power)])
    parts.append(outward(loft(rings, True, True, 50)))
    parts.append(tube([(0, 0.03, 0), (0, 0.17, 0)], 0.028, 10))
    for s in (-1, 1) if w.get("paddles") else ():  # of a sequential gearbox, behind the rim
        parts.append(plate([(s * a, b) for a, b in ((0.030, -0.018), (0.095, -0.030), (0.108, 0.040), (0.092, 0.062), (0.030, 0.018))][::s], 0.005, 1, 0.001).move(0, 0.052, 0))
    for s in (-1, 1) if not w.get("paddles") else ():
        parts.append(tube([(s * 0.03, 0.075, 0.012), (s * 0.12, 0.068, 0.02), (s * 0.185, 0.060, 0.024)], [0.008, 0.006, 0.008], 6))
    metal = [outward(lathe([(-0.0135, 0.0), (-0.0125, 0.011), (-0.010, 0.013)], 14, "y", 40, (0, 0, -0.006)))]
    return [join(p).rotate((1, 0, 0), -w["tilt"]) for p in (parts, metal)]


def dashboard(design):
    """One shelf over the full width, instruments in a square box, radio, vents, open tray: six material lists."""
    k, g = design.CABIN, design.DRIVER
    dark, accent, black, chrome, white, red = [], [], [], [], [], []
    y1, y0, z = k["shelf"]
    half = k["half_width"]
    prof = [(y1, z + 0.006), (y0 + 0.05, z), (y0 + 0.012, z - 0.006), (y0, z - 0.022), (y0 + 0.004, z - 0.040), (y0 + 0.030, z - 0.052), (y0 + 0.040, z - 0.175), (y0 + 0.080, z - 0.215), (y0 + 0.24, z - 0.27)]
    xs = [-half, -half * 0.5, 0.0, half * 0.5, half]
    dark.append(loft([[(x, a, b) for a, b in prof] for x in xs], False, False, 34, (0, -1, 0.6)))
    face = y0 + 0.034  # the vertical part below the shelf
    # square box for the instruments
    w, h, deep = k["binnacle"]
    x, by = g["x"], y0 + 0.035
    outer = [(-w / 2, 0.0), (-w / 2, h * 0.80), (-w / 2 + h * 0.2, h), (w / 2 - h * 0.2, h), (w / 2, h * 0.80), (w / 2, 0.0)]
    ring = lambda inset, yy, drop=0.0: [(x + a * (1 - 2 * inset / w), yy, z + 0.002 + b * (1 - inset / h) - drop) for a, b in outer]
    dark.append(loft([ring(0, by), ring(0, by + deep * 0.75), ring(0.012, by + deep, 0.012)], False, False, 40, (0, 0, 1)))
    dark.append(loft([ring(0, by), ring(0.010, by - 0.002)], False, False, 20, (0, -1, 0)))
    dark.append(loft([ring(0.010, by - 0.002), ring(0.012, by + 0.040)], False, False, 40, (0, 0, -1)))
    f = np.array(ring(0.012, by + 0.040))
    n = len(f)
    m = shade(np.array([*f, f.mean(0)]), [(i, (i + 1) % n, n) for i in range(n)], 30)
    black.append(m if m.n[:, 1].mean() < 0 else m.flip())
    for dx, r, source in k["dials"]:
        q = gauge(np.array([x + dx, by + 0.030, z + h * 0.52 + k.get("dial_lift", 0.0)]), r, source)
        for out, part in zip((black, chrome, white, red), q):
            out += part
        cockpit.dial(q[4], "plate")
    for i in range(3):  # warning lamps between the dials
        (red if i == 0 else white).append(rbox((0.010, 0.003, 0.007), (x + (i - 1) * 0.016, by + 0.036, z + h * 0.24), 0.001))
    # middle: vents, radio slot, heater levers; one knob is newer than the others
    black.append(rbox((0.215, 0.010, 0.150), (0, face - 0.001, z - 0.118), 0.004))
    for s in (-1, 1):
        for i in range(3):
            dark.append(rbox((0.088, 0.010, 0.005), (s * 0.052, face - 0.007, z - 0.062 - i * 0.012), 0.0015))
        vx = s * (half - 0.075)
        black.append(rbox((0.095, 0.010, 0.046), (vx, face - 0.001, z - 0.076), 0.004))
        for i in range(3):
            dark.append(rbox((0.086, 0.010, 0.005), (vx, face - 0.007, z - 0.064 - i * 0.012), 0.0015))
    chrome.append(rbox((0.184, 0.006, 0.048), (0, face - 0.007, z - 0.122), 0.003))
    black.append(rbox((0.176, 0.008, 0.040), (0, face - 0.0085, z - 0.122), 0.002))
    white.append(rbox((0.080, 0.002, 0.011), (0, face - 0.0135, z - 0.114), 0.0005))
    red.append(rbox((0.002, 0.003, 0.011), (0.012, face - 0.0142, z - 0.114), 0.0005))
    for s in (-1, 1):
        chrome.append(outward(lathe([(0.0, 0.0095), (-0.015, 0.0085), (-0.016, 0.0)], 14, "y", 35, (s * 0.074, face - 0.012, z - 0.122))))
    for i in range(3):
        black.append(rbox((0.150, 0.003, 0.004), (0, face - 0.0065, z - 0.162 - i * 0.012), 0.001))
        (white if i == 1 else dark).append(rbox((0.012, 0.014, 0.008), (-0.04 + i * 0.035, face - 0.013, z - 0.162 - i * 0.012), 0.002))
    # tray and lid of the glove box on the passenger side
    tray = -(half + 0.12) / 2 - 0.02
    black.append(rbox((half - 0.24, 0.006, 0.034), (tray + 0.01, face - 0.001, z - 0.062 - 0.002), 0.002))
    dark.append(rbox((half - 0.20, 0.016, 0.082), (tray, face + 0.004, z - 0.132), 0.006))
    chrome.append(rbox((0.040, 0.008, 0.010), (tray, face - 0.007, z - 0.106), 0.002))
    # steering column cover
    hy, hz = g["steering_wheel"]
    c = np.array([x, hy, hz])
    t = np.radians(k["wheel"]["tilt"])
    axis = np.array([0, np.cos(t), -np.sin(t)])
    dark.append(rbox((0.085, 0.19, 0.075), (0, 0, 0), 0.016).rotate((1, 0, 0), -k["wheel"]["tilt"]).move(*(c + axis * 0.155)))
    return dark, accent, black, chrome, white, red


def gear_lever(k, g, top, black, chrome):
    """Long lever with a boot on the tunnel and the handbrake behind it."""
    c = np.array([0.0, g["hip"][0] + 0.42, top + 0.004])
    black.append(outward(lathe([(0.0, 0.056), (0.014, 0.046), (0.024, 0.044), (0.036, 0.030), (0.048, 0.028), (0.070, 0.010)], 14, "z", 70)).move(*c))
    tip = c + [0, -0.075, k["lever"]]
    chrome.append(tube([c + [0, 0, 0.055], c + [0, -0.028, k["lever"] * 0.6], tip], 0.0062, 8))
    black.append(outward(lathe([(-0.024, 0.0), (-0.022, 0.011), (-0.006, 0.020), (0.010, 0.022), (0.022, 0.015), (0.026, 0.0)], 16, "z", 70)).move(*tip))
    y = g["hip"][0]
    black.append(tube([(0.0, y - 0.12, top + 0.005), (0.0, y + 0.02, top + 0.035), (0.0, y + 0.10, top + 0.055)], [0.011, 0.013, 0.012], 8))


def floor_parts(design):
    """Tunnel, long gear lever, handbrake, pedals: (dark, black, chrome)."""
    k, g = design.CABIN, design.DRIVER
    w, top = k["tunnel"]
    low = k["floor"]
    dark, black, chrome = [], [], []
    dash = k.get("dash")
    s = [] if not w else [[(-w - 0.03, y, low), (-w, y, z - 0.03), (-w * 0.7, y, z), (w * 0.7, y, z), (w, y, z - 0.03), (w + 0.03, y, low)] for y, z in ((k["shelf"][0], top + 0.05), (0.45, top + 0.01), (0.0, top - 0.02), (k["bench"][0] - 0.02 if k.get("bench") else k.get("back", -0.6), top - 0.04))]
    if s:
        dark.append(loft(s, False, False, 40, (0, 0, 1)))
    if dash in (None, "yard"):
        gear_lever(k, g, top, black, chrome)
    elif dash == "beam":  # a switch on the tunnel instead of a lever, an arm rest behind it
        y = g["hip"][0] + 0.34
        black.append(rbox((w * 1.10, 0.20, 0.012), (0, y, top + 0.004), 0.004))
        chrome.append(rbox((0.030, 0.050, 0.030), (0, y + 0.03, top + 0.022), 0.006))
        chrome.append(rbox((w * 0.9, 0.012, 0.005), (0, y - 0.05, top + 0.011), 0.0015))
        dark.append(rbox((w * 1.75, 0.34, 0.110), (0, y - 0.32, top + 0.050), 0.020))
    elif dash == "wing":  # a thin bridge with three buttons
        y = g["hip"][0] + 0.40
        black.append(rbox((w * 0.9, 0.24, 0.010), (0, y, top + 0.012), 0.003))
        for i in (-1, 0, 1):
            chrome.append(outward(lathe([(0.0, 0.016), (0.008, 0.015), (0.010, 0.0)], 16, "z", 35)).move(0, y + i * 0.060, top + 0.016))
    else:  # flat floor, only the handbrake stands on it
        y = g["hip"][0]
        dark.append(rbox((0.085, 0.24, 0.075), (0, y - 0.05, low + 0.040), 0.016))
        black.append(tube([(0.0, y - 0.10, low + 0.075), (0.0, y + 0.03, low + 0.105), (0.0, y + 0.13, low + 0.140)], [0.011, 0.013, 0.012], 8))
    up, back = k.get("pedal_shift", (0.0, 0.0))  # pads higher and nearer the seat where the bulkhead stands in their travel
    py, pz = g["pedal"][0] - back, g["pedal"][1] + up
    for source, dx, pw, ph in (("throttle", 0.105, 0.045, 0.115), ("brake", 0.0, 0.060, 0.055), ("clutch", -0.105, 0.060, 0.055)):
        pad = rbox((pw, 0.012, ph), (0, 0, 0), 0.004).rotate((1, 0, 0), -28).move(g["x"] + dx, py - 0.03, pz)
        arm = tube([(g["x"] + dx, py - 0.022, pz + 0.01), (g["x"] + dx, py + 0.03, pz + 0.20)], 0.007, 6)
        cockpit.pedal(source, "black_trim", [pad, arm], (g["x"] + dx, py + 0.03, pz + 0.20))
    return dark, black, chrome


def door_card(c, name):
    """Inner side of a right door (dark, accent, chrome): panel, padded rest, pull handle, window crank."""
    k = c.d.CABIN
    dark, accent, chrome = [], [], []
    line = c.closed[name][0]
    y0, y1 = line[line[:, 2] < k["belt"] - 0.10][:, 1].min(), line[:, 1].max()
    dark.append(c.inner(name, k["belt"], 0.055, 0.075 if Quality.rolled_edges else 0.150))
    a, b = y0 + (y1 - y0) * 0.22, y0 + (y1 - y0) * 0.66
    y = np.linspace(a, b, 5 if Quality.rolled_edges else 3)
    x = c.skin.side(y, 0 * y + 0.62)[:, 0] - 0.054
    z = 0.625
    dark.append(loft([[(q + 0.01, u, z + 0.010), (q - 0.045, u, z + 0.006), (q - 0.054, u, z - 0.008), (q - 0.046, u, z - 0.030), (q + 0.01, u, z - 0.052)] for q, u in zip(x, y)], False, False, 40, (-1, 0, 0.3)))
    for e in (0, -1):  # ends of the rest
        dark.append(rbox((0.050, 0.004, 0.044), (x[e] - 0.026, y[e], z - 0.014), 0.001))
    if k.get("cards"):
        import cabin_styles

        for out, part in zip((dark, accent, chrome), cabin_styles.CARDS[k["cards"]](c, name, y0, y1)):
            out += part
    else:
        from cabin_styles import card_plate

        accent += card_plate(c, np.linspace(y0 + 0.14 if name != "door_R" else y0 + 0.05, y1 - 0.06, 5), 0.700, 0.800, 0.008 if Quality.rolled_edges else 0.022)[0]  # the coarse card cuts corners
    if k.get("cranks"):
        u = y0 + (y1 - y0) * 0.74
        q = c.skin.side(u, 0.60)[0][0] - 0.062
        chrome.append(outward(lathe([(-0.012, 0.0), (-0.010, 0.020), (0.008, 0.022)], 14, "x", 40, (q, u, 0.60))))
        chrome.append(tube([(q - 0.012, u, 0.60), (q - 0.022, u - 0.05, 0.575), (q - 0.024, u - 0.085, 0.560)], 0.006, 6, True, 60, 0.7))
        dark.append(outward(lathe([(-0.026, 0.0), (-0.024, 0.010), (0.0, 0.011)], 12, "x", 40, (q - 0.022, u - 0.085, 0.560))))
    u = y0 + (y1 - y0) * 0.70
    q = c.skin.side(u, 0.70)[0][0] - 0.060
    chrome.append(rbox((0.012, 0.085, 0.018), (q, u, 0.682), 0.004))
    # ledge between card and glass, as long as the door is there. Behind it a strip along the skin down behind the card: the upper edge of the card
    # lies lower than the belt because it keeps its distance along the normal of the shoulder. It stays behind the trim on the card.
    at_belt = line[np.abs(line[:, 2] - k["belt"]) < 0.03][:, 1]
    ledge, strip = [], []
    for u in np.linspace(at_belt.min() + 0.006, at_belt.max() - 0.006, 5):
        q = c.skin.side(u, k["belt"])[0][0]
        ledge.append([(q - 0.012, u, k["belt"] + 0.004), (q - 0.050, u, k["belt"] + 0.002), (q - 0.058, u, k["belt"] - 0.012)])
        h = k["belt"] - np.array([0.0, 0.025, 0.055, 0.085, 0.120])
        strip.append([(x - 0.051, u, z) for x, z in zip(c.skin.side(0 * h + u, h)[:, 0], h)])
    dark += [loft(ledge, False, False, 40, (-0.5, 0, 1)), loft(strip, False, False, 40, (-1, 0, 0))]
    return dark, accent, chrome


def flank(c, y0, y1, depth, top):
    """Inner side of the body between two places, from the floor or the liner of a wheel up to top."""
    d, low = c.d, c.d.CABIN["floor"] - 0.004
    y = np.linspace(y0, y1, max(2, int(np.ceil((y1 - y0) / (0.05 if Quality.rolled_edges else 0.10))) + 1))
    for arch, wy in ((d.ARCH_FRONT, d.AXLE), (d.ARCH_REAR, -d.AXLE)):  # the liners end with an upright wall
        if arch:
            y = np.concatenate([y, *([wy + s * (arch[1] + LINER) + e for e in (-0.002, 0.002)] for s in (-1, 1))])
    y = np.unique(y[(y >= y0) & (y <= y1)])
    rows = []
    for u, bottom in zip(y, np.maximum(low, liner_top(d, y) - 0.004)):
        z = np.linspace(min(bottom, top - 0.01), top, 7 if Quality.rolled_edges else 5)
        rows.append([(q - depth, u, h) for q, h in zip(c.skin.side(0 * z + u, z)[:, 0], z)])
    out = [loft(rows, False, False, 40, (-1, 0, 0))]
    # below the middle of the wheel a liner draws back; the corner between it and the floor
    for arch, wy in ((d.ARCH_FRONT, d.AXLE), (d.ARCH_REAR, -d.AXLE)):
        for s in (-1, 1) if arch else ():
            far = arch[1] + LINER
            if y0 <= wy + s * far <= y1:
                h = np.linspace(low, arch[0], 4)
                e = np.array([liner_foot(arch, q) for q in h])
                q = np.stack([c.skin.side(wy + s * r, h)[:, 0] - depth for r in (e - 0.004, 0 * e + far + 0.004)], 1)
                out.append(loft([[(a, wy + s * (b - 0.004), z), (f, wy + s * (far + 0.004), z)] for (a, f), b, z in zip(q, e, h)], False, False, 40, (-1, 0, 0)))
    return join(out).both()


def rear_wall(c, y, top):
    """Sheet behind the rear seat, from side to side: it stands on the floor and on the liners."""
    d, low = c.d, c.d.CABIN["floor"] - 0.004
    w = liner_wall(d, False)
    out = [loft([[(x, y, low), (x, y, top)] for x in (-w, w)], False, False, 30, (0, 1, 0))]
    z = np.linspace(max(low, float(liner_top(d, y)) - 0.004), top, 7)
    outer = c.skin.side(0 * z + y, z)[:, 0] - EDGE
    return out + [loft([[(w - 0.01, y, h), (x, y, h)] for x, h in zip(outer, z)], False, False, 30, (0, 1, 0)).both()]


def parcel_shelf(c, y0, top):
    """Shelf behind the rear seat, up to the skin at the sides and at the tail (so it goes on under a boot lid), with a lip along its rear edge."""
    skin = c.skin
    x = np.linspace(0, 1.0, 1001)
    inside = lambda y: skin.F(x, 0 * x + y, 0 * x + top) < -EDGE
    end = float(skin.tail(0.0, top)[0, 1]) + EDGE
    even = np.linspace(y0, end, min(int((y0 - end) / 0.03) + 2, 14))
    rows = []
    for y in np.unique([*even, *(end + (y0 - end) * np.linspace(0, 1, 9) ** 3)])[::-1]:  # closer where the tail turns across the car
        ok = inside(y)
        half = x[np.argmin(ok) - 1] if ok[0] and not ok.all() else 0.02
        rows.append([(u * half, y, top) for u in (-1, -0.5, 0, 0.5, 1)])
    # the lip follows the skin up to the foot of the window, or to the sheet above it, 9 cm at most
    tail = skin.tail(x, 0 * x + top)[:, 1]
    q = np.sin(np.linspace(-np.pi / 2, np.pi / 2, 17)) * x[np.abs(tail - tail[0]) < 0.12].max()  # not round the corner, there is the side trim
    lip = np.stack([q, np.interp(np.abs(q), x[~np.isnan(tail)], tail[~np.isnan(tail)]) + EDGE + 0.004, 0 * q + top - 0.002], 1)
    strip, window = [lip], c.chains["glass_rear"][:, 2].min() - 0.012  # below the inner side of the printed border
    for _ in range(3):
        lip = lip.copy()
        for _ in range(2):
            z = np.minimum(lip[:, 2] + 0.015, window)
            y = skin.tail(np.abs(q), z)[:, 1] + EDGE + 0.004
            up = (np.abs(y - lip[:, 1]) < 0.040) & (skin.F(np.abs(q), y, z) < -0.004)
            lip[up] = np.stack([q, y, z], 1)[up]
        for _ in q:  # round the corners of the tail a flat triangle would cut through the skin: there the lip stays lower
            pairs = np.stack([lip[:-1] + lip[1:], strip[-1][:-1] + lip[1:], lip[:-1] + strip[-1][1:]]) / 2
            proud = (skin.F(np.abs(pairs[..., 0]), pairs[..., 1], pairs[..., 2]) > -0.001).any(0)
            back = np.append(proud, False) | np.append(False, proud)
            if not proud.any() or np.all(lip[back] == strip[-1][back]):
                break
            lip[back] = strip[-1][back]
        strip.append(lip)
    return [loft(rows, False, False, 40, (0, 0, 1)), loft(strip, False, False, 60, (0, 1, 0.2))]


def shell(c):
    """Floor, bulkhead, headliner, parcel shelf, side trim beside the bench, mirror, sun visors: (dark, chrome)."""
    d, k = c.d, c.d.CABIN
    half, low = k["half_width"], k["floor"]
    dark = [c.lining(0.075 if Quality.rolled_edges else 0.150)]
    y1 = k["shelf"][0]
    back = k["bench"][3] if k.get("bench") else k.get("back", -0.9)
    # as wide as the car between the wheels, beside them only up to the liners
    ends = max(back, -d.AXLE + d.ARCH_REAR[1] + LINER) if d.ARCH_REAR else back
    toe = min(y1, d.AXLE - d.ARCH_FRONT[1] - LINER) if d.ARCH_FRONT else y1
    for a, b, w in ((ends, toe, half), (back, ends, liner_wall(d, False)), (toe, y1, liner_wall(d, True))):
        if b - a > 0.02:
            dark.append(rbox((2 * w, b - a, 0.02), (0, (a + b) / 2, low), 0.004))
    # the floor goes on to the skin at the sills and a little below the liners, which draw back towards their feet
    under = lambda arch: liner_foot(arch, low) - 0.010 if arch else 0
    y = np.linspace(max(back, -d.AXLE + under(d.ARCH_REAR)), min(y1 + 0.02, d.AXLE - under(d.ARCH_FRONT)), 9 if Quality.rolled_edges else 6)
    for _ in range(3):  # closer where the swelling around a wheel would let the edge cut through the sheet
        m = (y[1:] + y[:-1]) / 2
        edge = c.skin.side(y, 0 * y + low + 0.008)[:, 0] - EDGE
        proud = c.skin.F((edge[1:] + edge[:-1]) / 2, m, 0 * m + low + 0.008) > 0.0015
        y = np.sort(np.concatenate([y, m[proud]]))
    sill = c.skin.side(y, 0 * y + low)[:, 0] - EDGE
    inner = min(half - 0.02, liner_wall(d, True), liner_wall(d, False))
    dark.append(loft([[(inner, u, low + 0.008), (max(q, half), u, low + 0.008)] for u, q in zip(y, sill)], False, False, 30, (0, 0, 1)).both())
    # behind the edges of the doors one looks between the cards: posts, and the side of the foot well up to the bulkhead
    doors = [p[p[:, 2] < k["belt"] - 0.10] for n, q in c.closed.items() if n.startswith("door") for p in q]
    front = max(p[:, 1].max() for p in doors)
    dark.append(flank(c, front - 0.06, y1 + 0.03, 0.040, k["belt"]))
    for p in doors:
        post = p[:, 1].min()
        dark.append(flank(c, post - 0.16, post + 0.07, 0.040, k["belt"]))
    wall = np.array([(y1 + 0.03, k["shelf"][2] - 0.02), (y1 + 0.02, 0.45), (y1 - 0.06, 0.30), (y1 - 0.16, low + 0.01)])
    t = np.linspace(0, 3, 301)
    fine = np.stack([np.interp(t, range(4), q) for q in wall.T], 1)
    in_liner = fine[:, 1] < liner_top(d, fine[:, 0]) - 0.004
    if in_liner.any():  # the outer parts of the bulkhead stand on the liners
        cut, w = np.argmax(in_liner), min(liner_wall(d, True), half)
        side = np.concatenate([wall[t[cut] > np.arange(4)], fine[cut : cut + 1]])
        dark += [loft([[(x, *q) for q in side] for x in ends_], False, False, 30, (0, -1, 0)) for ends_ in ((-half, -w), (w, half))]
    else:
        w = half
    dark.append(loft([[(x, *q) for q in wall] for x in (-w, w)], False, False, 30, (0, -1, 0)))
    # and on to the skin at both sides, down to the liners
    wing = fine[:: 15 if Quality.rolled_edges else 25]
    wing = wing[wing[:, 1] >= liner_top(d, wing[:, 0]) - 0.02]
    reach = c.skin.side(*wing.T)[:, 0] - EDGE
    dark.append(loft([[(half - 0.02, *q), (max(half - 0.01, x), *q)] for q, x in zip(wing, reach)], False, False, 30, (0, -1, 0)).both())
    # closes the gap between the dashboard and the foot of the windscreen
    foot = c.chains["glass_windshield"]
    foot = foot[foot[:, 2] < foot[0, 2] + 0.02]
    x = np.linspace(0, half, 7)
    y = np.interp(x, foot[:, 0], foot[:, 1], right=foot[:, 1].min()) + 0.004
    rim = [(s * a, b, min(c.skin.top(a, b)[0, 2] - 0.016, foot[0, 2])) for s in (-1, 1) for a, b in zip(x, y)]
    rim = sorted(set((round(a, 4) + 0.0, *q) for a, *q in rim))
    dark.append(loft([[p, (p[0], y1, k["shelf"][2] + 0.003), (p[0], y1 - 0.01, k["shelf"][2] - 0.030)] for p in rim], False, False, 40, (0, -1, 1)))
    if k.get("bench"):
        top = k["bench"][4]
        end = c.chains["glass_rear"][0, 1] + 0.055
        dark += rear_wall(c, back - 0.004, top - 0.004)
        dark += parcel_shelf(c, back + 0.02, top)
        front = min(p[:, 1].min() for n, q in c.closed.items() if n.startswith("door") for p in q) + 0.02
        for s in (-1, 1):
            rows = []
            y = np.linspace(front, end, int((front - end) / 0.04) + 2)  # the shoulder may drop within 15 cm
            jump = -d.AXLE + d.ARCH_REAR[1] + LINER if d.ARCH_REAR else front
            y = np.unique([*y, *(q for q in (jump - 0.002, jump + 0.002) if end < q < front)])[::-1]
            for u in y:
                q = c.skin.side(u, k["belt"])[0][0]
                foot = max(low - 0.004, float(liner_top(d, u)) - 0.004) if u > back else top - 0.03
                rows.append([(s * (q - 0.030), u, k["belt"]), (s * (q - 0.075), u, k["belt"] - 0.02), (s * (q - 0.085), u, min(foot, k["belt"] - 0.03))])
            dark.append(loft(rows, False, False, 40, (-s, 0, 0.2)))
    top = c.chains["glass_windshield"][-1]
    dark.append(rbox((0.190, 0.024, 0.056), (0, top[1] - 0.075, top[2] - 0.090), 0.008))
    glass = rbox((0.176, 0.004, 0.044), (0, top[1] - 0.0885, top[2] - 0.090), 0.002)
    dark.append(tube([(0, top[1] - 0.066, top[2] - 0.075), (0, top[1] - 0.045, top[2] - 0.040)], 0.007, 6))
    roof = c.skin.top(0.3, top[1] - 0.10)[0][2]
    x, wide = k.get("visors", (0.30, 0.38))
    for s in (-1, 1):
        dark.append(rbox((wide, 0.13, 0.012), (0, 0, 0), 0.005).rotate((1, 0, 0), -8).move(s * x, top[1] - 0.115, roof - 0.045))
    return dark, [glass]


def cabin(c):
    """{part: (material, mesh)} without steering wheel and door cards."""
    import cabin_styles as styles

    dark, chrome = shell(c)
    k = c.d.CABIN
    d = styles.DASH.get(k.get("dash"), dashboard)(c.d)
    dark += d[0]
    accent, black, white, red = d[1], d[2], d[4], d[5]
    chrome += d[3]
    f = floor_parts(c.d)
    dark += f[0]
    black += f[1]
    chrome += f[2]
    cloth, frames = [], []
    if k.get("seats"):
        cloth, more, metal, seams = styles.seats(c.d)
        frames += more
        chrome += metal
        accent += seams
    for x in () if k.get("seats") else (c.d.DRIVER["x"], -c.d.DRIVER["x"]):
        s = seat(x, c.d)
        cloth += s[0]
        frames += s[1]
        chrome += s[2]
    if k.get("bench") and not k.get("rear_seats"):
        cloth.append(bench(c.d))
    out = {
        "interior": ("interior_dark", dark), "interior_seat_shells": ("interior_dark", frames), "interior_seats": ("seat_fabric", cloth),
        "interior_accent": ("interior_accent", accent), "interior_trim": ("black_trim", black), "interior_metal": ("chrome", chrome),
        "interior_gauge_marks": ("plate", white + red),
    }
    return {n: (m, join(q)) for n, (m, q) in out.items() if q}


def cabin_far(design):
    """Silhouettes behind the glass for the distant model."""
    k = design.CABIN
    half, x0 = k["half_width"], design.DRIVER["x"]
    y1, y0, z = k["shelf"]
    hy = design.DRIVER["hip"][0]
    end = max(-1.15, -design.AXLE + design.TIRE_REAR[0] + 0.03)  # in front of the rear wheels
    dark = [rbox((2 * half, 0.75 - end, 0.02), (0, (0.75 + end) / 2, k["floor"] + 0.08), 0.004), rbox((2 * half, y1 - y0, 0.16), (0, (y0 + y1) / 2, z - 0.08), 0.004)]
    if k.get("bench"):
        dark.append(rbox((1.10, 0.08, 0.46), (0, k["bench"][3] + 0.05, k["bench"][4] - 0.23), 0.004))
    for x in (-x0, x0):
        dark.append(rbox((k["seat"]["width"], 0.11, 0.56), (0, 0, 0), 0.004).rotate((1, 0, 0), k["seat"]["recline"]).move(x, hy - 0.26, 0.62))
        dark.append(rbox((0.25, 0.07, 0.15), (0, 0, 0), 0.004).rotate((1, 0, 0), k["seat"]["recline"]).move(x, hy - 0.38, min(1.00, design.DRIVER["eye"][1] - 0.02)))
    return join(dark)
