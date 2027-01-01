"""Writes the Orpheus Studio projects for the site: the colored drawings, the props and the timelines. See README.md."""
import json
import os
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
STUDIO = Path(os.environ.get("ORPHEUS_STUDIO", Path.home() / "sideprojects/tinker-first-session/studio"))
sys.dont_write_bytecode = True
sys.path.insert(0, str(STUDIO))
from color import FACES, INK, colored, curve  # noqa: E402
from props import Prop, box, ring  # noqa: E402

FRAME = [28, 136, 200, 120]  # the part of Studio's 256x256 stage that's shown
GOLD, CREAM, CORAL, ROSE, PINK, MINT, VIOLET, LILAC = "#f6d483", "#fff6e6", "#ee8f80", "#ee8fa0", "#f7bfc4", "#a5dfcb", "#b9a0ee", "#e9dffb"
# Studio's own colors, as the site's.
STUDIO_COLORS = {"#c5d4ee": "#d3c6f7", "#b5d3a8": MINT, "#e8a29a": PINK, "#e9c96a": GOLD, "#c0473a": CORAL, "#d9d6d0": LILAC, "#3a3533": INK, "#000": INK}


def site_colors(svg):
    return re.sub(r'"(#[0-9a-f]+)"', lambda m: f'"{STUDIO_COLORS.get(m[1], m[1])}"', svg)


def soft(prop):  # rounds the corners, to go with Orpheus
    def d(m):
        parts = [[tuple(map(float, p.split(","))) for p in re.findall(r"-?\d+,-?\d+", part)] for part in m[1].split("M") if part.strip()]
        return f' d="{" ".join(curve(pts, "Z" in m[1] or pts[0] == pts[-1]) for pts in parts)}"'
    return site_colors(re.sub(r'\sd="([^"]*)"', d, prop.svg()))


def saved(path):  # a prop that's already in Studio
    return site_colors((STUDIO.parent / "data" / f"{path}.svg").read_text())


def ground(color, seed):
    return Prop(seed=seed, use=1).fill(color, [(10, 240), (90, 238), (170, 239), (246, 238), (246, 264), (10, 264)], outline=True)


def bulb():
    p = Prop(seed=5, use=0.25)
    p.fill(GOLD, [(128, 74), (154, 82), (166, 106), (158, 130), (146, 146), (146, 164), (110, 164), (110, 146), (98, 130), (90, 106), (102, 82)], outline=True)
    p.fill(LILAC, box(110, 164, 146, 190), outline=True).line([(118, 132), (123, 114), (128, 126), (133, 114), (138, 132)])
    for x, y in ((-1, 0), (1, 0), (0, -1), (-.7, -.7), (.7, -.7)):
        p.line([(128 + x * 56, 110 + y * 56), (128 + x * 76, 110 + y * 76)])
    return p


def rocket():
    p = Prop(seed=4, use=0.36)
    p.fill(CORAL, [(84, 166), (48, 212), (54, 238), (90, 222)], outline=True)
    p.fill(CORAL, [(172, 166), (208, 212), (202, 238), (166, 222)], outline=True)
    p.fill(CREAM, [(128, 30), (156, 62), (176, 112), (175, 178), (160, 232), (96, 232), (81, 178), (80, 112), (100, 62)], outline=True)
    p.fill(CORAL, [(128, 30), (154, 60), (166, 86), (90, 86), (102, 60)], outline=True)
    return p.fill("#d3c6f7", ring(128, 130, 22, 10), outline=True, wobble=0.8)


def flame(long):
    p, tip = Prop(seed=8 + long, use=0.36), 94 if long else 68
    p.fill(GOLD, [(98, 0), (158, 0), (166, 30), (148, 46), (128, tip), (106, 46), (90, 30)], outline=True)
    return p.fill(CORAL, [(114, 2), (142, 2), (146, 22), (128, tip - 28), (110, 22)])


