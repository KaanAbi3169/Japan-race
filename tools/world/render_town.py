#!/usr/bin/env python3
"""Draws the town from the lines of render_town.luau: a plan and views from the driver's seat.

A small z-buffer renderer (numpy, Pillow), because Roblox Studio cannot run here. It shows shape, colour and
proportion in evening sun, not the materials, light or streaming of the game.

usage: render_town.py [--fast] scene.txt output_directory [view ...]
--fast: half the resolution, for looking around
"""
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

FAST = "--fast" in sys.argv

ROAD_COLORS = {
    "asphalt": (74, 75, 78), "asphalt_new": (60, 61, 65), "asphalt_worn": (92, 90, 87), "concrete": (142, 140, 134),
    "sidewalk": (150, 147, 140), "verge": (98, 108, 72), "line_white": (228, 226, 218), "line_yellow": (226, 176, 46),
    "ballast": (124, 116, 104), "rail": (150, 150, 150), "concrete_wall": (134, 133, 128),
}
SIGNS = {
    "bakery": "パン", "rice": "米", "barber": "理容", "tofu": "豆腐", "noodles": "そば", "coffee": "珈琲", "books": "本",
    "hardware": "金物", "bicycles": "自転車", "liquor": "酒", "clinic": "医院", "pharmacy": "薬", "laundry": "クリーニング",
    "flowers": "花", "greengrocer": "青果", "electrics": "電器", "watches": "時計", "tea": "お茶", "sweets": "和菓子",
    "stationery": "文具", "diner": "食堂", "tailor": "仕立", "name": "よりみち", "parking": "P", "station": "駅",
    "taxi": "タクシー", "bodywork": "板金塗装", "tyres": "タイヤ", "engine": "自動車整備", "electric_repair": "電装",
    "inspection": "車検", "north": "北倉庫", "river": "川岸倉庫", "market": "市場倉庫",
}
SUN = np.array([0.55, 0.62, 0.56])
SUN = SUN / np.linalg.norm(SUN)
CUBE = np.array([[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1], [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]]) / 2
BOX_FACES = [((0, 1, 2, 3), (0, 0, -1)), ((5, 4, 7, 6), (0, 0, 1)), ((4, 0, 3, 7), (-1, 0, 0)), ((1, 5, 6, 2), (1, 0, 0)),
             ((3, 2, 6, 7), (0, 1, 0)), ((4, 5, 1, 0), (0, -1, 0))]


