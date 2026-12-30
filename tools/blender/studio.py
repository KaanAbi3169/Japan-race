"""Neutral photo studio for previews: materials, lights and named cameras (Cycles CPU)."""

import math
import os

import bpy
import numpy as np
from mathutils import Vector

# name: base colour, metallic, roughness, extras
MATERIALS = {
    "paint": ((0.40, 0.008, 0.012), 0.45, 0.36, {"coat": 1.0}),
    "glass": ((0.02, 0.025, 0.028), 0.0, 0.10, {"alpha": 0.42}),
    "black_trim": ((0.012, 0.012, 0.013), 0.0, 0.38, {}),
    "chrome": ((0.75, 0.75, 0.76), 1.0, 0.12, {}),
    "rubber": ((0.016, 0.016, 0.017), 0.0, 0.78, {}),
    "rim": ((0.42, 0.40, 0.37), 0.9, 0.28, {}),
    "brake_disc": ((0.42, 0.41, 0.40), 1.0, 0.35, {}),
    "caliper": ((0.75, 0.42, 0.02), 0.0, 0.35, {}),
    "light_front": ((0.85, 0.90, 1.0), 0.0, 0.15, {"emit": 0.45}),
    "light_rear": ((0.60, 0.006, 0.008), 0.0, 0.18, {"emit": 0.45}),
    "light_indicator": ((0.90, 0.28, 0.01), 0.0, 0.2, {"emit": 0.12}),
    "interior_dark": ((0.040, 0.040, 0.044), 0.0, 0.62, {}),
    "interior_accent": ((0.30, 0.020, 0.022), 0.0, 0.55, {}),
    "seat_fabric": ((0.075, 0.075, 0.085), 0.0, 0.85, {}),
    "metal_dark": ((0.05, 0.05, 0.053), 0.6, 0.5, {}),
    "plate": ((0.80, 0.80, 0.77), 0.0, 0.45, {}),
}

CAMERAS = {
    "front34": ((3.75, 4.9, 1.45), (0.05, 0.25, 0.52), 60),
    "rear34": ((3.6, -5.1, 1.55), (0.05, -0.25, 0.55), 60),
    "side": ((13.0, 0.0, 0.95), (0, -0.04, 0.62), 100),
    "front": ((0, 9.5, 0.95), (0, 0, 0.60), 105),
    "rear": ((0, -9.5, 1.05), (0, 0, 0.60), 105),
    "top": ((0.0, 0.0, 14.0), (0, -0.0401, 0), 105),
    "wheel": ((2.55, 2.55, 0.62), (0.80, 1.27, 0.36), 85),
    "low34": ((2.6, 4.4, 0.55), (0.1, 0.6, 0.50), 40),
    "cockpit": ((0.36, -0.40, 1.10), (0.27, 1.0, 0.80), 20),
    "cockpit_side": ((-0.30, -0.42, 1.10), (0.62, 0.55, 0.66), 18),
    "headlight": ((1.55, 3.35, 0.95), (0.52, 1.95, 0.60), 85),
    "plate": ((0.25, -4.2, 0.95), (0.0, -2.2, 0.62), 130),
    "seats": ((-0.02, 0.30, 1.02), (0.05, -0.9, 0.55), 18),
    "rear_corner": ((1.7, -2.6, 1.75), (0.48, -1.25, 1.10), 80),
    "header_l": ((-1.6, 1.5, 1.75), (-0.52, 0.05, 1.18), 90),
    "header": ((1.6, 1.5, 1.75), (0.52, 0.05, 1.18), 90),
    "low_rear": ((2.7, -4.3, 0.60), (0.1, -0.6, 0.52), 42),
    "taillight": ((1.7, -3.5, 1.05), (0.42, -2.1, 0.72), 75),
}


def aim(design):
    """Moves the cameras, made for a car of 4.42 x 1.78 x 1.27 m, to another one."""
    k, w, h = design.LENGTH / 4.42, design.WIDTH / 1.78, design.HEIGHT / 1.27
    if abs(k - 1) + abs(w - 1) + abs(h - 1) < 1e-6:
        return
    middle = (design.NOSE + design.TAIL) / 2 + 0.04
    big = max(k, 0.5 + h / 2)
    for name, (loc, target, lens) in list(CAMERAS.items()):
        if name in ("front34", "rear34", "side", "front", "rear", "top", "low34", "low_rear"):
            CAMERAS[name] = tuple([loc[0] * big, loc[1] * big + middle, loc[2] * h]), (target[0], target[1] * k + middle, target[2] * h), lens
        elif name in ("headlight", "taillight", "rear_corner", "plate"):
            CAMERAS[name] = tuple([loc[0] * w, loc[1] * k + middle, loc[2] * h]), (target[0] * w, target[1] * k + middle, target[2] * h), lens
    CAMERAS["wheel"] = (2.55, design.AXLE + 1.28, 0.62), (design.TRACK_F / 2 + 0.05, design.AXLE, design.TIRE_FRONT[0] + 0.04), 85
    x, (y, z) = design.DRIVER["x"], design.DRIVER["eye"]
    CAMERAS["cockpit"] = (x, y, z), (x * 0.70, y + 1.4, z - 0.32), 20
    CAMERAS["cockpit_side"] = (-0.30, y, z), (0.60, y + 0.95, z - 0.45), 18
    CAMERAS["seats"] = (0.0, design.DRIVER["steering_wheel"][0] + 0.05, z - 0.02), (0.05, y - 0.9, z - 0.55), 18
    CAMERAS["cabin_top"] = (0.55, 1.9, 2.1), (0.05, 0.1, 0.75), 60


