"""Kobune Tomari 1.2: a small harbour boat with a wheelhouse. Pure numbers, no Blender."""

import numpy as np

from .kit import Skin, Spline, bump, cabin, flare, hull, ridge, smax, smin, step

ID, NAME = "kobune_tomari", "Kobune Tomari 1.2"
WHEELBASE, TRACK_F, TRACK_R = 2.42, 1.45, 1.44
TIRE_FRONT = TIRE_REAR = (0.287, 0.175)  # radius, width
LENGTH, WIDTH, HEIGHT = 3.68, 1.66, 1.50
AXLE = WHEELBASE / 2
NOSE, TAIL = 1.93, -1.75
ARCH_FRONT = ARCH_REAR = (0.292, 0.342, 0.344, 2.45)  # centre height, half width, height, squareness
SILL_Z, CLEARANCE = 0.185, 0.15

# --- lower body: the sheer line of a boat, high at the bow, low amidships, stepped up at the stern --------------------
HALF_WIDTH = Spline([(1.95, 0.775), (1.6, 0.800), (1.21, 0.812), (0.6, 0.806), (0.0, 0.803), (-0.6, 0.806), (-1.21, 0.812), (-1.8, 0.790)])
SHEER = Spline([(1.9, 0.850), (1.4, 0.880), (0.9, 0.873), (0.3, 0.855), (-0.3, 0.858), (-0.8, 0.885), (-1.3, 0.925), (-1.8, 0.955)])
TOP = Spline([(1.95, 0.840), (1.75, 0.892), (1.5, 0.930), (1.2, 0.962), (0.9, 0.975), (0.3, 0.945), (-0.3, 0.945), (-1.0, 0.985), (-1.8, 1.020)])
NOSE_P = Spline([(0.10, 1.76), (0.25, 1.832), (0.40, 1.878), (0.55, 1.910), (0.68, 1.928), (0.76, 1.930), (0.84, 1.905), (0.95, 1.80)])
TAIL_P = Spline([(0.10, 1.60), (0.25, 1.690), (0.40, 1.738), (0.52, 1.750), (0.64, 1.746), (0.80, 1.728), (1.00, 1.695), (1.20, 1.65)])
WAVE = Spline([(1.0, 0.430), (0.6, 0.470), (0.2, 0.452), (-0.2, 0.398), (-0.6, 0.385), (-0.95, 0.425)])

# --- wheelhouse -------------------------------------------------------------------------------------------------------
BELT_W = Spline([(1.3, 0.690), (0.9, 0.735), (0.4, 0.757), (-0.3, 0.760), (-1.0, 0.745), (-1.7, 0.700)])
ROOF = Spline([(0.9, 1.478), (0.6, 1.496), (0.35, 1.500), (0.0, 1.497), (-0.6, 1.478), (-1.2, 1.447), (-1.7, 1.410)])
SCREEN = (1.085, 0.965, 50.0)  # foot y, foot z, degrees from the horizontal
REAR = (-1.700, 1.000, 82.0)


def side_x(y, z):
    w = HALF_WIDTH(y) - 0.34 * np.maximum(0.50 - z, 0) ** 2 - 0.22 * np.maximum(z - 0.55, 0) ** 2
    w = w + 0.016 * ridge(z - SHEER(y), 0.03, 0.09, 0.008)
    w = w + 0.015 * ridge(z - WAVE(y), 0.030, 0.10, 0.006) * step(0.98, 0.72, y) * step(-0.90, -0.62, y)
    return w + np.maximum(flare(y, z, AXLE, ARCH_FRONT, 0.018), flare(y, z, -AXLE, ARCH_REAR, 0.018))


def top_z(x, y):
    return TOP(y) - 0.045 * (np.abs(x) / 0.75) ** 2 - 0.020 * (np.abs(x) / 0.75) ** 5


def nose_y(x, z):
    # lamp corners stay far forward: the face is almost flat across, only the last 12 cm turn away
    x = np.abs(x)
    return NOSE_P(z) - 0.050 * (x / 0.7) ** 2 - 0.045 * (x / 0.78) ** 8


