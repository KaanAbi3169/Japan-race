"""Cabin of any car, right-hand drive, from the CABIN and DRIVER numbers of the design file. Seen from the driver's eye."""

import numpy as np

from carkit.mesh import Quality, join, lathe, loft, plate, rbox, rsection, segments_for, shade, torus, tube, unit


def tick(size, center):
    """Printed mark facing the driver (-y): a thin box at LOD0, its front face only in the game."""
    if Quality.rolled_edges:
        return plate([(-size[0] / 2, -size[2] / 2), (size[0] / 2, -size[2] / 2), (size[0] / 2, size[2] / 2), (-size[0] / 2, size[2] / 2)], size[1], 1).move(*center)
    x, y, z = np.array(size) / 2
    c = np.array(center, float)
    v = np.array([(-x, -y, -z), (x, -y, -z), (x, -y, z), (-x, -y, z)]) + c
    return shade(v, [(0, 1, 2), (0, 2, 3)])


def gauge(c, r, needle, ticks=11):
    """Dial facing the driver, slightly tilted back."""
    dark = [lathe([(-0.002, 0.0), (-0.002, r)][::-1], 28, "y", 30)]
    if dark[0].n[:, 1].mean() > 0:
        dark = [dark[0].flip()]
    ring = [torus(r, 0.0035, 28, 5, "y")]
    white, red = [], []
    for i in range(ticks):
        t = np.radians(225 - 270 * i / (ticks - 1))
        m = tick((0.0022 if i % 2 else 0.0034, 0.002, r * (0.12 if i % 2 else 0.18)), (0, -0.004, r * 0.84))
        (red if i >= ticks - 2 else white).append(m.rotate((0, 1, 0), 90 - np.degrees(t)))
    t = np.radians(225 - 270 * needle)
    red.append(tick((0.0032, 0.0025, r * 0.78), (0, -0.008, r * 0.34)).rotate((0, 1, 0), 90 - np.degrees(t)))
    ring.append(lathe([(-0.014, 0.0), (-0.012, r * 0.14), (-0.004, r * 0.15)], 12, "y", 40))
    if ring[-1].n[np.argmin(ring[-1].v[:, 1])][1] > 0:
        ring[-1] = ring[-1].flip()
    place = lambda ms: [m.rotate((1, 0, 0), -14).move(*c) for m in ms]
    return place(dark), place(ring), place(white), place(red)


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
    n = w["spokes"]
    angles = {2: (-8, 188), 3: (0, 180, 270), 4: (10, 170, 235, 305)}[n]
    for t in np.radians(angles):
        e, s = np.array([np.cos(t), 0, np.sin(t)]), np.array([-np.sin(t), 0, np.cos(t)])
        rings = []
        for r, b, back in ((0.030, 0.034, 0.024), (radius * 0.5, 0.024, 0.014), (radius - 0.004, 0.015, 0.0)):
            c = e * r + np.array([0, back, 0])
            rings.append([c - s * b + [0, 0.004, 0], c - s * b * 0.7 + [0, -0.006, 0], c + s * b * 0.7 + [0, -0.006, 0], c + s * b + [0, 0.004, 0]])
        parts.append(outward(loft(rings, True, False, 40)))
    # padded cover: a flat rounded box
    rings = []
    for y, k in ((0.034, 0.94), (0.004, 1.0), (-0.008, 0.90), (-0.011, 0.70)):
        rings.append([(a, y, b - 0.006) for a, b in rsection(0.150 * k, 0.088 * k, segments_for(28, 12), 5.0)])
    parts.append(outward(loft(rings, True, True, 50)))
    parts.append(tube([(0, 0.03, 0), (0, 0.17, 0)], 0.028, 10))
    for s in (-1, 1):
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
    for dx, r, needle in k["dials"]:
        q = gauge(np.array([x + dx, by + 0.030, z + h * 0.52]), r, needle, 9 if r < 0.05 else 11)
        for out, part in zip((black, chrome, white, red), q):
            out += part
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


