"""Implicit outer surface of a car body.

The skin is the zero set of F(x, y, z): a smooth intersection of height fields (side, top, nose, tail) for the lower
body, united with a second smooth intersection for the greenhouse. Every panel, lamp and window is a cut-out of this one
surface, so highlights run across the panel gaps the way they do on stamped sheet metal. Normals come from the gradient
of F and therefore do not depend on the triangulation.

Modelling frame: x right, y forward, z up, metres, origin on the ground midway between the axles.
"""

import numpy as np


class Spline:
    """Natural cubic spline (C2) with linear extrapolation."""

    def __init__(self, points):
        p = np.array(sorted(map(tuple, points)), float)
        self.x, self.y = p[:, 0], p[:, 1]
        n = len(p)
        h = np.diff(self.x)
        a = np.eye(n)
        r = np.zeros(n)
        for i in range(1, n - 1):
            a[i, i - 1 : i + 2] = h[i - 1], 2 * (h[i - 1] + h[i]), h[i]
            r[i] = 6 * ((self.y[i + 1] - self.y[i]) / h[i] - (self.y[i] - self.y[i - 1]) / h[i - 1])
        self.m = np.linalg.solve(a, r)
        self.h = h
        self.s0 = (self.y[1] - self.y[0]) / h[0] - h[0] * self.m[1] / 6
        self.s1 = (self.y[-1] - self.y[-2]) / h[-1] + h[-1] * self.m[-2] / 6

    def __call__(self, q):
        q = np.asarray(q, float)
        c = np.clip(q, self.x[0], self.x[-1])
        i = np.clip(np.searchsorted(self.x, c) - 1, 0, len(self.h) - 1)
        h = self.h[i]
        a = (self.x[i + 1] - c) / h
        b = (c - self.x[i]) / h
        v = a * self.y[i] + b * self.y[i + 1] + ((a**3 - a) * self.m[i] + (b**3 - b) * self.m[i + 1]) * h * h / 6
        return v + np.minimum(q - self.x[0], 0) * self.s0 + np.maximum(q - self.x[-1], 0) * self.s1


def smax(a, b, k):
    """Smooth maximum (C2), k is about twice the fillet radius for perpendicular faces."""
    h = np.maximum(k - np.abs(a - b), 0) / k
    return np.maximum(a, b) + h**3 * k / 6


def smin(a, b, k):
    return -smax(-a, -b, k)


def step(e0, e1, v):
    """Quintic smoothstep, C2."""
    t = np.clip((v - e0) / (e1 - e0), 0, 1)
    return t * t * t * (t * (t * 6 - 15) + 10)


def ridge(d, up, down, soft):
    """Crisp fold: 1 on the line, decaying with length `up` above and `down` below; `soft` rounds the edge."""
    s = np.sqrt(d * d + soft * soft) - soft
    length = down + (up - down) * step(-soft, soft, d)
    return np.exp(-s / length)


