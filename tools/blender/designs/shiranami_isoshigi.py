"""Shiranami Isoshigi: a surfboard with an engine and one breaking wave behind the seats. Pure numbers, no Blender."""

import numpy as np

from .kit import Skin, Spline, box, bump, flare, hull, ridge, smax, smin, step

ID, NAME = "shiranami_isoshigi", "Shiranami Isoshigi"
WHEELBASE, TRACK_F, TRACK_R = 2.32, 1.46, 1.45
TIRE_FRONT, TIRE_REAR = (0.285, 0.205), (0.300, 0.245)
LENGTH, WIDTH, HEIGHT = 3.62, 1.72, 1.06
AXLE = WHEELBASE / 2
NOSE, TAIL = 1.82, -1.80
ARCH_FRONT = None  # open wheel, see CYCLE
ARCH_REAR = (0.304, 0.346, 0.350, 2.0)
SILL_Z, CLEARANCE = 0.110, 0.09
CYCLE = {"gap": 0.034, "sheet": 0.012, "from": 12.0, "to": 125.0, "width": 0.232, "crest": 0.030}  # degrees around the hub, 0 = forward; turns with the wheel
# behind "to" the sheet leaves the circle and runs out as a wave: end y, end z (hub + 120 mm), how far its point lies outside the wheel centre
WING_TAIL = (0.686, 0.405, 0.040)

# --- tub: slim bow, cockpit, wide stern ------------------------------------------------------------------------------------
HALF_WIDTH = Spline([(1.85, 0.215), (1.5, 0.275), (1.1, 0.335), (0.6, 0.440), (0.2, 0.535), (-0.2, 0.600), (-0.55, 0.690), (-0.85, 0.800), (-1.16, 0.840), (-1.5, 0.828), (-1.85, 0.790)])
TOP = Spline([(1.85, 0.330), (1.6, 0.415), (1.2, 0.505), (0.8, 0.585), (0.45, 0.640), (0.0, 0.625), (-0.5, 0.640), (-0.9, 0.672), (-1.2, 0.690), (-1.5, 0.705), (-1.85, 0.760)])
NOSE_P = Spline([(0.05, 1.640), (0.12, 1.720), (0.20, 1.785), (0.27, 1.812), (0.33, 1.800), (0.40, 1.720), (0.50, 1.55)])
TAIL_P = Spline([(0.08, 1.500), (0.20, 1.600), (0.35, 1.690), (0.50, 1.750), (0.64, 1.788), (0.73, 1.800), (0.80, 1.798)])
FOIL = ((0.0, 1.715, 0.135), (0.600, 0.105, 0.014))  # nose blade: centre, half sizes
COCKPIT = ((0.0, -0.130, 0.700), (0.470, 0.500, 0.480))  # opening, cut out of the tub
WING = (-1.560, 0.850, 0.680, 0.230, 0.055)  # leading edge y, z, half span, chord, curl of the trailing edge
SCREEN = (0.455, 0.640, 0.115)  # low deflector: foot y, foot z, height

# --- roll hoop: seen from the side it rises from the deck, curls and points forwards -----------------------------------------
HOOP_Y = Spline([(0.55, -0.860), (0.70, -0.760), (0.85, -0.655), (0.95, -0.560), (1.01, -0.470), (1.03, -0.420)])
HOOP = (0.500, 1.030, 0.030)  # half width, height of the tube centre, tube radius
WAVE_BACK = Spline([(-0.45, 1.040), (-0.60, 0.985), (-0.75, 0.900), (-0.95, 0.805), (-1.20, 0.745), (-1.50, 0.705), (-1.80, 0.660)])  # runs out into the deck ahead of the tail


def side_x(y, z):
    w = HALF_WIDTH(y) - 0.55 * np.maximum(0.36 - z, 0) ** 2 - 0.30 * np.maximum(z - 0.42, 0) ** 2 * step(-1.0, -0.6, y)
    w = w - 0.045 * bump(z - 0.30, 0.10) * step(0.75, 0.30, y) * step(-0.75, -0.45, y)  # hollow tub side
    return w + flare(y, z, -AXLE, ARCH_REAR, 0.022, 0.12)


