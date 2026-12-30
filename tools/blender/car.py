"""Assembly of the Yoiyami RS: part list, materials and pivots for one level of detail."""

import numpy as np

import details as d
from cabin import COLUMN_TILT, WHEEL_HUB, cabin, cabin_far, doors, steering_wheel
from carkit.mesh import Quality, join
from exterior import FRONT_C, SKIN, exterior
from yoiyami_design import AXLE, TIRE_R, TRACK_F, TRACK_R

HUBS = {
    "FL": np.array([-TRACK_F / 2, AXLE, TIRE_R]),
    "FR": np.array([TRACK_F / 2, AXLE, TIRE_R]),
    "RL": np.array([-TRACK_R / 2, -AXLE, TIRE_R]),
    "RR": np.array([TRACK_R / 2, -AXLE, TIRE_R]),
}
HINGE_R = np.array([0.800, 0.640, 0.55])  # vertical axis in front of the door
HOOD_HINGE = np.array([0.0, 0.790, 0.860])  # rear edge, x axis
TRUNK_HINGE = np.array([0.0, -1.640, 0.915])  # front edge, x axis


# spacing of the skin mesh, roundness, chamfer limit
LODS = {0: (0.037, 1.0, 0.0), 1: (0.062, 0.46, 0.032), 2: (0.150, 0.22, 1.0)}


FAR_DROP = (
    "headlight_reflectors", "bumper_rear_trim", "headlight_housing", "intercooler", "plate_text", "badges", "exhaust_tips", "indicator_rear", "indicator_front",
    *(f"{a}_{s}{b}" for s in "RL" for a, b in (("door", "_handle"), ("door", "_trim"), ("door", "_card"), ("door", "_card_accent"), ("door", "_card_metal"), ("mirror", "_arm"))),
)
# The bonnet does not open in the runtime model, so nothing below it is shipped there.
NEAR_DROP = ("engine_bay", "engine_block", "engine_cover", "engine_pipes", "chassis_metal")


