"""Kaltenrode Markgraf V8: a railcar with a boot. Pure numbers, no Blender."""

import numpy as np

from .kit import Skin, Spline, bump, cabin, flare, hull, ridge, smin, step

ID, NAME = "kaltenrode_markgraf_v8", "Kaltenrode Markgraf V8"
WHEELBASE, TRACK_F, TRACK_R = 2.98, 1.64, 1.65
TIRE_FRONT, TIRE_REAR = (0.349, 0.265), (0.349, 0.285)
DRAWN_TIRE_REAR = 0.262  # see the sheet: 285 mm on this track stand outside the catalogue width
LENGTH, WIDTH, HEIGHT = 5.02, 1.91, 1.46
AXLE = WHEELBASE / 2
NOSE, TAIL = 2.39, -2.63
ARCH_FRONT = ARCH_REAR = (0.352, 0.402, 0.398, 2.6)
SILL_Z, CLEARANCE = 0.175, 0.13

# --- lower body: long, level, one rail ----------------------------------------------------------------------------------
HALF_WIDTH = Spline([(2.45, 0.880), (2.1, 0.912), (1.49, 0.932), (0.8, 0.930), (0.0, 0.928), (-0.8, 0.930), (-1.49, 0.932), (-2.1, 0.915), (-2.7, 0.880)])
RAIL_Z = 0.880  # constant from lamp to lamp
TOP = Spline([(2.45, 0.900), (2.25, 0.938), (1.9, 0.968), (1.49, 0.990), (1.1, 1.004), (0.5, 1.008), (-0.5, 1.012), (-1.5, 1.022), (-2.1, 1.030), (-2.7, 1.036)])
NOSE_P = Spline([(0.10, 2.26), (0.20, 2.330), (0.32, 2.372), (0.45, 2.387), (0.60, 2.390), (0.74, 2.386), (0.84, 2.366), (0.92, 2.31), (1.02, 2.18)])
TAIL_P = Spline([(0.12, 2.42), (0.25, 2.530), (0.40, 2.600), (0.55, 2.628), (0.68, 2.628), (0.82, 2.612), (0.95, 2.606), (1.06, 2.612)])

# --- greenhouse: level glass band, its end cut parallel to the rear window --------------------------------------------------------------
BELT_W = Spline([(1.3, 0.740), (0.8, 0.808), (0.2, 0.828), (-0.8, 0.828), (-1.4, 0.800), (-2.0, 0.720)])
ROOF = Spline([(0.7, 1.390), (0.3, 1.436), (-0.1, 1.457), (-0.4, 1.459), (-0.8, 1.435), (-1.2, 1.375), (-1.7, 1.270)])
SCREEN = (1.050, 1.000, 34.0)
REAR = (-2.130, 1.020, 33.0)


def side_x(y, z):
    w = HALF_WIDTH(y) - 0.30 * np.maximum(0.48 - z, 0) ** 2 - 0.10 * np.maximum(z - 0.55, 0) ** 2
    w = w + 0.018 * ridge(z - RAIL_Z, 0.030, 0.16, 0.005) * step(2.40, 2.10, y) * step(-2.66, -2.30, y)
    w = w - 0.012 * bump(z - 0.40, 0.085) * step(1.05, 0.80, y) * step(-1.05, -0.80, y)
    return w + np.maximum(flare(y, z, AXLE, ARCH_FRONT, 0.018, 0.12), flare(y, z, -AXLE, ARCH_REAR, 0.018, 0.12))


def top_z(x, y):
    x = np.abs(x)
    z = TOP(y) - 0.040 * (x / 0.85) ** 2 - 0.020 * (x / 0.85) ** 6
    hood = step(1.0, 1.35, y) * step(2.42, 2.05, y)
    return z + hood * 0.016 * step(0.42, 0.38, x)  # one flat raised field, edges parallel like a track bed


def nose_y(x, z):
    x = np.abs(x)
    return NOSE_P(z) - 0.075 * (x / 0.8) ** 2 - 0.060 * (x / 0.9) ** 8


