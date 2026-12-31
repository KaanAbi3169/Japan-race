"""Draws the design sheets from the numbers. Needs numpy and Pillow, no Blender.

    python tools/blender/designs/sheet.py [id ... | lineup]
"""

import importlib
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from designs.check import CARS  # noqa: E402
from designs.kit import arch_line, path  # noqa: E402

OUT = os.path.join(HERE, "..", "..", "..", "docs", "vehicle-design", "cars")
AA = 2  # drawn at twice the size
PAPER, INK, SOFT = (244, 243, 238), (28, 32, 38), (120, 126, 132)
FILL = {
    "glass": (70, 84, 96), "black_trim": (44, 46, 50), "light_front": (250, 248, 225), "light_rear": (200, 44, 40),
    "light_indicator": (240, 160, 40), "chrome": (176, 180, 184), "metal_dark": (100, 104, 108), "plate": (250, 250, 250),
}


def font(size, bold=False):
    for f in (f"/usr/share/fonts/truetype/dejavu/DejaVuSans{'-Bold' if bold else ''}.ttf",):
        if os.path.exists(f):
            return ImageFont.truetype(f, size)
    return ImageFont.load_default(size)


def under(d, y):
    p = np.array(sorted(d.UNDER))
    return np.interp(y, p[:, 0], p[:, 1])


class View:
    """Orthographic view. axes: horizontal, vertical, depth as (index, sign); depth sign points at the viewer."""

    KINDS = {"side": ((1, 1), (2, 1), (0, 1)), "nose": ((0, -1), (2, 1), (1, 1)), "tail": ((0, 1), (2, 1), (1, -1)), "top": ((1, 1), (0, 1), (2, 1))}

    def __init__(self, d, kind, scale):
        self.d, self.kind, self.s = d, kind, scale * AA
        self.h, self.v, self.w = self.KINDS[kind]
        self.bounds = {0: (-d.WIDTH / 2 - 0.20, d.WIDTH / 2 + 0.20), 1: (d.TAIL - 0.08, d.NOSE + 0.08), 2: (-0.02, d.HEIGHT + 0.08)}
        self.a = self.span(self.h)
        self.b = self.span(self.v)
        self.size = (int((self.a[1] - self.a[0]) * self.s), int((self.b[1] - self.b[0]) * self.s))

    def span(self, axis):
        i, sign = axis
        lo, hi = self.bounds[i]
        return (lo, hi) if sign > 0 else (-hi, -lo)

    def px(self, p):
        """3D points or (h, v) pairs -> pixels inside the view."""
        p = np.atleast_2d(np.asarray(p, float))
        if p.shape[1] == 3:
            p = np.stack([p[:, self.h[0]] * self.h[1], p[:, self.v[0]] * self.v[1]], 1)
        return [((a - self.a[0]) * self.s, (self.b[1] - b) * self.s) for a, b in p]

    def raster(self, step_=0.0075):
        """Depth and normal shading by walking slices from the viewer into the car."""
        a = np.arange(self.a[0], self.a[1], step_)
        b = np.arange(self.b[1], self.b[0], -step_)
        aa, bb = np.meshgrid(a, b)
        lo, hi = self.span(self.w)
        stop = 0.0 if self.kind == "side" else lo
        depth = np.full(aa.size, np.nan)
        open_, prev, dz = np.arange(aa.size), None, getattr(self.d, "SLICE", 0.024)
        flat = {self.h[0]: aa.ravel() * self.h[1], self.v[0]: bb.ravel() * self.v[1]}
        for w in np.arange(hi, stop, -dz):
            q = [flat[i][open_] if i in flat else np.full(len(open_), w * self.w[1]) for i in range(3)]
            f = np.maximum(self.d.skin(np.abs(q[0]), q[1], q[2]), under(self.d, q[1]) - q[2])
            if prev is not None:
                m = f <= 0
                depth[open_[m]] = w + dz * (-f[m]) / (prev[m] - f[m])
                open_, f = open_[~m], f[~m]
            prev = f
        depth = depth.reshape(aa.shape)
        mask = ~np.isnan(depth)
        gy, gx = np.gradient(np.where(mask, depth, np.nan), step_)
        n = np.stack([-gx, gy, np.ones_like(gx)], -1)
        n /= np.linalg.norm(n, axis=-1, keepdims=True)
        light = np.array([-0.35, 0.65, 0.67])
        shade = np.clip(np.nan_to_num(n @ light, nan=0.35), 0, 1)
        jump = np.nan_to_num(np.hypot(gx, gy), nan=0) > 9
        self.mask, self.depth, self.step = mask, depth, step_
        img = np.ones((*mask.shape, 3)) * PAPER
        tone = np.array([212, 217, 222])
        shade = np.asarray(Image.fromarray((shade * 255).astype("uint8")).filter(ImageFilter.MedianFilter(3))) / 255.0
        img[mask] = (tone * (0.50 + 0.50 * shade[..., None]))[mask]
        for _ in range(3):
            for axis in (0, 1):
                for shift in (1, -1):
                    grown, src = np.roll(mask, shift, axis), np.roll(img, shift, axis)
                    new = grown & ~mask
                    img[new], mask = src[new], mask | new
        im = Image.fromarray(img.astype("uint8")).resize(self.size, Image.BICUBIC)
        m = Image.fromarray((self.mask * 255).astype("uint8")).filter(ImageFilter.GaussianBlur(1.3)).resize(self.size, Image.BICUBIC)
        m = np.asarray(m) > 127
        j = np.asarray(Image.fromarray((jump & self.mask).astype("uint8") * 255).resize(self.size, Image.BILINEAR)) > 140
        px = np.asarray(im).copy()
        px[~m] = PAPER
        px[j & m] = (70, 74, 80)
        edge = np.zeros_like(m)
        for sh in ((0, 1), (0, -1), (1, 0), (-1, 0), (0, 2), (0, -2), (2, 0), (-2, 0)):
            edge |= m & ~np.roll(m, sh, (0, 1))
        px[edge] = INK
        return Image.fromarray(px)

    def visible(self, p, stands_free=False):
        """stands_free: beside the skin as well, where nothing lies behind the point."""
        i = ((np.array([self.b[1] - p[:, self.v[0]] * self.v[1]]) / self.step)[0]).astype(int)
        j = ((p[:, self.h[0]] * self.h[1] - self.a[0]) / self.step).astype(int)
        ok = (i >= 0) & (j >= 0) & (i < self.mask.shape[0]) & (j < self.mask.shape[1])
        i, j = np.clip(i, 0, self.mask.shape[0] - 1), np.clip(j, 0, self.mask.shape[1] - 1)
        # look at the neighbourhood: at grazing angles one pixel changes the depth a lot
        best = np.full(len(p), np.inf)
        for di in (-2, 0, 2):
            for dj in (-2, 0, 2):
                z = self.depth[np.clip(i + di, 0, self.mask.shape[0] - 1), np.clip(j + dj, 0, self.mask.shape[1] - 1)]
                best = np.fmin(best, z)
        near = p[:, self.w[0]] * self.w[1]
        return (near > best - 0.03) | ~np.isfinite(best) if stands_free else ok & (near > best - 0.03)


