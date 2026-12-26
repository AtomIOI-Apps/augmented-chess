"""The 24 Augmented Chess cues.

One harmonic world: D major with its add9 / maj7 colours (D E F# A B C#), G lydian for lift, B minor
add9 for loss. The board itself resonates near D and A, so a knock followed by a chime sounds like
one object.
"""
import random

from . import instruments as ins
from .dsp import FDN_LARGE, FDN_SMALL, Stereo, add_mode, early, fdn, mallet, master

NOTE = {}
for _oct in range(2, 8):
    for _i, _n in enumerate(("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")):
        NOTE[f"{_n}{_oct}"] = 440.0 * 2 ** ((_i - 9) / 12 + _oct - 4)

# Same order as SoundCue.allCases.
CUES = ("select", "move", "moveHeavy", "capture", "shieldBlock", "castle", "promote", "check",
        "checkmate", "illegal", "draftReveal", "draftPick", "reroll", "slotFill", "win", "loss", "draw",
        "clockTick", "tap", "tabSwitch", "toast", "whoosh", "countdown", "matchFound")

# Peak level of each file in dBFS. This is the mix: quiet things are quiet in the file, so the app plays
# most cues at full gain.
PEAK_DB = {
    "tap": -10.5, "tabSwitch": -11.0, "clockTick": -9.5, "select": -9.0,
    "whoosh": -8.0, "illegal": -5.5, "toast": -8.0, "countdown": -7.0, "draftReveal": -7.5,
    "reroll": -6.0, "slotFill": -5.5,
    "move": -5.6, "castle": -4.2, "moveHeavy": -4.6, "draftPick": -5.5,
    "draw": -3.5, "loss": -3.4, "matchFound": -3.4, "check": -3.5, "promote": -3.0,
    "shieldBlock": -2.6, "capture": -2.6,
    "checkmate": -1.5, "win": -1.5,
}


def _room(bus, amount=0.16, tail=0.05, t60=0.25):
    """The small wooden room every board sound lives in."""
    er = early(bus)
    wash = fdn(bus, t60, 2400.0, FDN_SMALL) if tail else None
    bus.add_bus(er, amount)
    if wash:
        bus.add_bus(wash, tail)


def _hall(bus, amount=0.16, t60=0.95, damp=2600.0):
    """The warm, dark space behind chimes."""
    er = early(bus)
    wash = fdn(bus, t60, damp, FDN_LARGE)
    bus.add_bus(er, 0.10)
    bus.add_bus(wash, amount)


def _roll(voice, bus, at, notes, rng, step, vel=1.0, spread=0.35, human=0.004, curve=0.0, **kw):
    """Play `notes` one after another, panned low-left to high-right, with small human timing."""
    n = len(notes)
    for i, name in enumerate(notes):
        x = i / (n - 1) if n > 1 else 0.5
        t = at + i * step + (rng.uniform(-human, human) if i else 0.0)
        voice(bus, t, NOTE[name], rng, vel=vel * (1 + curve * x) * rng.uniform(0.94, 1.0),
              pan=(x - 0.5) * spread, **kw)


# ---------- interface ----------

def tap(b, rng):
    ins.matte_click(b, 0, rng, 0.75, 1.0)
    ins.matte_pip(b, 0, 1750, NOTE["D6"], 0.016, 0.55, bend=0.0025)
    return dict(lowpass=6000, drive=0.8)


def tab_switch(b, rng):
    ins.matte_click(b, 0, rng, 0.42, 0.86, pan=-0.15)
    ins.matte_pip(b, 0, 1150, NOTE["A5"], 0.022, 0.50, pan=-0.15, bend=0.003)
    ins.matte_click(b, 0.034, rng, 0.52, 1.06, pan=0.15)
    ins.matte_pip(b, 0.034, 1500, NOTE["D6"], 0.030, 0.62, pan=0.15, bend=0.003)
    return dict(lowpass=5800, drive=0.6)


def clock_tick(b, rng):
    # A small wooden escapement, not a digital blip.
    p = mallet(0.30)
    for f, a, t60 in ((880, 0.60, 0.030), (1660, 1.0, 0.020), (2590, 0.52, 0.013), (3870, 0.18, 0.008)):
        add_mode(b, 0, p, f, t60, a, 0.05)
    add_mode(b, 0.0085, mallet(0.6), 1240, 0.016, 0.22, -0.1)     # the pallet falling back
    return dict(lowpass=6500, drive=0.8)