def puffs():
    p = Prop(seed=12, use=0.36)
    for x, y, r in ((58, 228, 25), (198, 230, 24), (98, 236, 22), (158, 237, 20)):
        p.fill("white", ring(x, y, r, 9), outline=True)
    return p


def gift():
    return Prop(seed=21, use=0.34).fill(GOLD, box(52, 140, 204, 252), outline=True).fill(ROSE, box(112, 140, 144, 252), outline=True)


def lid():
    p = Prop(seed=23, use=0.34)
    p.fill(GOLD, box(40, 106, 216, 142), outline=True).fill(ROSE, box(112, 106, 144, 142), outline=True)
    p.fill(ROSE, [(128, 104), (94, 64), (70, 72), (76, 100)], outline=True)
    return p.fill(ROSE, [(128, 104), (162, 64), (186, 72), (180, 100)], outline=True)


def spark():  # the AI
    return Prop(seed=31, use=0.3, wobble=0).fill(VIOLET, [(128, 52), (136, 112), (146, 134), (168, 144), (226, 152), (168, 160), (146, 170), (136, 192), (128, 252), (120, 192), (110, 170), (88, 160), (30, 152), (88, 144), (110, 134), (120, 112)], outline=True, wobble=1)


def key(t, pose=None, **rest):
    return {"t": round(t, 3), **({"pose": pose + ".svg"} if pose else {}), **rest}


def actor(name, keys, role="prop"):
    return {"name": name, "role": role, "colour": None, "decor": role == "prop", "keys": keys}


def dino(keys):
    return actor("Orpheus", keys, "orpheus")


def swap(a, b, start, end, every=1 / 6, **rest):  # back and forth between two drawings
    return [key(start + i * every, (a, b)[i % 2], **(rest if i == 0 else {})) for i in range(round((end - start) / every))]


def smooth(a, b, t0, t1, t):  # how Studio eases between two keys
    u = min(1, max(0, (t - t0) / (t1 - t0)))
    return round(a + (b - a) * u * u * (3 - 2 * u), 1)


def project(name, end, actors, drawings={}, fps=12, frame=FRAME):
    d = HERE / name
    shutil.rmtree(d, ignore_errors=True)
    d.mkdir()
    used = {k["pose"][:-4] for a in actors for k in a["keys"] if "pose" in k}
    for stem in sorted(used):
        made = drawings.get(stem)
        (d / f"{stem}.svg").write_text(colored(stem) if made is None else made if isinstance(made, str) else soft(made))
    (d / "project.json").write_text(json.dumps({"fps": fps, "size": 500, "end": end, "background": "#ffffff", "frame": frame,
                                                "haze": False, "objects": [], "actors": actors}, indent=1) + "\n")


GROUND = [key(0, "ground", x=128, y=256, s=1)]
SIT = dict(x=80, y=250)


def bob(start, end, y):  # typing
    return [key(start + i / 6, y=y + i % 2 * 2, ease="cut") for i in range(round((end - start) * 6))]


# 1. Types away, tongue out, has an idea, types it in, loves it.
project("build", 5, [
    dino([key(0, "headphones_rest", s=0.48, **SIT), *bob(.167, .83, 250), key(.83, "headphones_tongue"), *bob(1, 1.5, 250), key(1.5, "headphones_gasp", y=244, ease="cut"), key(1.7, y=250),
          key(2.33, "headphones_glad"), key(2.67, "headphones_tongue"), *bob(2.83, 3.67, 250), key(3.67, "headphones_laugh", y=250, ease="cut"), key(3.9, jump=6), key(4.15, jump=6), key(4.67, "headphones_rest")]),
    actor("laptop", [key(0, "laptop", x=166, y=252, s=0.34)]),
    actor("ground", GROUND),
    actor("idea", [key(0, "bulb", x=141, y=192, s=0, hide=True), key(1.5, hide=False), key(1.7, s=0.25), key(1.8, s=0.23), key(2.67, hide=True)]),
    actor("sparkles", [key(0, "sparkles", x=184, y=190, s=0.26, hide=True), key(3.67, hide=False), key(4, rot=12, ease="cut"), key(4.33, rot=0, ease="cut"), key(4.67, hide=True)]),
], {"ground": ground("#c6b3ea", 1), "laptop": saved("dino_objects/laptop_2"), "bulb": bulb(), "sparkles": saved("studio/how-it-works/sparkles")})

