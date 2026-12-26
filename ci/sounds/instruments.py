"""Physically modelled instruments. Each one adds itself to a `Stereo` bus at a time in seconds."""
import math

from .dsp import (SR, TAU, Stereo, add_mode, add_tone, biquad, brown, mallet, pink, samples, sweep_bp,
                  velvet, wood_t60)

# ---------- weighted Staunton piece on a hollow walnut board ----------

# Boxwood piece + walnut top: (Hz, level). Inharmonic on purpose, no two in a simple ratio.
PIECE = ((497, 0.80), (763, 1.00), (1117, 1.05), (1493, 0.86), (2017, 0.64), (2671, 0.42),
         (3389, 0.26), (4327, 0.15), (5471, 0.07))

# The air and panels of the board box: (Hz, level, T60 s). Sits near D3 A3 D4 F#4, so wood and
# chimes share a key.
BOARD = ((147, 0.95, 0.150), (219, 1.00, 0.125), (296, 0.72, 0.100), (377, 0.50, 0.080))


def staunton(bus, at, rng, vel=1.0, size=1.0, contact=0.55, board=1.0, felt=1.0, q=27.0, pan=0.0,
             bounce=True):
    """One piece set down on the board.

    vel      strike strength: louder, and slightly harder contact
    size     1 = pawn or minor piece, above 1 = bigger and lower
    contact  contact pulse width in ms (small = bright and hard)
    board    how much of the hollow box answers
    felt     how much of the felt base is heard before the wood
    """
    width = contact / (vel ** 0.25)
    hit = mallet(width)
    spot = rng.uniform(0.32, 0.46)        # strike point: which modes the hit reaches

    # 1. Felt kiss: the base pad compresses about a millisecond before the wood speaks.
    if felt > 0:
        n = samples(0.009)
        pad = biquad(pink(n, rng), "bp", 850 / size, 0.7)
        pad = [v * math.sin(math.pi * i / n) ** 2 for i, v in enumerate(pad)]
        bus.add(pad, at, 0.30 * vel * felt, pan)
    knock = at + 0.0008

    # 2. The knock: piece and board-top modes, highs dying first.
    for k, (f, a) in enumerate(PIECE):
        f = f / size * (1 + rng.uniform(-0.012, 0.012))
        reach = 0.55 + 0.45 * abs(math.sin((k + 1) * math.pi * spot))
        add_mode(bus, knock, hit, f, wood_t60(f, q), a * reach * vel,
                 pan + (0.16 if k & 1 else -0.16) * min(1.0, 0.3 + k * 0.15))

    # 3. The box answers a couple of milliseconds later, driven through the soft, wide board.
    if board > 0:
        push = mallet(2.0)
        for k, (f, a, t60) in enumerate(BOARD):
            f = f / (size ** 0.35) * (1 + rng.uniform(-0.008, 0.008))
            add_mode(bus, knock + 0.0016, push, f, t60 * (size ** 0.5), a * board * vel * 0.40,
                     pan * 0.4 + (-0.12, 0.12, 0.2, -0.2)[k])

    # 4. Micro-settle: the base rocks once and sits. Felt as weight more than heard.
    if bounce:
        t = at + rng.uniform(0.021, 0.028) * (size ** 0.5)
        staunton(bus, t, rng, vel * 0.17, size * 0.96, contact * 1.5, board * 0.55, 0.0, q * 0.8,
                 pan + 0.08, bounce=False)


def wood_tile(bus, at, rng, vel=1.0, size=1.0, pan=0.0, contact=0.5):
    """A small hardwood tile landing on others: a few quick modes and no box."""
    hit = mallet(contact / (vel ** 0.3))
    for k, (f, a) in enumerate(((905, 0.75), (1420, 1.0), (2190, 0.55), (3130, 0.26), (4480, 0.10))):
        f = f / size * (1 + rng.uniform(-0.02, 0.02))
        add_mode(bus, at, hit, f, wood_t60(f, 23.0, 20.0), a * vel, pan + rng.uniform(-0.1, 0.1))
    add_mode(bus, at + 0.001, mallet(1.8), 372 / (size ** 0.4), 0.055, 0.5 * vel, pan * 0.5)