class Skin:
    """Projection domain and ray casting on top of an implicit function."""

    TILT = 0.45  # rays climb outwards, so sides, shoulders and roof are all visible from one direction

    def __init__(self, func, cx=0.30, front=1.55, rear=-1.60, radius=0.55):
        self.F = func
        self.cx, self.front, self.rear, self.R = cx, front, rear, radius

    # -- domain ------------------------------------------------------------------------------------------------------
    def to_domain(self, p):
        """3D points -> unrolled (t, w)."""
        p = np.atleast_2d(p)
        x, y, z = p[:, 0], p[:, 1], p[:, 2]
        t, rho = y.copy(), x - self.cx
        for cy, sign in ((self.front, 1.0), (self.rear, -1.0)):
            m = (y - cy) * sign > 0
            dy = (y - cy) * sign
            corner = m & (x > self.cx)
            th = np.arctan2(dy, x - self.cx)
            t = np.where(corner, cy + sign * self.R * th, t)
            rho = np.where(corner, np.hypot(dy, x - self.cx), rho)
            face = m & (x <= self.cx)
            t = np.where(face, cy + sign * (self.R * np.pi / 2 + self.cx - x), t)
            rho = np.where(face, dy, rho)
        return np.stack([t, z - rho * self.TILT], 1)

    def rays(self, q):
        t, w = q[:, 0], q[:, 1]
        o = np.stack([np.full_like(t, self.cx), t, w], 1)
        d = np.zeros_like(o)
        d[:, 0] = 1
        q90 = self.R * np.pi / 2
        for cy, sign in ((self.front, 1.0), (self.rear, -1.0)):
            a = (t - cy) * sign
            m = a > 0
            th = np.clip(a / self.R, 0, np.pi / 2)
            o[m, 1] = cy
            d[m, 0] = np.cos(th[m])
            d[m, 1] = sign * np.sin(th[m])
            f = a > q90
            o[f, 0] = self.cx - (a[f] - q90)
        d[:, 2] = self.TILT
        return o, d

    def lift(self, q):
        """Unrolled domain -> surface."""
        q = np.atleast_2d(np.asarray(q, float))
        o, d = self.rays(q)
        return self.cast(o, d, 1.3, -0.5)

    def ring(self, t, z):
        """Surface point at unrolled position t and true height z (horizontal ray)."""
        t, z = np.broadcast_arrays(np.atleast_1d(np.asarray(t, float)), np.atleast_1d(np.asarray(z, float)))
        o, d = self.rays(np.stack([t, z], 1))
        d[:, 2] = 0
        return self.cast(o, d, 1.3, -0.2)

    # -- casting -----------------------------------------------------------------------------------------------------
    def cast(self, o, d, far, near, steps=150):
        """First hit when travelling from o + far*d towards o + near*d."""
        n = len(o)
        hit = np.full(n, np.nan)
        s = np.linspace(far, near, steps)
        prev = self.F(*(o + d * s[0]).T)
        lo, hi = np.full(n, np.nan), np.full(n, np.nan)
        left, oo, dd = np.arange(n), o, d  # rays still under way
        for i in range(1, steps):
            if not len(left):
                break
            cur = self.F(*(oo + dd * s[i]).T)
            m = (prev > 0) & (cur <= 0)
            if m.any():
                lo[left[m]], hi[left[m]] = s[i], s[i - 1]
                left, oo, dd, cur = left[~m], oo[~m], dd[~m], cur[~m]
            prev = cur
        ok = ~np.isnan(lo)
        a, b = lo[ok], hi[ok]
        oo, dd = o[ok], d[ok]
        for _ in range(34):
            m = 0.5 * (a + b)
            inside = self.F(*(oo + dd * m[:, None]).T) <= 0
            a = np.where(inside, m, a)
            b = np.where(inside, b, m)
        hit[ok] = 0.5 * (a + b)
        return o + d * hit[:, None]

    def _axis(self, a, b, axis, sign, far, near):
        a, b = np.broadcast_arrays(np.atleast_1d(np.asarray(a, float)), np.atleast_1d(np.asarray(b, float)))
        o = np.zeros((len(a), 3))
        d = np.zeros((len(a), 3))
        others = [i for i in range(3) if i != axis]
        o[:, others[0]], o[:, others[1]] = a, b
        d[:, axis] = sign
        return self.cast(o, d, far, near)

    def side(self, y, z):
        return self._axis(y, z, 0, 1.0, 1.2, 0.0)

    def nose(self, x, z):
        return self._axis(x, z, 1, 1.0, 2.6, 0.5)

    def tail(self, x, z):
        return self._axis(x, z, 1, -1.0, 2.6, 0.5)

    def top(self, x, y):
        return self._axis(x, y, 2, 1.0, 1.6, 0.0)

    def normal(self, p, e=4e-4):
        p = np.atleast_2d(p)
        x, y, z = p.T
        # The skin is mirrored, so evaluating with |x| keeps the gradient at x = 0 vertical.
        f = lambda a, b, c: self.F(np.abs(a), b, c)
        g = np.stack(
            [
                f(x + e, y, z) - f(x - e, y, z),
                f(x, y + e, z) - f(x, y - e, z),
                f(x, y, z + e) - f(x, y, z - e),
            ],
            1,
        )
        return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-12)
