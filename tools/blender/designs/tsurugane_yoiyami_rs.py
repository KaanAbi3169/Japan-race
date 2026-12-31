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
DRIVER = {"x": 0.36, "hip": (-0.42, 0.33), "eye": (-0.40, 1.10), "pedal": (0.62, 0.25), "steering_wheel": (0.200, 0.772)}
CABIN = {"wheel": {"tilt": 21}}
PIVOTS = {"door_R": (0.800, 0.640, 0.55), "hood": (0.0, 0.790, 0.860), "trunk": (0.0, -1.640, 0.915)}

# --- for validate_asset.py: this car was modelled before the check for holes and stays byte for byte as accepted -------------
SAG = {0: 0.005, 1: 0.0105, 2: 0.065}  # m; the foot of the rear pillar is 10.2 mm flat at LOD1
# The distant model was made before this check existed: its plain floor runs into the rear tires, 92 mm at most. Not loaded by the game yet.
KNOWN_CONTACTS = (("LOD2", "interior", ("RL", "RR"), 0.095),)  # level, part, wheels, greatest depth in m
# FLAWS found by later checks, not intended: level, low corner, high corner (x, y, z, right half, stands for both), most rays that may go through.
# From below: there are no covers under nose and tail, so one looks past the bumpers, and under the rear of the cabin into it; LOD2 has no floor at the sills.
KNOWN_BELOW = (
    (0, (0.0, 1.69, 0.1), (0.75, 2.05, 0.2), 38000),
    (0, (0.42, -2.09, 0.1), (0.81, -0.92, 0.2), 168000),
    (1, (0.0, 1.69, 0.1), (0.75, 2.05, 0.2), 41000),
    (1, (0.0, -2.11, 0.1), (0.81, -0.92, 0.2), 178000),
    (1, (0.79, -0.85, 0.1), (0.80, -0.81, 0.2), 30),  # 6 mm beside the sill
    (2, (0.0, 1.69, 0.1), (0.75, 2.05, 0.2), 56000),
    (2, (0.0, -2.11, 0.1), (0.81, -1.18, 0.2), 106000),
    (2, (0.50, -0.85, 0.1), (0.80, 0.85, 0.2), 118000),
)
# From the driver's eye out through painted sheet
KNOWN_INSIDE = (
    (0, (0.80, 0.70, 0.17), (0.86, 0.96, 0.37), 360),  # side of the foot well in front of the door
    (0, (0.86, -1.07, 0.63), (0.88, -0.69, 0.78), 90),  # flank behind the door
    (0, (0.80, 0.08, 0.82), (0.82, 0.46, 0.84), 66),  # upper edge of the left door
    (1, (0.80, 0.70, 0.17), (0.86, 0.96, 0.37), 380),
    (1, (0.84, -1.07, 0.63), (0.88, -0.69, 0.81), 405),
    (1, (0.80, 0.08, 0.82), (0.82, 0.46, 0.84), 66),
    (1, (2.35, -1.72, 0.48), (2.37, -1.66, 0.86), 28),  # slit beside the rear pillar that meets no sheet at all, so its place is 2 m away
)
# The same places in the finer look at the foot wells, whose rays lie 0.75 mm apart
KNOWN_WELLS = (
    (0, (0.0, 0.70, 0.15), (0.86, 0.96, 0.39), 16600),
    (1, (0.0, 0.70, 0.15), (0.86, 0.97, 0.39), 16800),
)
# Boxes (low corner, high corner; x, y, z, right half) where one looks deep into the car
KNOWN_GAPS = (
    ((0.0, 1.70, 0.0), (0.95, 2.30, 0.62)),  # grille, ducts and lip of the front bumper
    ((0.0, -2.30, 0.0), (0.95, -1.88, 0.66)),  # outlets, diffuser and exhaust in the rear bumper
    ((0.0, -2.30, 0.66), (0.90, -2.00, 0.96)),  # sunk panel between the tail lamps
    ((0.0, -1.72, 0.88), (0.62, -1.48, 1.02)),  # NOT intended: gap between rear window and boot lid, the seats show through
    ((0.0, 0.68, 0.82), (0.72, 0.80, 0.92)),  # slit between bonnet and windscreen
    ((0.50, 0.40, 0.84), (0.80, 0.80, 0.98)),  # black sail at the mirror, 12 mm deep
    ((0.50, -1.40, 0.98), (0.72, -0.90, 1.14)),  # louvres of the rear pillar, end of the side window at LOD2
)
