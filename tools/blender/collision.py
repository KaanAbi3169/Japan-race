"""Convex collision proxy in the mesh contract frame (x right, y up, -z forward, metres)."""

import importlib

import numpy as np


def hulls(design):
    """Hand-made stations of the design's special module, or eight boxes measured on the skin."""
    if getattr(design, "HULLS", None):
        return convex(importlib.import_module(design.HULLS).HULLS, 0.76)
    d, s = design, design.SKIN
    wide = lambda y, z: float(np.nanmin(s.side(np.full(3, y), np.array([z - 0.08, z, z + 0.08]))[:, 0])) - 0.01
    top = lambda y, x=0.5: min(float(s.top(x, y)[0, 2]) - 0.01, d.CABIN["belt"] - 0.03)
    low = d.CLEARANCE + 0.03
    a = d.AXLE
    free = lambda size: (size[0], size[0] + 0.05, size[0] + 0.05)  # an open wheel: the space it turns in
    arch, arch_rear = d.ARCH_FRONT or free(d.TIRE_FRONT), d.ARCH_REAR or free(d.TIRE_REAR)
    fr, rr = arch[1], arch_rear[1]
    front, back = a - fr, -a + rr
    screen, rear = s.nose(0.0, d.CABIN["belt"] + 0.03)[0, 1], s.tail(0.0, d.CABIN["belt"] + 0.05)[0, 1]
    roof = d.HEIGHT - 0.05
    ys = np.linspace(rear, screen, 60)
    high = ys[s.top(0.3, ys)[:, 2] > roof - 0.02]
    f1, r1 = d.NOSE - 0.12, d.TAIL + 0.12
    inner = d.TRACK_F / 2 - d.TIRE_FRONT[1] / 2 - 0.13
    wing = lambda z0, y0, y1: [(y0, wide(y0, 0.5), z0, top(y0, 0.7)), (y1, wide(y1, 0.5), z0, top(y1, 0.7))]
    over = arch[0] + arch[2], arch_rear[0] + arch_rear[2]
    boxes = {
        "nose": [(f1, wide(f1, 0.45), low, top(f1)), (a + fr, wide(a + fr, 0.45), low, top(a + fr))],
        "front": [(a + fr, inner, low, top(a + fr)), (front, inner, low, top(front))],
        "front_wings": wing(over[0] + 0.02, a + fr, front),
        "centre": [(front, wide(front, 0.5), low, d.CABIN["belt"] - 0.03), (back, wide(back, 0.5), low, d.CABIN["belt"] - 0.03)],
        "rear": [(back, inner, low, top(back)), (-a - rr, inner, low, top(-a - rr))],
        "rear_wings": wing(over[1] + 0.02, back, -a - rr),
        "tail": [(-a - rr, wide(-a - rr, 0.45), low + 0.05, top(-a - rr)), (r1, wide(r1, 0.45), low + 0.10, top(r1))],
    }
    if len(high):  # an open car has no roof to hit
        boxes["cabin"] = [(screen, 0.60, d.CABIN["belt"] - 0.04, d.CABIN["belt"]), (high.max(), 0.52, d.CABIN["belt"] - 0.04, roof), (high.min(), 0.52, d.CABIN["belt"] - 0.04, roof), (rear, 0.52, d.CABIN["belt"] - 0.04, d.CABIN["belt"])]
    return convex(boxes, d.CABIN["half_width"])


def convex(stations_by_name, foot):
    """Hulls in the mesh contract frame. foot: lower half width of the cabin hull."""
    out = []
    for name, stations in stations_by_name.items():
        v = []
        for y, w, lo, hi in stations:
            base = foot if name == "cabin" else w
            for x, z in ((-base, lo), (base, lo), (-w, hi), (w, hi)):
                v.append([round(float(x), 3), round(float(z), 3), round(float(-y), 3)])
        out.append({"name": name, "type": "convex_hull", "vertices": v})
    return out
