"""Veltrani Falcetta: one arc from the nose to the tail edge. Pure numbers, no Blender."""

import numpy as np

from .kit import Skin, Spline, bump, cabin, flare, hull, ridge, smin, step

ID, NAME = "veltrani_falcetta", "Veltrani Falcetta"
WHEELBASE, TRACK_F, TRACK_R = 2.65, 1.67, 1.63
TIRE_FRONT, TIRE_REAR = (0.336, 0.245), (0.352, 0.315)
LENGTH, WIDTH, HEIGHT = 4.52, 1.95, 1.16
AXLE = WHEELBASE / 2
NOSE, TAIL = 2.345, -2.175
ARCH_FRONT = (0.340, 0.392, 0.390, 2.35)
ARCH_REAR = (0.356, 0.398, 0.396, 2.0)
SILL_Z, CLEARANCE = 0.115, 0.10

# --- lower body: beak, wing crests over the front wheels, waist, haunches ----------------------------------------------------
HALF_WIDTH = Spline([(2.40, 0.840), (2.0, 0.905), (1.325, 0.952), (0.7, 0.922), (0.1, 0.895), (-0.5, 0.920), (-1.325, 0.955), (-1.8, 0.940), (-2.2, 0.905)])
TOP = Spline([(2.40, 0.455), (2.2, 0.520), (1.9, 0.590), (1.6, 0.640), (1.325, 0.680), (1.0, 0.722), (0.5, 0.745), (0.0, 0.755), (-0.6, 0.790), (-1.2, 0.825), (-1.7, 0.830), (-2.25, 0.826)])
CREST = Spline([(2.35, 0.015), (2.0, 0.060), (1.6, 0.118), (1.3, 0.140), (0.9, 0.095), (0.5, 0.030), (0.0, 0.008)])
NOSE_P = Spline([(0.05, 2.250), (0.12, 2.305), (0.20, 2.338), (0.27, 2.345), (0.34, 2.336), (0.42, 2.300), (0.50, 2.235), (0.60, 2.13), (0.72, 1.98)])
TAIL_P = Spline([(0.10, 1.880), (0.20, 1.960), (0.35, 2.050), (0.50, 2.110), (0.65, 2.150), (0.76, 2.172), (0.82, 2.175), (0.90, 2.165)])

# --- canopy: the roof line is the screen and the engine cover as well ----------------------------------------------------------
BELT_W = Spline([(1.4, 0.560), (1.0, 0.690), (0.5, 0.775), (0.0, 0.790), (-0.5, 0.760), (-1.0, 0.680), (-1.6, 0.560), (-2.2, 0.440)])
ROOF = Spline([(1.45, 0.600), (1.15, 0.730), (0.85, 0.862), (0.55, 0.985), (0.25, 1.085), (0.0, 1.138), (-0.25, 1.160), (-0.55, 1.150), (-0.9, 1.108), (-1.3, 1.035), (-1.7, 0.945), (-2.25, 0.805)])
BLADES = [(-0.500, 0.0), (-0.600, 0.0), (-0.700, 0.0)]  # front edges of the three feather blades behind the door


def side_x(y, z):
    over_wheel = np.maximum(bump(y - AXLE, 0.42), bump(y + AXLE, 0.42))  # wings stay upright where the tire moves up
    w = HALF_WIDTH(y) - 0.42 * np.maximum(0.42 - z, 0) ** 2 - (0.55 - 0.50 * over_wheel) * np.maximum(z - 0.50, 0) ** 2
    # hollow in the door that opens towards the feather intake
    hollow = step(0.80, 0.10, y) * step(-0.76, -0.66, y)
    w = w - 0.055 * hollow * bump(z - 0.47 - 0.05 * y, 0.115)
    return w + np.maximum(flare(y, z, AXLE, ARCH_FRONT, 0.023, 0.14), flare(y, z, -AXLE, ARCH_REAR, 0.020, 0.14))


def top_z(x, y):
    x = np.abs(x)
    z = TOP(y) + CREST(np.clip(y, 0.0, 2.35)) * bump(x - 0.840, 0.180)
    z = z + 0.070 * step(-0.30, -1.05, y) * step(-2.20, -1.70, y) * bump(x - 0.800, 0.160)  # haunch
    return z - 0.012 * (x / 0.9) ** 4


