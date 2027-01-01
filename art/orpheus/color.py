"""Colors the model's drawings: one flat color under its lines, soft cheeks, plum ink. Simple on purpose, more detail gets creepy fast."""
import re
from pathlib import Path

DRAWINGS = Path(__file__).resolve().parent / "drawings"
INK, BLUSH, MOUTH = "#45295f", "#f2a0ad", "#f7b3bb"
BODIES = {"headphones": "#f6d483", "beanie": "#c9b5f2", "party": "#a5dfcb", "plain": "#c9b5f2"}
WIDTH = 5.2
# Each face is the eyes of one drawing and the mouth of another. Beanie and party are the same head, so they can share.
FACES = {
    "headphones_rest": ("headphones_rest", "headphones_focus"), "headphones_tongue": ("headphones_rest", "headphones_tongue"),
    "headphones_gasp": ("headphones_rest", "headphones_surprised"), "headphones_glad": ("headphones_laugh", "headphones_focus"),
    "headphones_laugh": ("headphones_laugh", "headphones_laugh"),
    "beanie_rest": ("beanie_rest", "party_rest"), "beanie_gasp": ("beanie_rest", "beanie_surprised"),
    "beanie_glad": ("beanie_laugh", "party_rest"), "beanie_laugh": ("beanie_laugh", "beanie_laugh"),
    "party_rest": ("beanie_rest", "party_rest"), "party_gasp": ("beanie_rest", "beanie_surprised"),
    "party_glad": ("party_laugh", "party_rest"), "party_laugh": ("party_laugh", "party_laugh"),
    "plain_rest": ("plain_rest", "plain_rest"), "plain_talk": ("plain_rest", "plain_surprised"), "plain_wink": ("plain_wink", "plain_wink"),
    "plain_glad": ("plain_laugh", "plain_rest"), "plain_laugh": ("plain_laugh", "plain_laugh"),
}


def strokes(name):
    """The lines and the solid black shapes of a drawing, as lists of points."""
    found = [[], []]
    for i, d in enumerate(re.findall(r'\sd="([^"]*)"', (DRAWINGS / f"{name}.svg").read_text())[:2]):
        found[i] = [[tuple(map(float, p.split(","))) for p in re.findall(r"-?[\d.]+,-?[\d.]+", part)] for part in d.split("M") if part.strip()]
    return found


def curve(pts, closed=False):
    """A line through the model's own points, without the corners."""
    if closed and pts[0] == pts[-1]:
        pts = pts[:-1]
    n, at = len(pts), (lambda i: pts[i % len(pts)]) if closed else (lambda i: pts[min(max(i, 0), len(pts) - 1)])
    d = f"M{pts[0][0]:.1f},{pts[0][1]:.1f}"
    for i in range(n if closed else n - 1):
        a, b, c, e = at(i - 1), at(i), at(i + 1), at(i + 2)
        d += " C" + " ".join(f"{x:.1f},{y:.1f}" for x, y in ((b[0] + (c[0] - a[0]) / 6, b[1] + (c[1] - a[1]) / 6), (c[0] - (e[0] - b[0]) / 6, c[1] - (e[1] - b[1]) / 6), c))
    return d + ("Z" if closed else "")


def straight(pts):
    return "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts) + "Z"


def worn(family):
    """Hats and headphones, always from the family's first drawing (the model sometimes forgets them), and the lines on them."""
    if family == "plain":
        return [], []
    lines = strokes(f"{family}_rest")[0]
    if family == "headphones":  # the band goes over the top and down behind the head, clear of the eyes
        cup, outer, inner = lines[3:6]
        band = [*outer[:4], (137, 53), (147, 61), (150, 73), (140, 70), (134, 62), *inner[:4][::-1]]
        return [("#ee8f80", straight([(x - 7, y) for x, y in band])), ("#ee8f80", curve([(76 + (x - 83) * 1.35, 117 + (y - 115) * 1.25) for x, y in cup], True))], []
    if family == "beanie":  # it floated off the back of the head, so tip it to sit along it
        dome, band, top, pom = [[(128 + (x - 128) * .961 - (y - 67) * .276, 66 + (x - 128) * .276 + (y - 67) * .961) for x, y in s] for s in lines[3:7]]
        return [("#fff1d6", curve(pom, True)), ("#ee8f80", curve(dome) + "Z"), ("#fff1d6", straight([dome[0], *band, dome[-1]]))], []
    cone, low, high = lines[4:7]
    return [("#ee8fa0", straight(cone))], [low, high]