def font(size):
    for name in ("NotoSansCJK-Bold.ttc", "/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf",
                 "/usr/share/fonts/opentype/unifont/unifont_jp.otf", "DejaVuSans-Bold.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


class Scene:
    def __init__(self, path):
        self.styles, self.parts, self.ground, self.views, self.hidden = {}, [], [], [], {"barrier_collider"}
        self.plots, self.entrances, self.roads, self.corridors = [], [], [], []
        for line in Path(path).read_text().splitlines():
            f = line.split(" ")
            if f[0] == "S":
                self.styles[f[1]] = (tuple(int(v) for v in f[2:5]), f[5] == "1")
                self.hidden |= {f[1]} if float(f[6]) >= 1 else set()
            elif f[0] in "PR":
                self.parts.append((f[0], f[1], f[2], f[3], np.array([float(v) for v in f[4:19]]).reshape(5, 3), f[19]))
            elif f[0] == "G":
                self.ground.append([float(v) for v in f[1:]])
            elif f[0] == "V":
                self.views.append((f[1], [float(v) for v in f[2:]]))
            elif f[0] == "L":
                self.plots.append((f[1], [float(v) for v in f[2:]]))
            elif f[0] == "E":
                self.entrances.append([float(v) for v in f[1:]])
            elif f[0] == "W":
                self.roads.append((f[1], float(f[2]), float(f[3]), [tuple(map(float, p.split(","))) for p in f[4:]]))
            elif f[0] == "C":
                self.corridors.append((f[1], float(f[2]), [tuple(map(float, p.split(","))) for p in f[3:]]))

    def color(self, kind, style):
        if style in self.styles:
            return self.styles[style]
        return ROAD_COLORS.get(style, (150, 150, 150)), False

    def polygons(self):
        """(corners, normal, colour, glowing, text, flat) with corners in order"""
        for kind, shape, group, style, m, text in self.parts:
            if style in self.hidden:
                continue
            p, r, u, b, size = m
            axes = np.array([r, u, b])
            color, glow = self.color(kind, style)
            if shape == "cylinder":
                n = 10
                ring = [(math.cos(2 * math.pi * i / n) / 2, math.sin(2 * math.pi * i / n) / 2) for i in range(n)]
                ends = [np.array([[sx, y, z] for y, z in ring]) * size @ axes + p for sx in (-0.5, 0.5)]
                for i in range(n):
                    j = (i + 1) % n
                    a = 2 * math.pi * (i + 0.5) / n
                    yield (np.array([ends[0][i], ends[1][i], ends[1][j], ends[0][j]]),
                           np.array([0, math.cos(a), math.sin(a)]) @ axes, color, glow, None, kind)
                for sx, end in zip((-1, 1), ends):
                    yield end, r * sx, color, glow, None, kind
                continue
            corners = CUBE * size @ axes + p
            if shape == "wedge":
                slope = np.array([0, size[2], -size[1]]) / math.hypot(size[1], size[2])
                faces = [((0, 1, 6, 7), slope), ((5, 4, 7, 6), (0, 0, 1)), ((4, 5, 1, 0), (0, -1, 0)), ((0, 7, 4), (-1, 0, 0)),
                         ((1, 5, 6), (1, 0, 0))]
            else:
                faces = BOX_FACES
            for index, (face, normal) in enumerate(faces):
                sign = text if text != "-" and shape == "box" and index < 2 else None
                yield corners[list(face)], np.array(normal) @ axes, color, glow, sign, kind
        for x, z, step, a, b, c, d in self.ground:
            q = np.array([[x, a, z], [x + step, b, z], [x + step, c, z + step], [x, d, z + step]])
            green = (104, 112, 74) if (int(x // 40) + int(z // 40)) % 2 else (112, 116, 80)
            yield q, np.array([0, 1.0, 0]), green, False, None, "G"


class Raster:
    def __init__(self, width, height):
        self.w, self.h = width, height
        self.depth = np.full((height, width), -np.inf)
        self.poly = np.full((height, width), -1, dtype=np.int32)

    def triangle(self, p, index):
        """p: 3 x (x, y, 1/depth); greater 1/depth is nearer."""
        x0, x1 = max(int(p[:, 0].min()), 0), min(int(p[:, 0].max()) + 1, self.w - 1)
        y0, y1 = max(int(p[:, 1].min()), 0), min(int(p[:, 1].max()) + 1, self.h - 1)
        if x0 > x1 or y0 > y1:
            return
        area = (p[1, 0] - p[0, 0]) * (p[2, 1] - p[0, 1]) - (p[2, 0] - p[0, 0]) * (p[1, 1] - p[0, 1])
        if abs(area) < 1e-9:
            return
        x = np.arange(x0, x1 + 1) + 0.5
        y = (np.arange(y0, y1 + 1) + 0.5)[:, None]
        w0 = ((p[1, 0] - x) * (p[2, 1] - y) - (p[2, 0] - x) * (p[1, 1] - y)) / area
        w1 = ((p[2, 0] - x) * (p[0, 1] - y) - (p[0, 0] - x) * (p[2, 1] - y)) / area
        w2 = 1 - w0 - w1
        z = w0 * p[0, 2] + w1 * p[1, 2] + w2 * p[2, 2]
        part = self.depth[y0:y1 + 1, x0:x1 + 1]
        mask = (w0 >= 0) & (w1 >= 0) & (w2 >= 0) & (z > part)
        part[mask] = z[mask]
        self.poly[y0:y1 + 1, x0:x1 + 1][mask] = index

    def polygon(self, points, index):
        for i in range(1, len(points) - 1):
            self.triangle(points[[0, i, i + 1]], index)


def clip(points, near):
    out = []
    for i, a in enumerate(points):
        b = points[(i + 1) % len(points)]
        if a[2] >= near:
            out.append(a)
        if (a[2] >= near) != (b[2] >= near):
            out.append(a + (b - a) * (near - a[2]) / (b[2] - a[2]))
    return np.array(out)


def view(scene, polygons, name, camera, target):
    x, y, z, dx, dz, down, turn = camera
    eye = np.array([x, y, z])
    angle = math.atan2(dz, dx) + math.radians(turn)
    pitch = -math.radians(down)
    forward = np.array([math.cos(angle) * math.cos(pitch), math.sin(pitch), math.sin(angle) * math.cos(pitch)])
    right = np.cross(forward, [0, 1, 0])
    right /= np.linalg.norm(right)
    basis = np.array([right, np.cross(right, forward), forward])
    ss, width, height = (1, 960, 540) if FAST else (2, 1440, 810)
    w, h = width * ss, height * ss
    focal = w / 2 / math.tan(math.radians(36))
    reach = 600
    raster = Raster(w, h)
    shown = []
    for index, (corners, normal, *_rest) in enumerate(polygons):
        to = corners[0] - eye
        if normal @ to >= 0 and _rest[-1] != "G":
            continue
        c = (corners - eye) @ basis.T
        if c[:, 2].max() < 0.3 or c[:, 2].min() > reach:
            continue
        c = clip(c, 0.3)
        if len(c) < 3:
            continue
        s = np.stack([w / 2 + focal * c[:, 0] / c[:, 2], h * 0.5 - focal * c[:, 1] / c[:, 2], 1 / c[:, 2]], axis=1)
        if s[:, 0].max() < 0 or s[:, 0].min() > w or s[:, 1].max() < 0 or s[:, 1].min() > h:
            continue
        raster.polygon(s, index)
        shown.append(index)

    # Shadow map: the same raster seen from the sun, 260 m wide around a point in front of the camera
    size, extent = 1300 if FAST else 2600, 130 if down == 0 else 220
    middle = eye + forward * extent * 0.75
    sr = np.cross(SUN, [0, 1, 0])
    sr /= np.linalg.norm(sr)
    sun = np.array([sr, np.cross(sr, SUN), SUN])
    shadow = Raster(size, size)
    for index, (corners, normal, _c, _g, _t, kind) in enumerate(polygons):
        if kind == "G" or abs(corners[0] - middle).max() > extent * 1.6:
            continue
        c = (corners - middle) @ sun.T
        shadow.polygon(np.stack([(c[:, 0] / extent + 1) * size / 2, (1 - c[:, 1] / extent) * size / 2, c[:, 2]], axis=1), index)

    ys, xs = np.nonzero(raster.poly >= 0)
    ids = raster.poly[ys, xs]
    deep = 1 / raster.depth[ys, xs]
    world = np.stack([(xs + 0.5 - w / 2) / focal * deep, (h * 0.5 - ys - 0.5) / focal * deep, deep], axis=1) @ basis + eye
    normals = np.array([p[1] for p in polygons])[ids]
    colors = np.array([p[2] for p in polygons], dtype=float)[ids]
    glow = np.array([p[3] for p in polygons])[ids]
    light = np.clip(normals @ SUN, 0, 1)
    c = (world + normals * 0.12 - middle) @ sun.T
    sx = ((c[:, 0] / extent + 1) * size / 2).astype(int)
    sy = ((1 - c[:, 1] / extent) * size / 2).astype(int)
    inside = (sx >= 0) & (sy >= 0) & (sx < size) & (sy < size)
    lit = np.ones(len(ids), bool)
    lit[inside] = shadow.depth[sy[inside], sx[inside]] <= c[inside, 2] + 0.12
    sky = 0.5 + 0.5 * normals[:, 1]
    shade = np.outer(0.30 + 0.30 * sky, [0.86, 0.95, 1.12]) + np.outer(0.72 * light * lit, [1.08, 1.0, 0.86])
    shade[glow] = 1.08
    colors *= shade

    # Texts of the signs
    drawn = {}
    for index in np.unique(ids):
        corners, _n, _c, _g, text, _k = polygons[index]
        if not text:
            continue
        wide, tall = np.linalg.norm(corners[1] - corners[0]), np.linalg.norm(corners[3] - corners[0])
        if text not in drawn:
            label = SIGNS.get(text.split(".")[-1], "あおば荘" if "apartment" in text else text)
            f = font(96)
            box = f.getbbox(label)
            image = Image.new("L", (box[2] - box[0] + 8, box[3] - box[1] + 8))
            ImageDraw.Draw(image).text((4 - box[0], 4 - box[1]), label, 255, f)
            drawn[text] = np.asarray(image)
        image = drawn[text]
        hit = np.nonzero(ids == index)[0]
        local = world[hit] - corners[0]
        a = local @ (corners[1] - corners[0]) / wide
        b = tall - local @ (corners[3] - corners[0]) / tall
        # Seen from outside, right and left are swapped on these faces.
        a = wide - a
        scale = min(wide * 0.88 / image.shape[1], tall * 0.7 / image.shape[0])
        px = ((a - wide / 2) / scale + image.shape[1] / 2).astype(int)
        py = ((b - tall / 2) / scale + image.shape[0] / 2).astype(int)
        ok = (px >= 0) & (py >= 0) & (px < image.shape[1]) & (py < image.shape[0])
        ink = image[py[ok], px[ok]] / 255
        colors[hit[ok]] = colors[hit[ok]] * (1 - ink[:, None]) + np.array([236, 238, 240]) * ink[:, None]

    haze = np.clip(deep / 900, 0, 0.55)[:, None]
    horizon = np.array([206, 204, 200])
    colors = colors * (1 - haze) + horizon * haze
    t = np.linspace(0, 1, h)[:, None, None]
    canvas = np.broadcast_to(np.array([116, 150, 190]) * (1 - t * 1.6).clip(0) + horizon * (t * 1.6).clip(0, 1), (h, w, 3)).copy()
    canvas[ys, xs] = colors
    image = Image.fromarray(canvas.clip(0, 255).astype(np.uint8)).resize((width, height), Image.LANCZOS)
    image.save(target / f"town-{name}.png", optimize=True)
    print(f"{name}: {len(shown)} faces drawn")


USE_COLORS = {
    "shop": "#E0A458", "house": "#8FB996", "apartment": "#7C9EB2", "workshop": "#C8553D", "store": "#2E8B57", "parking": "#8A8D93",
    "warehouse": "#9A7AA0", "station": "#E8E6DE", "shrine": "#D94F30", "vacant": "#2B3B5E",
}


def plan(scene, target):
    x0, x1, z0, z1, scale, ss = -650, 420, -380, 470, 2, 2
    k = scale * ss
    image = Image.new("RGB", (int((x1 - x0) * k), int((z1 - z0) * k)), "#16233F")
    draw = ImageDraw.Draw(image)

    def at(x, z):
        return ((x - x0) * k, (z - z0) * k)

    def line(points, width, color):
        draw.line([at(*p) for p in points], fill=color, width=max(1, int(width * k)), joint="curve")

    for kind, width, points in scene.corridors:
        line(points, width, "#2F5F8F" if kind == "river" else "#0C1220")
    for _id, width, walk, points in scene.roads:
        line(points, width + 2 * walk, "#3A4763")
    for _id, width, walk, points in scene.roads:
        line(points, width, "#A9B0BC")
    for use, (x, z, rx, rz, hw, hd) in scene.plots:
        corners = [at(x + rx * a * hw - rz * b * hd, z + rz * a * hw + rx * b * hd) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        draw.polygon(corners, fill="#24365A" if use != "vacant" else None, outline=USE_COLORS[use], width=ss)
    owner = [(use, r) for use, r in scene.plots]
    for kind, shape, group, style, m, _t in scene.parts:
        if kind != "P" or group == "marking":
            continue
        p, r, u, b, size = m
        if shape == "cylinder":
            q = at(p[0], p[2])
            draw.ellipse([q[0] - 2 * ss, q[1] - 2 * ss, q[0] + 2 * ss, q[1] + 2 * ss], fill="#FFC24B")
            continue
        if group != "barrier":
            if style == "wire":
                e = b * size[2] / 2
                draw.line([at(p[0] - e[0], p[2] - e[2]), at(p[0] + e[0], p[2] + e[2])], fill="#6B6240", width=1)
            continue
        e, f = r * size[0] / 2, b * size[2] / 2
        color = "#E8E6DE"
        for use, (x, z, rx, rz, hw, hd) in owner:
            dx, dz = p[0] - x, p[2] - z
            if abs(dx * rx + dz * rz) <= hw and abs(dz * rx - dx * rz) <= hd:
                color = USE_COLORS[use]
                break
        draw.polygon([at(p[0] + s * e[0] + t * f[0], p[2] + s * e[2] + t * f[2]) for s, t in ((-1, -1), (1, -1), (1, 1), (-1, 1))], fill=color)
    for x, z, fx, fz in scene.entrances:
        draw.line([at(x, z), at(x + fx * 2.4, z + fz * 2.4)], fill="#FFFFFF", width=ss)
    f = font(15 * ss)
    y = 14 * ss
    draw.text((16 * ss, y), "First district, town. North is up, 100 m grid at the edge.", "#E8E6DE", f)
    for use, color in USE_COLORS.items():
        y += 22 * ss
        draw.rectangle([16 * ss, y, 32 * ss, y + 14 * ss], fill=color)
        draw.text((40 * ss, y - 2 * ss), use, "#E8E6DE", f)
    for x in range(-600, x1, 100):
        q = at(x, z1)
        draw.line([q[0], q[1] - 10 * ss, q[0], q[1]], fill="#E8E6DE", width=ss)
    image.resize((image.width // ss, image.height // ss), Image.LANCZOS).save(target / "town-plan.png", optimize=True)
    print("plan drawn")


def main():
    sys.argv = [a for a in sys.argv if a != "--fast"]
    scene, target = Scene(sys.argv[1]), Path(sys.argv[2])
    target.mkdir(parents=True, exist_ok=True)
    wanted = sys.argv[3:]
    if not wanted or "plan" in wanted:
        plan(scene, target)
    polygons = list(scene.polygons())
    for name, camera in scene.views:
        if not wanted or name in wanted:
            view(scene, polygons, name, camera, target)


main()