def lifted(d):
    """Features on the skin as 3D lines, both sides where they are mirrored."""
    out = []
    for name, kind, face, pts, closed in d.FEATURES:
        if closed == "omit":
            continue
        q = path(pts, bool(closed))
        p = getattr(d.SKIN, face)(q[:, 0], q[:, 1])
        good = ~np.isnan(p).any(1)
        p = p[good]
        if len(p) < 2:
            print("  feature misses the skin:", name)
            continue
        first, last = pts[0], pts[-1]
        half = not closed and face != "side" and abs(first[0]) < 1e-9 and abs(last[0]) < 1e-9
        if half:  # outline crosses the centre line, close it with its mirror image
            out.append((name, kind, np.concatenate([p, p[::-1] * [-1, 1, 1]]), True))
        elif not closed and face != "side" and abs(first[0]) < 1e-9:
            out.append((name, kind, np.concatenate([p[::-1], p * [-1, 1, 1]]), False))
        else:
            out.append((name, kind, p, bool(closed)))
            if closed != "single" and (p[:, 0].min() > 0.02 or face == "ring"):
                out.append((name, kind, p * [-1, 1, 1], bool(closed)))
    return out


def rot(points, a):
    c, s = np.cos(a), np.sin(a)
    return points @ np.array([[c, s], [-s, c]])