def top_z(x, y):
    x = np.abs(x)
    z = TOP(y) - 0.050 * (x / np.maximum(HALF_WIDTH(y), 0.2)) ** 4
    return z + 0.060 * bump(x - 0.740, 0.140) * step(-0.60, -1.00, y) * step(-1.80, -1.45, y)


def nose_y(x, z):
    return NOSE_P(z) - 0.30 * (np.abs(x) / 0.3) ** 2 * 0.35


def tail_y(x, z):
    return -(TAIL_P(z) - 0.050 * (np.abs(x) / 0.7) ** 2 - 0.040 * (np.abs(x) / 0.8) ** 8)


def closed(x, y, z):
    """The tub without the opening of the cockpit."""
    return hull((x - side_x(y, z)) * 0.93, z - top_z(x, y), (y - nose_y(x, z)) * 0.80, (tail_y(x, z) - y) * 0.95, 0.10, 0.07, 0.075)


def tub(x, y, z):
    return smax(closed(x, y, z), -box(np.abs(x) + np.maximum(COCKPIT[1][0] + 0.080 - HALF_WIDTH(y), 0), y, z, *COCKPIT, 0.12), 0.025)


def cycle(x, y, z):
    """Front wing: a curved sheet over the tire, carried by the upright."""
    r, w = TIRE_FRONT
    dy, dz = y - AXLE, z - r
    rho = np.hypot(dy, dz)
    a = np.degrees(np.arctan2(dz, dy))
    a = np.where(a < -90, a + 360, a)
    mid = r + CYCLE["gap"] + CYCLE["sheet"] / 2
    dx = np.abs(x) - TRACK_F / 2
    u = dx / (CYCLE["width"] / 2)
    # section of a breaking wave: rises slowly from the inside, crest outside the middle, then falls below the start
    crest = CYCLE["crest"] * (step(-1.0, 0.35, u) - 1.35 * step(0.35, 1.0, u))
    f = smax((np.abs(rho - mid - crest) - CYCLE["sheet"]) * 0.9, np.abs(dx) - CYCLE["width"] / 2, 0.012)
    f = np.maximum(f, np.maximum(CYCLE["from"] - a, a - CYCLE["to"]) * np.pi / 180 * r)
    s, zt, xc, half = wing_tail(y)
    g = smax((np.abs(z - zt - 1.22 * crest * (1 - s) ** 2) - CYCLE["sheet"]) * 0.8, np.abs(dx - xc) - half, 0.010)
    return np.minimum(f, np.maximum(g, np.maximum(y - wing_root()[0], WING_TAIL[0] - y)))


def wing_root():
    """Point (y, z) and slope where the tail leaves the circle over the tire."""
    a = np.radians(CYCLE["to"])
    r = TIRE_FRONT[0] + CYCLE["gap"] + CYCLE["sheet"] / 2
    return AXLE + r * np.cos(a), TIRE_FRONT[0] + r * np.sin(a), -1 / np.tan(a)


def wing_tail(y):
    """Share of the way to the point, height, sideways shift and half width of the tail of the front wing."""
    y0, z0, slope = wing_root()
    y1, z1, shift = WING_TAIL
    s = np.clip((y0 - y) / (y0 - y1), 0, 1)
    m0, m1 = -slope * (y0 - y1), 0.030  # the end turns up again
    zt = (2 * s**3 - 3 * s**2 + 1) * z0 + (s**3 - 2 * s**2 + s) * m0 + (3 * s**2 - 2 * s**3) * z1 + (s**3 - s**2) * m1
    return s, zt, shift * s, (CYCLE["width"] / 2 - 0.004) * (1 - s) ** 0.75 + 0.004


def hoop(x, y, z):
    x = np.abs(x)
    half, top, tube = HOOP
    n = 3.2
    q = np.maximum((x / half) ** n + (np.maximum(z - 0.55, 0) / (top - 0.55)) ** n, 1e-6) ** (1 / n)
    ring = (q - 1) * np.minimum(half, top - 0.55)
    f = np.sqrt(ring**2 + ((y - HOOP_Y(np.minimum(z, top))) * 0.80) ** 2) - tube
    return np.maximum(f, 0.55 - z)


def airbox(x, y, z):
    """Fin behind the hoop: the back of the wave."""
    x = np.abs(x)
    f = smax((x - (0.085 + 0.20 * np.maximum(1.05 - z, 0))) * 0.95, (z - WAVE_BACK(y)) * 0.75, 0.05)
    return np.maximum(smax(f, y - HOOP_Y(np.clip(z, 0.55, 1.03)), 0.03), np.maximum(0.60 - z, -1.78 - y))


