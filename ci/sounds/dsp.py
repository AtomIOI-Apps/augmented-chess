"""Stereo DSP primitives, Python standard library only.

Signals are plain lists of floats at SR. `Stereo` is a growable pair of them. Everything random takes
an explicit `random.Random`, so a cue is a pure function of its seed.
"""
import math

SR = 44100
TAU = 2.0 * math.pi


def db(x):
    """Decibels to linear gain."""
    return 10.0 ** (x / 20.0)


def samples(seconds):
    return int(round(seconds * SR))


class Stereo:
    """A stereo bus that grows as things are added to it."""
    __slots__ = ("l", "r")

    def __init__(self, seconds=0.0):
        n = samples(seconds)
        self.l = [0.0] * n
        self.r = [0.0] * n

    def __len__(self):
        return len(self.l)

    def ensure(self, n):
        short = n - len(self.l)
        if short > 0:
            self.l.extend([0.0] * short)
            self.r.extend([0.0] * short)

    def add(self, x, at=0.0, gain=1.0, pan=0.0):
        """Mix the mono list `x` in at `at` seconds."""
        i = samples(at)
        self.ensure(i + len(x))
        gl, gr = pan_gains(pan)
        gl *= gain
        gr *= gain
        l, r = self.l, self.r
        for v in x:
            l[i] += v * gl
            r[i] += v * gr
            i += 1

    def add_bus(self, other, gain=1.0):
        self.ensure(len(other))
        for dst, src in ((self.l, other.l), (self.r, other.r)):
            for i, v in enumerate(src):
                dst[i] += v * gain

    def map(self, fn):
        """Apply a list -> list function to both channels."""
        self.l, self.r = fn(self.l), fn(self.r)
        return self


def pan_gains(pan):
    """Constant-power pan, -1...1, unity at centre."""
    a = (max(-1.0, min(1.0, pan)) + 1.0) * math.pi / 4.0
    return math.cos(a) * math.sqrt(2.0), math.sin(a) * math.sqrt(2.0)


# ---------- excitation ----------

def mallet(width_ms):
    """Raised-cosine contact pulse with unit area.

    The width is the hardness: 0.25 ms is hard boxwood (flat to ~4 kHz), 4 ms is soft felt (~250 Hz).
    """
    n = max(2, int(round(width_ms * 0.001 * SR)))
    p = [0.5 - 0.5 * math.cos(TAU * (i + 0.5) / n) for i in range(n)]
    s = sum(p)
    return [v / s for v in p]


IMPULSE = [1.0]


def add_mode(bus, at, exc, freq, t60, amp, pan=0.0):
    """One damped mode: a recursive two-pole resonator struck by `exc`, mixed straight into `bus`.

    `amp` is the peak amplitude the mode would have for a unit impulse. A wide `exc` naturally
    excites high modes less, as a soft hammer does.
    """
    if freq >= SR * 0.45 or amp == 0.0:
        return
    w = TAU * freq / SR
    rad = 10.0 ** (-3.0 / (t60 * SR))
    a1 = 2.0 * rad * math.cos(w)
    a2 = rad * rad
    gl, gr = pan_gains(pan)
    g = amp * math.sin(w)
    gl *= g
    gr *= g
    n_free = int(t60 * SR * 1.4)          # to -84 dB
    i = samples(at)
    bus.ensure(i + len(exc) + n_free)
    l, r = bus.l, bus.r
    y1 = y2 = 0.0
    for x in exc:
        y = a1 * y1 - a2 * y2 + x
        l[i] += y * gl
        r[i] += y * gr
        y2 = y1
        y1 = y
        i += 1
    for i in range(i, i + n_free):
        y = a1 * y1 - a2 * y2
        l[i] += y * gl
        r[i] += y * gr
        y2 = y1
        y1 = y


def add_tone(bus, at, freq, t60, amp, pan=0.0, attack=0.002):
    """A mode with a rounded onset: amp * (exp(-t/slow) - exp(-t/fast)) * sin(wt).

    Built from two resonators at one frequency, so it starts at exactly zero and cannot click.
    `attack` is roughly the time to reach full level.
    """
    fast_t60 = min(attack * 2.2, t60 * 0.5)
    add_mode(bus, at, IMPULSE, freq, t60, amp, pan)
    add_mode(bus, at, IMPULSE, freq, fast_t60, -amp, pan)


def wood_t60(freq, q=24.0, s0=14.0):
    """Hardwood damping. Loss per cycle is about constant (Q), so highs die much faster than lows."""
    return 6.908 / (s0 + math.pi * freq / q)


# ---------- noise ----------

def white(n, rng):
    u = rng.random
    return [2.0 * u() - 1.0 for _ in range(n)]


