#!/usr/bin/env python3
"""Generates the web icons and the black Home Screen startup images.

Run from the app directory: `python3 tool/make_icons.py`. Needs Pillow.
Writes into web/: favicon.png, icons/*.png and splash/*.png, and prints the
<link rel="apple-touch-startup-image"> tags that index.html carries.
"""
import math
import os

from PIL import Image, ImageDraw

WEB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "web")
START = (0xC9, 0xC2, 0xFF)  # accent (lavender), see lib/theme/tokens.dart
END = (0xBD, 0xF0, 0xDA)  # accentEnd (mint)
SS = 4  # draw at 4x, then downsample


def icon(size):
    """A black square with a thin gradient ring and a white ball at 1 o'clock."""
    n = size * SS
    ring = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(ring)
    outer = 0.56 * n / 2
    stroke = 0.07 * n
    c = n / 2
    d.ellipse([c - outer, c - outer, c + outer, c + outer], fill=255)
    inner = outer - stroke
    d.ellipse([c - inner, c - inner, c + inner, c + inner], fill=0)

    # Diagonal gradient, top-left to bottom-right.
    grad = Image.new("RGB", (n, n))
    px = grad.load()
    for y in range(n):
        for x in range(n):
            t = (x + y) / (2 * (n - 1))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(START, END))

    img = Image.new("RGB", (n, n), (0, 0, 0))
    img.paste(grad, (0, 0), ring)

    # Ball on the ring centreline at 1 o'clock (30 degrees clockwise from up).
    mid = outer - stroke / 2
    a = math.radians(30)
    bx, by = c + mid * math.sin(a), c - mid * math.cos(a)
    br = 0.075 * n / 2
    ImageDraw.Draw(img).ellipse([bx - br, by - br, bx + br, by + br], fill=(255, 255, 255))
    return img.resize((size, size), Image.LANCZOS)


# (logical width, logical height, device pixel ratio) in portrait.
DEVICES = [
    (375, 667, 2),  # iPhone SE (2nd/3rd), 8
    (375, 812, 3),  # iPhone 12/13 mini, X, XS, 11 Pro
    (390, 844, 3),  # iPhone 12, 13, 14
    (393, 852, 3),  # iPhone 14 Pro, 15, 15 Pro, 16
    (402, 874, 3),  # iPhone 16 Pro, 17, 17 Pro
    (414, 896, 2),  # iPhone XR, 11
    (414, 896, 3),  # iPhone XS Max, 11 Pro Max
    (420, 912, 3),  # iPhone Air
    (428, 926, 3),  # iPhone 12/13 Pro Max, 14 Plus
    (430, 932, 3),  # iPhone 14 Pro Max, 15 Plus, 15 Pro Max, 16 Plus
    (440, 956, 3),  # iPhone 16 Pro Max, 17 Pro Max
    (744, 1133, 2),  # iPad mini 6, 7
    (810, 1080, 2),  # iPad 10.2"
    (820, 1180, 2),  # iPad 10th gen, iPad Air 10.9" and 11"
    (834, 1112, 2),  # iPad Pro 10.5", iPad Air 3
    (834, 1194, 2),  # iPad Pro 11" (1st to 4th gen)
    (834, 1210, 2),  # iPad Pro 11" (M4)
    (1024, 1366, 2),  # iPad Pro 12.9", iPad Air 13"
    (1032, 1376, 2),  # iPad Pro 13" (M4)
]


def save(img, *path):
    out = os.path.join(WEB, *path)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out, optimize=True)


def main():
    save(icon(48), "favicon.png")
    for s in (192, 512):
        save(icon(s), "icons", f"Icon-{s}.png")
        save(icon(s), "icons", f"Icon-maskable-{s}.png")
    save(icon(180), "icons", "apple-touch-icon.png")

    tags = []
    for w, h, r in DEVICES:
        # iPads also launch in landscape; iPhones are portrait only.
        for orient, lw, lh in [("portrait", w, h)] + (
            [("landscape", h, w)] if w >= 700 else []
        ):
            name = f"splash-{lw * r}x{lh * r}.png"
            save(Image.new("RGB", (lw * r, lh * r), (0, 0, 0)), "splash", name)
            # In the media query, device-width/height are the portrait values.
            media = (
                f"(device-width: {w}px) and (device-height: {h}px) and "
                f"(-webkit-device-pixel-ratio: {r}) and (orientation: {orient})"
            )
            tags.append(
                f'  <link rel="apple-touch-startup-image" href="splash/{name}" '
                f'media="{media}">'
            )
    print("\n".join(tags))


if __name__ == "__main__":
    main()