def tail_y(x, z):
    x = np.abs(x)
    return -(TAIL_P(z) - 0.035 * (x / 0.7) ** 2 - 0.040 * (x / 0.78) ** 8)


def brow(x, y, z):
    """Roof edge that stands 7 cm in front of the glass like the brow of a wheelhouse."""
    x = np.abs(x)
    f = smax(x - 0.560, y + 0.20 * x**2 - 0.760, 0.06)
    f = smax(f, 0.45 - y, 0.02)
    return smax(f, np.abs(z - (ROOF(y) - 0.030 - 0.030 * (x / 0.55) ** 2)) - 0.017, 0.02)


def body(x, y, z):
    return hull((x - side_x(y, z)) * 0.98, z - top_z(x, y), (y - nose_y(x, z)) * 0.96, (tail_y(x, z) - y) * 0.98, 0.15, 0.12, 0.085)


def greenhouse(x, y, z):
    f = cabin(x, y, z, BELT_W, 0.93, 0.20, 0.10, ROOF, 0.030, SCREEN, REAR, 0.11, 0.07, 0.08)
    # below the belt the rear face runs almost inside the body: it withdraws, else its lower end is a ledge in the tail door
    return f + 2.5 * np.maximum(0.97 - z, 0) ** 2 * step(-1.40, -1.60, y)


def base(x, y, z):
    """Without the brow. The panels are cut out of this one, visor.py adds the brow."""
    return smin(body(x, y, z), greenhouse(x, y, z), 0.020)


def skin(x, y, z):
    return smin(body(x, y, z), smin(greenhouse(x, y, z), brow(x, y, z), 0.02), 0.020)


SKIN = Skin(skin, front=1.30, rear=-1.20)
BASE_SKIN = Skin(base, front=1.30, rear=-1.20)