def build(lod=0):
    """{name: (material, pivot, mesh in car coordinates)}. LOD1 and LOD2 are generated coarser, not decimated."""
    h, Quality.round, Quality.bevel_from = LODS[lod]
    Quality.rolled_edges, Quality.far = lod == 0, lod == 2
    skin, k = exterior(h)
    out = {}
    zero = np.zeros(3)
    left = HINGE_R * [-1, 1, 1]

    def add(name, material, mesh, pivot=zero):
        out[name] = (material, np.asarray(pivot, float), mesh)

    pivots = {"door_R": HINGE_R, "door_L": left, "glass_door_R": HINGE_R, "glass_door_L": left, "hood": HOOD_HINGE, "trunk": TRUNK_HINGE}
    pivots["bumper_front"] = np.array([0, 1.95, 0.40])
    pivots["bumper_rear"] = np.array([0, -2.05, 0.45])
    for name, (material, mesh) in skin.items():
        add(name, material, mesh, pivots.get(name, zero))

    # aero, openings
    add("aero_trim", "black_trim", d.aero(k, h))
    liner, cooler = d.grille(k, h)
    add("bumper_front_grille", "black_trim", liner, pivots["bumper_front"])
    add("bumper_rear_trim", "black_trim", join([d.rear_vent_liner(), d.plate_recess()]), pivots["bumper_rear"])
    add("intercooler", "metal_dark", cooler)
    trim_mat, _, trim = out["body_trim"]
    add("body_trim", trim_mat, join([trim, d.louvres(h), d.wipers()]))
    add("spoiler", "black_trim", d.spoiler(), TRUNK_HINGE)

    # lamps
    lamp = d.headlamps()
    add("headlight_lamps", "light_front", lamp["light"])
    add("headlight_reflectors", "chrome", lamp["chrome"])
    add("headlight_housing", "black_trim", join([out["headlight_housing"][2], lamp["dark"]]))
    add("indicator_front", "light_indicator", lamp["amber"])
    tail = d.tail_lamps(h)
    add("taillight", "light_rear", tail["red"])
    add("indicator_rear", "light_indicator", tail["amber"])
    add("reverse_light", "plate", tail["white"])

    # mirrors and handles
    m = d.mirror_right()
    cup, bar = d.handle(k)
    dark, accent, chrome = doors(k)
    for side, flip, hinge in (("R", False, HINGE_R), ("L", True, left)):
        f = (lambda q: q.mirror()) if flip else (lambda q: q)
        root = m["root"] * ([-1, 1, 1] if flip else [1, 1, 1])
        add(f"mirror_{side}", "paint", f(m["shell"]), root)
        add(f"mirror_{side}_glass", "chrome", f(m["glass"]), root)
        add(f"mirror_{side}_arm", "black_trim", f(m["arm"]), root)
        add(f"door_{side}_handle", "paint", f(bar), hinge)
        add(f"door_{side}_trim", "black_trim", f(cup), hinge)
        add(f"door_{side}_card", "interior_dark", f(join(dark)), hinge)
        add(f"door_{side}_card_accent", "interior_accent", f(join(accent)), hinge)
        add(f"door_{side}_card_metal", "chrome", f(join(chrome)), hinge)

    # wheels
    far = lod == 2
    tire, rim, disc, cal = d.tire(72 if far else 48, grooves=lod == 0), d.rim_far() if far else d.rim(detail=lod == 0), d.disc(), d.caliper()
    for name, hub in HUBS.items():
        is_left = name[1] == "L"
        f = (lambda q: q.mirror()) if is_left else (lambda q: q)
        place = lambda q: f(q).move(*hub)
        add(f"wheel_{name}_tire", "rubber", place(tire), hub)
        add(f"wheel_{name}_rim", "rim", place(rim), hub)
        if far:
            continue
        add(f"wheel_{name}_disc", "brake_disc", place(disc), hub)
        add(f"caliper_{name}", "caliper", place(cal if name[0] == "F" else cal.rotate((1, 0, 0), 0)), hub)

    # plates, badges, exhaust
    white, black = d.plates()
    add("plates", "plate", white)
    add("plate_text", "black_trim", black)
    add("badges", "chrome", d.badges())
    tips, core = d.exhaust()
    add("exhaust_tips", "chrome", tips)

    if far:
        add("interior", "interior_dark", cabin_far())
        add("underbody", "black_trim", d.rbox((1.0, 3.9, 0.02), (0, 0, 0.17)))
        for name in FAR_DROP:
            out.pop(name)
        return {n: (mat, p, mesh.clean(n)) for n, (mat, p, mesh) in out.items()}

    # structure
    add("arch_liners", "interior_dark", d.wheel_wells())
    under, metal = d.underbody()
    add("underbody", "black_trim", join([under, core]))
    add("chassis_metal", "metal_dark", metal)
    bay = d.engine_bay()
    add("engine_bay", "black_trim", bay["dark"])
    add("engine_block", "metal_dark", bay["metal"])
    add("engine_cover", "interior_accent", bay["accent"])
    add("engine_pipes", "chrome", bay["chrome"])

    # cabin
    for name, (material, mesh) in cabin(k).items():
        add(name, material, mesh)
    dark, accent, metal = steering_wheel()
    add("steering_wheel", "interior_dark", dark.move(*WHEEL_HUB), WHEEL_HUB)
    add("steering_wheel_accent", "interior_accent", accent.move(*WHEEL_HUB), WHEEL_HUB)
    add("steering_wheel_metal", "chrome", metal.move(*WHEEL_HUB), WHEEL_HUB)
    if lod == 1:
        for name in NEAR_DROP:
            out.pop(name)
    return {n: (mat, p, mesh.clean(n)) for n, (mat, p, mesh) in out.items()}


# Painted panels stay separate so damage can bend them; everything else is merged by material to save draw calls.
MERGE = {
    "mirror_R": "door_R", "mirror_L": "door_L", "door_R_handle": "door_R", "door_L_handle": "door_L",
    "glass_windshield": "glass", "glass_rear": "glass", "glass_quarter": "glass", "headlight_glass": "glass",
    "glass_door_R": "glass", "glass_door_L": "glass",
}
BY_MATERIAL = {
    "black_trim": "trim", "chrome": "chrome", "interior_dark": "interior", "interior_accent": "interior_accent", "metal_dark": "metal",
    "plate": "plates", "seat_fabric": "seats", "light_front": "light_front", "light_rear": "light_rear", "light_indicator": "light_indicator",
}


def merged(parts, shared_wheel):
    """Runtime part list. shared_wheel: one wheel around its hub instead of four."""
    groups = {}
    for name, (material, pivot, mesh) in parts.items():
        if name.startswith("wheel_") and shared_wheel:
            if not name.startswith("wheel_FR"):
                continue
            hub = HUBS["FR"]
            groups["wheel" + name[8:]] = [material, np.array([0, 0, TIRE_R]), [mesh.move(-hub[0], -hub[1], 0)]]
            continue
        if name.startswith("steering_wheel_accent"):
            target = "interior_accent"
        elif name.startswith("steering_wheel_metal"):
            target = "chrome"
        elif name.startswith(("wheel_", "caliper_", "steering_wheel")):
            target = name
        else:
            target = MERGE.get(name) or (name if material in ("paint", "glass") else BY_MATERIAL[material])
        if target not in groups:
            keep = target == name or target.startswith("door_")
            home = parts[target][1] if keep and target in parts else np.zeros(3)
            groups[target] = [material, home, []]
        groups[target][2].append(mesh)
    return {n: (mat, pivot, join(ms).clean(n)) for n, (mat, pivot, ms) in groups.items()}