def rear_wing(x, y, z):
    """Small second wave behind the big one: one blade, trailing edge curled up, on two plates."""
    x = np.abs(x)
    y0, z0, half, chord, curl = WING
    blade = np.abs(z - z0 - curl * np.clip((y0 - y) / chord, 0, 1) ** 2 + 0.030 * (x / half) ** 4) - 0.010
    blade = np.maximum(blade, np.maximum(x - half, np.abs(y - y0 + chord / 2 - 0.02) - chord / 2))
    plate = np.maximum(np.maximum(np.abs(x - 0.330) - 0.008, np.abs(y + 1.600 + 0.35 * (z - 0.70)) - 0.065), np.maximum(0.68 - z, z - z0 - 0.01))
    return np.minimum(blade, plate)


def deflector(x, y, z):
    y0, z0, h = SCREEN
    x = np.abs(x)
    f = np.abs(y - (y0 - 0.55 * (z - z0) - 0.35 * x**2)) - 0.008
    return np.maximum(f, np.maximum(z - (z0 + h - 0.20 * x**2), np.maximum(x - 0.43, z0 - 0.08 - z)))


def wave(x, y, z):
    """Deck and the fin that rises out of it."""
    return smin(tub(x, y, z), airbox(x, y, z), 0.05)


def skin(x, y, z):
    f = smin(wave(x, y, z), hoop(x, y, z), 0.02)
    f = np.minimum(f, deflector(x, y, z))
    f = smin(f, box(np.abs(x), y + 0.12 * x**2, z, *FOIL, 0.012), 0.02)
    return np.minimum(np.minimum(f, rear_wing(x, y, z)), cycle(x, y, z))


SKIN = Skin(skin, front=1.40, rear=-1.35)

