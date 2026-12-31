"""Hard parts of any car, sized by its design file: wheels, lamps, plates, mirrors, handles, liners, underbody."""

import bpy
import numpy as np
from mathutils.geometry import delaunay_2d_cdt

import designs.kit as kit
from carkit.mesh import Mesh, Quality, inside, join, lathe, loft, panel, plate, rbox, resample, rsection, segments_for, shade, tube, unit
from exterior import dense, grow, path


def text(string, size, depth, center, turn=0.0, tilt=0.0, resolution=2):
    """Lettering as solid geometry. Faces +y before turning."""
    resolution = resolution if Quality.round >= 0.9 else 0
    depth = depth if Quality.round >= 0.9 else 0.0
    c = bpy.data.curves.new("text", "FONT")
    c.body, c.size, c.extrude, c.align_x, c.align_y, c.resolution_u = string, size, depth, "CENTER", "CENTER", resolution
    o = bpy.data.objects.new("text", c)
    bpy.context.scene.collection.objects.link(o)
    bpy.context.view_layer.update()
    me = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
    me.calc_loop_triangles()
    v = np.array([tuple(p.co) for p in me.vertices])
    f = np.array([tuple(t.vertices) for t in me.loop_triangles])
    o.to_mesh_clear()
    bpy.data.objects.remove(o)
    bpy.data.curves.remove(c)
    m = shade(v, f, 30)
    keep = m.n[m.f[:, 0]][:, 2] > -0.5  # the back is never seen
    m = Mesh(m.v, m.f[keep], m.n)
    # text plane x,y facing +z -> facing +y
    m = Mesh(m.v[:, [0, 2, 1]] * [-1, 1, 1], m.f, m.n[:, [0, 2, 1]] * [-1, 1, 1])
    if tilt:
        m = m.rotate((1, 0, 0), tilt)
    if turn:
        m = m.rotate((0, 0, 1), turn)
    return m.move(*center)


# -- wheels --------------------------------------------------------------------------------------------------------------
def disc(r=0.163, seg=40):
    if not Quality.rolled_edges:  # no vent groove, no inboard face
        return lathe([(-0.018, r), (0.010, r), (0.010, 0.094), (0.022, 0.082), (0.022, 0.030)], 52, "x", 30)
    return lathe([(-0.018, 0.090), (-0.018, r), (-0.007, r), (-0.007, r - 0.010), (-0.001, r - 0.010), (-0.001, r), (0.010, r), (0.010, 0.094), (0.022, 0.082), (0.022, 0.030)], seg, "x", 30)


def caliper(r=0.163, center=160.0, span=62.0):
    """Four piston monobloc; `center` is the angle seen from +x (0 = forward, 90 = up)."""
    a = np.radians(np.linspace(center - span / 2, center + span / 2, 9 if Quality.rolled_edges else 5))
    lo, hi = r - 0.052, r + 0.016
    sec = [(-0.050, lo + 0.004), (-0.050, hi - 0.012), (-0.038, hi), (0.028, hi), (0.040, hi - 0.012), (0.040, lo + 0.004), (0.034, lo), (0.013, lo), (0.013, r + 0.004), (-0.021, r + 0.004), (-0.021, lo), (-0.044, lo)]
    rings = [[(x, q * np.cos(t), q * np.sin(t)) for x, q in sec] for t in a]
    parts = [loft(rings, True, True, 32)]
    for t in np.radians((center - span / 4, center + span / 4)):
        q = r - 0.018
        parts.append(lathe([(0.038, 0.021), (0.0445, 0.019), (0.0445, 0.0)], 14, "x", 30, (0, q * np.cos(t), q * np.sin(t))))
    m = join(parts)
    c = m.v[m.f].mean(1)
    return m


def tire(radius, width, rim, seg=48):
    """Tire around its hub. rim: radius of its seat."""
    r, w = radius, width / 2
    p = [(-0.86 * w, rim), (-0.95 * w, rim + 0.008), (-w + 0.001, rim + 0.022), (-w, r * 0.86), (-w + 0.004, r - 0.024), (-w + 0.012, r - 0.007), (-w + 0.026, r - 0.0008)]
    if Quality.rolled_edges:
        side = list(p)
        for c in np.linspace(-0.5, 0.5, 4) * width:
            c *= 0.90 - 0.026 / w
            p += [(c - 0.0045, r), (c - 0.003, r - 0.006), (c + 0.003, r - 0.006), (c + 0.0045, r)]
    else:
        side = p = [p[i] for i in (0, 3, 5, 6)]
        seg = 72 if Quality.far else 70
    return lathe([*p, *((-a, b) for a, b in reversed(side))], seg, "x", 40)