def toast(b, rng):
    ins.celesta(b, 0, NOTE["A5"], rng, 0.80, 0.42, -0.14)
    ins.celesta(b, 0.092, NOTE["D6"], rng, 0.92, 0.55, 0.14)
    ins.marimba(b, 0.092, NOTE["D5"], rng, 0.22, 0.40)
    _hall(b, 0.07, 0.5)
    return dict(lowpass=7000, drive=0.0)


def whoosh(b, rng):
    ins.air(b, 0, rng, 0.40, 420, 1250, 560, rise=0.40, q=0.85, pan_from=-0.32, pan_to=0.32,
            texture=0.10, warmth=0.55)
    return dict(lowpass=5200, drive=0.4, fade=0.3)


def countdown(b, rng):
    ins.marimba(b, 0, NOTE["A5"], rng, 0.95, 0.34)
    ins.wood_tile(b, 0, rng, 0.16, 1.1)
    _room(b, 0.12, 0.04)
    return dict(lowpass=6500, drive=0.3)


# ---------- board ----------

def select(b, rng):
    # A fingertip closes on a weighted piece and the felt leaves the board.
    ins.wood_touch(b, 0, rng, 1.0, contact=0.80, q=9.5, pan=-0.03)
    ins.felt_slide(b, 0.010, rng, 0.022, 0.16, -0.03, 0.05)
    b.add_bus(early(b, 2400.0), 0.06)
    return dict(lowpass=3000, drive=0.8, floor_db=-60, fade=0.35, max_len=0.045)


def move(b, rng):
    # A weighted piece placed calmly on a thick board.
    ins.solid_piece(b, 0, rng, 1.0, 1.0, contact=1.15, weight=0.44, q=13, pan=0.03)
    ins.solid_piece(b, 0.008, rng, 0.42, 1.08, contact=1.60, weight=0.60, q=13, thud=0.2, settle=0.0)  # base flat
    b.add_bus(early(b, 2200.0), 0.12)
    return dict(lowpass=2400, drive=1.1)


def move_heavy(b, rng):
    # The same gesture with a queen or rook: deeper and fuller, no harder.
    ins.solid_piece(b, 0, rng, 1.0, 1.20, contact=1.25, weight=0.62, q=14, thud=0.5, pan=-0.03)
    ins.solid_piece(b, 0.0095, rng, 0.46, 1.30, contact=1.80, weight=0.80, q=14, thud=0.2, settle=0.0)  # base flat
    b.add_bus(early(b, 2000.0), 0.12)
    return dict(lowpass=2100, drive=1.15)


def capture(b, rng):
    # Two solid pieces touch, the taker is set down firmly, the taken one brushes away on its felt.
    ins.wood_clack(b, 0, rng, 0.82, contact=0.70, q=11, pan=-0.10)
    ins.solid_piece(b, 0.046, rng, 1.0, 1.16, contact=1.10, weight=0.62, q=14, thud=0.6, pan=0.03,
                    settle=0.0)
    # The base comes flat a moment after its edge, which makes the landing broad and not sharp.
    ins.solid_piece(b, 0.0555, rng, 0.85, 1.26, contact=1.40, weight=0.80, q=14, thud=0.4, pan=-0.02,
                    settle=0.06)
    ins.felt_slide(b, 0.085, rng, 0.120, 0.13, 0.10, 0.40)
    b.add_bus(early(b, 2400.0), 0.12)
    return dict(lowpass=2800, drive=1.3)


def castle(b, rng):
    # King down, rook sliding past, rook down.
    ins.staunton(b, 0, rng, 0.86, 1.10, contact=0.55, board=0.80, pan=-0.16)
    ins.felt_slide(b, 0.040, rng, 0.095, 0.26, -0.15, 0.20)
    ins.staunton(b, 0.132, rng, 1.05, 1.26, contact=0.60, board=1.05, q=29, pan=0.16)
    _room(b, 0.17, 0.055, 0.28)
    return dict(drive=1.8)


def shield_block(b, rng):
    # The blow lands on something solid, which then glows.
    ins.staunton(b, 0, rng, 0.95, 1.34, contact=0.75, board=1.0, q=25, bounce=False)
    ins.singing_bowl(b, 0.006, NOTE["D4"], rng, 0.55, 0.85, attack=0.020)
    ins.singing_bowl(b, 0.010, NOTE["A4"], rng, 0.50, 0.75, attack=0.024)
    ins.celesta(b, 0.022, NOTE["E5"], rng, 0.26, 0.60)
    _hall(b, 0.11, 0.7, 2200)
    return dict(drive=1.0, floor_db=-62)


