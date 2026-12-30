"""Kobune Hiyori 1600 (1988): upright saloon whose stern sits lower than its belt. Pure numbers, no Blender."""

import numpy as np

from .kit import Skin, Spline, bump, cabin, flare, hull, ridge, smin, step

ID = "kobune_hiyori_1600"
WHEELBASE, TRACK_F, TRACK_R = 2.45, 1.36, 1.35
TIRE_FRONT = TIRE_REAR = (0.292, 0.175)
LENGTH, WIDTH, HEIGHT = 4.24, 1.65, 1.38
AXLE = WHEELBASE / 2
NOSE, TAIL = 2.005, -2.235
ARCH_FRONT = (0.300, 0.352, 0.342, 2.25)
ARCH_REAR = (0.290, 0.350, 0.318, 2.6)  # lower and flatter, covers the top of the tire
SILL_Z, CLEARANCE = 0.205, 0.16

# --- lower body: folded sheet metal, flat faces, one step behind the cabin ----------------------------------------------
HALF_WIDTH = Spline([(2.05, 0.780), (1.7, 0.800), (1.2, 0.810), (0.4, 0.813), (-0.4, 0.813), (-1.2, 0.810), (-1.8, 0.798), (-2.3, 0.778)])
SHOULDER = Spline([(2.1, 0.735), (1.2, 0.765), (0.0, 0.782), (-1.2, 0.782), (-2.3, 0.765)])
TOP = Spline([(2.05, 0.785), (1.85, 0.812), (1.5, 0.838), (1.2, 0.858), (0.8, 0.880), (0.0, 0.885), (-1.0, 0.890), (-1.6, 0.893), (-2.3, 0.882)])
STEP = (-1.18, -1.36, 0.120)  # from y, to y, drop of deck and shoulder behind the C-pillar
NOSE_P = Spline([(0.18, 1.90), (0.26, 1.962), (0.34, 1.998), (0.42, 2.005), (0.50, 1.996), (0.555, 1.958), (0.62, 1.945), (0.74, 1.935), (0.82, 1.900), (0.92, 1.80)])
TAIL_P = Spline([(0.18, 2.13), (0.28, 2.200), (0.36, 2.230), (0.44, 2.235), (0.51, 2.224), (0.565, 2.186), (0.64, 2.178), (0.76, 2.170), (0.86, 2.155), (0.96, 2.12)])
WAVE = Spline([(1.0, 0.470), (0.60, 0.515), (0.20, 0.490), (-0.20, 0.448), (-0.60, 0.435), (-1.0, 0.470)])  # middle of the rubbing strip
STRIP = 0.060  # m, its height

# --- greenhouse -------------------------------------------------------------------------------------------------------
BELT_W = Spline([(1.1, 0.690), (0.7, 0.728), (0.2, 0.742), (-0.6, 0.742), (-1.1, 0.725), (-1.6, 0.690)])
ROOF = Spline([(0.7, 1.330), (0.3, 1.366), (-0.1, 1.379), (-0.4, 1.379), (-0.8, 1.368), (-1.3, 1.335)])
SCREEN = (0.900, 0.882, 41.0)
REAR = (-1.435, 0.880, 58.0)


def drop(y):
    return STEP[2] * step(STEP[0], STEP[1], y)


def side_x(y, z):
    w = HALF_WIDTH(y) - 0.42 * np.maximum(0.42 - z, 0) ** 2 - 0.05 * np.maximum(z - 0.50, 0)
    w = w + 0.012 * ridge(z - SHOULDER(y) + drop(y), 0.018, 0.05, 0.004)
    w = w + 0.009 * ridge(z - WAVE(y), 0.022, 0.07, 0.005) * step(0.92, 0.70, y) * step(-0.92, -0.72, y)
    # bumper corners and the rubbing strip between them stand proud of the sheet metal
    ends = step(1.62, 1.72, y) + step(-1.62, -1.74, y)
    w = w + 0.020 * ends * step(0.555, 0.525, z) * step(0.22, 0.27, z)
    return w + np.maximum(flare(y, z, AXLE, ARCH_FRONT, 0.012, 0.06), flare(y, z, -AXLE, ARCH_REAR, 0.012, 0.06))


