#!/usr/bin/env python3
"""Draws the board's materials: App/Assets.xcassets/board-<theme>-<part>.imageset. pip install numpy scipy pillow

Every picture repeats without a seam. A square shows a quarter of its width, each one another part.
"""
import json
import os
import sys
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates

SIZE = 1024
rng = np.random.default_rng(7)


def noise(scale, octaves=5, stretch=(1, 1), fall=.5):
    """Smooth repeating noise, -1...1. `scale` is the size of its largest forms in pixels."""
    out, amp = np.zeros((SIZE, SIZE)), 1.0
    for _ in range(octaves):
        n = gaussian_filter(rng.standard_normal((SIZE, SIZE)), (scale * stretch[0] / 3, scale * stretch[1] / 3), mode="wrap")
        out += amp * n / n.std()
        amp *= fall
        scale = max(scale / 2, 1)
    out /= out.std() * 2.6
    return np.clip(out, -1, 1)


def warp(a, dx, dy):
    y, x = np.mgrid[0:SIZE, 0:SIZE].astype(float)
    return map_coordinates(a, [y + dy, x + dx], order=1, mode="grid-wrap")


def veins(scale, width, bend=60):
    n = warp(noise(scale, 3), noise(220, 3) * bend, noise(220, 3) * bend)
    gy, gx = np.gradient(n)
    # Distance to the zero line in pixels, so that a vein keeps its width.
    return np.exp(-(np.abs(n) / (np.hypot(gx, gy) + 1e-3) / width) ** 1.3)


def rgb(h):
    return np.array([int(h[i:i+2], 16) for i in (0, 2, 4)], float)


def mix(a, b, t):
    return a + (b - a) * np.clip(t, 0, 1)[..., None]


def marble(low, base, high, vein, strength, scale=300, thin=2.2):
    cloud = warp(noise(260, 5), noise(180, 3) * 70, noise(180, 3) * 70)
    c = mix(rgb(base)[None, None], rgb(high), np.clip(cloud, 0, 1) * .9)
    c = mix(c, rgb(low), np.clip(-cloud, 0, 1) * .9)
    fade = np.clip(noise(200, 2) * .9 + .55, 0, 1)
    v = veins(scale, thin) * fade + .45 * veins(scale * .55, thin * .6) * np.clip(noise(240, 2) + .1, 0, 1)
    return mix(c, rgb(vein), v * strength) + rng.normal(0, 1.1, (SIZE, SIZE, 1))


def wood(dark, base, light, lines=1.0, along=1):
    """Grain runs along the x axis (or y)."""
    y, x = np.mgrid[0:SIZE, 0:SIZE].astype(float)
    bend = noise(420, 3, (.6, 2.2)) * 60 + noise(90, 2, (.3, 3)) * 5
    rings = np.sin((y + bend) * 2 * np.pi * 26 / SIZE) * .5 + np.sin((y + bend * 1.4) * 2 * np.pi * 61 / SIZE) * .3
    pores = np.clip(noise(26, 3, (.10, 4)), 0, 1)
    t = rings * .5 * lines + noise(300, 3, (.35, 2)) * .5
    c = mix(rgb(base)[None, None], rgb(light), np.clip(t, 0, 1))
    c = mix(c, rgb(dark), np.clip(-t, 0, 1) * .8 + pores * .30 * lines)
    c = c + rng.normal(0, 1.0, (SIZE, SIZE, 1))
    return c if along else c.transpose(1, 0, 2)


BOARDS = {
    "courtyard-light": lambda: marble("CDBD9C", "DDD0B4", "E9DFC8", "B39A72", .55),
    "courtyard-dark": lambda: marble("3F6350", "527A62", "678E74", "A9C2A4", .42),
    "courtyard-frame": lambda: wood("4A2E1C", "6E4629", "8A5C38"),
    "porcelain-light": lambda: marble("CDD5DB", "DEE3E5", "ECEFEF", "93A6B8", .50),
    "porcelain-dark": lambda: marble("3D5470", "4F6988", "65809E", "B9CADA", .45),
    "porcelain-frame": lambda: marble("2B3A4D", "36485E", "445A74", "8C9FB4", .35),
    "bamboo-light": lambda: wood("C7A66B", "DDC08A", "EACF9C", .7),
    "bamboo-dark": lambda: wood("35513A", "456548", "567A57", .8),
    "bamboo-frame": lambda: wood("3E2A1A", "5D412A", "77563A"),
}

if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../App/Assets.xcassets")
    for name, draw in BOARDS.items():
        folder = f"{out}/board-{name}.imageset"
        os.makedirs(folder, exist_ok=True)
        size = 512 if name.endswith("frame") else SIZE
        Image.fromarray(np.clip(draw(), 0, 255).astype(np.uint8)).resize((size, size), Image.LANCZOS).save(f"{folder}/board-{name}.jpg", quality=86)
        json.dump({"images": [{"filename": f"board-{name}.jpg", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}},
                  open(f"{folder}/Contents.json", "w"), indent=2)
