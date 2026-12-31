"""Ridgemark Saltpan 7.0: farm truck front half, dry-lake roof. Pure numbers, no Blender."""

import numpy as np

from .kit import Skin, Spline, bump, cabin, flare, hull, ridge, smin, step

ID, NAME = "ridgemark_saltpan_70", "Ridgemark Saltpan 7.0"
WHEELBASE, TRACK_F, TRACK_R = 2.76, 1.60, 1.62
TIRE_FRONT, TIRE_REAR = (0.345, 0.255), (0.345, 0.305)
DRAWN_TIRE_REAR = 0.292  # see the sheet: 305 mm on this track stand outside the catalogue width
LENGTH, WIDTH, HEIGHT = 4.82, 1.92, 1.40
AXLE = WHEELBASE / 2
NOSE, TAIL = 2.31, -2.51
ARCH_FRONT = ARCH_REAR = (0.345, 0.420, 0.415, 3.4)  # flat top, square shoulders like a truck
SILL_Z, CLEARANCE = 0.190, 0.14

# --- lower body: slab sides under one straight load rail, no hip -----------------------------------------------------------
HALF_WIDTH = Spline([(2.35, 0.905), (2.0, 0.926), (1.38, 0.940), (0.6, 0.940), (-0.4, 0.940), (-1.38, 0.940), (-2.0, 0.930), (-2.55, 0.912)])
RAIL = Spline([(2.35, 0.905), (0.0, 0.930), (-2.55, 0.955)])
TOP = Spline([(2.38, 0.955), (2.15, 0.978), (1.7, 0.998), (1.2, 1.010), (0.7, 1.018), (0.0, 1.015), (-1.0, 1.012), (-1.9, 1.018), (-2.1, 1.030), (-2.3, 1.085), (-2.44, 1.142), (-2.6, 1.150)])  # tailgate stands above the rail
NOSE_P = Spline([(0.12, 2.120), (0.25, 2.185), (0.40, 2.232), (0.55, 2.268), (0.70, 2.295), (0.82, 2.310), (0.90, 2.306), (0.97, 2.265), (1.08, 2.14)])
TAIL_P = Spline([(0.15, 2.300), (0.28, 2.395), (0.42, 2.462), (0.56, 2.498), (0.70, 2.510), (0.90, 2.512), (1.05, 2.512), (1.20, 2.510)])

# --- greenhouse: shallow, set far back, flat to y -0.9, from there one straight plane down to the tailgate ---------------------
BELT_W = Spline([(1.0, 0.760), (0.5, 0.820), (0.0, 0.832), (-0.6, 0.825), (-1.2, 0.785), (-1.8, 0.715), (-2.4, 0.635)])
ROOF = Spline([(0.5, 1.335), (0.2, 1.380), (-0.1, 1.397), (-0.4, 1.400), (-0.9, 1.400), (-1.6, 1.400), (-2.6, 1.400)])
SCREEN = (0.690, 1.012, 38.0)
REAR = (-0.900, 1.400, 9.2)  # the plane starts at the end of the flat roof and meets the lip at z 1.14
LAMP_BOX = (0.780, 0.750, 0.050, 0.110, 0.020)  # centre x, z, half width, half height, how far it stands proud


def side_x(y, z):
    w = HALF_WIDTH(y) - 0.34 * np.maximum(0.44 - z, 0) ** 2 - 0.02 * np.maximum(z - 0.50, 0)
    w = w + 0.016 * ridge(z - RAIL(y), 0.022, 0.035, 0.005)
    # pressed field between the axles like the side of a load bed
    field = step(0.885, 0.850, y) * step(-0.885, -0.850, y) * step(0.800, 0.765, z) * step(0.330, 0.365, z)
    w = w - 0.012 * field
    return w + np.maximum(flare(y, z, AXLE, ARCH_FRONT, 0.020, 0.075), flare(y, z, -AXLE, ARCH_REAR, 0.020, 0.075))


