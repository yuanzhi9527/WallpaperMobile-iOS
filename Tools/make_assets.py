"""Generates the app icon and the two named colours used by Info.plist.

Run: python Tools/make_assets.py
"""
import json
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ASSETS = os.path.join(ROOT, "WallpaperMobile", "Assets.xcassets")

BG = (11, 16, 24)
PANEL = (21, 30, 42)
MINT = (169, 239, 213)
DEEP = (15, 49, 39)


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


def make_icon():
    size = 1024
    image = Image.new("RGB", (size, size), BG)
    draw = ImageDraw.Draw(image)

    # Rounded "device" card.
    margin = int(size * 0.16)
    card = (margin, int(size * 0.12), size - margin, size - int(size * 0.12))
    draw.rounded_rectangle(card, radius=int(size * 0.09), fill=PANEL)

    # Mint horizon: two soft bands suggesting a wallpaper gradient.
    band_top = int(size * 0.30)
    band_bottom = int(size * 0.56)
    steps = band_bottom - band_top
    for i in range(steps):
        t = i / max(1, steps - 1)
        color = tuple(int(BG[c] + (MINT[c] - BG[c]) * (t ** 1.7) * 0.92) for c in range(3))
        draw.line([(card[0] + 6, band_top + i), (card[2] - 6, band_top + i)], fill=color)

    # Mountain silhouette.
    points = [
        (card[0] + 6, band_bottom + int(size * 0.02)),
        (int(size * 0.40), int(size * 0.40)),
        (int(size * 0.52), int(size * 0.50)),
        (int(size * 0.66), int(size * 0.34)),
        (card[2] - 6, band_bottom + int(size * 0.04)),
    ]
    draw.polygon(points, fill=DEEP)

    # Play triangle: it is a *video* wallpaper browser.
    cx, cy, r = int(size * 0.5), int(size * 0.70), int(size * 0.10)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=MINT)
    tri = [(cx - r * 0.32, cy - r * 0.44), (cx - r * 0.32, cy + r * 0.44), (cx + r * 0.46, cy)]
    draw.polygon(tri, fill=DEEP)

    path = os.path.join(ASSETS, "AppIcon.appiconset", "icon-1024.png")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    image.save(path, format="PNG")
    return path


def main():
    write_json(os.path.join(ASSETS, "Contents.json"), {"info": {"author": "xcode", "version": 1}})
    write_json(os.path.join(ASSETS, "AppIcon.appiconset", "Contents.json"), {
        "images": [
            {
                "filename": "icon-1024.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    })
    write_json(os.path.join(ASSETS, "AccentColor.colorset", "Contents.json"), {
        "colors": [
            {
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "0xD5", "green": "0xEF", "red": "0xA9"},
                },
                "idiom": "universal",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    })
    write_json(os.path.join(ASSETS, "LaunchBackground.colorset", "Contents.json"), {
        "colors": [
            {
                "color": {
                    "color-space": "srgb",
                    "components": {"alpha": "1.000", "blue": "0x18", "green": "0x10", "red": "0x0B"},
                },
                "idiom": "universal",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    })
    print("icon:", make_icon())


if __name__ == "__main__":
    main()