def floor_parts(design):
    """Tunnel, long gear lever, handbrake, pedals: (dark, black, chrome)."""
    k, g = design.CABIN, design.DRIVER
    w, top = k["tunnel"]
    low = k["floor"]
    dark, black, chrome = [], [], []
    s = [[(-w - 0.03, y, low), (-w, y, z - 0.03), (-w * 0.7, y, z), (w * 0.7, y, z), (w, y, z - 0.03), (w + 0.03, y, low)] for y, z in ((k["shelf"][0], top + 0.05), (0.45, top + 0.01), (0.0, top - 0.02), (k["bench"][0] - 0.02 if k.get("bench") else -0.6, top - 0.04))]
    dark.append(loft(s, False, False, 40, (0, 0, 1)))
    c = np.array([0.0, g["hip"][0] + 0.42, top + 0.004])
    black.append(outward(lathe([(0.0, 0.056), (0.014, 0.046), (0.024, 0.044), (0.036, 0.030), (0.048, 0.028), (0.070, 0.010)], 14, "z", 70)).move(*c))
    tip = c + [0, -0.075, k["lever"]]
    chrome.append(tube([c + [0, 0, 0.055], c + [0, -0.028, k["lever"] * 0.6], tip], 0.0062, 8))
    black.append(outward(lathe([(-0.024, 0.0), (-0.022, 0.011), (-0.006, 0.020), (0.010, 0.022), (0.022, 0.015), (0.026, 0.0)], 16, "z", 70)).move(*tip))
    y = g["hip"][0]
    black.append(tube([(0.0, y - 0.12, top + 0.005), (0.0, y + 0.02, top + 0.035), (0.0, y + 0.10, top + 0.055)], [0.011, 0.013, 0.012], 8))
    py, pz = g["pedal"]
    for dx, pw, ph in ((0.105, 0.045, 0.115), (0.0, 0.060, 0.055), (-0.105, 0.060, 0.055)):
        black.append(rbox((pw, 0.012, ph), (0, 0, 0), 0.004).rotate((1, 0, 0), -28).move(g["x"] + dx, py - 0.03, pz))
        dark.append(tube([(g["x"] + dx, py - 0.022, pz + 0.01), (g["x"] + dx, py + 0.03, pz + 0.20)], 0.007, 6))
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
    s = []
    for u in np.linspace(y0 + 0.14 if name != "door_R" else y0 + 0.05, y1 - 0.06, 5):
        q = c.skin.side(u, 0.76)[0][0] - 0.0565
        s.append([(q, u, 0.800), (q - 0.003, u, 0.797), (q - 0.003, u, 0.703), (q, u, 0.700)])
    accent.append(loft(s, False, False, 30, (-1, 0, 0)))
    if k.get("cranks"):
        u = y0 + (y1 - y0) * 0.74
        q = c.skin.side(u, 0.60)[0][0] - 0.062
        chrome.append(outward(lathe([(-0.012, 0.0), (-0.010, 0.020), (0.008, 0.022)], 14, "x", 40, (q, u, 0.60))))
        chrome.append(tube([(q - 0.012, u, 0.60), (q - 0.022, u - 0.05, 0.575), (q - 0.024, u - 0.085, 0.560)], 0.006, 6, True, 60, 0.7))
        dark.append(outward(lathe([(-0.026, 0.0), (-0.024, 0.010), (0.0, 0.011)], 12, "x", 40, (q - 0.022, u - 0.085, 0.560))))
    u = y0 + (y1 - y0) * 0.70
    q = c.skin.side(u, 0.70)[0][0] - 0.060
    chrome.append(rbox((0.012, 0.085, 0.018), (q, u, 0.682), 0.004))
    # ledge between card and glass
    rows = []
    for u in np.linspace(y0 + 0.02 if name == "door_R" else y0 + 0.16, y1 - 0.05, 5):
        q = c.skin.side(u, k["belt"])[0][0]
        rows.append([(q - 0.012, u, k["belt"] + 0.004), (q - 0.050, u, k["belt"] + 0.002), (q - 0.058, u, k["belt"] - 0.012)])
    dark.append(loft(rows, False, False, 40, (-0.5, 0, 1)))
    return dark, accent, chrome