def pink(n, rng, rows=12):
    """Voss-McCartney pink noise: row k is redrawn every 2^k samples."""
    u = rng.random
    vals = [u() - 0.5 for _ in range(rows)]
    total = sum(vals)
    scale = 2.0 / math.sqrt(rows)
    out = []
    push = out.append
    for i in range(1, n + 1):
        k = (i & -i).bit_length() - 1
        if k < rows:
            v = u() - 0.5
            total += v - vals[k]
            vals[k] = v
        push((total + u() - 0.5) * scale)
    return out


def brown(n, rng):
    """Leaky integrated white noise."""
    u = rng.random
    y = 0.0
    out = []
    push = out.append
    for _ in range(n):
        y = 0.985 * y + 0.12 * (2.0 * u() - 1.0)
        push(y)
    return out


def velvet(n, rng, density=1800.0):
    """Sparse random +-1 impulses (`density` a second): dry fibre and felt friction, not hiss."""
    out = [0.0] * n
    grid = SR / density
    pos = 0.0
    while pos < n:
        i = int(pos + rng.random() * grid)
        if i < n:
            out[i] = 1.0 if rng.random() < 0.5 else -1.0
        pos += grid
    return out


# ---------- filters ----------

def _rbj(kind, f, q, gain_db=0.0):
    w = TAU * min(f, SR * 0.49) / SR
    c, s = math.cos(w), math.sin(w)
    al = s / (2.0 * q)
    if kind == "lp":
        b0, b1, b2 = (1 - c) / 2, 1 - c, (1 - c) / 2
        a0, a1, a2 = 1 + al, -2 * c, 1 - al
    elif kind == "hp":
        b0, b1, b2 = (1 + c) / 2, -(1 + c), (1 + c) / 2
        a0, a1, a2 = 1 + al, -2 * c, 1 - al
    elif kind == "bp":
        b0, b1, b2 = al, 0.0, -al
        a0, a1, a2 = 1 + al, -2 * c, 1 - al
    elif kind == "peak":
        a = 10 ** (gain_db / 40)
        b0, b1, b2 = 1 + al * a, -2 * c, 1 - al * a
        a0, a1, a2 = 1 + al / a, -2 * c, 1 - al / a
    elif kind == "hshelf":
        a = 10 ** (gain_db / 40)
        k = 2 * math.sqrt(a) * al
        b0 = a * ((a + 1) + (a - 1) * c + k)
        b1 = -2 * a * ((a - 1) + (a + 1) * c)
        b2 = a * ((a + 1) + (a - 1) * c - k)
        a0 = (a + 1) - (a - 1) * c + k
        a1 = 2 * ((a - 1) - (a + 1) * c)
        a2 = (a + 1) - (a - 1) * c - k
    else:
        raise ValueError(kind)
    return b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0


def biquad(x, kind, f, q=0.7071, gain_db=0.0):
    b0, b1, b2, a1, a2 = _rbj(kind, f, q, gain_db)
    z1 = z2 = 0.0
    out = []
    push = out.append
    for v in x:
        y = b0 * v + z1
        z1 = b1 * v - a1 * y + z2
        z2 = b2 * v - a2 * y
        push(y)
    return out