def muffled_thump(bus, at, vel=1.0, tune=1.0, pan=0.0):
    """A felt-wrapped knuckle on a thick board. The 330-520 Hz modes keep it audible on a phone."""
    soft = mallet(1.5)
    for f, a, t60 in ((168, 0.34, 0.120), (251, 0.42, 0.100), (338, 0.70, 0.085), (521, 1.00, 0.065),
                      (742, 0.85, 0.042)):
        add_mode(bus, at, soft, f * tune, t60, a * vel, pan)


# ---------- solid hardwood ----------
#
# Modelled on what works in `muffled_thump`: a soft contact, many close modes that all die within a few
# tens of milliseconds, and weight that starts with the knock. There is no box: a late or long low
# resonance is what the ear calls hollow.

# A dense piece on a thick board: (Hz, level). Close together, so no single mode reads as a note.
SOLID = ((428, 0.98), (507, 1.06), (604, 1.10), (731, 1.12), (872, 1.10), (1043, 0.98), (1262, 0.78),
         (1537, 0.54), (1884, 0.32), (2330, 0.16))
TABLE = ((134, 0.75, 0.066), (183, 0.85, 0.058), (252, 0.80, 0.050))      # (Hz, level, T60 s)
CLACK = ((663, 0.60), (804, 0.90), (967, 1.00), (1171, 0.90), (1432, 0.66), (1748, 0.40), (2160, 0.20))


def _solid_modes(bus, at, rng, modes, hit, vel, size, q, pan):
    # Neighbouring modes push in opposite directions, as on a real board. All in phase they would cancel
    # after a few milliseconds and leave a dry tick.
    for k, (f, a) in enumerate(modes):
        f = f / size * (1 + rng.uniform(-0.015, 0.015))
        a *= (1.0, 1.0, -1.0, -1.0)[k % 4]
        add_mode(bus, at, hit, f, wood_t60(f, q, 5.0), a * vel * rng.uniform(0.9, 1.05),
                 pan + (0.08 if k & 1 else -0.08))


def _thud(bus, at, rng, seconds, cutoff, vel, pan):
    """The dull grain of felt and wood pressing together: a few milliseconds of low-passed noise."""
    n = samples(seconds)
    env = swell(n, 0.3, 1.5)
    x = biquad(pink(n, rng), "lp", cutoff, 0.6)
    bus.add([v * e for v, e in zip(x, env)], at, vel, pan)


def solid_piece(bus, at, rng, vel=1.0, size=1.0, contact=1.3, weight=1.0, q=11.0, thud=0.5, pan=0.0,
                settle=0.06):
    """A weighted, felted piece placed on a thick solid board.

    contact  pulse width in ms; 1.1 and up is a calm placement, never a slap
    weight   level of the table under the knock
    settle   level of the soft second touch as the base comes to rest
    """
    hit = mallet(contact)
    _solid_modes(bus, at, rng, SOLID, hit, vel, size, q, pan)
    for f, a, t60 in TABLE:
        add_mode(bus, at, hit, f / size ** 0.5, t60 * size ** 0.3, a * weight * vel, pan * 0.5)
    _thud(bus, at, rng, 0.0055, 1100 / size, thud * vel, pan)
    if settle:
        _solid_modes(bus, at + 0.026 * size ** 0.5, rng, SOLID[:6], mallet(contact * 1.7), vel * settle,
                     size, q * 0.8, pan + 0.05)


def wood_clack(bus, at, rng, vel=1.0, contact=0.75, q=11.0, pan=0.0):
    """Two dense pieces touching: the contact, then a lighter graze as they part."""
    _solid_modes(bus, at, rng, CLACK, mallet(contact), vel, 1.03, q, pan - 0.06)
    _solid_modes(bus, at + 0.0052, rng, CLACK, mallet(contact), vel * 0.55, 0.97, q, pan + 0.06)
    _thud(bus, at, rng, 0.007, 1500, 0.35 * vel, pan)


