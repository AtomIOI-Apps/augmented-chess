"""Where the sounds live in this repository, and which cues the app expects."""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOUNDS = os.path.join(ROOT, "App", "Resources", "Sounds")
SWIFT_CUES = os.path.join(ROOT, "AppCore", "Sources", "AppCore", "SoundCues.swift")
MAX_BYTES = 4_500_000           # all files together: 44.1 kHz 16-bit stereo is 176 KB a second


def wav_path(cue, folder=SOUNDS):
    return os.path.join(folder, f"sfx-{cue}.wav")


def app_cues():
    """The cases of the app's `SoundCue` enum, in order."""
    with open(SWIFT_CUES, encoding="utf-8") as f:
        body = f.read().split("enum SoundCue", 1)[1].split("public var fileName", 1)[0]
    return [name.strip() for line in re.findall(r"^\s*case (.+)$", body, re.M) for name in line.split(",")]


def cue_files():
    """Cue names of the WAVs in the app's sound folder."""
    return [f[len("sfx-"):-len(".wav")] for f in os.listdir(SOUNDS) if f.startswith("sfx-") and f.endswith(".wav")]


def total_bytes():
    return sum(os.path.getsize(wav_path(cue)) for cue in cue_files())
