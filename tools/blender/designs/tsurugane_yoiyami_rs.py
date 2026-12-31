"""Styling of the Tsurugane Yoiyami RS: every curve that defines the skin. Pure numbers, no Blender."""

import numpy as np

from carkit.surface import Skin, Spline, ridge, smax, smin, step

WHEELBASE, TRACK_F, TRACK_R = 2.54, 1.50, 1.51
TIRE_R, TIRE_W = 0.316, 0.235
LENGTH, WIDTH, HEIGHT = 4.42, 1.78, 1.27
AXLE = WHEELBASE / 2
NOSE, TAIL = 2.17, -2.25
ARCH_R = 0.352
ARCH_Z = 0.322

# --- lower body ------------------------------------------------------------------------------------------------------
HALF_WIDTH = Spline(
    [(2.2, 0.835), (1.9, 0.848), (1.27, 0.862), (0.75, 0.850), (0.1, 0.842), (-0.5, 0.848), (-1.27, 0.868), (-1.8, 0.856), (-2.3, 0.830)]
)
STROKE_A = Spline([(2.1, 0.655), (1.7, 0.700), (1.27, 0.728), (0.6, 0.735), (0.0, 0.728), (-0.6, 0.712)])
STROKE_B = Spline([(0.5, 0.560), (0.0, 0.615), (-0.5, 0.690), (-0.9, 0.752), (-1.4, 0.800), (-1.9, 0.812), (-2.3, 0.805)])
TOP = Spline(
    [(2.3, 0.625), (2.1, 0.690), (1.9, 0.735), (1.6, 0.778), (1.27, 0.815), (0.9, 0.852), (0.6, 0.868), (0.0, 0.872),
     (-0.8, 0.886), (-1.4, 0.910), (-1.8, 0.920), (-2.05, 0.931), (-2.3, 0.956)]
)
NOSE_P = Spline([(0.05, 2.09), (0.2, 2.145), (0.35, 2.165), (0.48, 2.17), (0.58, 2.150), (0.66, 2.110), (0.75, 2.02), (0.9, 1.80)])
TAIL_P = Spline([(0.05, 2.06), (0.2, 2.15), (0.34, 2.225), (0.46, 2.25), (0.56, 2.245), (0.66, 2.215), (0.78, 2.200), (0.88, 2.225), (0.98, 2.262)])

# --- greenhouse ------------------------------------------------------------------------------------------------------
BELT_W = Spline([(1.1, 0.735), (0.6, 0.782), (0.1, 0.792), (-0.5, 0.780), (-1.0, 0.735), (-1.5, 0.655), (-2.0, 0.55)])
ROOF = Spline([(0.7, 1.150), (0.3, 1.238), (0.0, 1.265), (-0.3, 1.270), (-0.7, 1.250), (-1.1, 1.195), (-1.6, 1.085)])


def side_x(y, z):
    w = HALF_WIDTH(y)
    low = np.maximum(0.56 - z, 0)
    high = np.maximum(z - 0.56, 0)
    x = w - 0.20 * low**2 - 0.30 * high**2 - 2.0 * high**4
    # body side tucks in between the shoulder and the sill, then the sill kicks out again
    door = step(0.95, 0.60, y) * step(-0.98, -0.62, y)
    x = x - 0.016 * door * np.exp(-(((z - 0.40) / 0.095) ** 2))
    x = x + 0.018 * step(0.275, 0.225, z) * step(1.0, 0.7, np.abs(y + 0.0))
    # the two shoulder strokes
    a = 0.020 * step(-0.62, 0.25, y) * step(2.25, 1.8, y)
    b = 0.027 * step(0.42, -0.35, y)
    x = x + a * ridge(z - STROKE_A(y), 0.035, 0.10, 0.006)
    x = x + b * ridge(z - STROKE_B(y), 0.045, 0.11, 0.006)
    # wheel arch blisters
    for wy, amount in ((AXLE, 0.016), (-AXLE, 0.016)):
        r = np.hypot(y - wy, z - ARCH_Z)
        x = x + amount * step(ARCH_R + 0.135, ARCH_R + 0.012, r)
    return x


def dome_x(y):
    """Half width of the raised bonnet centre; the edges converge towards the nose."""
    return 0.265 + 0.150 * np.clip((2.0 - y) / 1.2, 0, 1.2) ** 0.9


def top_z(x, y):
    x = np.abs(x)
    crown = 0.08 + 0.92 * step(0.70, 1.15, y) + 0.45 * step(-0.95, -1.5, y)
    z = TOP(y) - crown * (0.050 * (x / 0.75) ** 2 + 0.020 * (x / 0.75) ** 4)
    hood = step(0.55, 0.85, y)
    z = z + hood * step(2.2, 1.8, y) * 0.030 * np.exp(-(((x - 0.70) / 0.115) ** 2))
    dome = dome_x(y)
    z = z + hood * step(2.12, 1.75, y) * 0.013 * step(dome + 0.022, dome - 0.022, x)
    # deck: shallow dish that lets the haunches stand proud
    deck = step(-1.45, -1.75, y)
    z = z + deck * 0.012 * np.exp(-(((x - 0.72) / 0.11) ** 2))
    return z


def nose_y(x, z):
    x = np.abs(x)
    line = 0.016 * ridge(z - 0.612 - 0.030 * (x / 0.6) ** 2, 0.030, 0.045, 0.005) * step(0.85, 0.55, x)
    return NOSE_P(z) + line - 0.115 * (x / 0.6) ** 2 - 0.085 * (x / 0.8) ** 5