def top_z(x, y):
    x = np.abs(x)
    z = TOP(y) - 0.030 * (x / 0.85) ** 2 - 0.012 * (x / 0.85) ** 6
    hood = step(0.72, 0.95, y) * step(2.36, 2.15, y)
    return z + hood * 0.030 * bump(np.maximum(np.abs(x - 0.36) - 0.045, 0), 0.040)  # twin ridges


def nose_y(x, z):
    x = np.abs(x)
    return NOSE_P(z) - 0.045 * (x / 0.8) ** 2 - 0.028 * (x / 0.9) ** 10


def lamp_box(x, z):
    """The bolted boxes of the lamps, on top of the nose."""
    cx, cz, w, h, proud = LAMP_BOX
    return proud * step(w + 0.003, w - 0.003, np.abs(np.abs(x) - cx)) * step(h + 0.003, h - 0.003, np.abs(z - cz))


def tail_y(x, z):
    x = np.abs(x)
    frame = step(0.648, 0.618, x) * step(1.058, 1.028, z) * step(0.622, 0.652, z)  # the pressed field of the tailgate
    return -(TAIL_P(z) - 0.035 * (x / 0.8) ** 2 - 0.028 * (x / 0.9) ** 10 - 0.010 * frame)


def body(x, y, z, front=nose_y):
    return hull(x - side_x(y, z), z - top_z(x, y), (y - front(x, z)) * 0.97, (tail_y(x, z) - y) * 0.98, 0.085, 0.045, 0.045)


def greenhouse(x, y, z):
    f = cabin(x, y, z, BELT_W, 0.98, 0.42, 0.50, ROOF, 0.030, SCREEN, REAR, 0.085, 0.07, 0.03, 0.02)
    return np.maximum(f, -2.47 - y)


def base(x, y, z):
    return smin(body(x, y, z), greenhouse(x, y, z), 0.018)


def skin(x, y, z):
    return smin(body(x, y, z, lambda a, b: nose_y(a, b) + lamp_box(a, b)), greenhouse(x, y, z), 0.018)


SKIN = Skin(skin, front=1.75, rear=-2.00)
# The panels are cut out of the skin without the lamp boxes: rays meet the steps of the boxes only once and would tear the sheet. saltpan.py builds them.
BASE_SKIN = Skin(base, front=1.75, rear=-2.00)


def arc(x0, a, b, count=5):
    """Points from the corner at x0 to the centre line, level there: height a in the middle, b at the corner."""
    return [(x, a + (b - a) * (x / x0) ** 2) for x in np.linspace(x0 * 0.82, x0 * 0.12, count)] + [(0.0, a)]


