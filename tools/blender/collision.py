"""Convex collision proxy of the Setsuna RS in the mesh contract frame (x right, y up, -z forward, metres)."""

# name: list of (y forward, half width, z bottom, z top) stations in modelling space
HULLS = {
    "nose": [(2.14, 0.45, 0.16, 0.60), (1.63, 0.84, 0.16, 0.74)],
    "front": [(1.63, 0.46, 0.18, 0.76), (0.72, 0.46, 0.18, 0.86)],
    "front_wings": [(1.63, 0.85, 0.68, 0.74), (0.92, 0.85, 0.68, 0.82)],
    "centre": [(0.92, 0.85, 0.16, 0.84), (-0.92, 0.86, 0.16, 0.88)],
    "rear": [(-0.92, 0.50, 0.18, 0.88), (-1.63, 0.50, 0.20, 0.92)],
    "rear_wings": [(-0.92, 0.86, 0.68, 0.86), (-1.63, 0.86, 0.68, 0.88)],
    "tail": [(-1.63, 0.84, 0.18, 0.90), (-2.22, 0.66, 0.30, 0.92)],
    "cabin": [(0.66, 0.70, 0.84, 0.90), (0.00, 0.56, 0.84, 1.24), (-0.80, 0.55, 0.84, 1.22), (-1.62, 0.52, 0.84, 0.96)],
}


def hulls():
    out = []
    for name, stations in HULLS.items():
        v = []
        for y, w, lo, hi in stations:
            base = 0.76 if name == "cabin" else w
            for x, z in ((-base, lo), (base, lo), (-w, hi), (w, hi)):
                v.append([round(x, 3), round(z, 3), round(-y, 3)])
        out.append({"name": name, "type": "convex_hull", "vertices": v})
    return out