def tail_y(x, z):
    x = np.abs(x)
    return -(TAIL_P(z) - 0.055 * (x / 0.6) ** 2 - 0.085 * (x / 0.8) ** 6)


def body(x, y, z):
    side = x - side_x(y, z)
    top = z - top_z(x, y)
    front = (y - nose_y(x, z)) * 0.93
    back = (tail_y(x, z) - y) * 0.97
    f = smax(side, front, 0.20)
    f = smax(f, back, 0.13)
    kt = 0.085 + 0.05 * step(1.5, 2.0, y) - 0.035 * step(-1.95, -2.15, y)
    return smax(f, top, kt)


def screen_y(x):
    return 0.755 - 0.20 * x**2 - 0.10 * x**4


def greenhouse(x, y, z):
    h = np.maximum(z - 0.87, -0.02)  # below the belt the greenhouse is buried in the body
    side = (x - (BELT_W(y) - 0.46 * h - 0.52 * h * np.abs(h))) * 0.89
    x = np.abs(x)
    screen = 0.872 + 0.52 * (screen_y(x) - y) - 0.045 * (screen_y(x) - y) ** 2
    rear = 0.930 + 0.445 * (y + 1.70 - 0.16 * x**2) - 0.04 * (y + 1.70) ** 2
    roof = ROOF(y) - 0.030 * (x / 0.55) ** 2 - 0.012 * (x / 0.55) ** 4
    top = smin(smin(roof, screen, 0.11), rear, 0.16)
    f = smax(side, (z - top) * 0.92, 0.085)
    return np.maximum(f, np.maximum(-1.98 - y, y - 1.05))


def skin(x, y, z):
    k = 0.016 + 0.075 * step(-0.95, -1.45, y)
    return smin(body(x, y, z), greenhouse(x, y, z), k)


SKIN = Skin(skin, rear=-1.72)

# --- numbers for the shared tools ---------------------------------------------------------------------------------------------
ID, NAME = "tsurugane_yoiyami_rs", "Tsurugane Yoiyami RS"
SPECIAL = "yoiyami.car"  # this car was modelled by hand before the shared generator existed
HULLS = "yoiyami.collision"
TIRE_FRONT = TIRE_REAR = (TIRE_R, TIRE_W)
ARCH_FRONT = ARCH_REAR = (ARCH_Z, ARCH_R, ARCH_R, 2.0)
SILL_Z = 0.150
UNDER = [(2.20, 0.150), (-1.67, 0.155), (-2.075, 0.188), (-2.10, 0.208), (-2.16, 0.295), (-2.21, 0.300)]  # lower edge of the body, side view
TRAY = 0.435  # half width of the covers beside the front wheels: clear of the inner wheel at full lock, 42.4 degrees
EXHAUST = [(s * x, 0.235, 0.0455) for s in (-1, 1) for x in (0.353, 0.457)]  # x, z, radius
# eye: 20 cm in front of the head rest and below the lining. The camera of the cockpit preview (studio.py) stands 11 cm further forward and higher.
DRIVER = {"x": 0.36, "hip": (-0.42, 0.33), "eye": (-0.50, 1.045), "pedal": (0.62, 0.25), "steering_wheel": (0.200, 0.772)}
CABIN = {"wheel": {"tilt": 21}, "floor": 0.195, "belt": 0.880, "bench": (-0.700, -1.060, 0.360, -1.230, 0.865)}  # bench as in the shared generator
PIVOTS = {"door_R": (0.800, 0.640, 0.55), "hood": (0.0, 0.790, 0.860), "trunk": (0.0, -1.640, 0.915)}


# --- for validate_asset.py ---------------------------------------------------------------------------------------------------
SAG = {0: 0.005, 1: 0.0105, 2: 0.065}  # m; the foot of the rear pillar is 10.2 mm flat at LOD1
# Openings and sunk black panels of the hand-made shapes, right half: a lamp or black trim may lie 35 mm below the skin in them.
FEATURES = [
    ("intake", "black_trim", "nose", [(0.0, 0.205), (0.525, 0.205), (0.405, 0.455), (0.0, 0.455)], ""),
    ("side_intake", "black_trim", "nose", [(0.571, 0.215), (0.776, 0.235), (0.740, 0.470), (0.700, 0.470)], ""),
    ("slit", "black_trim", "nose", [(0.0, 0.535), (0.391, 0.535), (0.356, 0.575), (0.0, 0.575)], ""),
    ("tail_panel", "black_trim", "tail", [(0.0, 0.690), (0.793, 0.700), (0.793, 0.796), (0.0, 0.800)], ""),
    ("tail_corner", "black_trim", "side", [(-2.019, 0.700), (-1.996, 0.700), (-2.019, 0.796)], ""),
    ("plate_recess", "black_trim", "tail", [(0.0, 0.455), (0.235, 0.455), (0.235, 0.640), (0.0, 0.640)], ""),
    ("vents", "black_trim", "side", [(-1.886, 0.330), (-1.961, 0.505), (-2.016, 0.505), (-2.077, 0.386)], ""),
]
# Openings that really are deeper: blades, intercooler and a dark sheet 105 mm behind the skin, seen at a slant at the corner.
DEPTHS = {"intake": 0.112, "side_intake": 0.127, "slit": 0.112}
COWL = [(0.0, 0.800), (0.668, 0.738), (0.701, 0.620), (0.0, 0.743)]
BLINDS = [("side", (1.725, 1.87), (0.185, 0.51))]  # the far panel seen from behind through the front intakes