def nose_y(x, z):
    x = np.abs(x)
    return NOSE_P(z) - 0.190 * (x / 0.8) ** 2 - 0.110 * (x / 0.9) ** 6


def tail_y(x, z):
    x = np.abs(x)
    return -(TAIL_P(z) - 0.075 * (x / 0.8) ** 2 - 0.060 * (x / 0.9) ** 8)


def body(x, y, z):
    return hull(x - side_x(y, z), (z - top_z(x, y)) * 0.97, (y - nose_y(x, z)) * 0.88, (tail_y(x, z) - y) * 0.96, 0.12, 0.080, 0.060)


def greenhouse(x, y, z):
    f = cabin(x, y, z, BELT_W, 0.74, 0.62, 0.70, ROOF, 0.050, None, None, 0.15, 0, 0)
    return np.maximum(f, np.maximum(-2.12 - y, y - 1.50))


def skin(x, y, z):
    return smin(body(x, y, z), greenhouse(x, y, z), 0.045)


SKIN = Skin(skin, front=1.60, rear=-1.55)


def rising(y0, y1, low, high):
    """Curved feather blade between two heights, tip swept back."""
    t = np.linspace(0, 1, 9)
    front = [(y0 - (y0 - y1) * a**1.7, low + (high - low) * a) for a in t]
    back = [(y0 - 0.062 - (y0 - y1 - 0.045) * a**1.7, low + (high - low) * a) for a in t[::-1]]
    return front + back


def barb(cx, cy, length=0.130, width=0.040, angle=35.0, part=(0.0, 1.0)):
    """Short lamp blade on the wing crest, outline (x, y): blunt inside, pointed outside and swept back."""
    c, s = np.cos(np.radians(angle)), np.sin(np.radians(angle))
    t = np.linspace(*part, 9)
    half = width / 2 * np.minimum(1, 0.75 + 1.2 * t) * np.sqrt(np.clip(1 - np.maximum(t - 0.35, 0) ** 2 / 0.4225, 0, 1))
    u = np.concatenate([t, t[::-1]]) * length - length / 2
    v = np.concatenate([half, -half[::-1]]) - 0.010 * (np.concatenate([t, t[::-1]]) - 0.5) ** 2 * 4
    return [(cx + a * c + b * s, cy - a * s + b * c) for a, b in zip(u, v)]


def sill(y, z, rise=0.034):
    """Height of the sill strip: lowest between the wheels, both ends curl up."""
    return z + rise * ((y - 0.02) / 0.92) ** 2


BARBS = [(0.716, 1.900), (0.728, 1.811), (0.740, 1.722)]  # lamp centres (x, y); 70 mm apart across the blade = 30 mm of paint between
PIPES = ((-0.151, 0.080), (-0.061, 0.072), (0.021, 0.064), (0.095, 0.056), (0.161, 0.048))  # centre x, diameter; 14 mm between them, one per pair of cylinders
PIPE_FLOOR = 0.355  # all five stand on this height like the pipes of a pan flute