def promote(b, rng):
    ins.staunton(b, 0, rng, 0.62, 1.0, contact=0.55, board=0.8)
    _roll(ins.marimba, b, 0.070, ("D5", "F#5", "A5", "C#6"), rng, 0.078, 0.62, 0.5, curve=0.15, decay=0.75)
    ins.celesta(b, 0.384, NOTE["E6"], rng, 0.62, 1.0, 0.10)
    ins.singing_bowl(b, 0.384, NOTE["D5"], rng, 0.45, 1.0, attack=0.03, edge=0.4)
    ins.felt_piano(b, 0.070, NOTE["D4"], rng, 0.40, 1.1)
    _hall(b, 0.14, 0.9)
    return dict(drive=0.3, floor_db=-60)


def check(b, rng):
    # A calm open fifth on bronze: "look here", not "alarm".
    ins.singing_bowl(b, 0, NOTE["A4"], rng, 0.80, 1.05, -0.05, attack=0.006)
    ins.singing_bowl(b, 0.085, NOTE["E5"], rng, 0.62, 0.95, 0.08, attack=0.008, edge=0.8)
    ins.felt_piano(b, 0, NOTE["A3"], rng, 0.28, 0.8)
    _hall(b, 0.12, 0.8)
    return dict(drive=0.1, floor_db=-60)


def checkmate(b, rng):
    # The king is laid down; a Dmaj9 opens under it and is left to ring.
    ins.staunton(b, 0, rng, 0.95, 1.40, contact=0.65, board=1.3, q=29)
    ins.staunton(b, 0.115, rng, 0.26, 1.15, contact=0.8, board=0.5, pan=0.15, bounce=False)
    _roll(ins.felt_piano, b, 0.150, ("D3", "A3", "F#4", "A4", "C#5", "E5"), rng, 0.058, 0.76, 0.6,
          human=0.006, decay=2.0)
    ins.singing_bowl(b, 0.150, NOTE["D4"], rng, 0.55, 2.0, attack=0.05, edge=0.5)
    ins.singing_bowl(b, 0.500, NOTE["A4"], rng, 0.36, 1.8, 0.1, attack=0.06, edge=0.4)
    ins.celesta(b, 0.560, NOTE["A5"], rng, 0.34, 1.2, -0.15)
    ins.celesta(b, 0.680, NOTE["E6"], rng, 0.24, 1.2, 0.2)
    _hall(b, 0.17, 1.1)
    return dict(drive=1.6, floor_db=-58, fade=0.35, max_len=2.6)


def illegal(b, rng):
    ins.muffled_thump(b, 0, 1.0, 1.0, -0.05)
    ins.muffled_thump(b, 0.112, 0.74, 0.90, 0.05)
    _room(b, 0.10, 0.0)
    return dict(lowpass=1800, drive=1.4)


# ---------- draft and result ----------

def draft_reveal(b, rng):
    # Three cards turn over: linen, then three light notes on its crest.
    ins.air(b, 0, rng, 0.34, 520, 1500, 800, 0.62, rise=0.42, q=0.9, pan_from=-0.28, pan_to=0.28,
            texture=0.12, warmth=0.4)
    _roll(ins.celesta, b, 0.105, ("D5", "A5", "E6"), rng, 0.068, 0.50, 0.7, decay=0.70)
    _hall(b, 0.12, 0.7)
    return dict(lowpass=6500, drive=0.4, floor_db=-60)


def draft_pick(b, rng):
    ins.staunton(b, 0, rng, 0.62, 1.05, contact=0.55, board=0.9)
    _roll(ins.kalimba, b, 0.030, ("F#5", "A5", "D6"), rng, 0.052, 0.62, 0.5, curve=0.2, decay=0.75)
    ins.marimba(b, 0.030, NOTE["D5"], rng, 0.42, 0.80)
    _hall(b, 0.11, 0.75)
    return dict(drive=0.5, floor_db=-60)


def reroll(b, rng):
    ins.tile_tumble(b, 0, rng, hits=9, seconds=0.38)
    _room(b, 0.15, 0.05)
    return dict(lowpass=7000, drive=1.4)


def slot_fill(b, rng):
    # A tile seats into its recess and the wood sings D.
    ins.wood_tile(b, 0, rng, 0.55, 1.20, contact=0.5)
    ins.staunton(b, 0.026, rng, 0.60, 1.10, contact=0.6, board=0.9, felt=0.5, bounce=False)
    ins.marimba(b, 0.026, NOTE["D5"], rng, 0.62, 0.55, -0.05)
    ins.kalimba(b, 0.030, NOTE["A5"], rng, 0.30, 0.50, 0.12)
    _room(b, 0.14, 0.07, 0.35)
    return dict(drive=0.5, floor_db=-62)