def tail_y(x, z):
    x = np.abs(x)
    return -(TAIL_P(z) - 0.055 * (x / 0.8) ** 2 - 0.055 * (x / 0.9) ** 8)


def body(x, y, z):
    return hull(x - side_x(y, z), z - top_z(x, y), (y - nose_y(x, z)) * 0.97, (tail_y(x, z) - y) * 0.97, 0.13, 0.11, 0.070)


def greenhouse(x, y, z):
    return cabin(x, y, z, BELT_W, 0.97, 0.36, 0.35, ROOF, 0.030, SCREEN, REAR, 0.095, 0.10, 0.10, 0.17)


def skin(x, y, z):
    return smin(body(x, y, z), greenhouse(x, y, z), 0.018)


SKIN = Skin(skin, front=1.75, rear=-1.95)

UNDER = [(2.42, 0.17), (2.0, 0.145), (-2.0, 0.16), (-2.65, 0.27)]
FEATURES = [
    ("door_R", "gap", "side", [(0.985, 0.985, 0.02), (0.985, 0.215, 0.06), (-0.310, 0.215, 0.06), (-0.330, 1.000, 0.02)], False),
    ("door_rear_R", "gap", "side", [(-0.310, 0.215), (-0.980, 0.215, 0.05), (-1.075, 0.50, 0.15), (-1.260, 0.780, 0.1), (-1.260, 1.000, 0.02)], False),
    ("bumper_front", "gap", "side", [(2.31, 0.600), (1.93, 0.600, 0.05), (1.812, 0.530)], False),
    ("bumper_rear", "gap", "side", [(-1.812, 0.560), (-1.93, 0.620, 0.05), (-2.61, 0.620)], False),
    ("rail", "crease", "side", [(2.18, RAIL_Z), (-2.44, RAIL_Z)], False),
    ("sill", "black_trim", "side", [(1.10, 0.200, 0.01), (-1.10, 0.200, 0.01), (-1.10, 0.150, 0.01), (1.10, 0.150, 0.01)], True),
    ("glass_door_R", "glass", "side", [(0.850, 1.030, 0.02), (0.360, 1.345, 0.05), (-0.305, 1.382, 0.02), (-0.305, 1.030, 0.02)], True),
    ("glass_door_rear_R", "glass", "side", [(-0.375, 1.030, 0.02), (-0.375, 1.380, 0.02), (-1.030, 1.330, 0.02), (-1.030, 1.030, 0.02)], True),
    ("glass_quarter", "glass", "side", [(-1.085, 1.030, 0.02), (-1.085, 1.322, 0.02), (-1.300, 1.284, 0.02), (-1.300 - 0.254 / np.tan(np.radians(REAR[2])), 1.030, 0.02)], True),
    ("handle", "paint", "side", [(-0.100, 0.845, 0.008), (-0.295, 0.845, 0.008), (-0.295, 0.818, 0.008), (-0.100, 0.818, 0.008)], True),
    ("handle_rear", "paint", "side", [(-1.030, 0.845, 0.008), (-1.225, 0.845, 0.008), (-1.225, 0.818, 0.008), (-1.030, 0.818, 0.008)], True),
    ("vent_front", "black_trim", "side", [(1.080, 0.700, 0.01), (1.050, 0.700, 0.01), (1.050, 0.420, 0.01), (1.080, 0.420, 0.01)], True),
    ("hood", "gap", "top", [(0.0, 2.270), (0.560, 2.225, 0.05), (0.720, 2.02, 0.1), (0.760, 1.055)], False),
    ("trunk", "gap", "top", [(0.0, -2.185), (0.630, -2.160, 0.04), (0.690, -2.540)], False),
    ("glass_windshield", "glass", "nose", [(0.0, 1.045), (0.690, 1.050, 0.04), (0.575, 1.372, 0.05), *((x, 1.3942 - 0.0078 * (x / 0.30) ** 2) for x in (0.30, 0.22, 0.14, 0.06)), (0.0, 1.3942)], False),
    ("headlight", "black_trim", "nose", [(0.520, 0.760, 0.012), (0.850, 0.760, 0.02), (0.850, 0.860, 0.02), (0.520, 0.860, 0.012)], True),
    ("headlight_low", "light_front", "nose", [(0.545, 0.790, 0.006), (0.775, 0.790, 0.006), (0.775, 0.835, 0.006), (0.545, 0.835, 0.006)], True),
    ("daytime_L", "light_front", "nose", [(0.800, 0.860, 0.006), (0.838, 0.860, 0.006), (0.838, 0.620, 0.006), (0.578, 0.620, 0.006), (0.578, 0.652, 0.006), (0.800, 0.652, 0.006)], True),
    ("bumper_front", "gap", "nose", [(0.0, 0.600), (0.860, 0.600)], False),
    ("indicator_front", "light_indicator", "nose", [(0.805, 0.662, 0.004), (0.833, 0.662, 0.004), (0.833, 0.752, 0.004), (0.805, 0.752, 0.004)], True),
    ("intake", "black_trim", "nose", [(0.0, 0.215), (0.830, 0.235, 0.04), (0.830, 0.420, 0.02), (0.0, 0.420)], False),
    ("intake_bar", "chrome", "nose", [(0.0, 0.311), (0.790, 0.318, 0.004), (0.790, 0.330, 0.004), (0.0, 0.325)], False),
    ("badge", "chrome", "nose", [(-0.045, 0.680, 0.004), (0.045, 0.680, 0.004), (0.045, 0.745, 0.004), (-0.045, 0.745, 0.004)], True),
    ("plate_front", "plate", "nose", [(-0.165, 0.428), (0.165, 0.428), (0.165, 0.593), (-0.165, 0.593)], True),
    ("trunk", "gap", "tail", [(0.0, 0.640), (0.480, 0.640, 0.02), (0.480, 0.950, 0.02)], False),
    ("glass_rear", "glass", "tail", [(0.0, 1.070), (0.640, 1.070, 0.04), (0.560, 1.310, 0.05), *((x, 1.328 - 0.018 * (x / 0.56) ** 2) for x in (0.46, 0.36, 0.26, 0.16, 0.06)), (0.0, 1.328)], False),
    ("taillight", "light_rear", "tail", [(0.500, 0.905, 0.006), (0.850, 0.905, 0.012), (0.850, 0.640, 0.006), (0.812, 0.640, 0.006), (0.812, 0.866, 0.006), (0.500, 0.866, 0.006)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.500, 0.832, 0.004), (0.795, 0.832, 0.004), (0.795, 0.852, 0.004), (0.500, 0.852, 0.004)], True),
    ("diffuser", "black_trim", "tail", [(0.0, 0.280), (0.760, 0.290, 0.03), (0.790, 0.420, 0.02), (0.0, 0.420)], False),
    ("plate_rear", "plate", "tail", [(-0.165, 0.690), (0.165, 0.690), (0.165, 0.855), (-0.165, 0.855)], True),
]
MIRROR = (1.005, 0.760, 1.070, (0.095, 0.060, 0.065))
EXHAUST = [(s * x, 0.350, 0.040) for s in (-1, 1) for x in (0.60, 0.70)]
WHEEL = {"rim": 0.755, "spokes": 6, "width": (0.20, 0.13), "pair": 0.17, "reach": (0.22, 0.93), "nuts": 5, "rings": (0.94,)}
DRIVER = {"x": 0.385, "hip": (-0.080, 0.430), "eye": (-0.200, 1.145), "pedal": (0.790, 0.260), "steering_wheel": (0.320, 0.830)}
COLORS = [("Gauge Grey", "#59626A"), ("Signal Box Green", "#24433A"), ("Level Crossing White", "#DDE1E2")]
# x, y, z of the moving panels, right side
PIVOTS = {"door_R": (0.880, 0.955, 0.60), "door_rear_R": (0.880, -0.340, 0.60), "hood": (0, 1.055, 0.985), "trunk": (0, -2.170, 1.010), "bumper_front": (0, 2.100, 0.40), "bumper_rear": (0, -2.250, 0.42)}