def features(name, upper):
    """Just the eyes or just the mouth of a drawing."""
    family = name.split("_")[0]
    (_, _, _, *lines), solid = strokes(name)
    middle, top, right = (100, 50, 250) if family == "plain" else (124, 75, 250) if family in ("beanie", "party") else (126, 75, 190)
    left = 88 if family == "headphones" else 100
    def here(s):
        x, y = sum(x for x, _ in s) / len(s), sum(y for _, y in s) / len(s)
        return left < x < right and y > top and (y < middle) == upper
    hat = strokes(f"{family}_rest")[0][3:6] if family == "headphones" else []
    lines = [s for s in lines if here(s) and s not in hat]
    if name == "headphones_laugh" and upper:  # one eye was under the headphones
        lines[0] = [(x + 18, y) for x, y in lines[0]]
    return lines, [s for s in solid if here(s)]


def colored(name):
    family, (eyes, mouth) = name.split("_")[0], FACES[name]
    outline, neck, _ = strokes(f"{family}_rest")[0][:3]
    chin = strokes(f"{family}_rest")[0][2]
    (x1, y1), (x0, y0) = outline[-1], outline[-2]
    outline = outline + [(x1 + (x1 - x0) * (264 - y1) / (y1 - y0), 264)]  # the back of the neck, carried on to the edge
    neck = [(neck[0][0], 264), *neck]
    pen = f'stroke="{INK}" stroke-width="{WIDTH}" stroke-linecap="round" stroke-linejoin="round"'
    out = [f'<path fill="{BODIES[family]}" d="{straight(outline + neck)}"/>', f'<path fill="{BODIES[family]}" d="{curve(outline)}Z"/>']
    eye_lines, eye_dots = features(eyes, True)
    mouth_lines, mouth_solid = features(mouth, False)
    centers = sorted((min(x for x, _ in s) + max(x for x, _ in s)) / 2 for s in eye_lines + eye_dots)
    low = max(y for s in eye_lines + eye_dots for _, y in s)
    shift = 3 if family == "headphones" else 9
    out += [f'<ellipse cx="{x:.1f}" cy="{low + 14:.1f}" rx="8" ry="4.5" fill="{BLUSH}"/>' for x in (centers[0] - shift, centers[-1] + shift)]
    lines = [curve(outline), curve(neck), curve(chin)] + [curve(s) for s in eye_lines]
    for s in mouth_lines:
        if s[0] == s[-1]:
            out.append(f'<path fill="{MOUTH}" d="{straight(s)}"/>')
            lines.append(straight(s) if len(s) > 9 and max(x for x, _ in s) - min(x for x, _ in s) > 25 else curve(s, True))
        else:
            if name.endswith("tongue") and max(x for x, _ in s) - min(x for x, _ in s) < 15:
                out.append(f'<path fill="{MOUTH}" d="{curve(s)}Z"/>')
            lines.append(curve(s))
    out.append(f'<path fill="none" {pen} d="{" ".join(lines)}"/>')
    for s in eye_dots:
        xs, ys = [x for x, _ in s], [y for _, y in s]
        out.append(f'<ellipse cx="{(min(xs) + max(xs)) / 2:.1f}" cy="{(min(ys) + max(ys)) / 2:.1f}" rx="5" ry="6.5" fill="{INK}"/>')
    out += [f'<path fill="{INK}" d="{curve(s, True)}"/>' for s in mouth_solid]
    hat, marks = worn(family)
    out += [f'<path fill="{color}" {pen} d="{d}"/>' for color, d in hat]
    out += [f'<path fill="none" stroke="#fff1d6" stroke-width="{WIDTH}" stroke-linejoin="round" d="{curve(s[1:-1])}"/>' for s in marks]
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">\n' + "\n".join(out) + "\n</svg>\n"


if __name__ == "__main__":
    import sys
    for name in FACES:
        (Path(sys.argv[1]) / f"{name}.svg").write_text(colored(name))