UNDER = [(2.33, 0.205), (1.85, 0.180), (-1.85, 0.195), (-2.52, 0.275)]
FEATURES = [
    ("door_R", "gap", "side", [(0.700, 0.985, 0.02), (0.700, 0.250, 0.05), (-0.690, 0.250, 0.05), (-0.690, 0.985, 0.02)], False),
    ("bumper_front", "gap", "side", [(2.250, 0.600), (1.812, 0.600)], False),
    ("bumper_rear", "gap", "side", [(-1.812, 0.560), (-2.460, 0.560)], False),
    ("rail", "crease", "side", [(2.20, float(RAIL(2.20))), (0.0, float(RAIL(0.0))), (-2.42, float(RAIL(-2.42)))], False),
    ("field", "crease", "side", [(0.868, 0.782, 0.03), (-0.868, 0.782, 0.03), (-0.868, 0.348, 0.03), (0.868, 0.348, 0.03)], True),
    ("glass_door_R", "glass", "side", [(0.500, 1.045, 0.015), (0.175, 1.290, 0.04), (-0.640, 1.302, 0.02), (-0.640, 1.045, 0.015)], True),
    ("handle", "black_trim", "side", [(-0.430, 0.880, 0.01), (-0.640, 0.880, 0.01), (-0.640, 0.840, 0.01), (-0.430, 0.840, 0.01)], True),
    ("stake_pocket_1", "black_trim", "side", [(-0.960, 0.905, 0.01), (-1.080, 0.906, 0.01), (-1.080, 0.878, 0.01), (-0.960, 0.877, 0.01)], True),
    ("stake_pocket_2", "black_trim", "side", [(-1.860, 0.917, 0.01), (-1.980, 0.918, 0.01), (-1.980, 0.890, 0.01), (-1.860, 0.889, 0.01)], True),
    ("filler", "flap", "side", [(-1.690, 0.860, 0.02), (-1.690, 0.784, 0.02), (-1.805, 0.784, 0.02), (-1.805, 0.860, 0.02)], True),
    ("hood", "gap", "top", [*arc(0.760, 2.230, 2.195)[::-1], (0.760, 2.195, 0.03), (0.795, 0.735)], False),
    ("ridge_out", "crease", "top", [(0.440, 2.16), (0.440, 0.90)], False),
    ("ridge_in", "crease", "top", [(0.280, 2.16), (0.280, 0.90)], False),
    ("trunk", "gap", "top", [*arc(0.600, -1.880, -1.860)[::-1], (0.600, -1.860, 0.04), (0.640, -2.440)], False),
    ("glass_rear", "glass", "top", [*arc(0.540, -1.840, -1.820)[::-1], (0.540, -1.820, 0.04), (0.500, -0.930, 0.05), *arc(0.500, -0.900, -0.930)], False),
    ("glass_windshield", "glass", "nose", [(0.0, 1.060), (0.700, 1.060, 0.03), (0.586, 1.302, 0.07), *arc(0.586, 1.338, 1.306)], False),
    ("grille", "black_trim", "nose", [(0.0, 0.660), (0.620, 0.660, 0.015), (0.620, 0.840, 0.015), (0.0, 0.840)], False),
    ("lamp_box", "metal_dark", "nose", [(0.732, 0.642, 0.006), (0.828, 0.642, 0.006), (0.828, 0.858, 0.006), (0.732, 0.858, 0.006)], True),
    *((f"lamp_bolt_{i}", "chrome", "nose", [(0.780 + dx + 0.006 * np.cos(a), 0.750 + dz + 0.006 * np.sin(a)) for a in np.linspace(0, 2 * np.pi, 7)[:-1]], True) for i, (dx, dz) in enumerate(((-0.036, 0.096), (0.036, 0.096), (-0.036, -0.096), (0.036, -0.096)))),
    ("headlight", "light_front", "nose", [(0.744, 0.712, 0.008), (0.816, 0.712, 0.008), (0.816, 0.834, 0.008), (0.744, 0.834, 0.008)], True),
    ("indicator_front", "light_indicator", "nose", [(0.744, 0.667, 0.006), (0.816, 0.667, 0.006), (0.816, 0.702, 0.006), (0.744, 0.702, 0.006)], True),
    ("crossbar", "chrome", "nose", [(0.0, 0.742), (0.600, 0.742, 0.004), (0.600, 0.758, 0.004), (0.0, 0.758)], False),
    ("bumper_front", "gap", "nose", [(0.0, 0.600), (0.860, 0.600)], False),
    ("intake", "black_trim", "nose", [(0.0, 0.270), (0.560, 0.270, 0.02), (0.560, 0.400, 0.02), (0.0, 0.400)], False),
    ("tow_eye", "black_trim", "nose", [(0.660, 0.300, 0.015), (0.760, 0.300, 0.015), (0.760, 0.400, 0.015), (0.660, 0.400, 0.015)], True),
    ("plate_front", "plate", "nose", [(-0.165, 0.420), (0.165, 0.420), (0.165, 0.585), (-0.165, 0.585)], True),
    ("trunk", "gap", "tail", [(0.0, 0.585), (0.690, 0.585, 0.03), (0.690, 1.085)], False),
    ("tail_field", "crease", "tail", [(0.0, 0.640), (0.630, 0.640, 0.03), (0.630, 1.040, 0.03), (0.0, 1.040)], False),
    ("taillight", "light_rear", "tail", [(0.735, 0.690, 0.015), (0.835, 0.690, 0.015), (0.835, 0.965, 0.015), (0.735, 0.965, 0.015)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.755, 0.790, 0.008), (0.815, 0.790, 0.008), (0.815, 0.850, 0.008), (0.755, 0.850, 0.008)], True),
    ("reverse_light", "plate", "tail", [(0.755, 0.710, 0.008), (0.815, 0.710, 0.008), (0.815, 0.765, 0.008), (0.755, 0.765, 0.008)], True),
    ("skirt_rear", "black_trim", "tail", [(0.0, 0.285), (0.820, 0.285, 0.03), (0.820, 0.398, 0.02), (0.0, 0.398)], False),
    ("plate_rear", "plate", "tail", [(-0.165, 0.408), (0.165, 0.408), (0.165, 0.573), (-0.165, 0.573)], True),
]
MIRROR = (1.005, 0.520, 1.045, (0.090, 0.055, 0.075))
EXHAUST = [(-0.62, 0.342, 0.046), (0.62, 0.342, 0.046)]
# Pipes between the engine and the tails, LOD0 only: below the floor, up through the cover behind the axle, silencer, one pipe to each tail.
PIPES_BELOW = (
    [
        ([(0.12, 0.80, 0.168), (0.12, -1.72, 0.182), (0.12, -1.86, 0.225), (0.12, -2.00, 0.330)], 0.036),
        ([(-0.20, -2.08, 0.340), (-0.50, -2.12, 0.345), (-0.62, -2.19, 0.352), (-0.62, -2.275, 0.375)], 0.036),
        ([(0.20, -2.08, 0.340), (0.50, -2.12, 0.345), (0.62, -2.19, 0.352), (0.62, -2.275, 0.375)], 0.036),
    ],
    ((0.50, 0.26, 0.13), (0.0, -2.08, 0.345)),
)
WHEEL = {"rim": 0.665, "spokes": 5, "width": (0.40, 0.33), "pair": 0.0, "reach": (0.25, 0.86), "nuts": 6, "rings": (0.90, 0.95)}
DRIVER = {"x": 0.390, "hip": (-0.340, 0.390), "eye": (-0.460, 1.095), "pedal": (0.600, 0.250), "steering_wheel": (0.070, 0.730)}
COLORS = [("Dry Lake Ochre", "#B9772E"), ("Barn Blue", "#2E4A66"), ("Primer Black", "#25272A")]
# x, y, z of the moving panels, right side
PIVOTS = {"door_R": (0.885, 0.670, 0.60), "hood": (0, 0.735, 0.995), "trunk": (0, -1.870, 1.243), "bumper_front": (0, 2.050, 0.42), "bumper_rear": (0, -2.200, 0.40)}

