#!/usr/bin/env python3
"""Generate the Augmented Chess sound effects (original, synthesized, licence-free).

Python standard library only. Every cue has its own fixed seed, so re-running gives identical files.
Writes App/Resources/Sounds/sfx-<cue>.wav: 44.1 kHz, stereo, 16-bit. The engine is in ci/sounds/.

    python3 ci/make-sounds.py          # write all files and print their measurements
    python3 ci/make-sounds.py --list   # only measure the files that are there
"""
import argparse
import os
import sys

from sounds.analysis import measure, write_wav
from sounds.cues import CUES, render
from sounds.project import MAX_BYTES, SOUNDS, app_cues, cue_files, total_bytes, wav_path


def print_table():
    print(f"{'cue':12s}{'ms':>6s}{'peak dB':>9s}{'loud dB':>9s}{'centre Hz':>11s}{'KB':>7s}")
    for cue in CUES:
        s = measure(wav_path(cue))
        print(f"{cue:12s}{s['ms']:6.0f}{s['peak_db']:9.1f}{s['loud_db']:9.1f}{s['centroid']:11.0f}{s['kb']:7.1f}")
    print("loud = loudest 100 ms, K-weighted; centre = spectral centroid")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--list", action="store_true", help="measure the existing files, write nothing")
    args = parser.parse_args()

    if list(CUES) != app_cues():
        sys.exit(f"error: cues differ from the SoundCue enum: {sorted(set(CUES) ^ set(app_cues())) or 'order'}")
    if not args.list:
        os.makedirs(SOUNDS, exist_ok=True)
        for cue in CUES:
            bus = render(cue)
            write_wav(wav_path(cue), bus.l, bus.r)
    if set(cue_files()) != set(CUES):
        sys.exit(f"error: missing or stray sound files: {sorted(set(cue_files()) ^ set(CUES))}")

    print_table()
    total = total_bytes()
    print(f"{len(CUES)} files, {total / 1e6:.2f} MB (limit {MAX_BYTES / 1e6:.1f} MB)")
    if total > MAX_BYTES:
        sys.exit("error: the sounds are over the size limit")


if __name__ == "__main__":
    main()