def wheel_side(dr, view, d, hub, tire, w):
    r = tire[0]
    c = np.array(hub)
    disc = lambda q, fill, line=INK, width=2: dr.polygon(view.px(c + circle(q)), fill=fill, outline=line, width=width)
    rim = r * w["rim"]
    disc(r, (52, 54, 58))
    disc(rim, (206, 209, 212))
    disc(rim * 0.93, (96, 100, 106), SOFT, 1)
    if w.get("holes"):
        disc(rim * 0.93, (190, 194, 198), SOFT, 1)
        n, at, hole = w["holes"]
        for k in range(n):
            a = 2 * np.pi * k / n
            dr.polygon(view.px(c + rim * at * np.array([np.cos(a), np.sin(a)]) + circle(rim * hole)), fill=(60, 62, 66))
        disc(rim * w["cap"], (214, 217, 220), SOFT, 2)
    n = w["spokes"]
    for k in range(n):
        for off in (w["pair"], -w["pair"]) if w["pair"] else (0,):
            a0, a1 = w["reach"]
            wa, wb = w["width"]
            sweep = w.get("sweep", 0)
            t = np.linspace(0, 1, 9)
            mid = np.stack([rim * (a0 + (a1 - a0) * t), rim * sweep * t**1.6], 1)
            half = rim * (wa + (wb - wa) * t) / 2
            shape = np.concatenate([mid + np.stack([0 * t, half], 1), (mid - np.stack([0 * t, half], 1))[::-1]])
            dr.polygon(view.px(c + rot(shape, np.pi / 2 + off + 2 * np.pi * k / n)), fill=(198, 202, 206), outline=(90, 94, 98))
    if n:
        disc(rim * 0.26, (190, 194, 198), SOFT, 2)
    for k in range(w["nuts"] if w["nuts"] > 1 else 0):
        a = np.pi / 2 + 2 * np.pi * (k + 0.5) / w["nuts"]
        dr.polygon(view.px(c + rim * 0.155 * np.array([np.cos(a), np.sin(a)]) + circle(rim * 0.032)), fill=(70, 72, 76))
    disc(rim * 0.075, (120, 124, 128), SOFT, 1)


def circle(r, n=72, z=None):
    a = np.linspace(0, 2 * np.pi, n, endpoint=False)
    return np.stack([r * np.cos(a), r * (z or 1) * np.sin(a)], 1)


