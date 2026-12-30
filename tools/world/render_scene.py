"""Preview of the generated world outside Roblox: python with bpy, tools/world/render_scene.py <scene.txt> <out dir> [views].

A view is a name below, "x,y,z,tx,ty,tz,lens", or "drive:name:x,z,dx,dz[,back,side,up]": the hero car on the road at x z,
heading dx dz, seen from behind (negative back: from the front).

Shows shape and proportions of the generated parts only. Lighting, materials and terrain look different in Roblox.
"""
import sys
from pathlib import Path
import bpy
import numpy as np
from mathutils import Vector

STYLES = {
    "asphalt": (0.055, 0.056, 0.06), "asphalt_new": (0.032, 0.033, 0.037), "asphalt_worn": (0.095, 0.092, 0.085),
    "concrete": (0.27, 0.26, 0.245), "sidewalk": (0.33, 0.32, 0.30), "verge": (0.10, 0.13, 0.05),
    "line_white": (0.8, 0.79, 0.76), "line_yellow": (0.75, 0.42, 0.04), "rail": (0.4, 0.42, 0.43),
    "rail_post": (0.25, 0.26, 0.27), "concrete_wall": (0.24, 0.235, 0.22), "ballast": (0.14, 0.12, 0.1),
    "lamp": (1, 0.85, 0.6), "tunnel": (0.005, 0.005, 0.006),
    "signal_pole": (0.55, 0.56, 0.54), "signal_arm": (0.55, 0.56, 0.54), "signal_housing": (0.05, 0.055, 0.06),
    "crossing_post": (0.78, 0.52, 0.02), "crossing_yellow": (0.78, 0.52, 0.02), "crossing_black": (0.013, 0.013, 0.014),
    "crossing_machine": (0.62, 0.63, 0.6),
}
# eye, target in game coordinates (x, y, z), focal length
VIEWS = {
    "overview": ((-1100, 900, 1500), (0, 40, -350), 32),
    "town": ((-420, 90, 330), (60, 5, 30), 30),
    "bypass": ((-560, 14, 372), (-300, 7, 368), 28),
    "hairpin": ((-640, 95, -470), (-540, 52, -560), 26),
    "pass_low": None,
    "bridge": ((60, 22, 470), (180, 6, 470), 26),
    "crossing": ((-335, 14, -20), (-300, 9, -60), 24),
}


def to_blender(a):
    a = np.asarray(a, dtype=float)
    return np.stack([a[..., 0], -a[..., 2], a[..., 1]], axis=-1)


def material(name, color):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    s = m.node_tree.nodes["Principled BSDF"]
    s.inputs["Base Color"].default_value = (*color, 1)
    s.inputs["Roughness"].default_value = 0.25 if name == "water" else 0.85
    return m


def mesh(name, vertices, faces, color):
    me = bpy.data.meshes.new(name)
    me.from_pydata(vertices.tolist(), [], faces.tolist())
    me.materials.append(material(name, color))
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


BOX = np.array([[x, y, z] for x in (-1, 1) for y in (-1, 1) for z in (-1, 1)]) / 2
BOX_FACES = np.array([[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]])
# keeps bottom (-y) and back (+z): no corner at top front
WEDGE_FACES = np.array([[0, 1, 3, 3], [4, 7, 5, 5], [0, 4, 5, 1], [1, 5, 7, 3], [0, 3, 7, 4]])


CAR = Path(__file__).parents[2] / "assets/exported/tsurugane_setsuna_rs_LOD0.glb"


def drive(spec, camera):
    """Puts the hero car on the road and the camera near it; returns the name of the picture."""
    _, name, numbers = spec.split(":")
    x, z, dx, dz, *rest = map(float, numbers.split(","))
    back, side, up = rest or (6.5, 1.6, 1.9)
    car = bpy.data.objects.get("hero")
    if car is None:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=str(CAR))
        car = bpy.data.objects.new("hero", None)
        bpy.context.scene.collection.objects.link(car)
        for ob in set(bpy.data.objects) - before - {car}:
            if ob.parent is None:
                ob.parent = car
    car.location = (0, 0, -1000)
    bpy.context.view_layer.update()
    ahead = Vector((dx, -dz, 0)).normalized()
    right = Vector((ahead.y, -ahead.x, 0))
    graph = bpy.context.evaluated_depsgraph_get()
    hit = bpy.context.scene.ray_cast(graph, Vector((x, -z, 400)), Vector((0, 0, -1)))[1]
    car.location, car.rotation_euler = hit, (0, 0, np.arctan2(-ahead.x, ahead.y))
    camera.location = hit - ahead * back + right * side + Vector((0, 0, up))
    aim = hit + ahead * (3.0 if back > 0 else 0) + Vector((0, 0, 0.9))
    camera.rotation_euler = (aim - camera.location).to_track_quat("-Z", "Y").to_euler()
    camera.data.lens = 26
    return name


