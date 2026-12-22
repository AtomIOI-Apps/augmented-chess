#!/usr/bin/env python3
"""Generate Augmented Chess sound effects (original, synthesized, licence-free).

Python stdlib only. Deterministic (fixed seed per cue), so re-running gives identical files.
Writes App/Resources/Sounds/sfx-<cue>.wav: 22.05 kHz, mono, 16-bit, peak -1 dBFS, 5 ms fade-in.

    python3 ci/make-sounds.py          # write all files
    python3 ci/make-sounds.py --list   # print durations and sizes of the written files
"""
import math
import os
import random
import struct
import sys
import wave

SR = 22050                      # all content sits below 8 kHz; halves the bundle vs 44.1 kHz
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "App", "Resources", "Sounds")
PEAK = 10 ** (-1 / 20)          # -1 dBFS
BUDGET = 300 * 1024             # all files together

# Must match AppCore SoundCue.allCases.
CUES = ["select", "move", "moveHeavy", "capture", "shieldBlock", "castle", "promote", "check",
        "checkmate", "illegal", "draftReveal", "draftPick", "reroll", "slotFill", "win", "loss",
        "draw", "clockTick", "tap", "tabSwitch", "toast", "whoosh", "countdown", "matchFound"]


# ---------- building blocks (lists of floats, -1...1) ----------

def silence(seconds):
    return [0.0] * int(SR * seconds)


def mix(*tracks, offsets=None):
    offsets = offsets or [0.0] * len(tracks)
    n = max(int(o * SR) + len(t) for t, o in zip(tracks, offsets))
    out = [0.0] * n
    for t, o in zip(tracks, offsets):
        start = int(o * SR)
        for i, v in enumerate(t):
            out[start + i] += v
    return out


def gain(track, g):
    return [v * g for v in track]


def env_exp(n, decay):
    """Exponential decay envelope; `decay` = seconds to fall to ~-60 dB."""
    k = 6.9 / max(decay * SR, 1)
    return [math.exp(-k * i) for i in range(n)]


def partial(freq, seconds, decay, amp=1.0, phase=0.0, glide=0.0):
    """Sine partial with exponential decay; `glide` = relative pitch change over the sound."""
    n = int(SR * seconds)
    e = env_exp(n, decay)
    out, ph = [], phase
    for i in range(n):
        f = freq * (1 + glide * i / n)
        ph += 2 * math.pi * f / SR
        out.append(amp * e[i] * math.sin(ph))
    return out


def noise(seconds, rng):
    return [rng.uniform(-1, 1) for _ in range(int(SR * seconds))]


def resonator(x, freq, q):
    """Two-pole band-pass (RBJ biquad, constant 0 dB peak)."""
    w = 2 * math.pi * freq / SR
    alpha = math.sin(w) / (2 * q)
    b0, b2 = alpha, -alpha
    a0, a1, a2 = 1 + alpha, -2 * math.cos(w), 1 - alpha
    y1 = y2 = x1 = x2 = 0.0
    out = []
    for v in x:
        y = (b0 * v + b2 * x2 - a1 * y1 - a2 * y2) / a0
        x2, x1 = x1, v
        y2, y1 = y1, y
        out.append(y)
    return out


def sweep_bandpass(x, f0, f1, q):
    """Band-pass whose centre glides exponentially from f0 to f1."""
    n = len(x)
    y1 = y2 = x1 = x2 = 0.0
    out = []
    for i, v in enumerate(x):
        f = f0 * (f1 / f0) ** (i / n)
        w = 2 * math.pi * f / SR
        alpha = math.sin(w) / (2 * q)
        a0, a1, a2 = 1 + alpha, -2 * math.cos(w), 1 - alpha
        y = (alpha * v - alpha * x2 - a1 * y1 - a2 * y2) / a0
        x2, x1 = x1, v
        y2, y1 = y1, y
        out.append(y)
    return out


def shape(track, env):
    return [v * e for v, e in zip(track, env)]


def fade_out(track, seconds):
    n = min(len(track), int(SR * seconds))
    out = list(track)
    for i in range(n):
        out[-n + i] *= 1 - i / n
    return out


# ---------- recipes ----------