def draw(d, kind, scale, notes=False):
    v = View(d, kind, scale)
    im = v.raster()
    dr = ImageDraw.Draw(im)
    axles = ((d.AXLE, d.TRACK_F, d.TIRE_FRONT, d.ARCH_FRONT), (-d.AXLE, d.TRACK_R, d.TIRE_REAR, d.ARCH_REAR))
    if kind == "side":
        for wy, _, tire, arch in axles:
            if arch:
                p = arch_line(wy, arch, max(d.SILL_Z - 0.06, 0.05))
                dr.polygon(v.px(p), fill=(30, 32, 36))
                dr.line(v.px(p), fill=INK, width=3)
    for name, fkind, p, closed in lifted(d):
        ok = v.visible(p)
        if name == "number_roundel" and kind != "side":
            continue
        if ok.mean() < 0.15:
            continue
        if closed and fkind in FILL and ok.mean() > 0.5:
            dr.polygon(v.px(p), fill=FILL[fkind], outline=INK, width=2)
        elif closed and fkind == "paint":
            dr.polygon(v.px(p), fill=(170, 175, 180), outline=INK, width=2)
        else:
            color = SOFT if fkind == "crease" else INK
            seg = np.concatenate([p, p[:1]]) if closed else p
            vis = np.concatenate([ok, ok[:1]]) if closed else ok
            q = v.px(seg)
            for a, b, m, n in zip(q[:-1], q[1:], vis[:-1], vis[1:]):
                if m and n:
                    dr.line([a, b], fill=color, width=2 if fkind == "crease" else 3)
    for a, b in getattr(d, "RODS", ()):  # suspension arms in the open
        for s in (1, -1):
            if kind in ("nose", "top"):
                dr.line(v.px(np.array([a, b]) * [s, 1, 1]), fill=(74, 78, 84), width=6)
    # mirrors, exhausts
    mx, my, mz, half = d.MIRROR
    hh, hv = half[v.h[0]], half[v.v[0]]
    for s in (1, -1):
        c = np.array([s * mx, my, mz])
        if kind == "side" and s < 0:
            continue
        e = circle(1.0, 40)
        e = np.sign(e) * np.abs(e) ** 0.75 * [hh, hv]
        base = np.array([c[v.h[0]] * v.h[1], c[v.v[0]] * v.v[1]])
        for a, b in getattr(d, "STALKS", ()):
            line = (np.array(a) + (np.array(b) - a) * np.linspace(0, 1, 60)[:, None]) * [s, 1, 1]
            line = line[v.visible(line, True)]  # from behind the stern hides its lower part
            if len(line) > 1:
                dr.line(v.px(line[[0, -1]]), fill=INK, width=6)
        dr.polygon(v.px(base + e), fill=FILL.get(getattr(d, "MIRROR_KIND", ""), (186, 192, 198)), outline=INK, width=3)
    if hasattr(d, "PLATE_FRONT") and kind != "tail":  # plate beside the bow, not on the skin
        dr.polygon(v.px(np.array(d.PLATE_FRONT)), fill=FILL["plate"], outline=INK, width=3)
    if kind == "tail":
        for x, z, r in d.EXHAUST:
            dr.polygon(v.px(np.array([x, z]) + circle(r)), fill=(178, 182, 186), outline=INK, width=2)
            dr.polygon(v.px(np.array([x, z]) + circle(r * 0.72)), fill=(24, 26, 28))
    for wy, track, tire, arch in axles:
        if kind == "side":
            wheel_side(dr, v, d, (wy, tire[0]), tire, d.WHEEL)
        elif kind in ("nose", "tail") and (wy > 0) == (kind == "nose"):
            w = getattr(d, "DRAWN_TIRE_" + ("FRONT" if wy > 0 else "REAR"), tire[1])
            for s in (1, -1):
                x = s * track / 2 * v.h[1]
                top = 2 * tire[0] - 0.05 if arch is None else float(under(d, d.NOSE if wy > 0 else d.TAIL))
                q = [(x - w / 2, 0.02), (x - w / 2 + 0.02, 0), (x + w / 2 - 0.02, 0), (x + w / 2, 0.02), (x + w / 2, top), (x - w / 2, top)]
                dr.polygon(v.px(q), fill=(52, 54, 58), outline=INK, width=2)
    if kind in ("side", "nose", "tail"):
        g = v.px([(v.a[0], 0), (v.a[1], 0)])
        dr.line(g, fill=INK, width=2)
    if notes and kind == "side":
        g = d.DRIVER
        r = 0.14 if g.get("helmet") else 0.10
        ey, ez = g["eye"]
        dr.polygon(v.px(np.array([ey - 0.08, ez + 0.015]) + circle(r)), outline=(190, 60, 40), width=3)
        hip, sh = np.array(g["hip"]), np.array([ey - 0.10, ez - 0.22])
        dr.line(v.px([sh, hip, (g["pedal"][0] - 0.38, hip[1] + 0.17), g["pedal"]]), fill=(190, 60, 40), width=3, joint="curve")
        dr.line(v.px([sh, (g["steering_wheel"][0] - 0.05, g["steering_wheel"][1])]), fill=(190, 60, 40), width=3)
    return im, v


