#!/usr/bin/env python3
"""Draws stand-in card art (218x218 RGBA, silver shapes on transparent) into App/Assets.xcassets.

Final art replaces the PNGs under the same file names. Needs Pillow.
"""
import json
import pathlib

from PIL import Image, ImageDraw

ASSETS = pathlib.Path(__file__).resolve().parent.parent / "App" / "Assets.xcassets"
SIZE, SCALE = 218, 4
FILL, EDGE = (188, 196, 208, 255), (72, 80, 96, 255)


def polygon(draw, points):
    scaled = [(x * SCALE, y * SCALE) for x, y in points]
    draw.polygon(scaled, fill=FILL)
    draw.line(scaled + scaled[:2], fill=EDGE, width=7 * SCALE, joint="curve")


def disc(draw, x, y, r):
    draw.ellipse([(x - r) * SCALE, (y - r) * SCALE, (x + r) * SCALE, (y + r) * SCALE],
                 fill=FILL, outline=EDGE, width=6 * SCALE)


def pawn(draw):
    polygon(draw, [(96, 98), (122, 98), (134, 164), (84, 164)])
    polygon(draw, [(72, 164), (146, 164), (146, 188), (72, 188)])
    disc(draw, 109, 80, 27)


def arrow(draw, start, end):
    """A block arrow from `start` to `end`."""
    (x0, y0), (x1, y1) = start, end
    length = ((x1 - x0) ** 2 + (y1 - y0) ** 2) ** 0.5
    ux, uy = (x1 - x0) / length, (y1 - y0) / length

    def at(along, across):
        return (x0 + ux * along - uy * across, y0 + uy * along + ux * across)

    neck = length - 28
    polygon(draw, [at(0, -9), at(neck, -9), at(neck, -23), at(length, 0),
                   at(neck, 23), at(neck, 9), at(0, 9)])


def sidestep(draw):
    arrow(draw, (78, 122), (6, 122))
    arrow(draw, (140, 122), (212, 122))
    pawn(draw)


def crossover(draw):
    """Bishop with four straight (cross) arrows."""
    arrow(draw, (109, 56), (109, 4))
    arrow(draw, (109, 176), (109, 214))
    arrow(draw, (78, 118), (6, 118))
    arrow(draw, (140, 118), (212, 118))
    polygon(draw, [(109, 56), (136, 90), (139, 118), (124, 144), (94, 144), (79, 118), (82, 90)])
    polygon(draw, [(90, 144), (128, 144), (148, 178), (70, 178)])
    disc(draw, 109, 48, 11)
    draw.line([(100 * SCALE, 112 * SCALE), (124 * SCALE, 82 * SCALE)], fill=EDGE, width=7 * SCALE)


def reinforcements(draw):
    pawn(draw)
    polygon(draw, [(158, 30), (180, 30), (180, 50), (200, 50), (200, 72), (180, 72),
                   (180, 92), (158, 92), (158, 72), (138, 72), (138, 50), (158, 50)])


def main():
    for name, paint in (("sidestep", sidestep), ("crossover", crossover), ("reinforcements", reinforcements)):
        image = Image.new("RGBA", (SIZE * SCALE, SIZE * SCALE), (0, 0, 0, 0))
        paint(ImageDraw.Draw(image))
        folder = ASSETS / f"aug-{name}.imageset"
        folder.mkdir(exist_ok=True)
        image.resize((SIZE, SIZE), Image.LANCZOS).save(folder / f"aug-{name}.png", optimize=True)
        contents = {"images": [{"filename": f"aug-{name}.png", "idiom": "universal"}],
                    "info": {"author": "xcode", "version": 1}}
        (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


if __name__ == "__main__":
    main()
