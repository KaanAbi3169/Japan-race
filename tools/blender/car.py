"""Assembly of any car: part list, materials, pivots and merge rules for one level of detail."""

import importlib

import numpy as np

from carkit.mesh import Quality, join

# spacing of the skin mesh, roundness, chamfer limit
LODS = {0: (0.037, 1.0, 0.0), 1: (0.062, 0.46, 0.032), 2: (0.150, 0.22, 1.0)}


def tire_sizes(design):
    """(radius, width) front and rear as they are drawn."""
    return tuple((s[0], getattr(design, "DRAWN_TIRE_" + end, s[1])) for end, s in (("FRONT", design.TIRE_FRONT), ("REAR", design.TIRE_REAR)))


def same_wheels(design):
    front, rear = tire_sizes(design)
    return front == rear and getattr(design, "WHEEL_REAR", None) is None


def hubs(design):
    front, rear = tire_sizes(design)
    return {
        "FL": np.array([-design.TRACK_F / 2, design.AXLE, front[0]]),
        "FR": np.array([design.TRACK_F / 2, design.AXLE, front[0]]),
        "RL": np.array([-design.TRACK_R / 2, -design.AXLE, rear[0]]),
        "RR": np.array([design.TRACK_R / 2, -design.AXLE, rear[0]]),
    }


def build(design, lod=0):
    """{name: (material, pivot, mesh in car coordinates)}. LOD1 and LOD2 are generated coarser, not decimated.

    A design with SPECIAL = "module" is built by that module's build(lod). A design with EXTRA = "module" gets the
    parts of extra(cutter, lod) on top: {name: (material, pivot, mesh)}, None removes a part of the same name.
    """
    h, Quality.round, Quality.bevel_from = {**LODS, **getattr(design, "LODS", {})}[lod]
    Quality.rolled_edges, Quality.far = lod == 0, lod == 2
    if getattr(design, "SPECIAL", None):
        return importlib.import_module(design.SPECIAL).build(lod)
    out = assemble(design, lod, h)
    return {n: (mat, p, mesh.clean(n)) for n, (mat, p, mesh) in out.items() if mesh is not None and len(mesh.f)}


def assemble(design, lod, h):
    import cabin as room
    import details as d
    from exterior import exterior

    skin, c = exterior(design, h)
    out, zero, far = {}, np.zeros(3), lod == 2
    pivots = {k: np.array(v, float) for k, v in design.PIVOTS.items()}
    pivots |= {k[:-1] + "L": v * [-1, 1, 1] for k, v in pivots.items() if k.endswith("_R")}

    def add(name, material, mesh, pivot=zero):
        if mesh is None or not len(mesh.f):
            return
        if name in out:
            material, pivot, old = out[name]
            mesh = join([old, mesh])
        out[name] = (material, np.asarray(pivot, float), mesh)

    def owner(name):
        """Moving part that a small part belongs to."""
        return next((q for q in sorted(pivots, key=len, reverse=True) if name.replace("glass_", "").startswith(q)), None)

    def both(stem, material, mesh, name="door_R"):
        """Right and left copy, moving with the door."""
        for side, m in (("R", mesh), ("L", mesh.mirror())):
            door = name[:-1] + side
            add(f"{door}_{stem}", material, m, pivots.get(door, zero))

    for name, (material, mesh) in skin.items():
        add(name, material, mesh, pivots.get(owner(name), zero))

    # lamps
    nested = {n for q in c.names(*d.LAMP_KINDS) for n in d.inner_lamps(c, q)}
    for name in c.names(*d.LAMP_KINDS, "plate"):
        if name not in c.closed or name.startswith("plate"):
            continue
        kind = c.kind[name]
        style = getattr(design, "LAMP_STYLES", {}).get(name)  # another make than the one its kind asks for
        make = getattr(d, style) if style else d.small_lamp if name in nested or kind in ("light_indicator", "plate") else d.headlamp if kind == "light_front" else d.tail_lamp
        if far and name in nested:
            continue
        for stem, mesh in make(c, name).items():
            material = {"frame": "black_trim", "glass": "glass", "chrome": "chrome", "light": kind}[stem]
            add(name if stem == "light" else f"{name}_{stem}", material, mesh.both())

    # black and bright trim
    for name, others in getattr(design, "COVERED", {}).items():
        if not far:
            add(f"{name}_glass", "glass", d.cover(c, name, others).both())
    for name in c.names("paint"):  # flush handles, a panel of their own in the door
        if not far:
            door = min((n for n in c.names("gap") if n.startswith("door")), key=lambda n: abs(np.mean([p[:, 1].mean() for p in c.closed[n]]) - c.at(name)[0][1]))
            both(name, "paint", c.cut(c.flat(name), (), h, body_uv=c.uv, offset=-0.0008, flange=0.012, gap=0.0018), door)
    for name in c.names("black_trim"):
        if name.startswith("bumper"):
            continue
        if name.startswith("handle"):
            if not far:
                y = c.at(name)[0][1]
                door = min((n for n in c.names("gap") if n.startswith("door")), key=lambda n: abs(np.mean([p[:, 1].mean() for p in c.closed[n]]) - y))
                both("handle", "black_trim", d.handles(c, name), door)
        elif name in getattr(design, "OVERLAYS", ()):
            for door, mesh in c.overlay(name, 0.006, h * 1.4, 0.004).items():
                if door:
                    both(name, "black_trim", mesh, door)
                else:
                    add(name, "black_trim", mesh.both())
        else:
            add(name, "black_trim", d.slot(c, name))
    if not far:
        for name in c.names("chrome"):
            add(name, "chrome", d.badge(c, name) if name in c.closed else d.bar(c, name))
        white, black = d.plates(c, design.PLATE_TEXT)
        add("plates", "plate", white)
        add("plate_text", "black_trim", black)
    else:
        add("plates", "plate", d.plates(c, design.PLATE_TEXT)[0])
    add("wipers", "black_trim", d.wipers(c))

    shell, glass, foot, root = d.mirror_box(c, design.MIRROR[:3], design.MIRROR[3])
    for side, sign in (("R", 1), ("L", -1)):
        f = (lambda q: q) if sign > 0 else (lambda q: q.mirror())
        add(f"mirror_{side}", getattr(design, "MIRROR_KIND", "paint"), f(shell), root * [sign, 1, 1])
        add(f"mirror_{side}_glass", "chrome", f(glass), root * [sign, 1, 1])
        if not far:
            add(f"mirror_{side}_arm", "black_trim", f(foot), root * [sign, 1, 1])

    # wheels
    sizes = tire_sizes(design)
    sets = [d.wheel(sizes[0], design.WHEEL, 72 if far else 48, True)]
    sets.append(sets[0] if same_wheels(design) else d.wheel(sizes[1], getattr(design, "WHEEL_REAR", None) or design.WHEEL, 72 if far else 48, True))
    for name, hub in hubs(design).items():
        for stem, material, mesh in zip(("tire", "rim", "disc"), ("rubber", "rim", "brake_disc" if design.WHEEL.get("spokes") else "metal_dark"), sets[name[0] == "R"]):
            if mesh is not None:
                add(f"wheel_{name}_{stem}", material, (mesh.mirror() if name[1] == "L" else mesh).move(*hub), hub)
        if not far and design.WHEEL.get("spokes"):  # a closed disc hides the caliper
            cal = d.caliper(design.WHEEL["rim"] * hub[2] * 0.74)
            add(f"caliper_{name}", "caliper", (cal.mirror() if name[1] == "L" else cal).move(*hub), hub)

    if far:
        add("interior", "interior_dark", room.cabin_far(design))
        add("underbody", "black_trim", d.underbody(design)[0])
    else:
        tips, core = d.exhaust(design)
        add("exhaust_tips", "chrome", tips)
        add("arch_liners", "interior_dark", d.wheel_wells(c))
        black, metal = d.underbody(design)
        add("underbody", "black_trim", join([black, core]))
        if lod == 0:
            add("chassis_metal", "metal_dark", metal)
        for name, (material, mesh) in room.cabin(c).items():
            add(name, material, mesh)
        for name in c.names("gap"):
            if name.startswith("door"):
                for stem, material, meshes in zip(("card", "card_accent", "card_metal"), ("interior_dark", "interior_accent", "chrome"), room.door_card(c, name)):
                    both(stem, material, join(meshes), name)
        dark, metal = room.steering_wheel(design)
        hub = np.array([design.DRIVER["x"], *design.DRIVER["steering_wheel"]])
        add("steering_wheel", "interior_dark", dark.move(*hub), hub)
        add("steering_wheel_metal", "chrome", metal.move(*hub), hub)
    if getattr(design, "EXTRA", None):
        for name, part in importlib.import_module(design.EXTRA).extra(c, lod).items():
            out.pop(name, None)
            if part is not None:
                out[name] = part
    return out