def wood_touch(bus, at, rng, vel=1.0, contact=0.85, q=9.5, pan=0.0):
    """A fingertip closing on a weighted piece: one small, dry, solid touch."""
    _solid_modes(bus, at, rng, SOLID[1:9], mallet(contact), vel, 0.80, q, pan)
    _thud(bus, at, rng, 0.004, 1600, 0.35 * vel, pan)


# ---------- tuned percussion ----------

def marimba(bus, at, f, rng, vel=1.0, decay=0.75, pan=0.0, mellow=1.0):
    """Rosewood bar (1 : 3.98 : 9.2) under a soft felt mallet, over a tuned tube."""
    t60 = decay * (440.0 / f) ** 0.5
    pan += rng.uniform(-0.04, 0.04)
    add_tone(bus, at, f, t60, 0.80 * vel, pan, 0.0022 * mellow)
    add_tone(bus, at, f * 3.98, t60 * 0.26, 0.13 * vel / mellow, pan + 0.1, 0.0012)
    add_tone(bus, at, f * 9.2, t60 * 0.08, 0.030 * vel / mellow, pan - 0.1, 0.0006)
    # The tube fills a little after the bar and outlasts it; the slight detune makes it breathe.
    add_tone(bus, at + 0.003, f + 0.45, t60 * 1.35, 0.30 * vel, -pan, 0.020)
    mallet_body(bus, at, vel * 0.32, pan)


def kalimba(bus, at, f, rng, vel=1.0, decay=0.65, pan=0.0):
    """Thumb piano: a round tine, a touch of its high overtone, and the wooden box."""
    t60 = decay * (520.0 / f) ** 0.45
    pan += rng.uniform(-0.05, 0.05)
    add_tone(bus, at, f - 0.3, t60, 0.52 * vel, pan - 0.12, 0.0016)
    add_tone(bus, at, f + 0.3, t60 * 0.94, 0.42 * vel, pan + 0.12, 0.0016)
    add_tone(bus, at, f * 2.0, t60 * 0.40, 0.07 * vel, pan, 0.0014)
    add_tone(bus, at, f * 5.42, t60 * 0.10, 0.045 * vel, pan, 0.0006)
    mallet_body(bus, at, vel * 0.42, pan)


def mallet_body(bus, at, vel, pan=0.0):
    """The soft knock under a tuned note, so it sounds struck and not synthesised."""
    p = mallet(1.3)
    for f, a, t60 in ((311, 0.55, 0.060), (618, 0.60, 0.032), (1043, 0.42, 0.018)):
        add_mode(bus, at, p, f, t60, a * vel, pan)


def felt_piano(bus, at, f, rng, vel=1.0, decay=1.6, pan=0.0, bright=1.0):
    """Piano with the practice felt down: slow soft hammer, stiff strings, two strings a note."""
    t60 = decay * (330.0 / f) ** 0.40
    beat = 0.25 + f * 0.0005
    n = 1
    while n <= 7 and n * f < 4200:
        fn = n * f * math.sqrt((1 + 0.00035 * n * n) / 1.00035)
        a = vel * 0.62 / n ** 1.75 * math.exp(-(n - 1) * f / (1500.0 * bright))
        tn = t60 / (1 + 0.42 * (n - 1))
        atk = 0.0075 / (1 + 0.25 * (n - 1))
        add_tone(bus, at, fn - beat * 0.5, tn, a * 0.55, pan - 0.22, atk)
        add_tone(bus, at, fn + beat * 0.5, tn * 0.86, a * 0.45, pan + 0.22, atk)
        n += 1
    # Hammer felt and key bed.
    p = mallet(3.2)
    for fb, a, tb in ((122, 0.30, 0.090), (207, 0.24, 0.070), (405, 0.16, 0.040)):
        add_mode(bus, at, p, fb, tb, a * vel, pan)


