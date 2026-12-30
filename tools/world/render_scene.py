"""Preview of the generated world outside Roblox: python with bpy, tools/world/render_scene.py <scene.txt> <out dir> [views].

A view is a name below, "x,y,z,tx,ty,tz,lens", or "drive:name:x,z,dx,dz[,back,side,up]": the hero car on the road at x z,
heading dx dz, seen from behind (negative back: from the front).

Plants are shown as far as the game shows them (VegetationView): trees near the camera, pieces of forest behind them, trunks
of the server only with their crowns. Environment: TIER=low for telephones, LOOK=night or wet.
Shows shape and proportions of the generated parts only. Lighting, materials and terrain look different in Roblox.
"""
import os
import sys
from pathlib import Path
import bpy
import numpy as np
from mathutils import Matrix, Vector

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
# Ground by the numbers of export_scene.luau, colours of TerrainBuilder
GROUND = np.array([(94, 112, 58), (94, 112, 58), (78, 94, 52), (78, 94, 52), (98, 88, 66), (88, 82, 70), (148, 144, 130),
                   (104, 102, 96), (88, 82, 70), (52, 70, 40)]) / 255
TIER, LOOK = os.environ.get("TIER", "high"), os.environ.get("LOOK", "day")
RANGES = {}  # tier: forest, single trees, ground, large pieces, small pieces (m), every n-th plant of the ground
STREAMED = 287  # m, StreamingTargetRadius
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


CAR = Path(__file__).parents[2] / "assets/exported/tsurugane_yoiyami_rs_LOD0.glb"


PRISM = np.array([[x, np.cos(a) / 2, np.sin(a) / 2] for x in (-0.5, 0.5) for a in np.arange(6) * np.pi / 3])
PRISM_FACES = [[i, (i + 1) % 6, 6 + (i + 1) % 6, 6 + i] for i in range(6)] + [list(range(6)), list(range(6, 12))]