def main():
    scene_file, out = sys.argv[1], sys.argv[2]
    wanted = sys.argv[3:] or list(VIEWS)
    styles, current, terrain, water = {}, None, None, None
    for line in open(scene_file):
        kind, rest = line[0], line[2:]
        if kind == "t":
            v = rest.split()
            terrain = (int(v[0]), int(v[1]), *map(float, v[2:5]), np.array(v[5:], dtype=float))
        elif kind == "v":
            water = np.array([np.nan if v == "n" else float(v) for v in rest.split()])
        elif kind == "s":
            parts = rest.split()
            current = styles.setdefault(parts[0], {"b": [], "w": [], "c": []})
            if len(parts) == 4:
                STYLES[parts[0]] = tuple((int(c) / 255) ** 2.2 for c in parts[1:4])
        elif kind in "bwc":
            current[kind].append(np.fromstring(rest, sep=" "))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    nx, nz, step, x0, z0, h = terrain
    gx, gz = np.meshgrid(x0 + np.arange(nx) * step, z0 + np.arange(nz) * step)
    i = np.arange(nx * nz).reshape(nz, nx)
    quads = np.stack([i[:-1, :-1], i[1:, :-1], i[1:, 1:], i[:-1, 1:]], -1).reshape(-1, 4)
    ground = mesh("terrain", to_blender(np.stack([gx.ravel(), h, gz.ravel()], -1)), quads, (0.07, 0.12, 0.035))
    for p in ground.data.polygons:
        p.use_smooth = True
    wet = quads[~np.isnan(water[quads]).any(axis=1)]
    level = np.nan_to_num(water)
    mesh("water", to_blender(np.stack([gx.ravel(), level, gz.ravel()], -1)), wet, (0.02, 0.07, 0.08))
    for style, kinds in styles.items():
        if style == "barrier_collider":
            continue  # invisible in the game
        vertices, faces, base = [], [], 0
        for kind, items in kinds.items():
            for a in items:
                p, r, u, b, size = a.reshape(5, 3)
                vertices.append(p + (BOX * size) @ np.stack([r, u, b]))
                faces.extend((WEDGE_FACES if kind == "w" else BOX_FACES) + base)
                base += 8
        me = bpy.data.meshes.new(style)
        flist = [list(dict.fromkeys(map(int, q))) for q in faces]
        me.from_pydata(to_blender(np.concatenate(vertices)).tolist(), [], flist)
        me.materials.append(material(style, STYLES.get(style, (0.8, 0, 0.8))))
        bpy.context.scene.collection.objects.link(bpy.data.objects.new(style, me))
    scene = bpy.context.scene
    world = bpy.data.worlds.new("sky")
    scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.42, 0.55, 0.75, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.7
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy, sun.data.angle, sun.data.color = 3.5, 0.02, (1, 0.93, 0.82)
    sun.rotation_euler = (0.95, 0.1, 0.7)
    scene.collection.objects.link(sun)
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    camera.data.clip_end, camera.data.sensor_width = 6000, 36
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.render.engine = "CYCLES"
    scene.cycles.samples, scene.cycles.use_denoising, scene.cycles.max_bounces = 16, True, 3
    scene.render.resolution_x, scene.render.resolution_y = 1200, 675
    scene.view_settings.view_transform = "AgX"
    for name in wanted:
        if name.startswith("drive:"):
            scene.render.filepath = f"{out}/{drive(name, camera)}.png"
            bpy.ops.render.render(write_still=True)
            continue
        view = VIEWS.get(name)
        if view is None and "," in name:
            v = [float(c) for c in name.split(",")]
            view, name = (v[0:3], v[3:6], v[6]), "custom_%d_%d" % (v[0], v[2])
        if view is None:
            continue
        eye, target = Vector(to_blender(view[0])), Vector(to_blender(view[1]))
        camera.location, camera.data.lens = eye, view[2]
        camera.rotation_euler = (target - eye).to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = f"{out}/{name}.png"
        bpy.ops.render.render(write_still=True)


main()