def celesta(bus, at, f, rng, vel=1.0, decay=0.95, pan=0.0):
    """Steel plate over a wooden box, felt hammer: nearly a pure tone with a small halo."""
    t60 = decay * (880.0 / f) ** 0.45
    pan += rng.uniform(-0.05, 0.05)
    add_tone(bus, at, f - 0.6, t60, 0.44 * vel, pan - 0.25, 0.0030)
    add_tone(bus, at, f + 0.6, t60 * 0.92, 0.40 * vel, pan + 0.25, 0.0030)
    add_tone(bus, at, f * 2.003, t60 * 0.42, 0.080 * vel, pan, 0.0022)
    add_tone(bus, at, f * 4.02, t60 * 0.16, 0.030 * vel, pan, 0.0012)
    mallet_body(bus, at, vel * 0.13, pan)


def singing_bowl(bus, at, f, rng, vel=1.0, decay=1.8, pan=0.0, attack=0.014, edge=1.0):
    """Warm bronze bowl under a padded mallet.

    Every mode of a real bowl is a near-degenerate pair, which gives the slow shimmer. Upper modes
    stay low and short, so it glows and does not ring.
    """
    for ratio, a, tr, beat, atk in ((1.0, 0.86, 1.0, 1.2, 1.0), (2.71, 0.130 * edge, 0.42, 1.7, 0.6),
                                    (5.08, 0.026 * edge, 0.17, 2.3, 0.35)):
        fr = f * ratio
        t60 = decay * tr * (440.0 / f) ** 0.35
        add_tone(bus, at, fr - beat * 0.5, t60, a * 0.54 * vel, pan - 0.30, attack * atk)
        add_tone(bus, at, fr + beat * 0.5, t60 * 0.93, a * 0.46 * vel, pan + 0.30, attack * atk)
    # Padded mallet on the rim: the consonant, so the note has a clear start.
    p = mallet(1.2)
    for fb, a, tb in ((263, 0.34, 0.070), (447, 0.52, 0.050), (811, 0.50, 0.030), (1290, 0.30, 0.016)):
        add_mode(bus, at, p, fb, tb, a * vel * edge, pan)


# ---------- matte UI ----------

def matte_pip(bus, at, f0, f1, t60, vel=1.0, pan=0.0, bend=0.004, attack=0.0005):
    """A damped cosine that settles from f0 to f1: a fingertip on matte glass."""
    n = samples(t60 * 1.35)
    k_amp = -6.908 / (t60 * SR)
    k_bend = -1.0 / (bend * SR)
    n_att = max(1, samples(attack))
    ph = 0.0
    out = []
    push = out.append
    for i in range(n):
        ph += TAU * (f1 + (f0 - f1) * math.exp(k_bend * i)) / SR
        v = math.exp(k_amp * i) * math.sin(ph)
        if i < n_att:
            v *= 0.5 - 0.5 * math.cos(math.pi * i / n_att)
        push(v)
    bus.add(out, at, vel, pan)


def matte_click(bus, at, rng, vel=1.0, tone=1.0, pan=0.0, body=1.0):
    """The body of a UI tick: three heavily damped modes, over in a few milliseconds."""
    p = mallet(0.32)
    for f, a, t60 in ((430, 0.55 * body, 0.020), (1290, 0.85, 0.011), (2380, 0.42, 0.0065)):
        add_mode(bus, at, p, f * tone, t60, a * vel, pan)


# ---------- air, linen, felt ----------

def swell(n, rise, curve=2.0):
    """0 -> 1 -> 0 envelope peaking at `rise` (0...1), smooth at both ends."""
    out = []
    for i in range(n):
        x = i / n
        x = x / rise * 0.5 if x < rise else 0.5 + (x - rise) / (1 - rise) * 0.5
        out.append(math.sin(math.pi * x) ** curve)
    return out


