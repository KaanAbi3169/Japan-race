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
    return w + np.maximum(flare(y, z, AXLE, ARCH_FRONT, 0.020, 0.055), flare(y, z, -AXLE, ARCH_REAR, 0.020, 0.055))


def top_z(x, y):
    x = np.abs(x)
    z = TOP(y) - 0.030 * (x / 0.85) ** 2 - 0.012 * (x / 0.85) ** 6
    hood = step(0.72, 0.95, y) * step(2.36, 2.15, y)
    return z + hood * 0.030 * bump(np.maximum(np.abs(x - 0.36) - 0.045, 0), 0.040)  # twin ridges


def nose_y(x, z):
    x = np.abs(x)
    cx, cz, w, h, proud = LAMP_BOX
    lamp = step(w + 0.003, w - 0.003, np.abs(x - cx)) * step(h + 0.003, h - 0.003, np.abs(z - cz))
    return NOSE_P(z) - 0.045 * (x / 0.8) ** 2 - 0.028 * (x / 0.9) ** 10 + proud * lamp


def tail_y(x, z):
    x = np.abs(x)
    return -(TAIL_P(z) - 0.035 * (x / 0.8) ** 2 - 0.028 * (x / 0.9) ** 10)


def body(x, y, z):
    return hull(x - side_x(y, z), z - top_z(x, y), (y - nose_y(x, z)) * 0.97, (tail_y(x, z) - y) * 0.98, 0.085, 0.045, 0.045)


def greenhouse(x, y, z):
    f = cabin(x, y, z, BELT_W, 0.98, 0.42, 0.50, ROOF, 0.030, SCREEN, REAR, 0.085, 0.07, 0.03, 0.02)
    return np.maximum(f, -2.47 - y)


def skin(x, y, z):
    return smin(body(x, y, z), greenhouse(x, y, z), 0.018)


SKIN = Skin(skin, front=1.75, rear=-2.00)