def clack(rng, base=900.0, decay=0.06, body=1.0, seconds=0.16):
    """Wood clack: resonant noise burst + three decaying partials."""
    burst = shape(noise(0.012, rng), env_exp(int(SR * 0.012), 0.010))
    burst = resonator(burst + silence(seconds - 0.012), base * 1.4, 4.0)
    parts = mix(partial(base, seconds, decay, 0.8),
                partial(base * 2.0, seconds, decay * 0.7, 0.45 * body),
                partial(base * 2.9, seconds, decay * 0.5, 0.25 * body))
    return mix(gain(burst, 3.0), parts)


def thump(freq=120.0, seconds=0.22, drop=-0.35):
    return partial(freq, seconds, 0.16, 1.0, glide=drop)


def bell(freq, seconds=0.9, decay=0.7, amp=1.0):
    """Two inharmonic partials (ratio 2.76) plus a soft octave."""
    return mix(partial(freq, seconds, decay, amp),
               partial(freq * 2.76, seconds, decay * 0.45, amp * 0.4),
               partial(freq * 2.0, seconds, decay * 0.6, amp * 0.2))


def pluck(freq, seconds=0.35, decay=0.25, amp=1.0):
    return mix(partial(freq, seconds, decay, amp), partial(freq * 2, seconds, decay * 0.5, amp * 0.3),
               partial(freq * 3, seconds, decay * 0.3, amp * 0.12))


def shimmer(rng, seconds=0.6, f0=3000.0, f1=7000.0):
    n = noise(seconds, rng)
    return shape(sweep_bandpass(n, f0, f1, 6.0), env_exp(int(SR * seconds), seconds))


def arpeggio(freqs, step, note_len, decay, amp=1.0):
    return mix(*[pluck(f, note_len, decay, amp) for f in freqs], offsets=[i * step for i in range(len(freqs))])


def note(semitones_from_a4):
    return 440.0 * 2 ** (semitones_from_a4 / 12)


C5, E5, G5, C6, A4, D5 = note(3), note(7), note(10), note(15), note(0), note(5)


