#!/usr/bin/env python3
"""Print the UDID of the simulator to test on: newest iOS runtime, preferring a
base-model iPhone (e.g. "iPhone 17"), which matches standard 6.1"/6.3" widths.

Usage: xcrun simctl list devices available -j | python3 ci/pick-sim.py
"""
import json
import re
import sys

devices = json.load(sys.stdin)["devices"]


def version(key):
    m = re.search(r"iOS-(\d+)-(\d+)", key)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)


for runtime in sorted((k for k in devices if "iOS" in k), key=version, reverse=True):
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    base = [d for d in phones if re.fullmatch(r"iPhone \d+", d["name"])]
    pick = base or [d for d in phones if "Pro Max" not in d["name"]] or phones
    if pick:
        print(pick[-1]["udid"])
        sys.exit(0)
sys.exit("no iPhone simulator available")