def top_z(x, y):
    x = np.abs(x)
    z = TOP(y) - drop(y) - 0.022 * (x / 0.75) ** 2 - 0.010 * (x / 0.75) ** 4
    return z + 0.010 * step(0.52, 0.55, x) * step(0.95, 1.15, y) * step(1.95, 1.75, y)  # flat bonnet panel sits between raised wing tops


def nose_y(x, z):
    x = np.abs(x)
    return NOSE_P(z) - 0.038 * (x / 0.7) ** 2 - 0.018 * (x / 0.78) ** 8


def tail_y(x, z):
    x = np.abs(x)
    return -(TAIL_P(z) - 0.030 * (x / 0.7) ** 2 - 0.018 * (x / 0.78) ** 8)


def body(x, y, z):
    return hull(x - side_x(y, z), z - top_z(x, y), (y - nose_y(x, z)) * 0.98, (tail_y(x, z) - y) * 0.98, 0.085, 0.085, 0.040)


def greenhouse(x, y, z):
    return cabin(x, y, z, BELT_W, 0.86, 0.23, 0.08, ROOF, 0.020, SCREEN, REAR, 0.075, 0.05, 0.05, 0.12)


def skin(x, y, z):
    return smin(body(x, y, z), greenhouse(x, y, z), 0.014)


SKIN = Skin(skin, front=1.40, rear=-1.65)

