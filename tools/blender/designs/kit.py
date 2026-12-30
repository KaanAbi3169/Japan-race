"""Shared shape functions of the design files. Pure numpy.

Frame as in carkit.surface: x right, y forward, z up, metres, origin on the ground midway between the axles.
Every function below returns a signed value close to a distance: negative inside, positive outside.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from carkit import surface  # noqa: E402
from carkit.surface import Spline, ridge, smax, smin, step  # noqa: E402,F401


class Skin(surface.Skin):
    """carkit starts its rays 2.6 m from the origin; the long cars end behind that point."""

    def nose(self, x, z):
        return self._axis(x, z, 1, 1.0, 2.9, -0.8)

    def tail(self, x, z):
        return self._axis(x, z, 1, -1.0, 2.9, -0.8)


def bump(d, width):
    """Soft round swelling, 1 at d = 0."""
    return np.exp(-((d / width) ** 2))


def pane(y, z, y0, z0, degrees, facing=1):
    """Tilted flat face through (y0, z0). `degrees` is measured from the horizontal; facing 1 = front, -1 = rear."""
    a = np.radians(degrees)
    return facing * (y - y0) * np.sin(a) + (z - z0) * np.cos(a)


def arch_radius(angle, a, b, n):
    """Radius of a wheel opening with half width a, height b and squareness n (2 = circle, 4 = almost square)."""
    return (np.abs(np.cos(angle) / a) ** n + np.abs(np.sin(angle) / b) ** n) ** (-1.0 / n)


def arch_line(wy, arch, sill, count=60):
    """Opening from the front sill corner over the top to the rear sill corner, points (y, z)."""
    cz, a, b, n = arch
    t = np.linspace(-0.6, np.pi + 0.6, 400)
    r = arch_radius(t, a, b, n)
    p = np.stack([wy + r * np.cos(t), cz + r * np.sin(t)], 1)
    p = p[p[:, 1] >= sill]
    return p[np.linspace(0, len(p) - 1, count).astype(int)]


def flare(y, z, wy, arch, amount, reach=0.13):
    """Outward swelling around a wheel opening, full at the lip, zero at `reach` from it."""
    cz, a, b, n = arch
    t = np.arctan2(z - cz, y - wy)
    d = np.hypot(y - wy, z - cz) - arch_radius(t, a, b, n)
    return amount * step(reach, 0.012, d)


def tire_section(r, radius, width):
    """Half width of the drawn tire at radius r: widest at 85 % of the radius, rounded shoulder above."""
    return width / 2 * (1 - 0.12 * np.clip((r / radius - 0.85) / 0.15, 0, 1) ** 2)


def box(x, y, z, centre, half, k):
    """Rounded box; x is expected to be the absolute value for mirrored parts."""
    dx, dy, dz = (np.abs(v - c) - h for v, c, h in zip((x, y, z), centre, half))
    return smax(smax(dx, dy, k), dz, k)


def cabin(x, y, z, belt, z0, lean, curve, roof, crown, screen, rear, k_roof, k_screen, k_rear, bow=0.18):
    """Greenhouse: sides leaning in above z0, crowned roof, flat screens (y, z, degrees) bent by `bow`.

    screen or rear may be None when the roof line itself runs down to the body (single arc).
    """
    x = np.abs(x)
    h = np.maximum(z - z0, -0.05)
    f = (x - (belt(y) - lean * h - curve * h * np.abs(h))) * 0.93
    slope = (roof(y + 0.01) - roof(y - 0.01)) / 0.02
    f = smax(f, (z - roof(y) + crown * (x / 0.55) ** 2) / np.sqrt(1 + slope**2), k_roof)
    if screen:
        f = smax(f, pane(y + bow * x**2, z, *screen), k_screen)
    if rear:
        f = smax(f, pane(y - bow * x**2, z, *rear, facing=-1), k_rear)
    return np.maximum(f, z0 - 0.12 - z)


def hull(side, top, nose, tail, k_nose, k_tail, k_top):
    """Lower body from the four signed faces."""
    return smax(smax(smax(side, nose, k_nose), tail, k_tail), top, k_top)


def path(points, closed=False, step_=0.012):
    """Polyline with optional corner radii (a, b, r), resampled for lifting onto the skin."""
    pts = [np.array(p[:2], float) for p in points]
    rad = [p[2] if len(p) > 2 else 0 for p in points]
    n = len(pts)
    out = []
    for i, (p, r) in enumerate(zip(pts, rad)):
        if r <= 0 or (not closed and i in (0, n - 1)):
            out.append(p)
            continue
        a, b = pts[i - 1] - p, pts[(i + 1) % n] - p
        la, lb = np.linalg.norm(a), np.linalg.norm(b)
        r = min(r, la * 0.49, lb * 0.49)
        a, b = p + a / la * r, p + b / lb * r
        out += [(1 - t) ** 2 * a + 2 * t * (1 - t) * p + t * t * b for t in np.linspace(0, 1, 7)]
    if closed:
        out.append(out[0])
    out = np.array(out)
    fine = [out[:1]]
    for a, b in zip(out[:-1], out[1:]):
        m = max(int(np.linalg.norm(b - a) / step_), 1)
        fine.append(a + (b - a) * np.linspace(0, 1, m + 1)[1:, None])
    return np.concatenate(fine)
