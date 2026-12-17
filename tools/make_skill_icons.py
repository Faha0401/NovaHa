"""Generate flat HUD skill icons for characters that had none (Boatship, Yoga).

Matches the existing 256x256 RGBA icons in assets/ui/skills (transparent
background, flat vector shapes, no outlines). Runs with Pillow:

    python tools/make_skill_icons.py
"""
import os
import math
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "ui", "skills")
S = 1  # shapes are authored in 1024px space (N) and downsampled to 256px
N = 1024

W = (255, 255, 255, 255)
G = (186, 186, 184, 255)
COLA = (74, 42, 21, 255)
COLA_D = (52, 28, 13, 255)
YELLOW = (247, 214, 84, 255)
GOLD = (247, 190, 46, 255)
WOOD = (176, 114, 62, 255)
WOOD_D = (150, 96, 52, 255)
WOOD_L = (198, 136, 82, 255)
SILVER = (214, 220, 226, 255)
SILVER_D = (168, 178, 186, 255)
GREEN = (52, 128, 70, 255)
GREEN_D = (34, 96, 52, 255)
RED = (220, 62, 62, 255)
PUKE = (169, 196, 62, 255)
PUKE_D = (134, 160, 44, 255)
PUKE_L = (206, 222, 78, 255)


def new_canvas():
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    return im, ImageDraw.Draw(im)


def save(im, name):
    im = im.resize((256, 256), Image.LANCZOS)
    im.save(os.path.join(OUT, name))
    print("wrote", name)


def rrect(d, box, radius, fill):
    d.rounded_rectangle([int(v * S) for v in box], radius=int(radius * S), fill=fill)


def ell(d, box, fill):
    d.ellipse([int(v * S) for v in box], fill=fill)


def poly(d, pts, fill):
    d.polygon([(int(x * S), int(y * S)) for x, y in pts], fill=fill)


def thick_line(d, pts, width, fill):
    s = S
    p = [(int(x * s), int(y * s)) for x, y in pts]
    d.line(p, fill=fill, width=int(width * s), joint="curve")
    r = width * s / 2.0
    for x, y in p:
        d.ellipse([x - r, y - r, x + r, y + r], fill=fill)


def star(cx, cy, r_out, r_in, rot=0.0):
    pts = []
    for i in range(10):
        a = rot + i * math.pi / 5.0
        r = r_out if i % 2 == 0 else r_in
        pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r))
    return pts


def make_boatship_q():
    """Cola cup: white cup with lid, straw, yellow M and a spilled puddle."""
    im, d = new_canvas()
    # puddle
    ell(d, (130, 880, 860, 1000), COLA_D)
    ell(d, (180, 880, 820, 980), COLA)
    ell(d, (330, 905, 660, 960), COLA_D)
    # cup body (trapezoid)
    poly(d, [(350, 430), (680, 430), (612, 910), (418, 910)], W)
    # cup shading stripe
    poly(d, [(588, 430), (680, 430), (612, 910), (566, 910)], (228, 226, 220, 255))
    # yellow M (two arches)
    thick_line(d, [(430, 800), (470, 600), (514, 700), (558, 600), (598, 800)], 30, GOLD)
    # lid
    rrect(d, (318, 384, 712, 440), 16, (242, 240, 234, 255))
    rrect(d, (300, 336, 730, 396), 22, W)
    rrect(d, (300, 336, 730, 356), 14, (226, 224, 218, 255))
    # straw
    thick_line(d, [(560, 330), (676, 110)], 26, W)
    thick_line(d, [(560, 330), (664, 132)], 14, (232, 230, 224, 255))
    # droplets
    ell(d, (180, 760, 236, 830), COLA)
    ell(d, (820, 780, 872, 846), COLA)
    ell(d, (770, 690, 806, 742), COLA)
    save(im, "boatship_q.png")