UNDER = [(2.33, 0.205), (1.85, 0.180), (-1.85, 0.195), (-2.52, 0.275)]
FEATURES = [
    ("door_R", "gap", "side", [(0.700, 0.985, 0.02), (0.700, 0.250, 0.05), (-0.690, 0.250, 0.05), (-0.690, 0.985, 0.02)], False),
    ("bumper_front", "gap", "side", [(2.250, 0.600), (1.812, 0.600)], False),
    ("bumper_rear", "gap", "side", [(-1.812, 0.560), (-2.500, 0.560)], False),
    ("rail", "crease", "side", [(2.20, float(RAIL(2.20))), (0.0, float(RAIL(0.0))), (-2.42, float(RAIL(-2.42)))], False),
    ("field", "crease", "side", [(0.868, 0.782, 0.03), (-0.868, 0.782, 0.03), (-0.868, 0.348, 0.03), (0.868, 0.348, 0.03)], True),
    ("glass_door_R", "glass", "side", [(0.500, 1.045, 0.015), (0.175, 1.290, 0.04), (-0.640, 1.302, 0.02), (-0.640, 1.045, 0.015)], True),
    ("handle", "black_trim", "side", [(-0.430, 0.880, 0.01), (-0.640, 0.880, 0.01), (-0.640, 0.840, 0.01), (-0.430, 0.840, 0.01)], True),
    ("stake_pocket_1", "black_trim", "side", [(-0.960, 0.905, 0.01), (-1.080, 0.906, 0.01), (-1.080, 0.878, 0.01), (-0.960, 0.877, 0.01)], True),
    ("stake_pocket_2", "black_trim", "side", [(-1.860, 0.917, 0.01), (-1.980, 0.918, 0.01), (-1.980, 0.890, 0.01), (-1.860, 0.889, 0.01)], True),
    ("filler", "gap", "side", [(-1.330, 0.880, 0.02), (-1.330, 0.810, 0.02), (-1.430, 0.810, 0.02), (-1.430, 0.880, 0.02)], True),
    ("hood", "gap", "top", [(0.0, 2.230), (0.760, 2.195, 0.03), (0.795, 0.735)], False),
    ("ridge_out", "crease", "top", [(0.440, 2.16), (0.440, 0.90)], False),
    ("ridge_in", "crease", "top", [(0.280, 2.16), (0.280, 0.90)], False),
    ("trunk", "gap", "top", [(0.0, -1.880), (0.600, -1.860, 0.04), (0.640, -2.440)], False),
    ("glass_rear", "glass", "top", [(0.0, -0.900), (0.500, -0.930, 0.05), (0.540, -1.820, 0.04), (0.0, -1.840)], False),
    ("glass_windshield", "glass", "nose", [(0.0, 1.060), (0.700, 1.060, 0.03), (0.590, 1.300, 0.04), (0.0, 1.338)], False),
    ("grille", "black_trim", "nose", [(0.0, 0.660), (0.620, 0.660, 0.015), (0.620, 0.840, 0.015), (0.0, 0.840)], False),
    ("lamp_box", "metal_dark", "nose", [(0.732, 0.642, 0.006), (0.828, 0.642, 0.006), (0.828, 0.858, 0.006), (0.732, 0.858, 0.006)], True),
    *((f"lamp_bolt_{i}", "chrome", "nose", [(0.780 + dx + 0.006 * np.cos(a), 0.750 + dz + 0.006 * np.sin(a)) for a in np.linspace(0, 2 * np.pi, 7)[:-1]], True) for i, (dx, dz) in enumerate(((-0.036, 0.096), (0.036, 0.096), (-0.036, -0.096), (0.036, -0.096)))),
    ("headlight", "light_front", "nose", [(0.744, 0.712, 0.008), (0.816, 0.712, 0.008), (0.816, 0.834, 0.008), (0.744, 0.834, 0.008)], True),
    ("indicator_front", "light_indicator", "nose", [(0.744, 0.667, 0.006), (0.816, 0.667, 0.006), (0.816, 0.702, 0.006), (0.744, 0.702, 0.006)], True),
    ("crossbar", "metal_dark", "nose", [(0.0, 0.742), (0.600, 0.742, 0.004), (0.600, 0.758, 0.004), (0.0, 0.758)], False),
    ("bumper_bar", "gap", "nose", [(0.0, 0.600), (0.860, 0.600)], False),
    ("intake", "black_trim", "nose", [(0.0, 0.270), (0.560, 0.270, 0.02), (0.560, 0.400, 0.02), (0.0, 0.400)], False),
    ("tow_eye", "metal_dark", "nose", [(0.660, 0.300, 0.015), (0.760, 0.300, 0.015), (0.760, 0.400, 0.015), (0.660, 0.400, 0.015)], True),
    ("plate_front", "plate", "nose", [(-0.165, 0.420), (0.165, 0.420), (0.165, 0.585), (-0.165, 0.585)], True),
    ("tailgate", "gap", "tail", [(0.0, 0.585), (0.690, 0.585, 0.03), (0.690, 1.085)], False),
    ("tail_field", "crease", "tail", [(0.0, 0.640), (0.630, 0.640, 0.03), (0.630, 1.040, 0.03), (0.0, 1.040)], False),
    ("taillight", "light_rear", "tail", [(0.735, 0.690, 0.015), (0.835, 0.690, 0.015), (0.835, 0.965, 0.015), (0.735, 0.965, 0.015)], True),
    ("indicator_rear", "light_indicator", "tail", [(0.755, 0.790, 0.008), (0.815, 0.790, 0.008), (0.815, 0.850, 0.008), (0.755, 0.850, 0.008)], True),
    ("reverse_light", "plate", "tail", [(0.755, 0.710, 0.008), (0.815, 0.710, 0.008), (0.815, 0.765, 0.008), (0.755, 0.765, 0.008)], True),
    ("skirt_rear", "black_trim", "tail", [(0.0, 0.285), (0.820, 0.285, 0.03), (0.820, 0.370, 0.02), (0.0, 0.370)], False),
    ("plate_rear", "plate", "tail", [(-0.165, 0.385), (0.165, 0.385), (0.165, 0.550), (-0.165, 0.550)], True),
]
MIRROR = (1.005, 0.520, 1.045, (0.090, 0.055, 0.075))
EXHAUST = [(-0.62, 0.320, 0.046), (0.62, 0.320, 0.046)]
WHEEL = {"rim": 0.665, "spokes": 5, "width": (0.40, 0.33), "pair": 0.0, "reach": (0.25, 0.86), "nuts": 6, "rings": (0.90, 0.95)}
DRIVER = {"x": 0.390, "hip": (-0.340, 0.390), "eye": (-0.460, 1.095), "pedal": (0.600, 0.250), "steering_wheel": (0.070, 0.800)}
COLORS = [("Dry Lake Ochre", "#B9772E"), ("Barn Blue", "#2E4A66"), ("Primer Black", "#25272A")]
# x, y, z of the moving panels, right side
PIVOTS = {"door_R": (0.885, 0.670, 0.60), "hood": (0, 0.735, 0.995), "trunk": (0, -1.870, 1.243), "bumper_front": (0, 2.050, 0.42), "bumper_rear": (0, -2.200, 0.40)}