# --- outlines on the skin: name, kind, face, points (y, z) for side, (x, z) for nose and tail, (x, y) for top ----------
# A third number is a corner radius. Kinds are the materials of ARCHITECTURE.md section 6, "gap" is a shut line.
UNDER = [(1.95, 0.17), (1.60, 0.16), (-1.45, 0.17), (-1.75, 0.24)]
FEATURES = [
    ("door_R", "gap", "side", [(0.93, 0.90, 0.02), (0.93, 0.36, 0.12), (0.84, 0.235, 0.05), (-0.42, 0.235, 0.10), (-0.46, 0.92, 0.02)], False),
    ("bumper_front", "gap", "side", [(1.86, 0.635), (1.56, 0.600), (1.485, 0.488)], False),
    ("bumper_front_low", "black_trim", "side", [(1.860, 0.400, 0.01), (1.545, 0.400, 0.02), (1.556, 0.250, 0.02), (1.820, 0.250, 0.01)], True),
    ("bumper_rear", "gap", "side", [(-1.485, 0.488), (-1.56, 0.560), (-1.75, 0.560)], False),
    ("bumper_rear_low", "black_trim", "side", [(-1.545, 0.410, 0.02), (-1.725, 0.410, 0.01), (-1.690, 0.260, 0.01), (-1.556, 0.260, 0.02)], True),
    ("waterline", "black_trim", "side", [(y, float(WAVE(y)) - 0.012) for y in np.linspace(0.835, -0.835, 24)] + [(-0.835, 0.165), (0.835, 0.165)], True),
    ("wave", "crease", "side", [(y, float(WAVE(y))) for y in np.linspace(0.90, -0.84, 24)], False),
    ("glass_door_R", "glass", "side", [(0.925, 0.985, 0.02), (0.605, 1.385, 0.05), (-0.40, 1.395, 0.02), (-0.40, 0.945, 0.02), (0.40, 0.940, 0.3)], True),
    ("glass_quarter", "glass", "side", [(-0.475, 1.393, 0.02), (-1.02, 1.370, 0.06), (-1.09, 1.010, 0.04)] + [(y, 0.950 + 0.060 * float(step(-0.475, -1.09, y))) for y in np.linspace(-1.05, -0.49, 12)] + [(-0.475, 0.950)], True),
    ("handle", "black_trim", "side", [(-0.24, 0.800, 0.01), (-0.40, 0.800, 0.01), (-0.40, 0.768, 0.01), (-0.24, 0.768, 0.01)], True),
    ("hood", "gap", "top", [(0.0, 1.83), (0.50, 1.79, 0.08), (0.640, 1.55, 0.2), (0.670, 1.13)], False),
    ("glass_windshield", "glass", "nose", [(0.0, 0.995), (0.600, 1.005, 0.04), (0.530, 1.390, 0.05), *((x, 1.420 - 0.030 * (x / 0.53) ** 2) for x in (0.43, 0.34, 0.24, 0.15, 0.06)), (0.0, 1.420)], False),
    ("headlight", "light_front", "nose", [(0.510, 0.655, 0.055), (0.730, 0.660, 0.055), (0.730, 0.810, 0.055), (0.510, 0.815, 0.055)], True),
    ("indicator_front", "light_indicator", "nose", [(0.545, 0.600, 0.01), (0.700, 0.603, 0.01), (0.700, 0.628, 0.01), (0.545, 0.625, 0.01)], True),
    ("bumper_front_low", "black_trim", "nose", [(0.0, 0.250), (0.745, 0.250, 0.03), (0.765, 0.400, 0.02), (0.0, 0.400)], False),
    ("intake", "black_trim", "nose", [(0.0, 0.272), (0.440, 0.285, 0.05), (0.490, 0.380, 0.05), (0.0, 0.380)], False),
    ("badge", "chrome", "nose", [(-0.045, 0.725, 0.01), (0.045, 0.725, 0.01), (0.030, 0.760, 0.01), (-0.030, 0.760, 0.01)], True),
    ("plate_front", "plate", "nose", [(-0.165, 0.430), (0.165, 0.430), (0.165, 0.595), (-0.165, 0.595)], True),
    ("trunk", "gap", "tail", [(0.0, 0.570), (0.590, 0.570, 0.06), (0.605, 0.90, 0.05), (0.575, 1.350, 0.04), (0.0, 1.375)], False),
    ("glass_rear", "glass", "tail", [(0.0, 1.045), (0.555, 1.045, 0.05), (0.525, 1.315, 0.06), *((x, 1.338 - 0.023 * (x / 0.525) ** 2) for x in (0.43, 0.34, 0.24, 0.15, 0.06)), (0.0, 1.338)], False),
    ("taillight", "light_rear", "tail", [(0.630, 0.690, 0.045), (0.755, 0.690, 0.045), (0.735, 0.955, 0.045), (0.630, 0.955, 0.045)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.655, 0.785, 0.015), (0.735, 0.785, 0.015), (0.730, 0.850, 0.015), (0.655, 0.850, 0.015)], True),
    ("plate_rear", "plate", "tail", [(-0.165, 0.690), (0.165, 0.690), (0.165, 0.855), (-0.165, 0.855)], True),
    ("bumper_rear_low", "black_trim", "tail", [(0.0, 0.260), (0.745, 0.260, 0.03), (0.765, 0.410, 0.02), (0.0, 0.410)], False),
]
MIRROR_KIND = "black_trim"
MIRROR = (0.875, 0.660, 0.985, (0.085, 0.055, 0.065))  # centre, half sizes
EXHAUST = [(-0.44, 0.196, 0.022)]  # x, z, radius; hangs below the lip of the bumper
WHEEL = {"rim": 0.68, "spokes": 4, "width": (0.34, 0.26), "pair": 0.0, "reach": (0.24, 0.90), "nuts": 4, "rings": (0.92,)}
DRIVER = {"x": 0.345, "hip": (-0.150, 0.500), "eye": (-0.240, 1.185), "pedal": (0.700, 0.300), "steering_wheel": (0.225, 0.910)}
COLORS = [("Harbour Mint", "#9CC9B8"), ("Lantern Yellow", "#E3B23C"), ("Net Grey", "#7C8488")]
# x, y, z of the moving panels, right side
PIVOTS = {"door_R": (0.760, 0.900, 0.55), "hood": (0, 1.130, 0.950), "trunk": (0, -1.620, 1.390), "bumper_front": (0, 1.700, 0.42), "bumper_rear": (0, -1.550, 0.42)}