def mats(colors=None):
    out = {}
    for name, (color, metal, rough, extra) in MATERIALS.items():
        m = bpy.data.materials.get(name)
        if m is None:
            m = bpy.data.materials.new(name)
            m.use_nodes = True
            b = m.node_tree.nodes["Principled BSDF"]
            b.inputs["Base Color"].default_value = (*color, 1)
            b.inputs["Metallic"].default_value = metal
            b.inputs["Roughness"].default_value = rough
            b.inputs["Coat Weight"].default_value = extra.get("coat", 0)
            b.inputs["Coat Roughness"].default_value = 0.04
            if "alpha" in extra:
                b.inputs["Alpha"].default_value = extra["alpha"]
            if "emit" in extra:
                b.inputs["Emission Color"].default_value = (*color, 1)
                b.inputs["Emission Strength"].default_value = extra["emit"]
            m.use_backface_culling = name != "glass"
        if colors and name in colors:
            b = m.node_tree.nodes["Principled BSDF"]
            b.inputs["Base Color"].default_value = (*linear(colors[name]), 1)
            if name == "paint" and min(linear(colors[name])) > 0.4:
                b.inputs["Metallic"].default_value = 0.0  # plain solid paint
        out[name] = m
    return out


def linear(code):
    """#RRGGBB -> linear colour."""
    c = np.array([int(code[i : i + 2], 16) for i in (1, 3, 5)]) / 255
    return tuple(float(v) for v in np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4))


def _light(name, loc, target, sx, sy, power):
    d = bpy.data.lights.new(name, "AREA")
    d.shape, d.size, d.size_y, d.energy = "RECTANGLE", sx, sy, power
    o = bpy.data.objects.new(name, d)
    o.location = loc
    o.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.collection.objects.link(o)


def setup(samples=24, width=960, height=540, threads=2):
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.device = "CPU"
    s.cycles.samples = samples
    s.cycles.use_denoising = True
    s.cycles.max_bounces = 5
    s.cycles.transparent_max_bounces = 12
    s.cycles.seed = 1
    s.render.threads_mode, s.render.threads = "FIXED", threads
    s.render.resolution_x, s.render.resolution_y = width, height
    s.render.image_settings.file_format = "PNG"
    s.render.image_settings.color_mode, s.render.image_settings.compression = "RGB", 100
    s.view_settings.view_transform = "AgX"
    s.view_settings.look = "AgX - Medium High Contrast"
    world = bpy.data.worlds.new("studio")
    s.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.42, 0.46, 0.52, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.42
    _light("top", (0, 0, 5.0), (0, 0, 0), 2.6, 7.0, 330)
    _light("side_r", (6.5, 1.5, 2.6), (0, 0, 0.5), 7.0, 1.5, 260)
    _light("side_l", (-6.5, -1.0, 2.6), (0, 0, 0.5), 7.0, 1.5, 180)
    _light("front", (1.5, 8.0, 2.8), (0, 1, 0.4), 4.0, 1.2, 200)
    _light("back", (0.5, -8.0, 2.8), (0, -1, 0.4), 4.0, 1.2, 200)
    me = bpy.data.meshes.new("floor")
    me.from_pydata([(-40, -40, 0), (40, -40, 0), (40, 40, 0), (-40, 40, 0)], [], [(0, 1, 2, 3)])
    o = bpy.data.objects.new("studio_floor", me)
    s.collection.objects.link(o)
    m = bpy.data.materials.new("studio_floor")
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.13, 0.135, 0.145, 1)
    b.inputs["Roughness"].default_value = 0.45
    me.materials.append(m)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    s.collection.objects.link(cam)
    s.camera = cam


def shoot(view, path):
    loc, target, lens = CAMERAS[view]
    s = bpy.context.scene
    cam = s.camera
    cam.data.lens = lens
    cam.data.clip_start = 0.02
    cam.location = loc
    if view == "top":
        cam.rotation_euler = (0, 0, math.pi / 2)
    else:
        cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    if view.startswith("cockpit") and "cabin" not in bpy.data.objects:
        _light("cabin", (0, -0.55, 1.17), (0.15, 0.4, 0.7), 0.9, 0.3, 5)
    if "cabin" in bpy.data.objects:
        bpy.data.objects["cabin"].hide_render = not view.startswith("cockpit")
    kind = s.render.image_settings
    if path.endswith(".webp"):
        kind.file_format, kind.quality = "WEBP", 85
    else:
        kind.file_format, kind.compression = "PNG", 100
    s.render.filepath = path
    bpy.ops.render.render(write_still=True)


def sheet(path, views, columns=2):
    """Contact sheet used while iterating."""
    from PIL import Image

    shots = []
    for v in views:
        p = f"{path}.{v}.png"
        shoot(v, p)
        shots.append(Image.open(p).convert("RGB"))
        os.remove(p)
    w, h = shots[0].size
    rows = math.ceil(len(shots) / columns)
    out = Image.new("RGB", (w * min(columns, len(shots)), h * rows))
    for i, im in enumerate(shots):
        out.paste(im, ((i % columns) * w, (i // columns) * h))
    out.save(path)


__all__ = ["mats", "setup", "shoot", "sheet", "CAMERAS", "MATERIALS"]