def win(b, rng):
    # Gmaj7(#11) lifts into an open D add9: warm and proud, no fanfare.
    ins.felt_piano(b, 0, NOTE["G3"], rng, 0.60, 1.3, -0.1)
    _roll(ins.marimba, b, 0.0, ("D5", "F#5", "B5", "C#6"), rng, 0.105, 0.56, 0.5, curve=0.15, decay=0.8)
    at = 0.440
    ins.staunton(b, at, rng, 0.55, 1.3, contact=0.75, board=1.2, bounce=False)
    _roll(ins.felt_piano, b, at, ("D3", "A3", "D4", "F#4", "A4"), rng, 0.016, 0.62, 0.6, human=0.003,
          decay=2.1)
    ins.marimba(b, at, NOTE["D6"], rng, 0.62, 1.1, 0.05)
    _roll(ins.celesta, b, at + 0.130, ("E6", "F#6", "A6"), rng, 0.105, 0.34, 0.7, curve=-0.2, decay=1.2)
    ins.singing_bowl(b, at, NOTE["D5"], rng, 0.42, 1.7, attack=0.05, edge=0.3)
    _hall(b, 0.17, 1.1, 3000)
    return dict(drive=0.15, floor_db=-58, fade=0.35, max_len=2.6)


def loss(b, rng):
    # Falls by step into B minor add9 and rests there. Consoling, not mocking.
    ins.felt_piano(b, 0, NOTE["F#4"], rng, 0.72, 1.2, 0.12)
    ins.felt_piano(b, 0.215, NOTE["E4"], rng, 0.62, 1.2, 0.05)
    _roll(ins.felt_piano, b, 0.450, ("B2", "F#3", "B3", "D4", "F#4", "C#5"), rng, 0.026, 0.31, 0.5, curve=0.5, decay=1.7)
    ins.singing_bowl(b, 0.460, NOTE["B4"], rng, 0.20, 1.5, attack=0.06, edge=0.3)
    _hall(b, 0.16, 1.0, 2000)
    return dict(drive=0.1, floor_db=-58, fade=0.35, max_len=2.2)


def draw(b, rng):
    # Open fifths and a ninth, no third: neither happy nor sad.
    _roll(ins.felt_piano, b, 0, ("D4", "A4"), rng, 0.170, 0.66, 0.4, decay=1.4)
    ins.felt_piano(b, 0.350, NOTE["E5"], rng, 0.52, 1.4, 0.1)
    ins.singing_bowl(b, 0.350, NOTE["A4"], rng, 0.36, 1.2, attack=0.04, edge=0.4)
    ins.felt_piano(b, 0.350, NOTE["D3"], rng, 0.40, 1.4, -0.1)
    _hall(b, 0.14, 0.9)
    return dict(drive=0.1, floor_db=-58, fade=0.3, max_len=1.9)


def match_found(b, rng):
    # Two boards set side by side, then a rising fifth opens out.
    ins.staunton(b, 0, rng, 0.62, 1.25, contact=0.65, board=1.1)
    ins.felt_piano(b, 0.020, NOTE["D3"], rng, 0.45, 1.2)
    ins.marimba(b, 0.020, NOTE["A4"], rng, 0.60, 0.8, -0.18)
    ins.marimba(b, 0.150, NOTE["D5"], rng, 0.66, 0.8, 0.0)
    ins.kalimba(b, 0.280, NOTE["A5"], rng, 0.74, 1.0, 0.18)
    ins.celesta(b, 0.280, NOTE["E6"], rng, 0.26, 1.0, 0.05)
    ins.singing_bowl(b, 0.280, NOTE["D5"], rng, 0.40, 1.1, attack=0.03, edge=0.4)
    _hall(b, 0.14, 0.9)
    return dict(drive=0.5, floor_db=-60, fade=0.3)


RECIPES = {
    "select": select, "move": move, "moveHeavy": move_heavy, "capture": capture,
    "shieldBlock": shield_block, "castle": castle, "promote": promote, "check": check,
    "checkmate": checkmate, "illegal": illegal, "draftReveal": draft_reveal, "draftPick": draft_pick,
    "reroll": reroll, "slotFill": slot_fill, "win": win, "loss": loss, "draw": draw,
    "clockTick": clock_tick, "tap": tap, "tabSwitch": tab_switch, "toast": toast, "whoosh": whoosh,
    "countdown": countdown, "matchFound": match_found,
}


def render(cue):
    """Render one cue to a finished stereo bus. Same cue in, same samples out."""
    bus = Stereo()
    options = RECIPES[cue](bus, random.Random("augmented-chess/" + cue))
    return master(bus, PEAK_DB[cue], **options)