def recipe(cue, rng):
    if cue == "move":
        return clack(rng, 900, 0.055)
    if cue == "moveHeavy":
        return mix(clack(rng, 720, 0.07, 1.1), gain(thump(150, 0.15, -0.2), 0.35))
    if cue == "capture":
        return mix(clack(rng, 640, 0.08, 1.2), gain(thump(120, 0.24, -0.4), 0.9), gain(clack(rng, 1100, 0.04), 0.5),
                   offsets=[0, 0, 0.035])
    if cue == "shieldBlock":
        return mix(gain(bell(1250, 0.5, 0.35), 0.8), gain(clack(rng, 700, 0.05), 0.7))
    if cue == "castle":
        return mix(clack(rng, 760, 0.06), clack(rng, 880, 0.06), offsets=[0, 0.09])
    if cue == "promote":
        return mix(clack(rng, 900, 0.05), arpeggio([C5, E5, G5, C6], 0.05, 0.4, 0.3, 0.55), offsets=[0, 0.04])
    if cue == "check":
        return mix(bell(D5, 0.75, 0.55), gain(bell(D5 * 1.5, 0.6, 0.4), 0.35), offsets=[0, 0.07])
    if cue == "checkmate":
        return mix(gain(thump(90, 0.4, -0.3), 0.8), bell(A4, 1.0, 0.8), arpeggio([C5, E5, G5, C6], 0.09, 0.75, 0.55, 0.6),
                   gain(shimmer(rng, 0.7), 0.25), offsets=[0, 0, 0.12, 0.4])
    if cue == "illegal":
        return fade_out(mix(partial(180, 0.14, 0.12, 0.8), partial(190, 0.14, 0.12, 0.6)), 0.03)
    if cue == "select":
        return mix(clack(rng, 1500, 0.025, 0.4, 0.07), gain(partial(2400, 0.07, 0.04), 0.25))
    if cue == "draftReveal":
        return mix(gain(sweep_bandpass(noise(0.18, rng), 800, 3500, 3.0), 0.6), gain(pluck(G5, 0.3, 0.2), 0.5),
                   offsets=[0, 0.1])
    if cue == "draftPick":
        return mix(gain(thump(160, 0.18, -0.2), 0.6), arpeggio([E5, G5, C6], 0.045, 0.45, 0.35, 0.6),
                   gain(shimmer(rng, 0.45), 0.2), offsets=[0, 0.02, 0.1])
    if cue == "reroll":
        return mix(*[gain(clack(rng, 1300 + 150 * i, 0.025, 0.5, 0.06), 0.6) for i in range(4)],
                   offsets=[i * 0.045 for i in range(4)])
    if cue == "slotFill":
        return mix(gain(thump(200, 0.15, -0.15), 0.5), bell(C6, 0.5, 0.35, 0.7))
    if cue == "win":
        return mix(arpeggio([C5, E5, G5, C6], 0.11, 0.75, 0.6), gain(shimmer(rng, 0.8, 2500, 8000), 0.3),
                   offsets=[0, 0.35])
    if cue == "loss":
        # falling minor third, A4 → F#4, with a low thud under the second note
        return mix(arpeggio([A4, note(-3)], 0.28, 0.7, 0.55, 0.8), gain(thump(95, 0.3, -0.3), 0.4), offsets=[0, 0.28])
    if cue == "draw":
        # neutral: an open fifth that resolves nowhere
        return mix(pluck(C5, 0.6, 0.45, 0.8), pluck(G5, 0.6, 0.45, 0.6), offsets=[0, 0.16])
    if cue == "clockTick":
        return mix(clack(rng, 2600, 0.012, 0.3, 0.04))
    if cue == "tap":
        return fade_out(mix(partial(600, 0.03, 0.02, 1.0, glide=0.6), gain(clack(rng, 1800, 0.01, 0.2, 0.03), 0.3)),
                        0.005)
    if cue == "tabSwitch":
        return mix(gain(sweep_bandpass(noise(0.08, rng), 1500, 4000, 2.5), 0.5), gain(partial(900, 0.06, 0.04), 0.5))
    if cue == "toast":
        return mix(pluck(G5, 0.3, 0.2, 0.7), pluck(C6, 0.35, 0.25, 0.7), offsets=[0, 0.07])
    if cue == "whoosh":
        n = noise(0.38, rng)
        env = [math.sin(math.pi * i / len(n)) ** 2 for i in range(len(n))]
        return shape(sweep_bandpass(n, 300, 3200, 1.6), env)
    if cue == "countdown":
        return mix(partial(880, 0.16, 0.12, 0.9), partial(1760, 0.16, 0.06, 0.25))
    if cue == "matchFound":
        return mix(gain(thump(110, 0.3, -0.3), 0.7), bell(G5, 0.7, 0.5, 0.8), bell(C6, 0.7, 0.5, 0.6),
                   offsets=[0, 0.02, 0.12])
    raise SystemExit(f"no recipe for {cue}")


# ---------- output ----------

def finish(track):
    peak = max(1e-9, max(abs(v) for v in track))
    track = [v * PEAK / peak for v in track]
    fade = int(SR * 0.005)
    for i in range(min(fade, len(track))):
        track[i] *= i / fade
    # trim trailing near-silence (below -60 dBFS)
    end = len(track)
    while end > SR // 20 and abs(track[end - 1]) < 0.004:   # below -48 dBFS
        end -= 1
    return fade_out(track[:end], 0.01)


def write(path, track):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, v)) * 32767)) for v in track))


def list_files():
    total = 0
    for cue in CUES:
        path = os.path.join(OUT, f"sfx-{cue}.wav")
        with wave.open(path) as w:
            dur = w.getnframes() / w.getframerate()
        size = os.path.getsize(path)
        total += size
        print(f"{cue:12s} {dur * 1000:6.0f} ms {size / 1024:6.1f} KB")
    print(f"{'total':12s} {'':9s} {total / 1024:6.1f} KB (budget {BUDGET // 1024} KB)")
    return total


def main():
    if "--list" in sys.argv:
        sys.exit(0 if list_files() <= BUDGET else 1)
    os.makedirs(OUT, exist_ok=True)
    for idx, cue in enumerate(CUES):
        rng = random.Random(1000 + idx)
        write(os.path.join(OUT, f"sfx-{cue}.wav"), finish(recipe(cue, rng)))
    total = list_files()
    if total > BUDGET:
        raise SystemExit(f"sounds total {total} bytes > budget {BUDGET}")


if __name__ == "__main__":
    main()