def small(im):
    return im.resize((im.size[0] // AA, im.size[1] // AA), Image.LANCZOS)


def sheet(name):
    d = hero() if name == "tsurugane_yoiyami_rs" else importlib.import_module("designs." + name)
    s = 180
    page = Image.new("RGB", (1600, 900), PAPER)
    dr = ImageDraw.Draw(page)
    title = d.__doc__.split(": ")
    dr.text((40, 26), title[0].upper(), INK, font(27, True))
    dr.text((40, 62), title[1].split(". Pure")[0], SOFT, font(17))
    x0, y0 = 28, 100
    im, v = draw(d, "side", s, True)
    side = small(im)
    page.paste(side, (x0, y0))
    base = y0 + int(v.b[1] * s) + 18
    X = lambda y: x0 + (y - v.a[0]) * s

    def dim(a, b, y, text):
        dr.line([(X(a), y), (X(b), y)], INK, 1)
        for q in (a, b):
            dr.line([(X(q), y - 6), (X(q), y + 6)], INK, 1)
        w = dr.textlength(text, font(14))
        m = (X(a) + X(b)) / 2
        dr.rectangle([m - w / 2 - 5, y - 9, m + w / 2 + 5, y + 9], PAPER)
        dr.text((m, y), text, INK, font(14), anchor="mm")

    dim(-d.AXLE, d.AXLE, base, f"wheelbase {d.WHEELBASE:.2f} m")
    dim(d.TAIL, -d.AXLE, base, f"{-d.AXLE - d.TAIL:.3f}")
    dim(d.AXLE, d.NOSE, base, f"{d.NOSE - d.AXLE:.3f}")
    dim(d.TAIL, d.NOSE, base + 28, f"length {d.LENGTH:.2f} m    height {d.HEIGHT:.2f} m")
    im, _ = draw(d, "top", s)
    top = small(im)
    page.paste(top, (x0, base + 52))
    x1 = 1040
    y = 60
    for kind, text in (("nose", "front"), ("tail", "rear")):
        im, v = draw(d, kind, s)
        q = small(im)
        page.paste(q, (x1, y))
        dr.text((x1 + q.size[0] / 2, y + q.size[1] + 12), text, SOFT, font(14), anchor="mm")
        y += q.size[1] + 40
    dr.text((x1 + q.size[0] / 2, y), f"width {d.WIDTH:.2f} m   track {d.TRACK_F:.2f} / {d.TRACK_R:.2f} m", INK, font(14), anchor="mm")
    y += 24
    for i, (label, c) in enumerate(d.COLORS):
        dr.rectangle([x1 + 10, y + i * 34, x1 + 74, y + i * 34 + 26], c, INK)
        dr.text((x1 + 86, y + i * 34 + 13), label + ("  (default)" if i == 0 else ""), INK, font(15), anchor="lm")
    dr.text((40, 880), "REDLINE: JAPAN  -  fictional car, drawn from tools/blender/designs/" + name + ".py  -  red: driver", SOFT, font(13), anchor="lm")
    save(page, name)


def save(page, name):
    for q in (88, 80, 70, 60, 50):
        file = os.path.join(OUT, name + ".webp")
        page.save(file, quality=q, method=6)
        if os.path.getsize(file) < 148_000:
            break
    print(name, os.path.getsize(file) // 1024, "kB")


def hero():
    """The accepted hero car with a few outlines for the line-up; its real shut lines live in exterior.py."""
    d = importlib.import_module("designs.tsurugane_yoiyami_rs")
    d.TIRE_FRONT = d.TIRE_REAR = (d.TIRE_R, d.TIRE_W)
    d.ARCH_FRONT = d.ARCH_REAR = (d.ARCH_Z, d.ARCH_R, d.ARCH_R, 2.0)
    d.SILL_Z = 0.15
    d.UNDER = [(2.2, 0.15), (1.6, 0.13), (-1.7, 0.14), (-2.25, 0.24)]
    d.MIRROR = (0.95, 0.52, 0.94, (0.09, 0.07, 0.055))
    d.EXHAUST = [(0.50, 0.215, 0.040), (0.60, 0.215, 0.040)]
    d.DRIVER = {"x": 0.36, "hip": (-0.42, 0.33), "eye": (-0.40, 1.10), "pedal": (0.62, 0.25), "steering_wheel": (0.20, 0.772)}
    d.COLORS = [("Red, as built", "#B3202A"), ("Foundry Bronze", "#8A6A3F"), ("Night Shift Blue", "#1E2F4F")]
    d.__doc__ = "Tsurugane Yoiyami RS: the accepted hero car, redrawn from its skin, lamps at the rear approximate. Pure"
    d.WHEEL = {"rim": 0.72, "spokes": 8, "width": (0.09, 0.08), "pair": 0.10, "reach": (0.2, 0.94), "nuts": 5, "rings": ()}
    d.FEATURES = [
        ("door", "gap", "side", [(0.68, 0.88, 0.02), (0.68, 0.30, 0.12), (0.55, 0.22, 0.05), (-0.62, 0.22, 0.15), (-0.62, 0.89, 0.02)], False),
        ("glass", "glass", "side", [(0.55, 0.905, 0.02), (0.02, 1.185, 0.10), (-0.56, 1.200, 0.02), (-0.56, 0.915, 0.02)], True),
        ("glass_2", "glass", "side", [(-0.63, 0.915, 0.02), (-0.63, 1.195, 0.03), (-1.13, 0.925, 0.03)], True),
        ("lamp", "light_front", "ring", [(2.27, 0.578), (2.24, 0.640), (1.955, 0.6745), (1.80, 0.700), (1.835, 0.650), (2.10, 0.592)], True),
        ("intake", "black_trim", "ring", [(2.71, 0.205), (2.31, 0.205, 0.02), (2.19, 0.455, 0.03), (2.71, 0.455)], True),
        ("intake_side", "black_trim", "ring", [(2.13, 0.215, 0.02), (1.875, 0.235, 0.02), (1.90, 0.470, 0.02), (1.965, 0.470, 0.02)], True),
        ("slit", "black_trim", "ring", [(2.71, 0.535), (2.36, 0.535, 0.008), (2.325, 0.575, 0.008), (2.71, 0.575)], True),
        ("tail", "black_trim", "tail", [(0.0, 0.640), (0.800, 0.640, 0.02), (0.800, 0.765, 0.02), (0.0, 0.765)], False),
        ("bell", "light_rear", "tail", [(0.360, 0.672), (0.500, 0.690, 0.08), (0.620, 0.735, 0.08), (0.790, 0.655), (0.780, 0.648), (0.620, 0.716, 0.08), (0.500, 0.672, 0.08), (0.360, 0.660)], True),
        ("glass_windshield", "glass", "top", [(0.0, 0.735), (0.660, 0.620, 0.03), (0.545, 0.060, 0.04), (0.0, 0.100)], False),
        ("glass_rear", "glass", "tail", [(0.0, 0.985), (0.560, 0.975, 0.03), (0.500, 1.165, 0.04), (0.0, 1.190)], False),
        ("plate_front", "plate", "nose", [(-0.165, 0.250), (0.165, 0.250), (0.165, 0.415), (-0.165, 0.415)], True),
        ("plate_rear", "plate", "tail", [(-0.165, 0.465), (0.165, 0.465), (0.165, 0.630), (-0.165, 0.630)], True),
        ("handle", "gap", "side", [(-0.36, 0.77), (-0.52, 0.77)], False),
    ]
    return d


LABEL = {"kobune_hiyori_1600": "Kobune Hiyori 1600", "kobune_tomari": "Kobune Tomari 1.2", "ridgemark_saltpan_70": "Ridgemark Saltpan 7.0",
         "shiranami_isoshigi": "Shiranami Isoshigi", "kaltenrode_markgraf_v8": "Kaltenrode Markgraf V8", "veltrani_falcetta": "Veltrani Falcetta",
         "tsurugane_yoiyami_rs": "Tsurugane Yoiyami RS"}


def lineup():
    s = 126
    page = Image.new("RGB", (1600, 930), PAPER)
    dr = ImageDraw.Draw(page)
    dr.text((40, 24), "SEVEN CARS, ONE SCALE", INK, font(24, True))
    rows = [("kobune_tomari", "kobune_hiyori_1600", "shiranami_isoshigi"), ("tsurugane_yoiyami_rs", "veltrani_falcetta"), ("ridgemark_saltpan_70", "kaltenrode_markgraf_v8")]
    black = []
    for r, row in enumerate(rows):
        ground = 285 + r * 225
        cars = [hero() if n.startswith("tsuru") else importlib.import_module("designs." + n) for n in row]
        widths = [int((c.LENGTH + 0.16) * s) for c in cars]
        gap = (1600 - sum(widths)) // (len(cars) + 1)
        x = gap
        for n, c, w in zip(row, cars, widths):
            im, v = draw(c, "side", s)
            q = small(im)
            page.paste(q, (x, ground - int(v.b[1] * s)))
            dr.text((x + w / 2, ground + 14), f"{LABEL[n]}   {c.LENGTH:.2f} x {c.HEIGHT:.2f} m", INK, font(14), anchor="mm")
            x += w + gap
            black.append((c, v))
    # the same views as plain shadows at the size of a car 60 m away
    x = 60
    dr.text((40, 792), "as shadows", SOFT, font(14))
    for c, v in black:
        m = v.mask.copy()
        h, w = m.shape
        yy, xx = np.mgrid[0:h, 0:w]
        for wy, t in ((c.AXLE, c.TIRE_FRONT[0]), (-c.AXLE, c.TIRE_REAR[0])):
            m |= np.hypot(v.a[0] + xx * v.step - wy, v.b[1] - yy * v.step - t) < t
        q = Image.fromarray(np.where(m[..., None], 24, PAPER).astype("uint8")).resize((int(w * v.step * 46), int(h * v.step * 46)), Image.LANCZOS)
        page.paste(q, (x, 900 - q.size[1]))
        x += q.size[0] + 14
    save(page, "lineup")


if __name__ == "__main__":
    for name in sys.argv[1:] or (*CARS, "tsurugane_yoiyami_rs", "lineup"):
        lineup() if name == "lineup" else sheet(name)