def make_boatship_r():
    """Giant wooden comb with golden spin arcs."""
    im, d = new_canvas()
    # trailing arc (behind)
    for start, end in ((20, 130), (200, 310)):
        d.arc([96, 96, 928, 928], start=start, end=end, fill=GOLD, width=int(22 * S))
    # arrow heads
    poly(d, [(884, 250), (930, 196), (838, 186)], GOLD)
    poly(d, [(140, 774), (94, 828), (186, 838)], GOLD)
    # comb rotated slightly by drawing horizontal then rotating
    comb = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    cd = ImageDraw.Draw(comb)
    rrect(cd, (140, 300, 900, 486), 34, WOOD_L)
    rrect(cd, (140, 350, 900, 500), 34, WOOD)
    rrect(cd, (176, 318, 864, 356), 18, WOOD_L)
    # teeth
    for i in range(9):
        x = 196 + i * 74
        ln = 190 if i % 2 == 0 else 150
        rrect(cd, (x, 480, x + 50, 480 + ln), 22, WOOD_D)
        rrect(cd, (x, 480, x + 20, 480 + ln - 16), 10, WOOD)
    comb = comb.rotate(18, resample=Image.BICUBIC, center=(N // 2, N // 2))
    im.alpha_composite(comb)
    # sparkles
    poly(d, star(212, 196, 44, 16, -0.3), GOLD)
    poly(d, star(830, 800, 34, 12, 0.2), GOLD)
    save(im, "boatship_r.png")


def make_yoga_q():
    """Beer can with a green band and star, plus fizz bubbles."""
    im, d = new_canvas()
    # body
    rrect(d, (390, 290, 634, 880), 40, SILVER)
    rrect(d, (390, 290, 634, 880), 40, SILVER)
    # side shade
    rrect(d, (560, 290, 634, 880), 30, SILVER_D)
    # green bands
    rrect(d, (390, 430, 634, 560), 0, GREEN)
    rrect(d, (390, 660, 634, 760), 0, GREEN_D)
    # star
    poly(d, star(512, 494, 52, 22, -math.pi / 2), W)
    # red ribbon
    rrect(d, (430, 690, 594, 726), 10, RED)
    # top rim
    ell(d, (390, 248, 634, 330), SILVER_D)
    ell(d, (422, 268, 602, 318), (232, 238, 242, 255))
    rrect(d, (486, 280, 538, 310), 10, SILVER_D)
    # bottom rim
    ell(d, (400, 842, 624, 904), SILVER_D)
    # bubbles
    for cx, cy, r in ((300, 300, 22), (330, 380, 12), (742, 340, 26), (790, 470, 14), (700, 250, 10), (240, 470, 10)):
        d.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S], outline=GREEN, width=int(8 * S))
    save(im, "yoga_q.png")


def make_yoga_r():
    """Vomit puddle splat with bubbles and stink lines."""
    im, d = new_canvas()
    ell(d, (120, 590, 860, 930), PUKE_D)
    ell(d, (150, 600, 850, 900), PUKE)
    # splat blobs
    for cx, cy, rx, ry in ((300, 590, 150, 90), (520, 560, 190, 110), (720, 610, 130, 80), (220, 800, 120, 60), (760, 800, 130, 60), (512, 880, 210, 60)):
        ell(d, (cx - rx, cy - ry, cx + rx, cy + ry), PUKE)
    # lighter highlight
    ell(d, (250, 640, 470, 760), PUKE_L)
    # bubbles
    for cx, cy, r in ((360, 750, 34), (560, 700, 26), (660, 790, 22), (470, 830, 18)):
        d.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S], fill=PUKE_L, outline=PUKE_D, width=int(8 * S))
    # splatter drops
    for cx, cy, r in ((120, 520, 22), (900, 500, 26), (200, 470, 14), (840, 420, 16), (700, 480, 12)):
        ell(d, (cx - r, cy - r, cx + r, cy + r), PUKE)
    # stink waves
    for bx in (300, 512, 724):
        pts = []
        for i in range(40):
            t = i / 39.0
            y = 460 - t * 260
            x = bx + math.sin(t * math.pi * 3.0) * 34
            pts.append((x, y))
        thick_line(d, pts, 16, (150, 180, 70, 255))
    save(im, "yoga_r.png")


if __name__ == "__main__":
    make_boatship_q()
    make_boatship_r()
    make_yoga_q()
    make_yoga_r()