def shell(c):
    """Floor, bulkhead, headliner, parcel shelf, side trim beside the bench, mirror, sun visors: (dark, chrome)."""
    d, k = c.d, c.d.CABIN
    half, low = k["half_width"], k["floor"]
    dark = [c.lining(0.075 if Quality.rolled_edges else 0.150)]
    y1 = k["shelf"][0]
    back = k["bench"][3] if k.get("bench") else -0.9
    ends = max(back, -d.AXLE + d.TIRE_REAR[0] + 0.03)  # in front of the rear wheels, narrow between them
    dark.append(rbox((2 * half, y1 - ends, 0.02), (0, (y1 + ends) / 2, low), 0.004))
    if ends - back > 0.02:
        dark.append(rbox((d.TRACK_R - d.TIRE_REAR[1] - 0.12, ends - back, 0.02), (0, (ends + back) / 2, low), 0.004))
    dark.append(loft([[(x, y1 + 0.03, k["shelf"][2] - 0.02), (x, y1 + 0.02, 0.45), (x, y1 - 0.06, 0.30), (x, y1 - 0.16, low + 0.01)] for x in (-half, half)], False, False, 30, (0, -1, 0)))
    if k.get("bench"):
        top = k["bench"][4]
        end = c.chains["glass_rear"][0, 1] + 0.055
        dark.append(rbox((2 * half - 0.22, back + 0.02 - end, 0.012), (0, (back + 0.02 + end) / 2, top - 0.002), 0.003))
        front = min(p[:, 1].min() for n, q in c.closed.items() if n.startswith("door") for p in q) + 0.02
        for s in (-1, 1):
            rows = []
            for y in np.linspace(front, end, 4):
                q = c.skin.side(y, k["belt"])[0][0]
                rows.append([(s * (q - 0.030), y, k["belt"]), (s * (q - 0.075), y, k["belt"] - 0.02), (s * (q - 0.085), y, 0.60)])
            dark.append(loft(rows, False, False, 40, (-s, 0, 0.2)))
    top = c.chains["glass_windshield"][-1]
    dark.append(rbox((0.190, 0.024, 0.056), (0, top[1] - 0.075, top[2] - 0.090), 0.008))
    glass = rbox((0.176, 0.004, 0.044), (0, top[1] - 0.0885, top[2] - 0.090), 0.002)
    dark.append(tube([(0, top[1] - 0.066, top[2] - 0.075), (0, top[1] - 0.045, top[2] - 0.040)], 0.007, 6))
    roof = c.skin.top(0.3, top[1] - 0.10)[0][2]
    for s in (-1, 1):
        dark.append(rbox((0.38, 0.13, 0.012), (0, 0, 0), 0.005).rotate((1, 0, 0), -8).move(s * 0.30, top[1] - 0.115, roof - 0.045))
    return dark, [glass]


def cabin(c):
    """{part: (material, mesh)} without steering wheel and door cards."""
    dark, chrome = shell(c)
    d = dashboard(c.d)
    dark += d[0]
    accent, black, white, red = d[1], d[2], d[4], d[5]
    chrome += d[3]
    f = floor_parts(c.d)
    dark += f[0]
    black += f[1]
    chrome += f[2]
    cloth, frames = [], []
    for x in (c.d.DRIVER["x"], -c.d.DRIVER["x"]):
        s = seat(x, c.d)
        cloth += s[0]
        frames += s[1]
        chrome += s[2]
    if c.d.CABIN.get("bench"):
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
        dark.append(rbox((0.25, 0.07, 0.15), (0, 0, 0), 0.004).rotate((1, 0, 0), k["seat"]["recline"]).move(x, hy - 0.38, 1.00))
    return join(dark)