def plant_mesh(name, numbers):
    a = np.array(numbers, dtype=float).reshape(-1, 6)
    thin = name in ("grass", "reed", "rice")
    if thin:
        a = a.reshape(-1, 6, 6)[:, :3].reshape(-1, 6)  # one triangle instead of one per side
    me = bpy.data.meshes.new("plant_" + name)
    me.from_pydata(to_blender(a[:, :3]).tolist(), [], np.arange(len(a)).reshape(-1, 3).tolist())
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.normals_split_custom_set(to_blender(a[:, 3:]).tolist())
    m = material("plant_" + name, (1, 1, 1))
    info = m.node_tree.nodes.new("ShaderNodeObjectInfo")
    m.node_tree.links.new(info.outputs["Color"], m.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
    if thin:
        # Light comes through leaves
        tree = m.node_tree
        through, mix = tree.nodes.new("ShaderNodeBsdfTranslucent"), tree.nodes.new("ShaderNodeMixShader")
        tree.links.new(info.outputs["Color"], through.inputs["Color"])
        tree.links.new(tree.nodes["Principled BSDF"].outputs[0], mix.inputs[1])
        tree.links.new(through.outputs[0], mix.inputs[2])
        tree.links.new(mix.outputs[0], tree.nodes["Material Output"].inputs["Surface"])
    me.materials.append(m)
    return me


def distance(eye, x, z):
    """To the square of 35.84 m that holds the place: squares change as a whole."""
    size = 35.84
    ox, oz = FirstCorner
    dx = np.abs((np.floor((x - ox) / size) + 0.5) * size + ox - eye[0]) - size / 2
    dz = np.abs((np.floor((z - oz) / size) + 0.5) * size + oz - eye[1]) - size / 2
    return np.hypot(np.maximum(dx, 0), np.maximum(dz, 0))


FirstCorner = (0, 0)


def grow(plants, eye):
    """Replaces the plants by those the game shows around `eye` (x, z)."""
    old = bpy.data.collections.get("plants")
    if old:
        for ob in list(old.objects):
            bpy.data.objects.remove(ob)
        bpy.data.collections.remove(old)
    group = bpy.data.collections.new("plants")
    bpy.context.scene.collection.children.link(group)
    counts, triangles = {}, 0

    def add(name, mesh, matrix, color):
        nonlocal triangles
        ob = bpy.data.objects.new(name, mesh)
        ob.matrix_world = matrix
        ob.color = (*[(c / 255) ** 2.2 for c in color], 1)
        group.objects.link(ob)
        counts[name] = counts.get(name, 0) + 1
        triangles += len(mesh.polygons)

    FOREST, SINGLE, LOW, LARGE, BITS, thin = RANGES[TIER]
    p = plants["p"]
    away = distance(eye, p["at"][:, 0], p["at"][:, 2])
    limit = np.array([0, FOREST, SINGLE, LOW])[p["stage"]]
    for i in np.nonzero((away < limit) & ((p["stage"] < 3) | (p["n"] % thin == 0)))[0]:
        x, y, z, turn, scale = p["at"][i]
        matrix = Matrix.Translation((x, -z, y)) @ Matrix.Rotation(turn, 4, "Z") @ Matrix.Scale(scale, 4)
        add(p["mesh"][i], plants["g"][p["mesh"][i]], matrix, p["color"][i])
    m = plants["m"]
    away = distance(eye, m["at"][:, 0], m["at"][:, 2])
    small = np.minimum(m["at"][:, 6], m["at"][:, 8]) < 20
    for i in np.nonzero((away >= FOREST) & (away < np.where(small, BITS, LARGE)))[0]:
        x, y, z, ux, uy, uz, sx, sy, sz = m["at"][i]
        up = Vector((ux, -uz, uy)).normalized()
        turn = Vector((0, 0, 1)).rotation_difference(up).to_matrix().to_4x4()
        matrix = Matrix.Translation((x, -z, y)) @ turn @ Matrix.Diagonal((sx, sz, sy, 1))
        add(m["mesh"][i], plants["g"][m["mesh"][i]], matrix, m["color"][i])
    d = plants["d"]
    reach = np.array([LOW, FOREST, min(SINGLE, STREAMED), FOREST + 35.84])[d[:, 0].astype(int)]
    near = d[distance(eye, d[:, 1], d[:, 3]) < reach][:, 1:]
    if len(near):
        vertices, faces = [], []
        for a in near:
            at, r, u, b, size = a.reshape(5, 3)
            faces.extend([[k + 12 * len(vertices) for k in f] for f in PRISM_FACES])
            vertices.append(at + (PRISM * size) @ np.stack([r, u, b]))
        me = bpy.data.meshes.new("trunks")
        me.from_pydata(to_blender(np.concatenate(vertices)).tolist(), [], faces)
        me.materials.append(material("trunk", (0.1, 0.07, 0.045)))
        group.objects.link(bpy.data.objects.new("trunks", me))
        counts["trunks"] = len(near)
    print("PLANTS", eye, sum(counts.values()), "instances", triangles, "triangles", counts, flush=True)


def drive(spec, camera, plants):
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
    for lamp in [ob for ob in bpy.data.objects if ob.name.startswith("lamp") and "side" in ob]:
        lamp.location = hit + ahead * 2.4 + right * lamp["side"] + Vector((0, 0, 0.75))
        lamp.rotation_euler = (ahead - Vector((0, 0, 0.03))).to_track_quat("-Z", "Y").to_euler()
    grow(plants, (camera.location.x, -camera.location.y))
    return f"{name}_{TIER}" + ("" if LOOK == "day" else "_" + LOOK)


def name_of(styles, wanted):
    return next(name for name, parts in styles.items() if parts is wanted)


def light(scene, world, sun):
    """Night with head lamps, or rain on a wet road. Rough stand-ins."""
    sky = world.node_tree.nodes["Background"].inputs
    if LOOK == "wet":
        sky[0].default_value, sky[1].default_value = (0.5, 0.55, 0.6, 1), 0.75
        sun.data.energy, sun.data.angle = 0.5, 0.6
        for name in ("asphalt", "asphalt_new", "asphalt_worn"):
            m = bpy.data.materials.get(name)
            if m:
                m.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.18
    elif LOOK == "night":
        sky[0].default_value, sky[1].default_value = (0.05, 0.08, 0.16, 1), 0.12
        sun.data.energy, sun.data.color = 0.06, (0.7, 0.8, 1)
        for side in (-0.65, 0.65):
            lamp = bpy.data.objects.new("lamp", bpy.data.lights.new("lamp", "SPOT"))
            lamp.data.energy, lamp.data.spot_size, lamp.data.spot_blend = 30000, 1.1, 0.7
            lamp.data.color = (1, 0.95, 0.85)
            lamp["side"] = side
            scene.collection.objects.link(lamp)


def main():
    scene_file, out = sys.argv[1], sys.argv[2]
    wanted = sys.argv[3:] or list(VIEWS)
    styles, current, terrain, water, kinds = {}, None, None, None, None
    meshes, places, masses, trunks = {}, [], [], []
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
        elif kind == "k":
            kinds = np.frombuffer(rest.strip().encode(), dtype=np.uint8) - ord("0")
        elif kind == "g":
            name, numbers = rest.split(" ", 1)
            meshes[name] = numbers.split()
        elif kind == "p":
            places.append(rest.split())
        elif kind == "m":
            masses.append(rest.split())
        elif kind == "d":
            trunks.append(np.fromstring(rest, sep=" "))
        elif kind == "r":
            tier, *numbers = rest.split()
            RANGES[tier] = tuple(map(int, numbers))
        elif kind in "bwc":
            a = np.fromstring(rest, sep=" ")
            if name_of(styles, current).startswith("bark") or name_of(styles, current) == "bamboo_culm":
                # Trunks of the server: 3 one square farther than the trees of a forest, 2 like single trees
                trunks.append(np.r_[2 if name_of(styles, current) == "bark_lone" else 3, a])
            else:
                current[kind].append(a)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    nx, nz, step, x0, z0, h = terrain
    gx, gz = np.meshgrid(x0 + np.arange(nx) * step, z0 + np.arange(nz) * step)
    i = np.arange(nx * nz).reshape(nz, nx)
    quads = np.stack([i[:-1, :-1], i[1:, :-1], i[1:, 1:], i[:-1, 1:]], -1).reshape(-1, 4)
    ground = mesh("terrain", to_blender(np.stack([gx.ravel(), h, gz.ravel()], -1)), quads, (0.07, 0.12, 0.035))
    for p in ground.data.polygons:
        p.use_smooth = True
    tint = ground.data.color_attributes.new("tint", "FLOAT_COLOR", "POINT")
    tint.data.foreach_set("color", np.c_[GROUND[kinds] ** 2.2, np.ones(len(kinds))].astype(np.float32).ravel())
    nodes = ground.data.materials[0].node_tree
    source = nodes.nodes.new("ShaderNodeVertexColor")
    source.layer_name = "tint"
    nodes.links.new(source.outputs["Color"], nodes.nodes["Principled BSDF"].inputs["Base Color"])
    global FirstCorner
    FirstCorner = (x0, z0)
    plants = {
        "g": {name: plant_mesh(name, numbers) for name, numbers in meshes.items()},
        "p": {"stage": np.array([int(p[0]) for p in places]), "mesh": [p[1] for p in places],
              "at": np.array([p[2:7] for p in places], dtype=float), "color": [list(map(int, p[7:10])) for p in places],
              "n": np.array([int(p[10]) for p in places])},
        "m": {"mesh": [m[0] for m in masses], "at": np.array([m[1:10] for m in masses], dtype=float),
              "color": [list(map(int, m[10:])) for m in masses]},
        "d": np.array(trunks),
    }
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
                corners = PRISM if kind == "c" else BOX
                vertices.append(p + (corners * size) @ np.stack([r, u, b]))
                shape = PRISM_FACES if kind == "c" else WEDGE_FACES if kind == "w" else BOX_FACES
                faces.extend([[k + base for k in f] for f in shape])
                base += len(corners)
        if not vertices:
            continue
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
    light(scene, world, sun)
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
            scene.render.filepath = f"{out}/{drive(name, camera, plants)}.png"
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
        grow(plants, (view[0][0], view[0][2]))
        scene.render.filepath = f"{out}/{name}.png"
        bpy.ops.render.render(write_still=True)


main()