def sweep_bp(x, freq_at, q, block=16):
    """Band-pass (state-variable, stable while moving) whose centre is freq_at(0...1)."""
    n = len(x)
    s1 = s2 = 0.0
    k = 1.0 / q
    out = []
    push = out.append
    for start in range(0, n, block):
        g = math.tan(math.pi * min(freq_at(start / n), SR * 0.45) / SR)
        a1 = 1.0 / (1.0 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
        for v0 in x[start:start + block]:
            v3 = v0 - s2
            v1 = a1 * s1 + a2 * v3
            v2 = s2 + a2 * s1 + a3 * v3
            s1 = 2.0 * v1 - s1
            s2 = 2.0 * v2 - s2
            push(k * v1)
    return out


# ---------- space ----------

# (delay ms, left gain, right gain): first bounces in a small wooden room, deliberately lopsided.
ROOM_TAPS = ((4.3, 0.62, 0.30), (6.9, 0.26, 0.55), (9.7, 0.44, 0.24), (13.1, 0.20, 0.40),
             (16.9, 0.28, 0.17), (21.4, 0.13, 0.24), (27.6, 0.15, 0.10))


def early(bus, cutoff=3200.0):
    """Early reflections of `bus`, wet only. Walls soak up treble, so the send is low-passed."""
    send = biquad([(a + b) * 0.5 for a, b in zip(bus.l, bus.r)], "lp", cutoff, 0.6)
    n = len(send)
    out = Stereo()
    out.ensure(n + samples(0.030))
    l, r = out.l, out.r
    for ms, gl, gr in ROOM_TAPS:
        i = samples(ms * 0.001)
        for v in send:
            l[i] += v * gl
            r[i] += v * gr
            i += 1
    return out


def _allpass(x, d, g=0.6):
    buf = [0.0] * d
    out = []
    push = out.append
    i = 0
    for v in x:
        z = buf[i]
        w = v + g * z
        push(z - g * w)
        buf[i] = w
        i += 1
        if i == d:
            i = 0
    return out


FDN_SMALL = (601, 773, 919, 1129)         # 14-26 ms
FDN_LARGE = (1327, 1613, 1973, 2311)      # 30-52 ms


def fdn(bus, t60, damp_hz=3000.0, lines=FDN_LARGE, tail=None):
    """Four-line Hadamard feedback delay network, wet only.

    Two all-pass diffusers smear the send first, so knocks turn into a soft wash and not a flutter.
    """
    send = [(a + b) * 0.5 for a, b in zip(bus.l, bus.r)]
    send.extend([0.0] * samples(t60 if tail is None else tail))
    send = _allpass(_allpass(_allpass(send, 113), 271), 419)
    g0, g1, g2, g3 = (0.5 * 10 ** (-3.0 * d / (t60 * SR)) for d in lines)
    p = math.exp(-TAU * damp_hz / SR)     # one-pole absorption inside the loop
    q = 1.0 - p
    n0, n1, n2, n3 = lines
    b0, b1, b2, b3 = ([0.0] * n for n in lines)
    i0 = i1 = i2 = i3 = 0
    s0 = s1 = s2 = s3 = 0.0
    out = Stereo()
    pl, pr = out.l.append, out.r.append
    for x in send:
        s0 = q * b0[i0] + p * s0
        s1 = q * b1[i1] + p * s1
        s2 = q * b2[i2] + p * s2
        s3 = q * b3[i3] + p * s3
        pl(s0 + 0.6 * s2 - 0.25 * s3)
        pr(s1 + 0.6 * s3 - 0.25 * s2)
        a, b, c, d = s0 + s1, s0 - s1, s2 + s3, s2 - s3
        b0[i0] = x + g0 * (a + c)
        b1[i1] = x + g1 * (b + d)
        b2[i2] = x + g2 * (a - c)
        b3[i3] = x + g3 * (b - d)
        i0 = i0 + 1 if i0 + 1 < n0 else 0
        i1 = i1 + 1 if i1 + 1 < n1 else 0
        i2 = i2 + 1 if i2 + 1 < n2 else 0
        i3 = i3 + 1 if i3 + 1 < n3 else 0
    return out


# ---------- finishing ----------

def peak(bus):
    return max(max(map(abs, bus.l), default=0.0), max(map(abs, bus.r), default=0.0))


def scale(bus, g):
    bus.l = [v * g for v in bus.l]
    bus.r = [v * g for v in bus.r]


def master(bus, peak_db, drive=0.5, attack_ms=0.2, floor_db=-68.0, fade=0.25, lowpass=None, max_len=None):
    """Clean, warm, level, trim. Returns a finished bus whose peak is exactly `peak_db`.

    - a 32 Hz high-pass removes DC and inaudible rumble that would only eat headroom
    - `drive` is symmetric tanh saturation: it rounds the tallest peaks and adds no DC
    - `attack_ms` is an anti-click ramp only, far shorter than any contact pulse
    - `floor_db` is where the tail is cut (relative to full scale); the last `fade` of the sound then
      eases to digital silence on a raised cosine
    """
    bus.map(lambda x: biquad(x, "hp", 32.0))
    if lowpass:
        bus.map(lambda x: biquad(x, "lp", lowpass, 0.6))
    scale(bus, 1.0 / max(peak(bus), 1e-12))
    if drive > 0:
        th = math.tanh
        bus.map(lambda x: [th(v * drive) for v in x])
        bus.map(lambda x: biquad(x, "hp", 32.0))       # lopsided peaks leave a little DC behind
    scale(bus, db(peak_db) / max(peak(bus), 1e-12))

    floor = db(floor_db)
    end = len(bus)
    l, r = bus.l, bus.r
    while end > 1 and abs(l[end - 1]) < floor and abs(r[end - 1]) < floor:
        end -= 1
    if max_len:
        end = min(end, samples(max_len))
    del l[end:], r[end:]

    k = max(2, samples(attack_ms * 0.001))
    for i in range(min(k, end)):
        g = 0.5 - 0.5 * math.cos(math.pi * i / k)
        l[i] *= g
        r[i] *= g
    k = max(samples(0.004), int(end * fade))
    for i in range(k):
        g = 0.5 - 0.5 * math.cos(math.pi * i / k)
        l[end - 1 - i] *= g
        r[end - 1 - i] *= g
    scale(bus, db(peak_db) / max(peak(bus), 1e-12))
    return bus