UNDER = [(2.36, 0.115), (1.9, 0.100), (-1.75, 0.110), (-2.18, 0.260)]
FEATURES = [
    ("door_R", "gap", "side", [(0.800, 0.770, 0.04), (0.760, 0.300, 0.10), (0.620, 0.170, 0.06), (-0.440, 0.170, 0.08), (-0.400, 0.450, 0.2), (-0.560, 0.800, 0.03)], False),
    ("bumper_front", "gap", "side", [(2.060, 0.440), (1.700, 0.440)], False),
    ("bumper_rear", "gap", "side", [(-1.705, 0.560), (-2.140, 0.560)], False),
    ("feather_1", "black_trim", "side", rising(-0.440, -0.640, 0.240, 0.700), True),
    ("feather_2", "black_trim", "side", rising(-0.560, -0.755, 0.300, 0.725), True),
    ("feather_3", "black_trim", "side", rising(-0.680, -0.870, 0.480, 0.750), True),
    ("sill", "black_trim", "side", [(y, float(sill(y, 0.150))) for y in np.linspace(0.94, -0.90, 20)] + [(y, float(sill(y, 0.114))) for y in np.linspace(-0.90, 0.94, 20)], True),
    ("glass_door_R", "glass", "side", [(0.700, 0.800, 0.03), (0.180, 1.020, 0.12), (-0.330, 1.055, 0.10), (-0.620, 0.930, 0.04), (-0.480, 0.815, 0.05), (0.200, 0.790, 0.3)], True),
    ("handle", "black_trim", "side", [(-0.330, 0.735, 0.006), (-0.470, 0.750, 0.006), (-0.475, 0.732, 0.006), (-0.330, 0.717, 0.006)], True),
    ("hood", "gap", "top", [(0.0, 2.170), (0.420, 2.080, 0.1), (0.560, 1.65, 0.2), (0.500, 1.140, 0.1), (0.0, 1.190)], False),
    ("glass_windshield", "glass", "top", [(0.0, 1.150), (0.490, 1.040, 0.08), (0.610, 0.700, 0.2), (0.470, 0.180, 0.06), (0.0, 0.240)], False),
    ("trunk", "gap", "top", [(0.0, -0.700), (0.440, -0.720, 0.06), (0.470, -1.50, 0.2), (0.420, -2.060)], False),
    ("glass_engine", "glass", "top", [(0.0, -0.780), (0.300, -0.790, 0.04), (0.215, -1.150, 0.5), (0.100, -1.550, 0.03), (0.0, -1.570)], False),
    *((f"headlight_{i + 1}", "light_front", "top", barb(*c), True) for i, c in enumerate(BARBS)),
    *((f"indicator_front_{i + 1}", "light_indicator", "top", barb(*c, part=(0.72, 1.0)), True) for i, c in enumerate(BARBS)),
    ("intake_beak", "black_trim", "nose", [(0.110, 0.180, 0.02), (0.700, 0.195, 0.04), (0.640, 0.330, 0.04), (0.150, 0.270, 0.04)], True),
    ("badge", "chrome", "nose", [(-0.030, 0.425, 0.01), (0.030, 0.425, 0.01), (0.0, 0.465, 0.004)], True),
    ("plate_front", "plate", "nose", [(-0.165, 0.265), (0.165, 0.265), (0.165, 0.430), (-0.165, 0.430)], True),
    ("grille_rear", "black_trim", "tail", [(0.0, 0.600), (0.300, 0.600, 0.02), (0.780, 0.680, 0.03), (0.800, 0.740, 0.02), (0.0, 0.740)], False),
    ("cutout", "black_trim", "tail", [(-0.215, 0.332, 0.03), (0.205, 0.332, 0.03), (0.205, 0.425, 0.03), (-0.120, 0.462, 0.10), (-0.215, 0.470, 0.03)], True),
    ("taillight", "light_rear", "tail", [(0.330, 0.640, 0.006), (0.600, 0.690, 0.1), (0.840, 0.790, 0.02), (0.835, 0.760, 0.01), (0.600, 0.655, 0.1), (0.335, 0.612, 0.006)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.640, 0.650, 0.004), (0.835, 0.735, 0.004), (0.835, 0.710, 0.004), (0.640, 0.632, 0.004)], True),
    ("diffuser", "black_trim", "tail", [(0.0, 0.250), (0.800, 0.250, 0.03), (0.840, 0.330, 0.02), (0.320, 0.330, 0.02), (0.270, 0.285, 0.02), (0.0, 0.285)], False),
    ("plate_rear", "plate", "tail", [(0.350, 0.400), (0.680, 0.400), (0.680, 0.565), (0.350, 0.565)], "single"),
]
MIRROR = (1.000, 0.560, 0.900, (0.085, 0.060, 0.045))
EXHAUST = [(x, PIPE_FLOOR + d / 2, d / 2) for x, d in PIPES]
WHEEL = {"rim": 0.735, "spokes": 7, "width": (0.13, 0.07), "pair": 0.0, "reach": (0.16, 0.95), "nuts": 1, "rings": (0.95,), "sweep": 0.42}
DRIVER = {"x": 0.350, "hip": (0.030, 0.220), "eye": (-0.250, 0.905), "pedal": (0.880, 0.230), "steering_wheel": (0.350, 0.660)}
COLORS = [("Brass Reed", "#A9812F"), ("Notte Violet", "#33264A"), ("Raw Flute Silver", "#B7BBBD")]
# x, y, z of the moving panels, right side
PIVOTS = {"door_R": (0.860, 0.740, 0.50), "hood": (0, 1.165, 0.700), "trunk": (0, -0.710, 1.110), "bumper_front": (0, 2.000, 0.30), "bumper_rear": (0, -1.900, 0.40)}