UNDER = [(2.02, 0.235), (1.62, 0.200), (-1.62, 0.215), (-2.25, 0.270)]
FEATURES = [
    ("door_R", "gap", "side", [(0.800, 0.86, 0.02), (0.800, 0.235, 0.05), (-0.290, 0.235, 0.05), (-0.290, 0.87, 0.02)], False),
    ("door_rear_R", "gap", "side", [(-0.290, 0.235), (-0.80, 0.235, 0.04), (-0.885, 0.46, 0.12), (-1.045, 0.640, 0.06), (-1.045, 0.87, 0.02)], False),
    ("bumper_front", "black_trim", "side", [(1.995, 0.525, 0.01), (1.655, 0.525, 0.02), (1.655, 0.345, 0.03), (1.99, 0.345, 0.01)], True),
    ("bumper_rear", "black_trim", "side", [(-2.225, 0.535, 0.01), (-1.665, 0.535, 0.02), (-1.665, 0.355, 0.03), (-2.225, 0.355, 0.01)], True),
    ("rubbing_strip", "black_trim", "side", [(y, float(WAVE(y)) + STRIP / 2) for y in np.linspace(0.845, -0.845, 24)] + [(y, float(WAVE(y)) - STRIP / 2) for y in np.linspace(-0.845, 0.845, 24)], True),
    ("shoulder", "crease", "side", [(y, float(SHOULDER(y) - drop(y))) for y in np.linspace(1.80, -2.12, 60)], False),
    ("glass_door_R", "glass", "side", [(0.735, 0.900, 0.015), (0.375, 1.275, 0.03), (-0.262, 1.306, 0.015), (-0.262, 0.900, 0.015)], True),
    ("glass_door_rear_R", "glass", "side", [(-0.322, 0.900, 0.015), (-0.322, 1.306, 0.015), (-0.880, 1.283, 0.03), (-0.985, 0.985, 0.02), (-0.875, 0.985, 0.012), (-0.875, 0.900, 0.012)], True),
    ("handle", "black_trim", "side", [(-0.140, 0.715, 0.01), (-0.260, 0.715, 0.01), (-0.260, 0.685, 0.01), (-0.140, 0.685, 0.01)], True),
    ("handle_rear", "black_trim", "side", [(-0.860, 0.715, 0.01), (-0.980, 0.715, 0.01), (-0.980, 0.685, 0.01), (-0.860, 0.685, 0.01)], True),
    ("hood", "gap", "top", [(0.0, 1.885), (0.700, 1.860, 0.02), (0.700, 0.935)], False),
    ("trunk", "gap", "top", [(0.0, -1.490), (0.640, -1.475, 0.03), (0.665, -2.130)], False),
    ("glass_windshield", "glass", "nose", [(0.0, 0.915), (0.640, 0.910, 0.03), (0.565, 1.312, 0.03), (0.0, 1.332)], False),
    ("headlight", "light_front", "nose", [(0.525, 0.585, 0.035), (0.745, 0.585, 0.035), (0.745, 0.735, 0.035), (0.525, 0.735, 0.035)], True),
    ("indicator_front", "light_indicator", "nose", [(0.540, 0.415, 0.01), (0.735, 0.415, 0.01), (0.735, 0.460, 0.01), (0.540, 0.460, 0.01)], True),
    ("slot", "black_trim", "nose", [(0.0, 0.585), (0.480, 0.585, 0.015), (0.480, 0.625, 0.015), (0.0, 0.625)], False),
    ("bumper_front", "black_trim", "nose", [(0.0, 0.345), (0.790, 0.345, 0.03), (0.790, 0.525, 0.02), (0.0, 0.525)], False),
    ("badge", "chrome", "nose", [(-0.035, 0.665, 0.008), (0.035, 0.665, 0.008), (0.024, 0.692, 0.008), (-0.024, 0.692, 0.008)], True),
    ("plate_front", "plate", "nose", [(-0.165, 0.352), (0.165, 0.352), (0.165, 0.517), (-0.165, 0.517)], True),
    ("trunk", "gap", "tail", [(0.0, 0.575), (0.665, 0.575, 0.02), (0.665, 0.700)], False),
    ("glass_rear", "glass", "tail", [(0.0, 0.925), (0.610, 0.925, 0.03), (0.545, 1.270, 0.03), (0.0, 1.292)], False),
    ("taillight", "light_rear", "tail", [(0.415, 0.585, 0.015), (0.740, 0.585, 0.03), (0.740, 0.690, 0.03), (0.415, 0.690, 0.015)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.430, 0.655, 0.008), (0.728, 0.655, 0.008), (0.728, 0.682, 0.008), (0.430, 0.682, 0.008)], True),
    ("reverse_light", "plate", "tail", [(0.430, 0.595, 0.008), (0.510, 0.595, 0.008), (0.510, 0.645, 0.008), (0.430, 0.645, 0.008)], True),
    ("bumper_rear", "black_trim", "tail", [(0.0, 0.355), (0.785, 0.355, 0.03), (0.785, 0.535, 0.02), (0.0, 0.535)], False),
    ("plate_rear", "plate", "tail", [(-0.165, 0.362), (0.165, 0.362), (0.165, 0.527), (-0.165, 0.527)], True),
]
MIRROR_KIND = "black_trim"
MIRROR = (0.850, 0.640, 0.925, (0.075, 0.035, 0.050))
EXHAUST = [(0.50, 0.235, 0.018)]
WHEEL = {"rim": 0.615, "spokes": 0, "holes": (10, 0.74, 0.085), "cap": 0.34, "nuts": 4, "rings": (0.92, 0.56)}
DRIVER = {"x": 0.345, "hip": (-0.060, 0.430), "eye": (-0.150, 1.105), "pedal": (0.760, 0.290), "steering_wheel": (0.330, 0.800)}
COLORS = [("Ferry White", "#E6E3D6"), ("Persimmon Rust", "#A8492C"), ("Dusk Teal", "#3F6266")]
# x, y, z of the moving panels, right side
PIVOTS = {"door_R": (0.765, 0.770, 0.55), "door_rear_R": (0.765, -0.320, 0.55), "hood": (0, 0.935, 0.870), "trunk": (0, -1.480, 0.771), "bumper_front": (0, 1.800, 0.44), "bumper_rear": (0, -1.950, 0.44)}
