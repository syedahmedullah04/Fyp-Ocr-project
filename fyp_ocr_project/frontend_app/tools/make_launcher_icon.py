"""Draws the HarfScan launcher icon and writes every Android icon file.

Mark: an open book (two pages meeting at the spine) with a calligraphic
"H" standing on it - two tapering alif-like strokes joined by a slanted,
Nastaliq-style stroke, and a rhombus nuqta above. Pastel green on near-black.

Run from frontend_app/:  python tools/make_launcher_icon.py
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw

GREEN = (0xB7, 0xE4, 0xC7, 255)
BLACK = (0x0B, 0x0D, 0x0C, 255)
RES = Path(__file__).resolve().parent.parent / 'android' / 'app' / 'src' / 'main' / 'res'
SS = 4  # supersampling


def mark(size: int, scale: float) -> Image.Image:
    """The green mark on a transparent square of ``size`` px; the artwork
    spans ``scale`` of the width (centred)."""
    S = size * SS
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    u = S * scale / 100.0 / 100.0  # artwork unit: the mark is 100 x 100 units
    ox = (S - 100 * u) / 2
    oy = (S - 100 * u) / 2

    def P(x, y):
        return (ox + x * u, oy + y * u)

    def bezier(p0, p1, p2, n=40):
        return [((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
                 (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1])
                for t in (i / n for i in range(n + 1))]

    # --- open book: two pages rising from the spine to the outer corners
    def page(side):
        sx = lambda x: 50 + side * (x - 50) * -1 if side < 0 else x  # mirror helper
        top = bezier((50 - side * 2.2, 66), (50 - side * 22, 66), (50 - side * 44, 55))
        outer = [(50 - side * 44, 55), (50 - side * 44, 79)]
        bottom = bezier((50 - side * 44, 79), (50 - side * 22, 79), (50 - side * 2.2, 89))
        return [P(x, y) for x, y in top + outer + bottom]

    d.polygon(page(1), fill=GREEN)
    d.polygon(page(-1), fill=GREEN)
    # two lines of "text" on each page (cut out), following the page curve
    for side in (1, -1):
        for k in range(2):
            pts = bezier((50 - side * 19, 72.5 + k * 5.5), (50 - side * 28, 72 + k * 5.5),
                         (50 - side * 38, 66.5 + k * 5.5), 20)
            d.line([P(x, y) for x, y in pts], fill=(0, 0, 0, 0), width=max(1, int(1.8 * u)),
                   joint='curve')

    # --- calligraphic H standing on the book: two tapering alif-like stems
    def stem(x_top, x_bot, top, bottom, w_top, w_bot):
        d.polygon([P(x_top - w_top / 2, top), P(x_top + w_top / 2, top),
                   P(x_bot + w_bot / 2, bottom), P(x_bot - w_bot / 2, bottom)], fill=GREEN)
        # slanted, calligraphic head (a pen-nib cut)
        d.polygon([P(x_top - w_top / 2, top), P(x_top + w_top / 2, top - 3.2),
                   P(x_top + w_top / 2, top + 1)], fill=GREEN)

    stem(35.5, 37.0, 14, 66, 8.2, 6.4)
    stem(64.5, 63.0, 14, 66, 8.2, 6.4)
    # the crossbar: a slanted Nastaliq stroke, thick in the middle, thin at the ends
    bar = []
    for i in range(41):
        t = i / 40
        x = 38 + 24 * t
        y = 44 - 7 * t + 1.6 * math.sin(math.pi * t)
        w = 3.0 + 3.4 * math.sin(math.pi * t)
        bar.append((x, y, w))
    d.polygon([P(x, y - w / 2) for x, y, w in bar] + [P(x, y + w / 2) for x, y, w in reversed(bar)],
              fill=GREEN)
    # rhombus nuqta above the crossbar
    cx, cy, r = 50, 24, 4.4
    d.polygon([P(cx, cy - r), P(cx + r * 0.8, cy), P(cx, cy + r), P(cx - r * 0.8, cy)], fill=GREEN)

    return img.resize((size, size), Image.LANCZOS)


def legacy(size: int, round_: bool) -> Image.Image:
    """Full icon for launchers without adaptive icons: black tile + mark."""
    S = size * SS
    bg = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(bg)
    if round_:
        d.ellipse([0, 0, S - 1, S - 1], fill=BLACK)
    else:
        d.rounded_rectangle([0, 0, S - 1, S - 1], radius=int(S * 0.22), fill=BLACK)
    bg = bg.resize((size, size), Image.LANCZOS)
    bg.alpha_composite(mark(size, 72 if not round_ else 66))
    return bg


DENSITIES = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0}


def main():
    for name, f in DENSITIES.items():
        folder = RES / f'mipmap-{name}'
        folder.mkdir(parents=True, exist_ok=True)
        legacy(int(48 * f), False).save(folder / 'ic_launcher.png')
        legacy(int(48 * f), True).save(folder / 'ic_launcher_round.png')
        # adaptive foreground: 108 dp canvas, artwork inside the 66 dp safe zone
        mark(int(108 * f), 56).save(folder / 'ic_launcher_foreground.png')
    anydpi = RES / 'mipmap-anydpi-v26'
    anydpi.mkdir(exist_ok=True)
    adaptive = ('<?xml version="1.0" encoding="utf-8"?>\n'
                '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                '    <background android:drawable="@color/ic_launcher_background"/>\n'
                '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                '</adaptive-icon>\n')
    (anydpi / 'ic_launcher.xml').write_text(adaptive, encoding='utf-8')
    (anydpi / 'ic_launcher_round.xml').write_text(adaptive, encoding='utf-8')
    (RES / 'values' / 'ic_launcher_colors.xml').write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        '    <color name="ic_launcher_background">#0B0D0C</color>\n</resources>\n', encoding='utf-8')
    # large preview for checking the design
    legacy(512, False).save(Path(__file__).resolve().parent / 'launcher_icon_preview.png')
    print('icons written to', RES)


if __name__ == '__main__':
    main()
