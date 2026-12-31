"""Roof edge that stands forward over the windscreen, as extra part `body_visor`.

The rays that lift the outlines onto the skin meet such an edge only once and would tear the sheet behind it. So the panels are cut
out of BASE_SKIN, the skin without the edge, and this module closes the edge as a shell of its own on the full SKIN.
The design gives VISOR = {"shape": f(x, y, z) of the edge alone, "middle": height of its middle sheet at (x, y), "from": y where it leaves the roof}.
"""

import numpy as np

from carkit.mesh import Quality, loft, resample


def boundary(d, x0=0.20, rays=160):
    """Outline of the middle sheet seen from above, from the centre line round to its end in the edge of the roof."""
    v, y0 = d.VISOR, d.VISOR["from"] + 0.045
    a = np.linspace(0, np.pi / 2, rays)
    lo, hi = np.zeros(rays), np.full(rays, 0.8)
    at = lambda r: (x0 + r * np.sin(a), y0 + r * np.cos(a))
    for _ in range(40):
        r = (lo + hi) / 2
        x, y = at(r)
        out = v["shape"](x, y, v["middle"](x, y)) > 0
        lo, hi = np.where(out, lo, r), np.where(out, r, hi)
    x, y = at((lo + hi) / 2)
    front = np.linspace(0, x0, 12)[:-1]
    b, c = np.full(11, y0), np.full(11, y0 + 0.8)
    for _ in range(40):
        m = (b + c) / 2
        out = v["shape"](front, m, v["middle"](front, m)) > 0
        b, c = np.where(out, b, m), np.where(out, m, c)
    p = np.stack([np.concatenate([front, x]), np.concatenate([(b + c) / 2, y])], 1)
    deep = d.BASE_SKIN.F(p[:, 0], p[:, 1], v["middle"](*p.T))
    return p[: next((i for i, q in enumerate(deep) if q < -0.018), len(p))]


def extra(c, lod):
    d, v = c.d, c.d.VISOR
    fine = Quality.rolled_edges
    p = resample(np.concatenate([boundary(d), np.zeros((0, 2))]) @ np.eye(2, 3), 0.045 if fine else 0.16 if Quality.far else 0.09, 0 if Quality.far else 2.0)
    p = p[:, :2]
    e = np.gradient(p, axis=0)
    n = np.stack([-e[:, 1], e[:, 0]], 1) / np.linalg.norm(e, axis=1)[:, None]
    n *= np.sign(n[0, 1])
    n[0] = [0, 1]
    spine = p - n * 0.020
    core = np.stack([*spine.T, v["middle"](*spine.T)], 1)
    side = np.stack([*n.T, 0 * n[:, 0]], 1)
    rows = []
    drop = np.array([0, 0, -1.0])
    # over the roof, back to where the edge has left it
    back = np.stack([spine[:, 0] * 0.97, np.minimum(v["from"], spine[:, 1] - 0.004)], 1)
    for t in (0.0, 0.3, 0.6, 0.85) if fine else (0.0,) if Quality.far else (0.0, 0.55):
        q = back * (1 - t) + spine * t
        rows.append(d.SKIN.top(*q.T))
    turn = (90, 0, -90) if Quality.far else np.linspace(90, -90, 15 if fine else 11)  # the rounding is uneven, fewer rows show in the shading
    for a in np.radians(turn):
        way = side * np.cos(a) + drop * -np.sin(a)
        rows.append(d.SKIN.cast(core, way, 0.06, 0.0, 40) if a > 0 else shell(v["shape"], core, way))
    # underneath, back into the windscreen
    for t in (0.5, 1.0) if fine else (1.0,):
        q = spine * (1 - t) + np.stack([spine[:, 0] * 0.96, spine[:, 1] - 0.10], 1) * t
        rows.append(shell(v["shape"], np.stack([*q.T, v["middle"](*q.T)], 1), np.tile(drop, (len(q), 1))))
    g = np.array(rows)
    g[:, 0, 0] = 0.0
    m = loft(list(g.transpose(1, 0, 2)), False, False, 70)
    k = np.abs(d.SKIN.F(np.abs(m.v[:, 0]), *m.v[:, 1:].T)) < 1e-3
    m = m if np.sum(m.n[k] * d.SKIN.normal(m.v[k])) > 0 else m.flip()
    m.n[k] = d.SKIN.normal(m.v[k])
    # where it leaves the roof it dips under it: the sheets cross and no edge stands on the roof
    above = d.BASE_SKIN.F(np.abs(m.v[:, 0]), *m.v[:, 1:].T)[:, None]
    m.v = m.v - m.n * (0.004 * np.clip(1 - above / 0.004, 0, 1) * (above > -0.002))
    m.uv = c.uv(m.v)
    return {"body_visor": ("paint", np.zeros(3), m.both())}


def shell(f, o, way):
    """Point where the edge alone ends, along `way` from inside."""
    lo, hi = np.zeros(len(o)), np.full(len(o), 0.06)
    for _ in range(40):
        r = (lo + hi) / 2
        out = f(*(o + way * r[:, None]).T) > 0
        lo, hi = np.where(out, lo, r), np.where(out, r, hi)
    return o + way * lo[:, None]