# 2. Counts down, and it's online.
LIFT, GONE, REST, SKY, X = 1.92, 2.92, 242, 84, 174
project("ship", 5, [
    dino([key(0, "beanie_rest", s=0.43, **SIT), *[key(t, f"beanie_{p}") for t, p in ((.33, "gasp"), (.5, "rest"), (.75, "gasp"), (.92, "rest"), (1.17, "gasp"), (1.4, "rest"))],
          key(1.75, "beanie_gasp"), key(2.5, rot=-7), key(2.92, "beanie_laugh"), key(3.17, jump=6, rot=-3), key(3.42, jump=6, rot=0), key(4, "beanie_glad"), key(4.67, "beanie_rest")]),
    actor("flame", [key(0, "flame_0", x=X, y=REST + 66, s=0.36, hide=True), key(1.75, hide=False),
                    *[key(LIFT + i / 12, f"flame_{i % 2}", y=smooth(REST, SKY, LIFT, GONE, LIFT + i / 12) + 66, ease="cut") for i in range(13)], key(3, hide=True)]),
    actor("rocket", [key(0, "rocket", x=X, y=REST, s=0.36), key(1.5, sy=1), key(1.75, sy=0.9), key(LIFT, sy=1), key(GONE, y=SKY), key(3.9, hide=True),
                     key(4, y=REST, s=0, hide=False, ease="cut"), key(4.25, s=0.4), key(4.4, s=0.36)]),
    actor("puffs", [key(0, "puffs", x=X, y=246, s=0.2, hide=True), key(1.75, hide=False), key(2.1, s=0.38), key(2.6, s=0.44), key(2.7, hide=True)]),
    actor("ground", GROUND),
], {"ground": ground("#a3d8c6", 2), "rocket": rocket(), "flame_0": flame(0), "flame_1": flame(1), "puffs": puffs()})

# 3. Something in the box wants out. It comes up wearing the lid.
X = 170
shake = [key(.9, rot=0), *[key(.98 + i / 12, rot=(-5, 5)[i % 2], ease="cut") for i in range(6)], key(1.5, rot=0, ease="cut")]
sway = [(2.4, 0), (2.7, 3), (3.1, -3), (3.5, 3), (3.8, 0)]
project("gift", 5, [
    dino([key(0, "party_rest", s=0.43, **SIT), key(.98, "party_gasp"), key(2.08, "party_glad"), key(2.83, "party_laugh"), key(3.08, jump=6), key(3.33, jump=6), key(3.67, "party_glad"), key(4.5, "party_rest")]),
    actor("spark", [key(0, "spark", x=X, y=244, s=0.14, hide=True), key(1.67, hide=False), key(1.95, y=219, s=0.28), *[key(t, x=X + d) for t, d in sway], key(4.1, y=244, s=0.14), key(4.15, hide=True)]),
    actor("gift", [key(0, "gift", x=X, y=244, s=0.34), *shake]),
    actor("lid", [key(0, "lid", x=X, y=244, s=0.34), *shake, key(1.67, y=244), key(1.95, y=205), *[key(t, x=X + d, rot=d * 2) for t, d in sway], key(4.1, y=244)]),
    actor("ground", GROUND),
], {"ground": ground("#f0b6ba", 3), "gift": gift(), "lid": lid(), "spark": spark()})

# Your projects: one face per second. export names the images after these.
PLAIN = sorted(f for f in FACES if f.startswith("plain_"))
project("peek", len(PLAIN), [dino([key(i, f, **(dict(x=128, y=256, s=1) if i == 0 else {})) for i, f in enumerate(PLAIN)])], fps=1, frame=[0, 8, 250, 248])