SLICE = 0.013  # m, step of the drawing tool, thinner than the wing plates
UNDER = [(1.85, 0.115), (1.6, 0.095), (-1.2, 0.100), (-1.80, 0.200)]
FEATURES = [
    ("side_R", "gap", "side", [(0.560, 0.560, 0.03), (0.480, 0.140, 0.05), (-0.640, 0.140, 0.08), (-0.700, 0.660, 0.05)], False),
    ("number_roundel", "plate", "side", [(-0.115 + 0.150 * np.cos(a), 0.395 + 0.150 * np.sin(a)) for a in np.linspace(0, 2 * np.pi, 30)[:-1]], True),
    ("roundel_wave", "black_trim", "side", [(0.000, 0.345), (-0.100, 0.415, 0.03), (-0.125, 0.365, 0.02), (-0.225, 0.425, 0.03), (-0.235, 0.345)], True),
    ("intake_side", "black_trim", "side", [(-0.700, 0.500, 0.02), (-0.640, 0.330, 0.02), (-0.790, 0.330, 0.03), (-0.800, 0.520, 0.03)], True),
    ("bumper_front", "gap", "side", [(1.560, 0.110), (1.560, 0.350)], False),
    ("bumper_rear", "gap", "side", [(-1.500, 0.450), (-1.725, 0.450)], False),
    ("hood", "gap", "top", [(0.0, 1.500), (0.180, 1.480, 0.04), (0.300, 0.720, 0.05), (0.0, 0.700)], False),
    ("trunk", "gap", "top", [(0.120, -0.900), (0.560, -0.870, 0.05), (0.600, -1.650, 0.05), (0.120, -1.690)], False),
    ("headlight", "light_front", "nose", [(0.150 + 0.050 * np.cos(a), 0.335 + 0.042 * np.sin(a)) for a in np.linspace(0, 2 * np.pi, 20)[:-1]], True),
    ("nose_inlet", "black_trim", "nose", [(0.0, 0.180), (0.140, 0.185, 0.02), (0.120, 0.250, 0.03), (0.0, 0.258)], False),
    ("taillight", "light_rear", "tail", [(0.470, 0.640, 0.01), (0.560, 0.690, 0.03), (0.690, 0.650, 0.03), (0.800, 0.680, 0.01), (0.795, 0.640, 0.01), (0.690, 0.612, 0.03), (0.560, 0.650, 0.03), (0.475, 0.605, 0.01)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.700, 0.575, 0.01), (0.780, 0.585, 0.01), (0.780, 0.560, 0.01), (0.700, 0.550, 0.01)], True),
    ("rear_mesh", "black_trim", "tail", [(0.0, 0.480), (0.640, 0.480, 0.04), (0.600, 0.260, 0.04), (0.0, 0.250)], False),
    ("plate_rear", "plate", "tail", [(-0.165, 0.510), (0.165, 0.510), (0.165, 0.675), (-0.165, 0.675)], True),
]
RODS = [  # front wishbones and push rod, inner to outer end (x, y, z); steer clear of the tub side. The outer ends stand inside the rim, close
    # to the height of the hub: the wheel turns by 40 degrees and travels by 64 mm up and 56 mm down around them
    ((0.310, 1.330, 0.180), (0.620, 1.165, 0.245)), ((0.360, 0.990, 0.180), (0.620, 1.172, 0.235)),
    ((0.300, 1.300, 0.370), (0.625, 1.160, 0.340)), ((0.350, 1.010, 0.370), (0.620, 1.170, 0.340)),
    ((0.335, 1.150, 0.400), (0.625, 1.160, 0.220)),
]
# The upright: a curved shield around the steering axis, so the arms, which neither turn nor rise, end in it at every lock and lift. Outer and inner
# radius around that axis, then (height above the hub, half the angle it covers, degrees)
UPRIGHT = (0.115, 0.098, [(-0.143, 40), (-0.115, 47), (0.105, 47), (0.133, 40)])
FRONT_TRAVEL = (-0.056, 0.064, 40)  # m down, m up, degrees to each side
# The two stays of a front wing, points (inwards from the middle of the wheel, distance from the hub, degrees around it, 0 = forward): out of the
# rim, past the shoulder of the tire, up its side to the wing; ahead of and behind the arms at every lock and lift
STAYS = [
    [(0.058, 0.070, 6), (0.080, 0.158, 6), (0.1155, 0.200, 10), (0.1155, 0.290, 45), (0.100, 0.321, 55)],
    [(0.058, 0.070, 168), (0.080, 0.160, 168), (0.1155, 0.200, 166), (0.1155, 0.290, 135), (0.100, 0.321, 120)],
]
STALKS = [((0.470, 0.365, 0.600), (0.565, 0.335, 0.785))]  # thin tubes from the scuttle to the mirrors
PLATE_FRONT = [(x, 1.660, z) for x, z in ((0.255, 0.160), (0.585, 0.160), (0.585, 0.325), (0.255, 0.325))]  # right side only, on two stays above the blade
MIRROR = (0.620, 0.330, 0.800, (0.070, 0.030, 0.040))
EXHAUST = [(0.46, 0.355, 0.048)]
WHEEL = {"rim": 0.70, "spokes": 8, "width": (0.13, 0.12), "pair": 0.0, "reach": (0.22, 0.95), "nuts": 1, "rings": (0.95,)}
DRIVER = {"x": 0.240, "hip": (-0.080, 0.165), "eye": (-0.345, 0.790), "pedal": (0.830, 0.230), "steering_wheel": (0.225, 0.560), "helmet": True}
COLORS = [("Foam White", "#E9ECEA"), ("Tide Blue", "#1F5C8B"), ("Buoy Orange", "#D8602A")]
# x, y, z of the panels; there are no doors, "side_R" and "side_L" are the outer skins of the tub
PIVOTS = {"side_R": (0.550, 0.000, 0.350), "hood": (0, 0.710, 0.580), "trunk": (0, -1.670, 0.700), "bumper_front": (0, 1.600, 0.25), "bumper_rear": (0, -1.650, 0.35)}

# --- modelling data, read by exterior.py, details.py, isoshigi.py and the validator ----------------------------------------------
SPECIAL = "isoshigi"  # no doors, no screens, open cockpit, free front wheels: isoshigi.py assembles the car
# The panels are cut out of the closed tub; the unrolled plane has its cuts within 8 cm of the centre line, one in the bonnet and one under the fin. Rear rays start far in front of the tail, which draws in below.
BASE_SKIN = Skin(closed, cx=0.08, front=1.35, rear=-1.02, radius=0.60)
BASE_SKIN.TILT = 0.50
SURFACES = (SKIN, BASE_SKIN)  # fin, hoop, foil and the plates of the rear wing stand on the sheet of the tub, which goes on below them


