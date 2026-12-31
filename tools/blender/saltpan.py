"""Extra parts of the Ridgemark Saltpan: bolted lamp boxes proud of the nose, fuel flaps, the bar across the empty gap, tow hooks.

The boxes stand LAMP_BOX[4] in front of BASE_SKIN, out of which the panels are cut; SKIN of the design contains them.
"""

import numpy as np

import details
from cabin import flank
from carkit.mesh import Quality, join, rbox, tube
from exterior import grow

BOLTS = [f"lamp_bolt_{i}" for i in range(4)]
WINDOWS = ("headlight", "indicator_front")


def boxes(c):
    """{part: (material, pivot, mesh)} of both lamps."""
    proud = c.d.LAMP_BOX[4]
    box, far = c.flat("lamp_box")[0], Quality.far
    holes = [c.flat(n)[0] for n in WINDOWS]
    zero = np.zeros(3)
    out = {
        # the face, its sides go back into the sheet; the windows are real openings with a dark wall behind the lens
        "lamp_box": ("metal_dark", zero, c.cut([grow(box, 0.002)], [] if far else holes, offset=proud, flange=proud + 0.014, gap=0.0).both()),
        **{f"{n}_{stem}": None for n in WINDOWS for stem in ("frame", "glass", "chrome")},
        **{n: None for n in BOLTS},
    }
    for name, kind, hole, deep in zip(WINDOWS, ("light_front", "light_indicator"), holes, (0.012, 0.007)):
        top = proud + 0.001 if far else proud - deep
        out[name] = (kind, zero, c.cut([grow(hole, 0.0 if far else -0.006)], (), offset=top, flange=0.0 if far else 0.006, gap=0.0).both())
    if far:
        return out
    # a lens behind clear glass; bright frame around it
    out["headlight_glass"] = ("glass", zero, c.cut([holes[0]], (), offset=proud - 0.003, flange=0, gap=0.001).both())
    rims = [c.cut([grow(h, 0.001)], [grow(h, -0.0065)], offset=proud - d - 0.001, flange=0.006, gap=0.0) for h, d in zip(holes, (0.012, 0.007))]
    out["lamp_box_frame"] = ("chrome", zero, join(rims).both())
    heads = []
    for n in BOLTS:
        m = details.badge(c, n)
        heads.append(m.move(*(c.at(n)[1] * (proud + 0.001))))
    out["lamp_bolts"] = ("chrome", zero, join(heads).both())
    return out


def extra(c, lod):
    out, zero = boxes(c), np.zeros(3)
    out["body_filler"] = ("paint", zero, c.cut(c.flat("filler"), (), body_uv=c.uv, flange=0.0 if Quality.far else 0.012, gap=0.0 if Quality.far else 0.0022).both())  # one flap per side
    if Quality.far:
        return out
    # inner side of the lid: through the rear window one looks along the parcel shelf up to the tail
    dom = c.lids["tail"]
    m = c.cut(c.flat("trunk", dom), (), 0.075 if Quality.rolled_edges else 0.150, dom, c.rows() if Quality.rolled_edges else (), offset=-0.024, flange=0, gap=-0.003, max_error=40).flip()
    m.f = m.f[m.v[m.f][:, :, 2].max(1) > c.d.CABIN["belt"] - 0.02]
    # the doors end 45 mm above the floor: a strip behind the cards down to it
    y1 = c.d.AXLE - c.d.ARCH_FRONT[1] - 0.03
    strip = flank(c, -y1, y1, 0.028, c.closed["door_R"][0][:, 2].min() + 0.045)
    out["interior_lid"] = ("interior_dark", zero, join([m.both(), strip]))
    # one thin bar in the gap, 25 mm behind its edge; its ends go into the walls
    p = c.chains["crossbar"]
    z = (p[:, 2].min() + p[:, 2].max()) / 2
    x = np.linspace(0, c.chains["grille"][:, 0].max() - 0.002, 7 if Quality.rolled_edges else 4)
    q = c.skin.nose(x, 0 * x + z) - [0, 0.025, 0]
    bar = tube(np.concatenate([(q * [-1, 1, 1])[::-1][:-1], q]), 0.009, 6, True, 40)
    out["crossbar"] = ("chrome", zero, bar)
    lo, hi = c.closed["tow_eye"][0].min(0), c.closed["tow_eye"][0].max(0)
    m = (lo + hi) / 2
    y = c.skin.nose(m[0], m[2])[0, 1]
    hook = tube([(m[0] - 0.024, y - 0.052, m[2] - 0.022), (m[0] - 0.024, y - 0.012, m[2] - 0.022), (m[0] + 0.024, y - 0.012, m[2] - 0.022), (m[0] + 0.024, y - 0.052, m[2] - 0.022)], 0.008, 6, True, 50)
    out["tow_hooks"] = ("metal_dark", zero, join([hook, rbox((0.090, 0.010, 0.014), (m[0], y - 0.034, m[2] + 0.018), 0.003)]).both())
    return out
