"""Build assets/ui/boot_splash.png (the Web/desktop engine boot splash).

The old boot splash was the previous cartoon loading screen, so it flashed
before the real loading screen on every Web boot. This script paints a clean
brand splash consistent with the new loading screen: one of the illustrated
loading backgrounds, a soft dark gradient, the NOVAHA title and its tagline.

Run from the project root:
    python tools/make_boot_splash.py [bg_index]
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "assets", "ui", "boot_splash.png")
FONT = os.path.join(ROOT, "assets", "fonts", "Kaph-Regular.ttf")
W, H = 1280, 720
DARK = (10, 15, 24)


def vertical_gradient(w, h, stops):
    """stops: list of (t, alpha) from top (0) to bottom (1)."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = img.load()
    for y in range(h):
        t = y / float(h - 1)
        for i in range(len(stops) - 1):
            t0, a0 = stops[i]
            t1, a1 = stops[i + 1]
            if t <= t1:
                u = 0.0 if t1 == t0 else (t - t0) / (t1 - t0)
                a = a0 + (a1 - a0) * max(0.0, min(1.0, u))
                break
        else:
            a = stops[-1][1]
        row = (int(DARK[0]), int(DARK[1]), int(DARK[2]), int(round(a * 255)))
        for x in range(w):
            px[x, y] = row
    return img


def draw_text(img, text, font, center_x, top_y, fill, stroke_fill, stroke_w, shadow=True):
    d = ImageDraw.Draw(img)
    bbox = font.getbbox(text)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    x = int(center_x - tw / 2 - bbox[0])
    y = int(top_y - bbox[1])
    if shadow:
        d.text((x + 5, y + 7), text, font=font, fill=(6, 9, 16, 255),
               stroke_width=stroke_w, stroke_fill=(6, 9, 16, 255))
    d.text((x, y), text, font=font, fill=fill, stroke_width=stroke_w, stroke_fill=stroke_fill)
    return tw, th


def main():
    bg_index = 3
    if len(sys.argv) > 1 and sys.argv[1].isdigit():
        bg_index = max(1, min(3, int(sys.argv[1])))
    bg_path = os.path.join(ROOT, "assets", "ui", "loading", "loading_%d.jpg" % bg_index)
    bg = Image.open(bg_path).convert("RGB").resize((W, H), Image.LANCZOS)
    img = bg.convert("RGBA")

    # Same vignette the loading screen paints over its background.
    shade = vertical_gradient(W, H, [(0.0, 0.62), (0.24, 0.06), (0.58, 0.06), (1.0, 0.72)])
    img.alpha_composite(shade)

    title_font = ImageFont.truetype(FONT, 132)
    sub_font = ImageFont.truetype(FONT, 28)
    draw_text(img, "NOVAHA", title_font, W / 2, 44,
              (255, 255, 255, 255), (16, 20, 30, 255), 14)
    draw_text(img, "SMASH THE CITY - OWN THE BLOCK", sub_font, W / 2, 198,
              (255, 244, 186, 255), (16, 20, 30, 255), 6, shadow=False)

    img.convert("RGB").save(OUT, optimize=True)
    print("wrote", OUT)


if __name__ == "__main__":
    main()