def holed_disc(profile, outer, holes, ring, size, seg):
    """Pressed steel disc: x = profile(r), round holes with folded edges."""
    a = np.linspace(0, 2 * np.pi, seg, endpoint=False)
    turn = lambda r, t: np.stack([r * np.cos(t), r * np.sin(t)], 1)
    loops = [turn(outer, a)]
    n = 14 if Quality.rolled_edges else 8
    for t in np.linspace(0, 2 * np.pi, holes, endpoint=False) + np.pi / max(holes, 1):
        loops.append(turn(ring, np.array([t])) + turn(size, np.linspace(0, 2 * np.pi, n, endpoint=False) + t))
    rings = [turn(r, a) for r in profile[1:-1, 0]]  # the folds of the pressing are edges
    pts, edges, at = [], [], 0
    for q in [*loops, *rings]:
        pts.append(q)
        edges += [(at + i, at + (i + 1) % len(q)) for i in range(len(q))]
        at += len(q)
    v, _, f, *_ = delaunay_2d_cdt([tuple(p) for p in np.concatenate([*pts, np.zeros((1, 2))])], edges, [], 0, 1e-6)
    v = np.array([tuple(p) for p in v])
    f = np.array([t for t in f if len(t) == 3], int)
    c = v[f].mean(1)
    for q in loops[1:]:
        keep = ~inside(q, c)
        f, c = f[keep], c[keep]
    x = np.interp(np.linalg.norm(v, axis=1), profile[:, 0], profile[:, 1])
    m = shade(np.stack([x, v[:, 0], v[:, 1]], 1), f, 40)
    parts = [m if m.n[:, 0].sum() > 0 else m.flip()]
    for q in loops[1:] if Quality.rolled_edges else ():
        front = np.interp(np.linalg.norm(q, axis=1), profile[:, 0], profile[:, 1])
        centre = np.array([0, *q.mean(0)])
        rings = [np.stack([front - d, *q.T], 1) for d in (0.0, 0.012)]
        w = loft([np.concatenate([r, r[:1]]) for r in rings], False, False, 60)
        parts.append(w if np.sum((w.v - centre) * w.n * [0, 1, 1]) < 0 else w.flip())
    return join(parts)