# Painted panels and bumpers stay separate so damage can bend them; everything else is merged by material to save draw calls.
KEEP = ("bumper_front", "bumper_rear")
BY_MATERIAL = {
    "black_trim": "trim", "chrome": "chrome", "interior_dark": "interior", "interior_accent": "interior_accent", "metal_dark": "metal",
    "plate": "plates", "seat_fabric": "seats", "light_front": "light_front", "light_rear": "light_rear", "light_indicator": "light_indicator",
    "glass": "glass",
}


def target_of(name, material, parts):
    """Runtime part that a detailed part goes into."""
    if name.startswith("steering_wheel_accent"):
        return "interior_accent"
    if name.startswith("steering_wheel_metal"):
        return "chrome"
    if name.startswith(("wheel_", "caliper_", "steering_wheel")) or name in KEEP:
        return name
    if material != "paint":
        return BY_MATERIAL[material]
    if name.startswith("mirror_"):
        return next((p + name[6:8] for p in ("door", "side") if p + name[6:8] in parts), "body")
    if name.startswith("body_"):
        return "body"
    # painted handles and flaps move with the longest panel name they start with
    return next((p for p in sorted(parts, key=len, reverse=True) if p != name and name.startswith(p + "_") and parts[p][0] == "paint" and p.startswith(("door", "side"))), name)


def merged(design, parts, shared_wheel):
    """Runtime part list. shared_wheel: one wheel around its hub instead of four, or one per axle if they differ."""
    groups, hub_of = {}, hubs(design)
    single = same_wheels(design)
    for name, (material, pivot, mesh) in parts.items():
        if name.startswith("wheel_") and shared_wheel:
            corner = name[6:8]
            if corner != "FR" and (single or corner != "RR"):
                continue
            hub = hub_of[corner]
            stem = "wheel" if single else "wheel_front" if corner == "FR" else "wheel_rear"
            groups[stem + name[8:]] = [material, np.array([0, 0, hub[2]]), [mesh.move(-hub[0], -hub[1], 0)]]
            continue
        target = target_of(name, material, parts)
        if target not in groups:
            keep = target == name or target.startswith("door_")
            home = parts[target][1] if keep and target in parts else np.zeros(3)
            groups[target] = [material, home, []]
        groups[target][2].append(mesh)
    return {n: (mat, pivot, join(ms).clean(n)) for n, (mat, pivot, ms) in groups.items()}
