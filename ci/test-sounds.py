#!/usr/bin/env python3
"""Acoustic tests for the sounds in App/Resources/Sounds. Python standard library only.

    python3 ci/test-sounds.py

After a deliberate change to a cue: run ci/make-sounds.py, listen to the result, then update its line in
ci/sounds/approved.sha256. Measurements cannot tell whether a sound is pleasant.
"""
import hashlib
import math
import os
import tempfile
import unittest

from sounds.analysis import measure, read_wav, write_wav
from sounds.cues import CUES, PEAK_DB, render
from sounds.project import MAX_BYTES, ROOT, app_cues, cue_files, total_bytes, wav_path

# Tier: (cues, lowest peak dBFS, highest peak dBFS)
TIERS = {
    "micro": (("tap", "select", "tabSwitch", "clockTick"), -13.0, -9.0),
    "soft": (("illegal", "whoosh", "toast", "countdown", "reroll", "draftReveal", "slotFill"), -8.0, -5.0),
    "core": (("move", "moveHeavy", "castle", "draftPick"), -5.6, -3.5),
    "major": (("capture", "shieldBlock", "promote", "check", "matchFound", "draw", "loss"), -3.5, -2.0),
    "climax": (("checkmate", "win"), -1.7, -1.3),
}
PERCUSSIVE = ("tap", "tabSwitch", "clockTick", "select", "move", "moveHeavy", "capture", "castle",
              "shieldBlock", "illegal", "reroll", "slotFill")


def read_bytes(path):
    with open(path, "rb") as f:
        return f.read()


class Sounds(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.stats = {cue: measure(wav_path(cue)) for cue in CUES}

    def each(self, check, cues=CUES):
        """Run check(cue, stats) as a subtest per cue, so one bad cue does not hide the others."""
        for cue in cues:
            with self.subTest(cue=cue):
                check(cue, self.stats[cue])

    def test_cues_match_the_app(self):
        self.assertEqual(list(CUES), app_cues())
        self.assertEqual(sorted(CUES), sorted(cue_files()))

    def test_total_size(self):
        self.assertLessEqual(total_bytes(), MAX_BYTES)

    def test_format(self):
        """The app connects its audio graph once, with the format of any one file."""
        def check(_, s):
            self.assertEqual((s["rate"], s["bits"], s["channels"]), (44100, 16, 2))
        self.each(check)

    def test_no_clipping_or_nan(self):
        def check(cue, s):
            self.assertTrue(all(math.isfinite(v) for c in read_wav(wav_path(cue))[3] for v in c))
            self.assertLess(s["peak_db"], -1.0)
        self.each(check)

    def test_dc_offset(self):
        def check(_, s):
            self.assertLess(s["dc"], 0.002)
        self.each(check)

    def test_peak_levels(self):
        self.assertEqual(sorted(CUES), sorted(c for tier in TIERS.values() for c in tier[0]))
        for name, (cues, low, high) in TIERS.items():
            def check(cue, s):
                self.assertAlmostEqual(s["peak_db"], PEAK_DB[cue], delta=0.05)
                self.assertGreaterEqual(s["peak_db"], low - 0.05, name)
                self.assertLessEqual(s["peak_db"], high + 0.05, name)
            self.each(check, cues)

    def test_perceived_loudness_order(self):
        """Peaks alone can lie: a chime at the same peak as a knock sounds far louder."""
        loud = {cue: s["loud_db"] for cue, s in self.stats.items()}
        self.assertLess(loud["move"], loud["moveHeavy"])
        self.assertLess(loud["moveHeavy"], loud["capture"])
        self.assertLess(loud["capture"], loud["checkmate"])
        for cue in TIERS["micro"][0]:
            self.assertLess(loud[cue], loud["move"] - 3, cue)
        climax = TIERS["climax"][0]
        for cue in set(CUES) - set(climax):
            self.assertLess(loud[cue], min(loud[c] for c in climax) + 0.5, cue)

    def test_attacks_are_immediate(self):
        def check(_, s):
            self.assertLess(s["half_peak_ms"], 2.0)
        self.each(check, PERCUSSIVE)

    def test_no_dead_air_at_the_start(self):
        def check(cue, s):
            self.assertLess(s["onset_ms"], 30 if cue in ("whoosh", "draftReveal") else 4)
        self.each(check)

    def test_silent_tails(self):
        def check(_, s):
            self.assertLess(s["tail_db"], -55)
        self.each(check)

    def test_brightness(self):
        def check(_, s):
            self.assertTrue(180 < s["centroid"] < 2500, s["centroid"])
            self.assertLess(s["above_8k"], 0.01)
        self.each(check)

        def check_wood(_, s):
            self.assertTrue(280 < s["centroid"] < 1200, s["centroid"])
        self.each(check_wood, ("move", "moveHeavy", "capture", "castle"))
        self.assertLess(self.stats["moveHeavy"]["centroid"], self.stats["move"]["centroid"])

    def test_survives_a_phone_speaker(self):
        """Small speakers lose most of what is below about 450 Hz."""
        def check(_, s):
            self.assertGreater(s["phone_db"], -10)
        self.each(check)

    def test_folds_to_mono(self):
        def check(_, s):
            self.assertGreater(s["corr"], 0.5)
        self.each(check)

    def test_deterministic(self):
        """Rendering again gives exactly the files in the app."""
        with tempfile.TemporaryDirectory() as folder:
            def check(cue, _):
                bus = render(cue)
                write_wav(wav_path(cue, folder), bus.l, bus.r)
                self.assertTrue(read_bytes(wav_path(cue, folder)) == read_bytes(wav_path(cue)), "render differs")
            self.each(check)

    def test_approved_by_ear(self):
        """Every file is the one that was listened to and approved."""
        with open(os.path.join(ROOT, "ci", "sounds", "approved.sha256"), encoding="utf-8") as f:
            approved = {name: digest for digest, name in map(str.split, f)}
        self.assertEqual(sorted(approved), sorted(f"sfx-{cue}.wav" for cue in CUES))

        def check(cue, _):
            self.assertEqual(hashlib.sha256(read_bytes(wav_path(cue))).hexdigest(), approved[f"sfx-{cue}.wav"])
        self.each(check)


if __name__ == "__main__":
    unittest.main(verbosity=2)