def barrel(rim, half, seg, through):
    """Lip and inside of the rim, seen from outside. through: down to the inner edge, for spokes one looks between; else the far side of the tire, which
    is turned away there, shows the road."""
    if not Quality.rolled_edges:
        end = (-half * 0.9, rim - 0.018) if through else (half * 0.42, rim - 0.013)
        return [lathe([(half + 0.001, rim), (half - 0.004, rim - 0.009), end], 44, "x", 50)]
    lip = [(half - 0.004, rim + 0.0015), (half + 0.001, rim), (half + 0.001, rim - 0.005), (half - 0.006, rim - 0.010), (half - 0.022, rim - 0.016), (-half * 0.9, rim - 0.022)]
    out = [lathe(lip, seg, "x", 45)]
    if Quality.rolled_edges:
        out.append(lathe([(-half, rim), (half - 0.004, rim + 0.0005)], max(16, seg // 2), "x"))
    return out


def nuts(count, radius, x, size=0.0085):
    out = []
    for t in np.linspace(0, 2 * np.pi, count, endpoint=False) + np.pi / 4:
        out.append(lathe([(x, size), (x + 0.012, size * 0.94), (x + 0.015, size * 0.6), (x + 0.015, 0.0)], 6 / min(1, Quality.round), "x", 30, (0, radius * np.cos(t), radius * np.sin(t))))
    return out


def wheel(tire_size, w, seg=48, through=False):
    """(tire, rim, disc or None) around the hub, outside at +x. w: WHEEL of the design, lengths as shares of the rim radius. through: see barrel."""
    radius, width = tire_size
    half = width * 0.42
    rim = w["rim"] * radius
    share = np.array(w.get("rings", ()))
    parts = barrel(rim, half, seg, through and bool(w.get("spokes")) and not Quality.far)
    outer = rim - 0.012
    if w.get("spokes"):
        parts += arms(w, rim, half)
        parts.append(lathe([(half * 0.2, rim * 0.33), (half * 0.62, rim * 0.31), (half * 0.70, rim * 0.24), (half * 0.70, 0.0)], 30, "x", 35))
        face, bolt = half * 0.62, rim * 0.22
    else:
        # dished steel disc: raised ring outside, hollow with the holes, hub in the middle
        lo = share.min() if len(share) > 1 else 0.56
        count, ring, size = w.get("holes", (0, 0.74, 0.08))
        k = rim / outer
        a, b = (ring - size - 0.022) * k, (ring + size + 0.022) * k  # the flat bottom that holds the holes
        p = np.array([(0.0, 0.30), (min(lo, a - 0.12), 0.30), (a - 0.05, 0.36), (a, 0.12), (b, 0.10), (min(b + 0.05, 0.98), 0.42), (1.0, 0.46)])
        if Quality.far:
            p = p[[0, 2, 3, 4, 6]]
        profile = np.stack([p[:, 0] * outer, p[:, 1] * half], 1)
        parts.append(holed_disc(profile, outer, 0 if Quality.far else count, ring * rim, size * rim, 40 if Quality.rolled_edges else 20))
        face, bolt = 0.33 * half, rim * (w.get("cap", 0.3) + lo) / 2
    if w.get("cap"):
        c = w["cap"] * rim
        high = face + 0.026
        cap = [(face - 0.004, c), (high - 0.012, c * 0.97), (high - 0.003, c * 0.84), (high, c * 0.6), (high + 0.001, c * 0.30), (high - 0.002, c * 0.26), (high - 0.002, 0.0)]
        parts.append(lathe(cap if Quality.rolled_edges else [cap[i] for i in (0, 1, 3, 6)], 32, "x", 40))
    if not Quality.far:
        parts += nuts(w.get("nuts", 0), bolt, face)
    if w.get("lock"):  # one central nut
        parts.append(lathe([(face, rim * 0.15), (face + 0.030, rim * 0.13), (face + 0.034, rim * 0.09), (face + 0.034, 0.0)], 6 / min(1, Quality.round), "x", 25))
    brake = None if Quality.far else disc(rim * 0.74).move(x=-0.030) if w.get("spokes") else lathe([(-0.030, rim * 0.80), (0.004, rim * 0.80), (0.006, 0.0)], 30, "x")
    return tire(radius, width, rim, seg), join(parts), brake


def arms(w, rim, half):
    """Straight arms: `width` at hub and rim, `pair` moves two bars apart, `reach` from hub to rim."""
    out = []
    lo, hi = w.get("reach", (0.2, 0.93))
    wide = w.get("width", (0.2, 0.2))
    for t in np.linspace(0, 2 * np.pi, w["spokes"], endpoint=False) + np.pi / 2:
        for s in (-1, 1) if w.get("pair") else (0,):
            rings = []
            for u in np.linspace(0, 1, 4 if Quality.rolled_edges else 2 if Quality.far else 3):
                r, b = rim * (lo + (hi - lo) * u), rim * (wide[0] + (wide[1] - wide[0]) * u) / 2
                x = half * (0.62 + 0.30 * u**1.6)
                e, n = np.array([0, np.cos(t), np.sin(t)]), np.array([0, -np.sin(t), np.cos(t)])
                c = e * r + n * s * w.get("pair", 0) * rim / 2 + n * w.get("sweep", 0) * rim * u * u
                ax = np.array([1.0, 0, 0])
                rings.append([c + ax * x + n * b * 0.7, c + ax * (x - 0.006) + n * b, c + ax * (x - 0.026) + n * b * 0.85, c + ax * (x - 0.026) - n * b * 0.85, c + ax * (x - 0.006) - n * b, c + ax * x - n * b * 0.7])
                if Quality.far:
                    rings[-1] = [rings[-1][i] for i in (0, 2, 3, 5)]
            m = loft(rings, True, False, 32)
            out.append(m if np.sum((m.v - m.v.mean(0)) * m.n) > 0 else m.flip())
    return out


# -- lamps ---------------------------------------------------------------------------------------------------------------
LAMP_KINDS = ("light_front", "light_rear", "light_indicator")


def tub(c, q, d0, d1, shrink):
    """Wall from the edge of a lamp down into it, facing inwards. q: polygon in the unrolled plane."""
    p = c.skin.lift(q)
    p = np.stack([np.append(k, k[0]) for k in p.T], 1)
    p = resample(p, 0.05 if not Quality.rolled_edges else 0.02, 1.2)
    n = c.skin.normal(p)
    mid = p[:-1].mean(0)
    deep = p - n * d1
    deep = deep + (mid - n.mean(0) * d1 - deep) * shrink
    m = loft([p - n * d0, deep], False, False, 50)
    side = m.v - (mid - n.mean(0) * (d0 + d1) / 2)
    side = side - np.outer(side @ unit(n.mean(0)), unit(n.mean(0)))
    return m if np.sum(side * m.n) < 0 else m.flip()


def headlamp(c, name):
    """Deep lamp: black frame, clear cover, bright bowl, a large lens and a narrow one beside it."""
    d = getattr(c.d, "LAMP_DEPTH", 0.05)
    q = c.flat(name)[0]
    if Quality.far:
        return {"light": c.cut([q], (), offset=-0.004, flange=0, gap=0.004)}
    ring = grow(q, -0.009)
    inner = grow(q, -0.024)
    lo, hi = inner.min(0), inner.max(0)
    split = lo[0] + (hi[0] - lo[0]) * 0.30  # the narrow cell sits at the outer side
    gap = 0.004
    box = lambda a, b: np.array([(a, lo[1] - 1), (b, lo[1] - 1), (b, hi[1] + 1), (a, hi[1] + 1)])
    lens = lambda a, b, off: c.islands([inner, dense(box(a, b))], lambda p: inside(inner, p) & (p[:, 0] > a) & (p[:, 0] < b), c.h, off, 0.016, 0.0)
    out = {
        "frame": c.cut([q], [ring], offset=-0.0015, flange=0.012, gap=0.0025),
        "glass": c.cut([ring], (), c.h * 1.5, offset=-0.004, flange=0, gap=0.0),
        "chrome": join([tub(c, ring, 0.006, d, 0.10), c.cut([ring], (), c.h * 1.5, offset=-d + 0.002, flange=0, gap=0.004)]),
        "light": join([lens(split + gap, hi[0] + 1, -d * 0.62), lens(lo[0] - 1, split - gap, -d * 0.45)]),
    }
    return out


def lantern(c, name):
    """Square ring of light around a clear bowl with one square lens: a ship's lantern seen from the front."""
    if Quality.far:
        return {"light": c.cut([c.flat(name)[0]], (), offset=-0.004, flange=0, gap=0)}
    d = getattr(c.d, "LAMP_DEPTH", 0.05)
    q = c.flat(name)[0]
    ring, a, b, lens = (grow(q, -m) for m in (0.008, 0.011, 0.027, 0.050))
    return {
        "frame": c.cut([q], [ring], offset=-0.0015, flange=0.012, gap=0.0025),
        "glass": c.cut([ring], (), c.h * 1.5, offset=-0.004, flange=0, gap=0.0),
        "chrome": join([tub(c, ring, 0.006, d, 0.16), c.cut([ring], (), c.h * 1.5, offset=-d + 0.002, flange=0, gap=0.004)]),
        "light": join([c.cut([a], [b], offset=-0.010, flange=0.012, gap=0.0004), c.cut([lens], (), offset=-d * 0.5, flange=0.020, gap=0.0004)]),
    }


def tail_lamp(c, name):
    """Flat block: black base, lens cut around the smaller lamps inside it and divided by thin grooves."""
    q = c.flat(name)[0]
    if Quality.far:
        return {"light": c.cut([q], (), offset=-0.004, flange=0, gap=0.003)}
    lens = grow(q, -0.006)
    cuts = [grow(c.flat(n)[0], 0.002) for n in inner_lamps(c, name)]
    lines = []
    for view, outline in getattr(c.d, "GROOVES", {}).get(name, []):
        p = np.array(outline, float)
        lines.append(dense(c.skin.to_domain(c.lift(view, dense(p, 0.02), name))))
    # A lamp close to the edge of the lens reaches it, no hair-thin strip stays between them: straight on, not around its corners.
    moves = [np.array(m) * getattr(c.d, "LAMP_MARGIN", 0.012) for m in ((1, 0), (-1, 0), (0, 1), (0, -1))]
    beside = [(cut + m, lens - m) for cut in cuts for m in moves]  # in the first and outside the second: between lamp and edge

    def keep(p):
        some = lambda polygons: np.any([np.zeros(len(p), bool), *(inside(x, p) for x in polygons)], axis=0)
        strip = np.any([np.zeros(len(p), bool), *(inside(a, p) & ~inside(b, p) for a, b in beside)], axis=0)
        return inside(lens, p) & ~some([*cuts, *lines]) & ~strip

    return {
        "frame": join([c.cut([q], [lens], offset=-0.0015, flange=0.012, gap=0.0025), c.cut([lens], (), c.h * 1.5, offset=-0.013, flange=0, gap=0)]),
        "light": c.islands([lens, *cuts, *lines, *(x for pair in beside for x in pair)], keep, c.h, -0.004, 0.008, 0.0004),
    }


def small_lamp(c, name):
    q = c.flat(name)[0]
    if Quality.far:
        return {"light": c.cut([q], (), offset=-0.001, flange=0, gap=0)}
    return {"light": c.cut([q], (), offset=-0.0035, flange=0.008, gap=0.001)}


def inner_lamps(c, name):
    """Lamps drawn inside another lamp."""
    big = c.flat(name)[0]
    return [n for n in c.names(*LAMP_KINDS, "plate") if n != name and not n.startswith("plate") and n in c.closed and inside(big, c.flat(n)[0]).mean() > 0.5]


# -- things on the skin ----------------------------------------------------------------------------------------------------
def handles(c, name):
    """Pull flap in a shallow black dish."""
    lo, hi = c.closed[name][0].min(0), c.closed[name][0].max(0)
    y = np.linspace(lo[1] + 0.008, hi[1] - 0.008, 5 if Quality.rolled_edges else 3)
    p = c.skin.side(y, 0 * y + (lo[2] + hi[2]) / 2 + 0.004)
    n = c.skin.normal(p)
    size = (hi[2] - lo[2]) * 0.55
    sec = np.array([(0.000, -0.5), (0.011, -0.42), (0.014, 0.0), (0.011, 0.42), (0.000, 0.5)])
    if not Quality.rolled_edges:
        sec = sec[[0, 1, 3, 4]]
    rings = [[q + m * a + np.array([0, 0, b * size]) for a, b in sec] for q, m in zip(p, n)]
    bar = loft(rings, True, True, 40)
    bar = bar if np.sum((bar.v - bar.v.mean(0)) * bar.n) > 0 else bar.flip()
    dish = c.overlay(name, 0.0012, flange=0.003)
    return join([bar, *dish.values()])


def number_plate(text_lines, mid, y, z, turn=0):
    """One plate as a flat box with invented text, its middle at x = mid. y: its middle along the car, times -1 at the rear. (white, black)"""
    s = 1 if turn == 0 else -1
    white, black = rbox((0.330, 0.006, 0.165), (mid, y * s, z), 0.0025), []
    f = (y + 0.0035) * s
    if Quality.rolled_edges:
        black.append(text(text_lines[0], 0.034, 0.0008, (mid, f, z + 0.052), turn, 0, 1))
    number = text(text_lines[1], 0.088, 0.0008, (0, 0, 0), turn, 0, 1)
    number.v *= [min(1, 0.290 / np.ptp(number.v[:, 0])), 1, 1]  # long numbers are set narrower, as on real plates
    black.append(number.move(mid, f, z - 0.020))
    if not Quality.far:
        black.append(rbox((0.346, 0.010, 0.181), (mid, (y - 0.006) * s, z), 0.004))
    return white, black


def plates(c, text_lines):
    """Number plates on the skin: (white, black)."""
    white, black = [], []
    for name, turn in (("plate_front", 0), ("plate_rear", 180)):
        if name not in c.closed:
            continue
        p = c.closed[name][0]
        s = 1 if turn == 0 else -1
        z = (p[:, 2].min() + p[:, 2].max()) / 2
        mid = round(float(p[:, 0].min() + p[:, 0].max()) / 2, 4) + 0.0  # a plate may sit beside the middle
        x = np.linspace(-0.16, 0.16, 9) + mid if mid else np.linspace(0, 0.16, 5)
        view = c.skin.nose if s > 0 else c.skin.tail
        y = max((view(x, 0 * x + z + dz)[:, 1] * s).max() for dz in (-0.07, 0, 0.07)) + 0.006
        w, b = number_plate(text_lines, mid, y, z, turn)
        white.append(w)
        black += b
    return join(white), join(black)


def badge(c, name="badge"):
    """The outline of the design as a raised metal mark."""
    p = c.closed[name][0]
    mid, n = c.at(name)
    q = resample(np.concatenate([p, p[:1]]), 0.012, 0.6)[:-1]
    rings = [q - n * 0.004, q + n * 0.003, mid + (q - mid) * 0.82 + n * 0.0055]
    m = loft(rings, True, True, 32)
    return m if np.sum((m.v - (mid - n * 0.002)) * m.n) > 0 else m.flip()


def recessed(c, name):
    """Flat light on the floor of a dark opening: bright frame, lens inside it."""
    q = c.flat(name)[0]
    d = getattr(c.d, "LAMP_DEPTH", 0.05) * 0.45
    if Quality.far:
        return {"light": c.cut([q], (), offset=-0.004, flange=0, gap=0)}
    ring = grow(q, -0.005)
    return {
        "chrome": c.cut([q], [ring], offset=-d, flange=0.012, gap=0.0004),
        "light": c.cut([ring], (), offset=-d - 0.002, flange=0.006, gap=0.0004),
    }


def cover(c, name, others):
    """Clear pane over a dark opening, cut around the lamps that reach into it."""
    q = c.flat(name)[0]
    return c.cut([grow(q, -0.001)], [grow(c.flat(n)[0], 0.001) for n in others], c.h * 1.5, offset=-0.0035, flange=0, gap=0.001)


def bar(c, name):
    """Thin bright strip across an opening, from centre line to centre line."""
    return c.cut(c.flat(name), (), offset=-0.003, flange=0.010, gap=0.0004).both()


SLOT_REACH = 0.022  # m the back of an opening goes on behind its edge, else light shows below it from above


def slot(c, name, depth=0.030, blades=1):
    """Dark back of an opening with thin blades across it."""
    blades, depth = getattr(c.d, "SLOTS", {}).get(name, (blades, depth))
    back = c.cut([grow(c.flat(name)[0], SLOT_REACH)], [], offset=-depth, flange=0, gap=0.0, max_error=None if Quality.far else 10)
    out = [back.both() if name in c.chains else join([back, back.mirror()])]
    p = c.chains.get(name)
    if p is not None and not Quality.far:
        x = np.linspace(0, p[:, 0].max() - 0.004, 9 if Quality.rolled_edges else 5)
        z0, z1 = p[:, 2].min(), p[:, 2].max()
        view = c.skin.nose if p[0, 1] > 0 else c.skin.tail
        for i in range(blades):
            s = view(x, 0 * x + z0 + (z1 - z0) * (i + 1) / (blades + 1))
            n = c.skin.normal(s)
            t = (z1 - z0) * 0.07
            m = loft([[a - b * 0.006 + [0, 0, 0.6 * t], a - b * 0.006 - [0, 0, 0.6 * t], a - b * 0.028 - [0, 0, t], a - b * 0.028 + [0, 0, t]] for a, b in zip(s, n)], False, False, 40)
            out.append((m if np.sum((m.v - s.mean(0)) * m.n) > 0 else m).both())
    return join(out)


def mirror_box(c, centre, half, foot=True):
    """Plain door mirror: rounded box, glass on the rear face, short foot (None without `foot`). half: half sizes (x, y, z)."""
    m, (hx, hy, hz) = np.array(centre, float), half
    rings = []
    for y, s in ((1.0, 0.62), (0.72, 0.90), (0.1, 1.0), (-0.92, 1.0), (-1.0, 0.97)):
        r = rsection(2 * hx * s, 2 * hz * s, segments_for(28, 12), 5.0)
        rings.append(np.stack([m[0] + r[:, 0], m[1] + y * hy - 0.10 * r[:, 0], m[2] + r[:, 1]], 1))
    if not Quality.rolled_edges:
        rings = [rings[i] for i in (0, 1, 3)]
    shell = loft(rings, True, True, 48)
    shell = shell if np.sum((shell.v - m) * shell.n) > 0 else shell.flip()
    r = rsection(2 * hx * 0.88, 2 * hz * 0.86, segments_for(28, 12), 5.0)
    g = np.stack([m[0] + r[:, 0], m[1] - hy * 1.0 - 0.0015 - 0.10 * r[:, 0], m[2] + r[:, 1]], 1)
    n = len(g)
    face = shade(np.concatenate([g, [g.mean(0)]]), [(i, (i + 1) % n, n) for i in range(n)], 60)
    face = face if face.n[:, 1].mean() < 0 else face.flip()
    if not foot:
        return shell, face, None, m
    z = m[2] - hz * 0.55
    root = c.skin.side(m[1], z)[0]
    foot = loft([[(x, m[1] + a * w, z + b * t) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))] for x, w, t in ((root[0] - 0.012, hy * 1.1, hz * 0.50), (root[0] + 0.012, hy * 0.9, hz * 0.42), (m[0] - hx * 0.7, hy * 0.6, hz * 0.34))], True, True, 40)
    foot = foot if np.sum((foot.v - foot.v.mean(0)) * foot.n) > 0 else foot.flip()
    return shell, face, foot, root


def wipers(c):
    """Two parked wipers along the foot of the windscreen."""
    if Quality.far:
        return None
    base = c.chains["glass_windshield"]
    half, z = base[:, 0].max(), base[0, 2]
    out = []
    for x0, x1 in ((half * 0.72, -half * 0.10), (-half * 0.16, -half * 0.94)):
        a = np.linspace(x0, x1, 7 if Quality.rolled_edges else 4)
        p = c.skin.nose(np.abs(a), 0 * a + z + 0.018 + 0.03 * np.linspace(0, 1, len(a)))
        p[:, 0] = a
        n = c.skin.normal(np.abs(p) * [1, 1, 1])
        blade = p + n * 0.009
        out.append(tube(blade, 0.0045, 4, True, 30, 1.6))
        root = np.array([x0 + 0.03, *c.skin.nose(abs(x0 + 0.03), z - 0.004)[0][1:]]) + [0, 0.012, 0.004]
        mid = blade[len(a) // 2] + [0, 0.004, 0.010]
        out.append(tube([root, (root + mid) / 2 + [0, 0.004, 0.012], mid], [0.009, 0.007, 0.005], 6, True, 50, 0.6))
    return join(out)


def exhaust(design):
    """Tail pipes at (x, z, radius): (tips, dark cores)."""
    tips, cores = [], []
    for x, z, r in design.EXHAUST:
        # the end looks 14 mm out of the bumper above it, wherever that is
        y = design.SKIN.tail(abs(x), z + r)[0, 1]
        prof = [(-0.16, r * 0.90), (0.0, r * 0.96), (0.012, r), (0.014, r * 0.94), (0.010, r * 0.86), (-0.10, r * 0.84)]
        if not Quality.rolled_edges:
            prof = [(-0.16, r * 0.90), (0.0, r), (0.0, r * 0.80), (-0.06, r * 0.80)]  # tube with a flat ring as its end
        around = 22 if Quality.rolled_edges else 34  # the dark end wall has as many corners as the pipe, else light falls past it
        tips.append(lathe(prof, around, "y", 35).rotate((0, 0, 1), 180).rotate((1, 0, 0), 12).move(x, y, z))
        cores.append(lathe([(-0.03, r * 0.86), (-0.03, 0.0)], around, "y").rotate((0, 0, 1), 180).rotate((1, 0, 0), 12).move(x, y, z))
    return join(tips), join(cores)


# -- hidden structure --------------------------------------------------------------------------------------------------------
LINER = 0.024  # m between the wheel opening and its liner
INSET = 0.010  # m between skin and edge of a cover; the sheet of the body is folded in by 18 mm, so they overlap
LOCK = np.radians(40)  # the largest steering angle in the catalogue


def liner_wall(d, front):
    """x of the inner wall of a liner: where the cabin may begin beside a wheel. In front the tire turns by LOCK."""
    if front:
        return d.TRACK_F / 2 - d.TIRE_FRONT[0] * np.sin(LOCK) - d.TIRE_FRONT[1] / 2 * np.cos(LOCK) - 0.010
    return d.TRACK_R / 2 - d.TIRE_REAR[1] / 2 - 0.05


def liner_top(d, y):
    """Height of the liners at y, 0 away from the wheels. Cabin parts outside liner_wall end there."""
    z = np.zeros(np.shape(y))
    for arch, wy in ((d.ARCH_FRONT, d.AXLE), (d.ARCH_REAR, -d.AXLE)):
        if arch is not None:
            a = np.linspace(np.pi, 0, 181)
            r = kit.arch_radius(a, *arch[1:]) + LINER
            z = np.maximum(z, np.interp(y, wy + r * np.cos(a), arch[0] + r * np.sin(a), 0, 0))
    return z


def liner_foot(arch, z):
    """Distance of a liner from the middle of its wheel, along the car, at a height below that middle."""
    a = np.radians(np.linspace(-32, 0, 33))
    r = kit.arch_radius(a, *arch[1:]) + LINER
    return float(np.interp(z, arch[0] + r * np.sin(a), r * np.cos(a)))


def wheel_wells(c, seg=22):
    """Liners between the opening and the frame, hollow above the wheel. Two sheets: from the cabin they are the wheel boxes."""
    d, seg, out = c.d, segments_for(seg, 10), []
    foot = getattr(d, "LINER_FOOT", 0.25)  # lower edge of the inner wall; without a frame beside it the wall has to reach the floor
    for arch, wy, track, size, front in ((d.ARCH_FRONT, d.AXLE, d.TRACK_F, d.TIRE_FRONT, True), (d.ARCH_REAR, -d.AXLE, d.TRACK_R, d.TIRE_REAR, False)):
        if arch is None:
            continue
        inner = liner_wall(d, front)
        a = np.radians(np.linspace(-32, 212, seg))
        r = kit.arch_radius(a, *arch[1:]) + LINER
        y, z = wy + r * np.cos(a), np.maximum(d.SILL_Z, arch[0] + r * np.sin(a))
        outer = c.skin.side(y, z)[:, 0] - 0.012
        n = len(a)
        # a low bonnet: the skin beside a wing crest lies lower than the top of the opening, there the liner follows it
        across = np.linspace(0, 1, 9)
        x = inner + (outer - inner)[:, None] * across
        roof = c.skin.top(x.ravel(), np.repeat(y, 9))[:, 2].reshape(n, 9) - 0.014
        low = np.minimum(z[:, None], roof)
        if (low < z[:, None] - 1e-6)[a.clip(0, np.pi) == a].any():
            low = np.where(((a > 0.2) & (a < np.pi - 0.2))[:, None], low, z[:, None])
            m = join([
                loft([[(u, q, h) for u, h in zip(p, k)] for p, q, k in zip(x, y, low)], False, False, 40, (0, 0, -1)),
                loft([[(inner, q, h), (inner, q, min(h, foot))] for q, h in zip(y, low[:, 0])], False, False, 40, (1, 0, 0)),
            ])
            out += [m, m.copy().flip().offset(0.002)]
            continue
        v = [(inner, *q) for q in zip(y, z)] + list(zip(outer, y, z))
        f = [(i, i + 1, n + i + 1) for i in range(n - 1)] + [(i, n + i + 1, n + i) for i in range(n - 1)]
        v.append((inner, wy, foot))
        f += [(i, 2 * n, i + 1) for i in range(n - 1)]
        m = shade(v, f, 40)
        out += [m, m.copy().flip().offset(0.002)]  # apart, else they count as one sheet folded over
    return join(out).both()


def trays(d, ends=(1, -1)):
    """Covers below nose (1) and tail (-1), up to the folded lower edge of the body, and a floor between the wheels."""
    out, u = [], np.array(sorted(d.UNDER))
    inner = min(d.TRACK_F / 2 - d.TIRE_FRONT[1] / 2 - 0.14, d.TRACK_R / 2 - d.TIRE_REAR[1] / 2 - 0.05)
    inner = getattr(d, "TRAY", inner)  # narrower where the front wheels turn far under the car
    low = min(u[:, 1])
    out.append(rbox((2 * inner, 2 * d.AXLE + 0.20, 0.016), (0, 0, low), 0.004))
    for s, arch, view in ((1, d.ARCH_FRONT, d.SKIN.nose), (-1, d.ARCH_REAR, d.SKIN.tail)):
        if s not in ends:
            continue
        start = s * (d.AXLE + arch[1] + 0.012)
        z = lambda y: np.interp(y, u[:, 0], u[:, 1]) + 0.022  # not to be seen below the edge of the bumper
        across = np.array([-1.0, 0.0, 1.0])
        # beside the wheels up to the liners, which leave more room for the front wheels because they turn
        beside = inner if s > 0 else liner_wall(d, False) + 0.004
        rows = [np.stack([across * beside, 0 * across + y, 0 * across + h], 1) for y, h in ((s * (d.AXLE - (0 if s > 0 else arch[1] + 0.03)), low + 0.010), (s * (d.AXLE + 0.09), low + 0.010), (start - s * 0.004, z(start)))]
        end, x = view(0, z(s * 9))[0, 1] - s * INSET, np.linspace(0, 1.2, 1201)
        if s < 0 and d.SKIN.F(0.0, end, z(end)) > 0.005:  # the tail draws in below, and the lower edge is still falling there
            for _ in range(8):
                end = view(0, z(end))[0, 1] - s * INSET
        for t in np.linspace(0, 1, 9 if Quality.far else 12):  # close together at the end, where the bumper turns across the car
            y = start + (end - start) * (1 - (1 - t) ** 3)
            free = d.SKIN.F(x, 0 * x + y, 0 * x + z(y)) < -INSET  # as wide as the body is there
            half = x[free].max() if free.any() else 0.02
            rows.append(np.stack([across * half, 0 * across + y, 0 * across + z(y)], 1))
        # two sheets, 2 mm apart: on the same place Mesh.clean takes them for one sheet folded over and removes both
        out += [loft(rows, False, False, 40, (0, 0, -1)), loft(rows, False, False, 40, (0, 0, 1)).offset(0.002)]
    return out


def blinds(d):
    """Black sheets close behind the skin, facing into the car: where one looks through an opening of the design at the far panel from behind, which the
    game leaves out. BLINDS of the design: (view of the skin, (from, to) along its first axis, (from, to) along its second[, m below the skin]), right half."""
    out = []
    for view, a, b, *deep in getattr(d, "BLINDS", ()):
        rows = []
        for u in np.linspace(*a, max(3, int(np.ceil(np.ptp(a) / 0.11)) if deep else 0)):
            p = getattr(d.SKIN, view)(np.full(3, u), np.linspace(*b, 3))
            rows.append(p - d.SKIN.normal(p) * (deep[0] if deep else 0.016))
        m = loft(rows, False, False, 40)
        m = m if np.sum(m.n * d.SKIN.normal(m.v)) < 0 else m.flip()
        out.append(m.both())
    return out


def underbody(d):
    """Closed floor, exhaust pipe, axles: (black, metal)."""
    z = min(q[1] for q in d.UNDER) - 0.012
    half = d.HALF_WIDTH(0.0) if hasattr(d, "HALF_WIDTH") else d.WIDTH / 2
    a = d.AXLE
    black = [rbox((2 * half - 0.10, 2 * a - 2 * (d.ARCH_FRONT or (0, d.TIRE_FRONT[0] + 0.05))[1] - 0.02, 0.016), (0, 0, z + 0.010), 0.004), *trays(d)]
    if not Quality.far:
        black += blinds(d)
    if d.ARCH_FRONT:  # from the floor to the folded lower edge of the sills
        u = np.array(sorted(d.UNDER))
        y = np.linspace(-a + d.ARCH_REAR[1] + 0.012, a - d.ARCH_FRONT[1] - 0.012, 5 if Quality.far else 9)
        h = np.interp(y, *u.T) + 0.022
        edge = d.SKIN.side(y, h)[:, 0] - INSET
        black.append(loft([[(min(q, half) - 0.10, p, z + 0.012), (q, p, e)] for p, e, q in zip(y, h, edge)], False, False, 40, (0, 0, -1)).both())
    metal = []
    for sign, track, size in ((1, d.TRACK_F, d.TIRE_FRONT), (-1, d.TRACK_R, d.TIRE_REAR)):
        x = track / 2 - 0.10
        metal.append(tube([(-x, sign * a, size[0]), (x, sign * a, size[0])], 0.034, 8))
        for s in (-1, 1):
            foot, head = getattr(d, "STRUTS", (0.05, 0.09))
            metal.append(tube([(s * (x - foot), sign * a, size[0]), (s * (x - head), sign * a, 0.66)], 0.028, 8))
    if hasattr(d, "PIPES_BELOW"):  # [(points, radius)] and one silencer (size, middle)
        lines, silencer = d.PIPES_BELOW
        metal += [*(tube(p, r, 8) for p, r in lines), rbox(*silencer, 0.03)]
    elif d.EXHAUST:
        x, h, r = d.EXHAUST[0]
        metal.append(tube([(0.12, 0.8, z), (0.12, -a, z + 0.02), (x, d.TAIL + 0.45, h), (x, d.TAIL + 0.20, h + 0.01)], r, 8))
        metal.append(rbox((0.24, 0.46, 0.10), (x * 0.8, d.TAIL + 0.52, h + 0.04), 0.03))
    return join(black), join(metal)