def _rim(count=72):
    """Edge of the cockpit seen from above, right half, from the centre line in front to the one behind."""
    a = np.linspace(0, np.pi, count)
    lo, hi = np.zeros(count), np.full(count, 1.5)
    for _ in range(40):
        r = (lo + hi) / 2
        x, y = np.sin(a) * r, COCKPIT[0][1] + np.cos(a) * r
        free = box(np.abs(x) + np.maximum(COCKPIT[1][0] + 0.080 - HALF_WIDTH(y), 0), y, 0 * x + COCKPIT[0][2], *COCKPIT, 0.12) < 0
        lo, hi = np.where(free, r, lo), np.where(free, hi, r)
    return [(float(p), float(q)) for p, q in zip(np.sin(a) * lo, COCKPIT[0][1] + np.cos(a) * lo)]


RIM = _rim()
OUTLINES = {("side_R", "side"): [(0.550, 0.545), (0.480, 0.140, 0.05), (-0.640, 0.140, 0.08), (-0.694, 0.600)]}  # ends where the deck begins, SIDE_TOP goes on
SIDE_TOP = [(0.560, -0.690), (0.300, -0.560), (0.300, 0.330), (0.420, 0.500)]  # the thin skins reach over the shoulder to the rim, seen from above
UNDER_FIN = [(0.0, -0.960), (0.130, -0.960), (0.130, -1.420), (0.0, -1.420)]  # the deck is left out where the fin covers it, seen from above
LINES = {
    "bumper_front": [("side", [(1.560, 0.060), (1.560, 0.350)]), ("top", [(0.200, 1.560), (0.0, 1.560)])],
    "bumper_rear": [("side", [(-1.460, 0.450), (-1.700, 0.450)]), ("tail", [(0.700, 0.450), (0.0, 0.450)])],
}
OVERLAYS = ("number_roundel", "roundel_wave", "plate_rear")
ROWS = []
FOLDS = [
    ("side", [(1.45, 0.360), (1.10, 0.430), (0.62, 0.510)], "top", [(0.200, 1.45), (0.250, 1.10), (0.350, 0.62)]),  # shoulder of the bow
    ("tail", [(0.0, 0.690), (0.40, 0.690), (0.72, 0.700)], "top", [(0.0, -1.700), (0.40, -1.700), (0.66, -1.690)]),  # upper edge of the tail
]
LODS = {0: (0.045, 1.0, 0.0), 1: (0.090, 0.46, 0.032)}
SLOTS = {"intake_side": (0, 0.020), "nose_inlet": (0, 0.030), "rear_mesh": (0, 0.030)}
LINER_FOOT = 0.118  # m, the inner walls of the rear wheel wells stand on the floor cover
EDGE_ROOM = 0.012  # m, the fold of the rear openings hangs down where the haunch leans in
# For the validator: what one may look into from outside. Everywhere else the rules for closed bodies hold.
OPEN = {"hull": BASE_SKIN, "rim": [(x * 1.04, -0.130 + (y + 0.130) * 1.04) for x, y in RIM], "z": (0.10, 0.76), "parts": ("interior", "steering_wheel", "seats", "underbody", "trim"), "depth": 0.20}  # depth: the foot well reaches in under the deck, ahead of the drawn opening; rim: with its rubber edge
SMALL_OPENINGS = ("indicator_rear",)
HULLS = "isoshigi"  # hand-made collision hulls in isoshigi.py
PLATE_TEXT = ("REDLINE 330", "SG 20-18")
CABIN = {"belt": 0.600, "floor": 0.118, "half_width": 0.470, "back": -0.622, "front": 0.930, "wheel": {"radius": 0.140, "grip": 0.0145, "tilt": 18, "spokes": 2, "flat": 0.112, "flat_top": 0.116, "paddles": True}, "seat": {"width": 0.400, "cushion": 0.172, "back": 0.640, "recline": 27}}
GAME_COLORS = {"paint": COLORS[0][1], "interior_dark": "#54585D", "interior_accent": COLORS[2][1], "seat_fabric": "#24262A", "rim": "#A7ABAF", "caliper": COLORS[2][1]}