# --- modelling data, read by exterior.py, details.py, cabin.py and saltpan.py ---------------------------------------------------
SEAL, FRIT = 0.010, 0.024  # m, rubber around the side windows, printed border of the screens
FRIT_UNDER = 0.012  # m the border goes on below the sheet at LOD1 and LOD2
EXTRA = "saltpan"  # lamp boxes, bar in the gap, tow hooks
# The door line stops at the belt; these points close it around the window.
DOOR_TOPS = {"door_R": [(-0.690, 1.334, 0.02), (0.180, 1.322, 0.06), (0.525, 1.056, 0.03), (0.590, 0.985, 0.04)]}
DOOR_LINES = {"door_R": [(0.700, 0.900, 0.05), (0.700, 0.250, 0.05), (-0.690, 0.250, 0.05), (-0.690, 0.985, 0.02)]}  # corner cut off beside the strip below the windscreen
# Upper shut line of the bumpers from inside the wheel opening to the centre line; at the rear it ends in the edge of the tailgate.
LINES = {
    "bumper_front": [("side", [(1.765, 0.600), (2.150, 0.600)]), ("nose", [(0.820, 0.600), (0.0, 0.600)])],
    "bumper_rear": [("side", [(-1.765, 0.560), (-2.360, 0.560)]), ("tail", [(0.800, 0.560), (0.715, 0.560, 0.01), (0.655, 0.612), (0.0, 0.612)])],
    "trunk": [("top", [*arc(0.600, -1.880, -1.860)[::-1], (0.600, -1.860, 0.04), (0.648, -2.300, 0.05), (0.690, -2.395)]), ("tail", [(0.690, 1.078), (0.690, 0.585, 0.03), (0.0, 0.585)])],
}
OVERLAYS = ("handle", "plate_front", "plate_rear")  # on the skin, nothing is cut out below
COWL = [(0.0, 0.764), (0.787, 0.764), (0.787, 0.720), (0.690, 0.594), (0.600, 0.600), (0.0, 0.606)]  # overlaps bonnet and screen, both win
BLINDS = [("side", (1.83, 2.14), (0.25, 0.84)), ("side", (-2.38, -2.24), (0.30, 0.40))]  # the far panel seen from behind through grille, lamps and tow eyes
_h = np.linspace(2.20, 0.80, 30)
# lines that become mesh edges: view, points, offsets (up in the side view, outwards in the top view)
ROWS = [
    ("top", np.stack([0 * _h + 0.360, _h], 1), (-0.105, -0.080, -0.058, 0.058, 0.080, 0.105)),
    ("tail", np.array([(x, 0.840) for x in np.linspace(0, 0.60, 5)]), (0.0,)),  # without it one normal in the middle of the tailgate is off
]
# y, lower and upper edge of a fold: load rail with shoulder, valley at the foot of the house, edge of the roof
_rail = [(2.10, 0.853, 0.935), (1.70, 0.831, 0.952), (1.38, 0.835, 0.959), (0.90, 0.841, 0.969), (0.50, 0.844, 0.971), (0.0, 0.850, 0.968), (-0.80, 0.856, 0.964), (-1.40, 0.864, 0.965), (-1.60, 0.866, 0.968)]
# towards the tail the shoulder climbs away from the rail: two folds
_stern = [(-1.62, 0.866, 0.942, 0.968), (-1.95, 0.869, 0.946, 0.974), (-2.08, 0.870, 0.947, 0.987), (-2.20, 0.874, 0.948, 1.012), (-2.28, 0.880, 0.949, 1.050), (-2.32, 0.885, 0.950, 1.070)]
_foot = [(0.50, 0.976, 1.001), (0.20, 0.972, 0.997), (-0.40, 0.969, 0.994), (-0.80, 0.970, 0.995), (-1.10, 0.973, 0.998), (-1.40, 0.978, 1.003), (-1.70, 0.985, 1.009), (-1.95, 0.992, 1.016)]
_roof = [(0.49, 1.078, 1.158), (0.40, 1.150, 1.234), (0.30, 1.232, 1.310), (0.20, 1.263, 1.352), (0.0, 1.279, 1.369), (-0.40, 1.287, 1.376), (-0.80, 1.288, 1.377), (-0.93, 1.290, 1.377)]
_low, _high = (lambda q: [(y, a) for y, a, _ in q]), (lambda q: [(y, b) for y, _, b in q])
# Where the skin turns quickly: view and line below, view and line above, the generator spaces mesh rows between them.
FOLDS = [
    *(("side", _low(q), "side", _high(q)) for q in (_rail, _foot, _roof)),
    ("side", [(y, a) for y, a, _, _ in _stern], "side", [(y, b - 0.001) for y, _, b, _ in _stern]),
    ("side", [(y, b + 0.001) for y, _, b, _ in _stern], "side", [(y, c) for y, _, _, c in _stern]),
    ("side", [(-0.95, 1.291), (-1.10, 1.291), (-1.40, 1.280), (-1.70, 1.234), (-1.95, 1.196)], "top", [(0.484, -0.95), (0.490, -1.10), (0.518, -1.40), (0.520, -1.95)]),
    # the same two on the boot lid
    ("top", [(0.706, -1.98), (0.678, -2.20), (0.660, -2.30), (0.636, -2.40), (0.622, -2.43)], "top", [(0.671, -1.98), (0.645, -2.20), (0.627, -2.30), (0.605, -2.40), (0.594, -2.43)]),
    ("top", [(0.582, -1.98), (0.576, -2.30), (0.570, -2.43)], "top", [(0.521, -1.98), (0.519, -2.30), (0.517, -2.43)]),
    # edges of the pressed field in the side
    ("side", [(0.850, 0.763), (-0.850, 0.763)], "side", [(0.850, 0.802), (-0.850, 0.802)]),
    ("side", [(0.850, 0.328), (-0.850, 0.328)], "side", [(0.850, 0.367), (-0.850, 0.367)]),
    ("side", [(0.848, 0.368), (0.848, 0.762)], "side", [(0.887, 0.368), (0.887, 0.762)], "up"),
    ("side", [(-0.848, 0.368), (-0.848, 0.762)], "side", [(-0.887, 0.368), (-0.887, 0.762)], "up"),
    # and in the tailgate
    ("tail", [(0.0, 0.619), (0.615, 0.619)], "tail", [(0.0, 0.655), (0.615, 0.655)]),
    ("tail", [(0.0, 1.025), (0.615, 1.025)], "tail", [(0.0, 1.061), (0.615, 1.061)]),
    ("tail", [(0.615, 0.656), (0.615, 1.024)], "tail", [(0.651, 0.656), (0.651, 1.024)], "up"),
    # front edge of the bonnet, lip of the tail
    ("nose", [(0.0, 0.824), (0.40, 0.824), (0.80, 0.826)], "top", [(0.0, 2.218), (0.20, 2.200), (0.32, 2.158), (0.42, 2.158), (0.55, 2.205), (0.80, 2.190)]),
    ("tail", [(0.0, 1.107), (0.30, 1.101), (0.60, 1.088), (0.80, 1.070)], "top", [(0.0, -2.423), (0.30, -2.428), (0.60, -2.398), (0.80, -2.386)]),
    # upright corners, from the front or rear face round to the side
    ("nose", [(0.820, 0.230), (0.820, 0.800)], "side", [(2.012, 0.230), (2.058, 0.400), (2.124, 0.700), (2.130, 0.800)], "up"),
    ("tail", [(0.842, 0.300), (0.826, 0.700), (0.826, 1.000)], "side", [(-2.270, 0.300), (-2.328, 0.400), (-2.388, 0.700), (-2.390, 1.000)], "up"),
]
TRAY, STRUTS = 0.486, (0.105, 0.125)  # half width of the covers beside the front wheels, suspension struts: clear of the wheels at full lock
LINED = -2.60  # the lining of the roof goes on to the tail
BLACK_DEPTH = 0.066  # m, the gap in the front is 6 cm deep on purpose
ARCH_ROWS = (0.028, 0.062)
LODS = {0: (0.066, 1.0, 0.0), 1: (0.118, 0.46, 0.032)}
SLOTS = {"grille": (0, 0.060), "intake": (3, 0.030), "tow_eye": (0, 0.050), "skirt_rear": (1, 0.040), "stake_pocket_1": (0, 0.022), "stake_pocket_2": (0, 0.022)}
LAMP_STYLES = {"headlight": "small_lamp"}  # saltpan.py builds the lamps into their boxes
LAMP_MARGIN = 0.007  # amber and white keep their red frame
PLATE_TEXT = ("REDLINE 330", "SP 70-16")
CABIN = {
    "belt": 0.930, "floor": 0.205, "half_width": 0.790,
    "dash": "yard", "seats": "rib", "cards": "yard",
    "shelf": (0.720, 0.250, 0.955), "dials": 0.128, "dial_lift": 0.030, "pedal_shift": (0.050, 0.050),  # edge of the square dials
    "wheel": {"radius": 0.190, "grip": 0.0185, "tilt": 20, "spokes": 3, "hub": "round"},
    "seat": {"width": 0.56, "cushion": 0.330, "back": 0.60, "recline": 20},
    "bench": (-0.830, -1.130, 0.400, -1.290, 0.930),  # front edge, foot of the back, seat height, top of the back
    "tunnel": (0.125, 0.420), "lever": 0.130,
}
GAME_COLORS = {"paint": COLORS[0][1], "interior_accent": "#C08A3E", "seat_fabric": "#4B4339", "rim": "#B9BCBD", "caliper": "#2C2E30"}  # first colour is the default