# --- modelling data, read by exterior.py, details.py and cabin.py ------------------------------------------------------------
SEAL, FRIT = 0.010, 0.024  # m, rubber around the side windows, printed border of the screens
FRIT_INSIDE = 0.015  # m the border goes on below the sheet as seen from the cabin: covers the ends of the strip below the windscreen
# The door lines stop at the belt; these points close them around the windows. The fixed window stays in the body.
DOOR_TOPS = {
    "door_R": [(-0.340, 1.411, 0.01), (0.378, 1.373, 0.14), (0.880, 1.046, 0.03), (0.912, 0.985, 0.04)],
    "door_rear_R": [(-1.0575, 1.003, 0.012), (-1.0575, 1.358, 0.012), (-0.340, 1.411, 0.01)],
}
# The rear line of FEATURES touches the wheel opening twice and leaves a splinter of metal: here the door ends in the opening. The front one
# leaves 2 cm between its upper corner and the strip below the windscreen: here the corner is cut off.
DOOR_LINES = {
    "door_R": [(0.985, 0.895, 0.05), (0.985, 0.215, 0.06), (-0.310, 0.215, 0.06), (-0.330, 1.000, 0.02)],
    "door_rear_R": [(-0.310, 0.215), (-1.140, 0.215), (-1.200, 0.600), (-1.260, 0.745, 0.10), (-1.260, 1.000, 0.02)],
}
# Upper shut line of the bumpers from inside the wheel opening to the centre line; at the rear it ends in the edge of the boot lid.
LINES = {
    "bumper_front": [("side", [(1.812, 0.530), (1.930, 0.600, 0.05), (2.220, 0.600)]), ("nose", [(0.820, 0.600), (0.0, 0.600)])],
    "bumper_rear": [("side", [(-1.812, 0.560), (-1.930, 0.620, 0.05), (-2.460, 0.620)]), ("tail", [(0.800, 0.620), (0.500, 0.620, 0.01), (0.460, 0.660), (0.0, 0.660)])],
    # the two views of the sheet leave open how the lid gets from the deck to the tail: straight over the edge, then above the lamp
    "trunk": [("top", [(0.0, -2.185), (0.630, -2.160, 0.04), (0.684, -2.500)]), ("tail", [(0.680, 0.980), (0.672, 0.944, 0.02), (0.480, 0.944, 0.02), (0.480, 0.640, 0.02), (0.0, 0.640)])],
}
OVERLAYS = ("sill", "vent_front", "badge", "plate_front", "plate_rear")  # on the skin, nothing is cut out below
COWL = [(0.0, 1.082), (0.752, 1.082), (0.752, 1.040), (0.680, 0.840), (0.600, 0.880), (0.300, 0.932), (0.0, 0.954)]  # overlaps bonnet and screen, both win
BLINDS = [("side", (2.10, 2.26), (0.68, 0.87))]  # the far panel seen from behind through the headlamps
_y = np.linspace(1.22, -2.34, 40)
_h = np.linspace(2.18, 1.12, 24)
# lines that become mesh edges: view, points, offsets (up in the side view, outwards in the top view)
ROWS = [
    ("side", np.stack([_y, 0 * _y + RAIL_Z], 1), (-0.010, -0.002, 0.006, 0.016)),
    ("top", np.stack([0 * _h + 0.400, _h], 1), (-0.020, -0.007, 0.007, 0.020)),
    ("tail", np.array([(0.0, 0.940), (0.150, 0.940), (0.300, 0.940), (0.460, 0.940)]), (0.0,)),  # the lid is hollow here, without it one normal in the middle is off
]
_roof = [(0.85, 1.000, 1.092), (0.65, 1.143, 1.237), (0.45, 1.283, 1.373), (0.25, 1.347, 1.421), (0.05, 1.360, 1.436), (-0.35, 1.367, 1.444), (-0.75, 1.347, 1.421), (-0.95, 1.319, 1.397), (-1.35, 1.247, 1.325), (-1.55, 1.203, 1.281), (-1.75, 1.131, 1.221), (-1.93, 1.036, 1.120)]
# Where the skin turns quickly: view and line below, view and line above, the generator spaces mesh rows between them.
FOLDS = [
    ("side", [(0.90, 0.899), (-1.15, 0.901)], "side", [(0.90, 0.984), (-1.15, 0.990)]),  # rail to window
    # behind the doors its two halves fade at different speed: one fold each, else the rows drift across the highlight
    ("side", [(-1.17, 0.901), (-1.93, 0.911)], "side", [(-1.17, 0.955), (-1.35, 0.963), (-1.55, 0.968), (-1.75, 0.974), (-1.93, 0.979)]),
    ("side", [(-1.17, 0.957), (-1.35, 0.965), (-1.55, 0.970), (-1.75, 0.976), (-1.93, 0.981)], "side", [(-1.17, 0.990), (-1.55, 1.000), (-1.93, 1.016)]),
    ("side", [(2.12, 0.826), (1.85, 0.836), (1.45, 0.856), (1.24, 0.862)], "side", [(2.12, 0.912), (1.85, 0.920), (1.45, 0.938), (1.24, 0.944)]),  # wing
    ("side", [(-1.97, 0.910), (-2.40, 0.920)], "side", [(-1.97, 0.988), (-2.40, 0.992)]),
    ("side", [(y, a) for y, a, _ in _roof], "side", [(y, b) for y, _, b in _roof]),  # one line from pillar over roof to pillar
    ("nose", [(0.0, 0.826), (0.45, 0.826), (0.78, 0.814)], "top", [(0.0, 2.272), (0.45, 2.236), (0.78, 2.185)]),
    ("tail", [(0.0, 0.980), (0.45, 0.968), (0.74, 0.942)], "top", [(0.0, -2.550), (0.45, -2.532), (0.74, -2.492)]),
    ("top", [(0.0, -2.152), (0.60, -2.124), (0.70, -2.072)], "top", [(0.0, -2.082), (0.60, -2.052), (0.70, -1.985)]),
    # upright corners, from the front or rear face round to the side
    ("nose", [(0.805, 0.180), (0.805, 0.585)], "side", [(2.100, 0.180), (2.100, 0.585)], "up"),
    ("tail", [(0.810, 0.300), (0.810, 0.605)], "side", [(-2.380, 0.300), (-2.380, 0.605)], "up"),
]
ARCH_ROWS = (0.080, 0.115)  # more rings around the wheel openings, where the swelling of the sheet begins
LODS = {0: (0.062, 1.0, 0.0), 1: (0.125, 0.46, 0.032)}
LAMP_STYLES = {"daytime_L": "tail_lamp", "headlight_low": "recessed"}
COVERED = {"headlight": ("daytime_L",)}  # clear pane over the dark slot, left out where the L runs through it
LAMP_DEPTH = 0.050
SLOTS = {"intake": (3, 0.022), "diffuser": (1, 0.026)}
PLATE_TEXT = ("REDLINE 330", "MG 44-21")
CABIN = {
    "belt": 0.965, "floor": 0.200, "half_width": 0.790, "rail": 0.880,
    "dash": "beam", "seats": "rail", "cards": "rail",
    "shelf": (0.900, 0.500, 0.945), "screens": (0.195, 0.660, 0.118),  # middle, width and height of the frame
    "pedal_shift": (0.040, 0.060), "wheel": {"radius": 0.185, "grip": 0.0145, "tilt": 22, "spokes": 4, "hub": "square"},
    "seat": {"width": 0.53, "cushion": 0.345, "back": 0.58, "recline": 21},
    "rear_seats": (0.370, -0.860, 25, 0.020),
    "bench": (-0.500, -1.000, 0.400, -1.290, 0.950),  # only its last two numbers count here: shelf behind the seats
    "tunnel": (0.110, 0.395),
}
GAME_COLORS = {"paint": COLORS[0][1], "interior_accent": "#E09A2E", "seat_fabric": "#2B2F34", "rim": "#9BA1A6", "caliper": "#33373B"}  # first colour is the default
