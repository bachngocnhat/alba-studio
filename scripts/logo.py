"""Draws the logo: a sun rising over water, in uneven ink lines with the colors slightly beside them.
Writes scripts/logo.svg (for the app icons) and Sources/AlbaStudio/BrandArt.swift (for the logo inside the app).
Run it only after changing the drawing: python3 scripts/logo.py"""
import math, pathlib, random

PAPER, INK, SEA, SUN = 'E4F0EE', '17414A', '1E8A93', 'F3BE4B'
shapes = []


def spline(points, steps=26):
    out, last = [], len(points) - 1
    for i in range(last):
        a, b, c, d = (points[min(max(k, 0), last)] for k in (i - 1, i, i + 1, i + 2))
        for j in range(steps):
            t = j / steps
            out.append(tuple(.5 * (2*b[k] + (c[k]-a[k])*t + (2*a[k]-5*b[k]+4*c[k]-d[k])*t*t + (3*b[k]-a[k]-3*c[k]+d[k])*t**3) for k in range(3)))
    return out + [points[-1]]


def noise(r, n, step):
    v, out = [r.uniform(-1, 1) for _ in range(n // step + 3)], []
    for i in range(n):
        k, t = divmod(i, step)
        t = (t / step) ** 2 * (3 - 2 * t / step)
        out.append(v[k] * (1 - t) + v[k + 1] * t)
    return out


def add(color, points): shapes.append((color, points))


def dot(color, x, y, q): add(color, [(x + q/2 * math.cos(k * math.pi / 8), y + q/2 * math.sin(k * math.pi / 8)) for k in range(16)])


def stroke(points, color, seed, wobble=1.6, rough=.07, dry=0):
    """A brush line through (x, y, width). It wavers, its edges are uneven, and it can run dry at the end."""
    r = random.Random(seed)
    s = spline(points)
    n = len(s)
    nx, ny, a, b = noise(r, n, 16), noise(r, n, 16), noise(r, n, 5), noise(r, n, 5)
    s = [(x + nx[i]*wobble, y + ny[i]*wobble, q) for i, (x, y, q) in enumerate(s)]
    left, right = [], []
    for i, (x, y, q) in enumerate(s):
        p, c = s[max(i - 1, 0)], s[min(i + 1, n - 1)]
        dx, dy = c[0] - p[0], c[1] - p[1]
        m = math.hypot(dx, dy) or 1
        u, v = -dy / m, dx / m
        left.append((x + u*q/2*(1 + a[i]*rough), y + v*q/2*(1 + a[i]*rough)))
        right.append((x - u*q/2*(1 + b[i]*rough), y - v*q/2*(1 + b[i]*rough)))
    keep = 2 if n > 30 else 1
    add(color, left[:-1:keep] + left[-1:] + (right[:-1:keep] + right[-1:])[::-1])
    dot(color, *s[0])
    dot(color, *s[-1])
    for k in range(dry):
        side, first, end = r.uniform(-.38, .38), int(n * r.uniform(.5, .75)), int(n * r.uniform(.85, 1))
        part, gap = s[first:end:3], []
        if len(part) < 4: continue
        for i, (x, y, q) in enumerate(part):
            j = min(i + 1, len(part) - 1)
            h = max(j - 1, 0)
            dx, dy = part[j][0] - part[h][0], part[j][1] - part[h][1]
            m = math.hypot(dx, dy) or 1
            gap.append((x - dy/m*q*side, y + dx/m*q*side, max(.6, 3.4 * math.sin(math.pi * i / (len(part) - 1)))))
        thin(gap, PAPER)


def thin(points, color):
    top, bottom = [], []
    for i, (x, y, q) in enumerate(points):
        p, c = points[max(i - 1, 0)], points[min(i + 1, len(points) - 1)]
        dx, dy = c[0] - p[0], c[1] - p[1]
        m = math.hypot(dx, dy) or 1
        top.append((x - dy/m*q/2, y + dx/m*q/2))
        bottom.append((x + dy/m*q/2, y - dx/m*q/2))
    add(color, top + bottom[::-1])


def blob(points, color, seed, wobble=4):
    r = random.Random(seed)
    s = spline([(x, y, 0) for x, y in points])[::2]
    a, b = noise(r, len(s), 7), noise(r, len(s), 7)
    add(color, [(x + a[i]*wobble, y + b[i]*wobble) for i, (x, y, _) in enumerate(s)])


blob([(158, 318), (166, 250), (212, 204), (262, 192), (318, 208), (356, 256), (362, 318)], SUN, 3)
stroke([(152, 322, 8), (164, 246, 16), (210, 196, 18), (264, 184, 15), (322, 202, 18), (362, 254, 16), (370, 322, 8)], INK, 4)
for i, (x, y, u, v) in enumerate([(116, 262, 74, 244), (144, 194, 108, 156), (206, 150, 188, 98), (276, 140, 284, 84), (344, 166, 376, 118), (392, 220, 434, 190), (410, 278, 452, 268)]):
    stroke([(x, y, 8), ((x + u) / 2, (y + v) / 2, 15), (u, v, 6)], INK, 20 + i)
stroke([(60, 326, 8), (150, 318, 17), (250, 328, 20), (350, 320, 17), (454, 328, 8)], INK, 5)
stroke([(92, 366, 7), (160, 356, 19), (230, 370, 22), (300, 358, 21), (368, 370, 18), (424, 360, 6)], SEA, 6, dry=3)
stroke([(150, 408, 6), (214, 398, 18), (278, 410, 20), (362, 400, 6)], SEA, 7, dry=3)
stroke([(222, 262, 10), (223, 272, 12)], INK, 8, wobble=.3, rough=.03)
stroke([(296, 262, 10), (297, 272, 12)], INK, 9, wobble=.3, rough=.03)
stroke([(236, 290, 5), (258, 302, 10), (284, 289, 5)], INK, 10)

here = pathlib.Path(__file__).resolve().parent
r = random.Random(6)
grain = ''.join(f'<circle cx="{r.uniform(0, 512):.0f}" cy="{r.uniform(0, 512):.0f}" r="{r.uniform(.5, 1.7):.1f}"/>' for _ in range(420))
paths = '\n'.join(f'<path fill="#{c}" d="M{"L".join(f"{x:.1f} {y:.1f}" for x, y in p)}Z"/>' for c, p in shapes)
(here / 'logo.svg').write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">\n<rect width="512" height="512" fill="#{PAPER}"/>\n<g fill="#{INK}" opacity=".1">{grain}</g>\n{paths}\n</svg>\n')
rows = '\n'.join(f'        (0x{c}, "{" ".join(f"{x:.1f} {y:.1f}" for x, y in p)}"),' for c, p in shapes)
(here.parent / 'Sources/AlbaStudio/BrandArt.swift').write_text(f'''/// The logo as outlines in a square of 512, made by scripts/logo.py. Change the drawing there, not here.
enum BrandArt {{
    static let paper: UInt32 = 0x{PAPER}
    static let shapes: [(color: UInt32, points: String)] = [
{rows}
    ]
}}
''')