# --- modelling data, read by exterior.py, details.py and cabin.py ------------------------------------------------------------
SEAL, FRIT = 0.010, 0.022  # m, rubber around the side windows, printed border of the screens
EXTRA = "visor"  # the brow
VISOR = {"shape": brow, "middle": lambda x, y: ROOF(y) - 0.030 - 0.030 * (x / 0.55) ** 2, "from": 0.428}
# The door line stops at the belt; these points close it around the window.
DOOR_TOPS = {"door_R": [(-0.4375, 0.980, 0.10), (-0.4375, 1.424, 0.02), (0.622, 1.413, 0.05), (0.958, 0.990, 0.05)]}
# Upper shut line of the bumpers from inside the wheel opening to the centre line. In front it runs into the lamp and goes on above it to the
# edge of the bonnet, so the face stays in one piece; at the rear it runs into the edge of the tail door.
LINES = {
    "bumper_front": [("side", [(1.485, 0.488), (1.560, 0.600, 0.03), (1.800, 0.627)]), ("nose", [(0.690, 0.680), (0.555, 0.790), (0.555, 0.885, 0.01), (0.0, 0.900)])],
    "bumper_rear": [("side", [(-1.485, 0.488), (-1.560, 0.560, 0.03), (-1.620, 0.560)]), ("tail", [(0.720, 0.560), (0.610, 0.560, 0.02), (0.560, 0.620), (0.0, 0.620)])],
}
DOOR_LINES = {"door_R": [(0.930, 0.900), (0.930, 0.235), (-0.420, 0.235, 0.10), (-0.460, 0.920)]}  # the lower front corner of the sheet leaves a wedge of 3 mm beside the opening
# The black bands of FEATURES end within 8 mm of the edge of the wheel opening: here they run into it.
OUTLINES = {
    ("indicator_rear", "tail"): [(0.655, 0.785, 0.015), (0.7405, 0.785, 0.004), (0.7355, 0.850, 0.004), (0.655, 0.850, 0.015)],  # up to the edge: the red strip outside would be 2 to 7 mm
    ("bumper_front_low", "side"): [(1.860, 0.400, 0.01), (1.520, 0.400), (1.520, 0.250), (1.820, 0.250, 0.01)],
    ("bumper_rear_low", "side"): [(-1.520, 0.410), (-1.725, 0.410, 0.01), (-1.690, 0.260, 0.01), (-1.520, 0.260)],
}
HATCHES = ("trunk",)
ROOF_PANEL = (0.440, 0.420, -1.480)  # y, half width, y of the middle of the roof, cut in the plan view
OVERLAYS = ("waterline", "handle", "badge", "plate_front", "plate_rear")  # on the skin, nothing is cut out below
COWL = [(0.0, 1.158), (0.662, 1.158), (0.662, 1.120), (0.592, 0.940), (0.500, 0.985), (0.0, 1.034)]  # overlaps bonnet and screen, both win
BLINDS = [("side", (-1.30, -0.76), (0.64, 0.84), 0.010)]  # the far panel seen from behind through the windscreen, beside the rear seat
_w = np.linspace(0.93, -0.88, 50)
# lines that become mesh edges: view, points, offsets (up in the side view, outwards in the top view)
ROWS = [
    ("side", np.stack([_w, WAVE(_w)], 1), (-0.012, 0.0, 0.012, 0.030)),
    ("tail", np.array([(0.0, 0.940), (0.150, 0.940), (0.300, 0.940), (0.380, 0.940)]), (0.0,)),  # without it one normal in the middle of the tail door is off
]
_belt = [(1.73, 0.758, 0.852), (1.53, 0.790, 0.878), (1.33, 0.810, 0.902), (1.13, 0.830, 0.922), (0.93, 0.838, 0.938), (0.73, 0.834, 0.930), (0.53, 0.822, 0.914), (0.33, 0.810, 0.898), (0.13, 0.802, 0.890), (-0.07, 0.802, 0.890)]
_belt += [(-0.27, 0.806, 0.894), (-0.46, 0.817, 0.905)]
_stern = [(-0.48, 0.812, 0.871, 0.905), (-0.67, 0.823, 0.882, 0.918), (-0.87, 0.834, 0.900, 0.935), (-1.07, 0.846, 0.917, 0.952), (-1.27, 0.857, 0.932, 0.966), (-1.47, 0.869, 0.946, 0.980), (-1.55, 0.873, 0.950, 0.985)]
# Where the skin turns quickly: view and line below, view and line above, the generator spaces mesh rows between them.
FOLDS = [
    ("side", [(y, a) for y, a, _ in _belt[:4]], "side", [(y, b) for y, _, b in _belt[:4]]),
    ("side", [(y, a) for y, a, _ in _belt[4:]], "side", [(y, b) for y, _, b in _belt[4:]]),
    # behind the door the crest of the shoulder and the valley below the house part: one fold each, else the rows drift across the highlight
    ("side", [(y, a) for y, a, _, _ in _stern], "side", [(y, b - 0.001) for y, _, b, _ in _stern]),
    ("side", [(y, b + 0.001) for y, _, b, _ in _stern], "side", [(y, b) for y, _, _, b in _stern]),
    ("side", [(0.58, 1.386), (0.10, 1.388), (-0.47, 1.370), (-1.07, 1.342), (-1.46, 1.318)], "top", [(0.50, 0.58), (0.50, -1.46)]),
    ("nose", [(0.0, 0.756), (0.72, 0.736)], "top", [(0.0, 1.850), (0.50, 1.830), (0.70, 1.788)]),
    ("tail", [(0.0, 1.350), (0.50, 1.334)], "top", [(0.0, -1.580), (0.50, -1.538)]),
    ("tail", [(0.40, 0.925), (0.72, 0.885)], "tail", [(0.40, 1.012), (0.72, 0.965)]),
    # upright corners, from the side round to the front or rear face
    ("side", [(0.935, 0.970), (0.735, 1.222), (0.625, 1.360)], "nose", [(0.668, 0.990), (0.606, 1.300), (0.594, 1.360)], "up"),
    ("side", [(-1.530, 1.020), (-1.530, 1.320)], "tail", [(0.622, 1.020), (0.565, 1.320)], "up"),
    ("nose", [(0.690, 0.200), (0.690, 0.610)], "side", [(1.690, 0.200), (1.690, 0.610)], "up"),
    ("tail", [(0.712, 0.270), (0.712, 0.660)], "side", [(-1.590, 0.270), (-1.590, 0.660)], "up"),
]
ARCH_ROWS = (0.085, 0.125)  # more rings around the wheel openings, where the swelling of the sheet begins
LODS = {0: (0.055, 1.0, 0.0), 1: (0.115, 0.46, 0.032)}
GROOVES = {"taillight": [("tail", [(0.640, z), (0.745, z), (0.745, z + 0.003), (0.640, z + 0.003)]) for z in (0.738, 0.895)]}
LAMP_STYLES = {"headlight": "lantern"}
LAMP_DEPTH = 0.045
LAMP_MARGIN = 0.007  # the amber square keeps its red strip inside, 17 mm wide
SLOTS = {"intake": (2, 0.028)}
PLATE_TEXT = ("REDLINE 500", "TM 12-19")
CABIN = {
    "belt": 0.925, "floor": 0.215, "half_width": 0.700,
    "dash": "chart", "seats": "shell", "cards": "net",
    "shelf": (0.980, 0.430, 0.885), "dial": 0.060,
    "wheel": {"radius": 0.185, "grip": 0.0125, "tilt": 28, "spokes": 3, "hub": "round"},
    "seat": {"width": 0.47, "cushion": 0.425, "back": 0.80, "recline": 17},
    "bench": (-0.600, -1.040, 0.470, -1.200, 0.925),  # front edge, foot of the back, seat height, top of the back
    "tunnel": (0, 0), "lever": 0.150,
}
GAME_COLORS = {"paint": COLORS[0][1], "interior_accent": "#8DBBAA", "seat_fabric": "#46555A", "rim": "#CBD0D1", "caliper": "#6B7174"}  # first colour is the default
