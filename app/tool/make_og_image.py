#!/usr/bin/env python3
"""Generates the 1200x630 link preview image, web/og-image.png.

Run from the app directory: `python3 tool/make_og_image.py`. Needs Pillow.
Reuses the ring from make_icons.py and the bundled Roboto, so the output is
the same on any machine.
"""
import os

from PIL import Image, ImageDraw, ImageFont

from make_icons import WEB, icon

FONTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "fonts")
W, H = 1200, 630
TEXT = (0xFF, 0xFF, 0xFF)
TEXT2 = (0x8A, 0x8A, 0x8E)  # text2, see lib/theme/tokens.dart


def main():
    img = Image.new("RGB", (W, H), (0, 0, 0))

    d = ImageDraw.Draw(img)
    title = ImageFont.truetype(os.path.join(FONTS, "Roboto-Bold.ttf"), 80)
    tag = ImageFont.truetype(os.path.join(FONTS, "Roboto-Regular.ttf"), 40)

    # icon() draws the ring at 56% of its square; centre ring plus text as one group.
    box = 420
    ring = round(0.56 * box)
    gap = 72
    left = (W - (ring + gap + d.textlength("Tableside Roulette", font=title))) // 2
    img.paste(icon(box), (int(left - (box - ring) / 2), (H - box) // 2))

    x = left + ring + gap
    d.text((x, H // 2 - 12), "Tableside Roulette", font=title, fill=TEXT, anchor="ls")
    d.text((x, H // 2 + 56), "Free roulette you can check.", font=tag, fill=TEXT2, anchor="ls")

    out = os.path.join(WEB, "og-image.png")
    img.save(out, optimize=True)
    print(out)


if __name__ == "__main__":
    main()