def air(bus, at, rng, seconds, f_from, f_peak, f_to, vel=1.0, rise=0.42, q=0.9, pan_from=0.0,
        pan_to=0.0, texture=0.35, warmth=0.5):
    """Cloth or a page moving through air.

    Pink noise through two moving formants (never bare white noise), brown noise for the push of air
    underneath, and sparse velvet clicks for fibre. Left and right share most of their noise, so it
    has width and still folds to mono.
    """
    n = samples(seconds)
    env = swell(n, rise, 1.7)

    def centre(x):
        if x < rise:
            u = 0.5 - 0.5 * math.cos(math.pi * x / rise)
            return f_from * (f_peak / f_from) ** u
        u = 0.5 - 0.5 * math.cos(math.pi * (x - rise) / (1 - rise))
        return f_peak * (f_to / f_peak) ** u

    shared = pink(n, rng)
    low = biquad(brown(n, rng), "bp", 330.0, 0.6)
    fibre = biquad(velvet(n, rng, 2600.0), "bp", 2300.0, 0.8)
    # Cloth never moves evenly: a slow random flutter on the envelope.
    p1, p2 = rng.random() * TAU, rng.random() * TAU
    flutter = [1 + 0.13 * math.sin(TAU * 11.3 * i / SR + p1) + 0.09 * math.sin(TAU * 19.7 * i / SR + p2)
               for i in range(n)]
    out = Stereo()
    for side in (0, 1):
        own = pink(n, rng)
        x = [0.80 * a + 0.45 * b for a, b in zip(shared, own)]
        lo = sweep_bp(x, centre, q)
        hi = sweep_bp(x, lambda u: centre(u) * 2.35, q * 1.3)
        sign = 1.0 if side else -1.0
        chan = []
        for i in range(n):
            pan = pan_from + (pan_to - pan_from) * i / n
            chan.append((lo[i] + 0.30 * hi[i] + warmth * low[i] + texture * fibre[i])
                        * env[i] * flutter[i] * (1 + sign * pan))
        if side:
            out.r = chan
        else:
            out.l = chan
    start = samples(at)
    bus.ensure(start + n)
    for dst, src in ((bus.l, out.l), (bus.r, out.r)):
        for i, v in enumerate(src, start):
            dst[i] += v * vel


def felt_slide(bus, at, rng, seconds, vel=1.0, pan_from=0.0, pan_to=0.0):
    """A felt base sliding on lacquered wood: soft friction, almost no treble."""
    n = samples(seconds)
    env = swell(n, 0.55, 1.6)
    grain = biquad(velvet(n, rng, 3400.0), "bp", 980.0, 0.7)
    rub = biquad(pink(n, rng), "bp", 620.0, 0.8)
    x = [(0.7 * a + 0.8 * b) * e for a, b, e in zip(grain, rub, env)]
    start = samples(at)
    bus.ensure(start + n)
    for i, v in enumerate(x):
        pan = pan_from + (pan_to - pan_from) * i / n
        bus.l[start + i] += v * vel * (1 - pan)
        bus.r[start + i] += v * vel * (1 + pan)


def tile_tumble(bus, at, rng, hits=9, seconds=0.40, vel=1.0):
    """A handful of wooden tiles tipped out: a quick rush, then slower and softer, then a last settle."""
    for i in range(hits):
        x = i / (hits - 1)
        t = at + seconds * (0.62 * x + 0.38 * x * x) + (rng.uniform(-0.009, 0.009) if 0 < i < hits - 1 else 0)
        v = vel * (0.52 + 0.48 * math.sin(math.pi * min(1.0, 0.25 + x * 0.9))) * rng.uniform(0.72, 1.0)
        wood_tile(bus, t, rng, v, rng.uniform(0.88, 1.26), -0.42 + 0.84 * x + rng.uniform(-0.12, 0.12),
                  contact=rng.uniform(0.45, 0.70))
    wood_tile(bus, at + seconds + 0.062, rng, vel * 0.82, 1.55, 0.05, contact=0.9)
