#!/usr/bin/env python3
"""Compiles GardenFloor.metal as C++ (metal_shim.h) and draws the garden table with the app's own
camera, so shader mistakes show up on Linux. Not the Metal compiler: address spaces and attributes
are dropped.

Usage: run.py [out.jpg]    without a picture it only compiles. Needs clang++ (and swiftc, Pillow to draw).
"""
import re, subprocess, sys, tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
repo = here.parent.parent
core = repo / "AppCore/Sources/AppCore"


def run(*command, cwd):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, cwd=cwd, timeout=180)
    if done.returncode:
        sys.exit((done.stdout + done.stderr)[:6000] or f"failed: {command[0]}")
    return done.stdout


def as_cpp(source):
    source = source.replace("#include <metal_stdlib>", "")
    source = re.sub(r"\b(?:float|half)([234])\(", r"mk\1(", source)
    source = re.sub(r"(?<![\w.])(\d+\.\d+)(?![\w.])", r"\1f", source)
    source = re.sub(r"^constant ", "static const ", source, flags=re.M)
    return source.replace("thread ", "").replace("[[ stitchable ]]", "static")


with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    (tmp / "floor.inc").write_text(as_cpp((repo / "App/Sources/Features/Garden/GardenFloor.metal").read_text()))
    run("clang++", "-std=c++17", "-O2", "-w", f"-I{here}", f"-I{tmp}", here / "main.cpp", "-o", tmp / "shade", cwd=tmp)
    if len(sys.argv) > 1:
        from PIL import Image
        run("swiftc", "-swift-version", "6", "-parse-as-library", here / "camera.swift",
            core / "GardenSeat.swift", core / "GardenScene.swift", "-o", tmp / "camera", cwd=tmp)
        for name in ("table", "stone"):
            asset = repo / f"App/Assets.xcassets/garden-{name}.imageset/garden-{name}.jpg"
            Image.open(asset).convert("RGB").save(tmp / f"{name}.ppm")
        shots = []
        for line in run(tmp / "camera", cwd=tmp).splitlines():
            time, *numbers = line.split()
            shot = tmp / f"{time}.ppm"
            print(time, run(tmp / "shade", "table.ppm", "stone.ppm", shot, 393, 852, 2, *numbers, cwd=tmp).strip())
            shots.append(Image.open(shot).convert("RGB"))
        sheet = Image.new("RGB", (sum(s.width for s in shots), shots[0].height))
        x = 0
        for shot in shots:
            sheet.paste(shot, (x, 0))
            x += shot.width
        sheet.resize((sheet.width // 2, sheet.height // 2)).save(sys.argv[1], quality=90)
