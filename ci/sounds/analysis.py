"""WAV reading/writing and acoustic measurements. Python standard library only."""
import array
import cmath
import math
import os
import sys
import wave

from .dsp import SR, biquad


def write_wav(path, l, r, rate=SR):
    """16-bit stereo. Rounds to nearest (truncation would add DC) and refuses to clip."""
    pcm = array.array("h", [0]) * (2 * len(l))
    pcm[0::2] = array.array("h", [int(round(v * 32767)) for v in l])
    pcm[1::2] = array.array("h", [int(round(v * 32767)) for v in r])
    if sys.byteorder == "big":
        pcm.byteswap()
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(pcm.tobytes())


def read_wav(path):
    """(rate, channels, bits, [channel lists as floats])."""
    with wave.open(path, "rb") as w:
        rate, ch, width = w.getframerate(), w.getnchannels(), w.getsampwidth()
        pcm = array.array("h", w.readframes(w.getnframes()))
    if sys.byteorder == "big":
        pcm.byteswap()
    return rate, ch, width * 8, [[v / 32767.0 for v in pcm[c::ch]] for c in range(ch)]


def to_db(x):
    return 20 * math.log10(x) if x > 1e-9 else -180.0


_TWIDDLE = {}


def fft(x):
    """Radix-2 FFT; len(x) must be a power of two."""
    n = len(x)
    if n == 1:
        return list(x)
    e, o = fft(x[0::2]), fft(x[1::2])
    if n not in _TWIDDLE:
        _TWIDDLE[n] = [cmath.exp(-2j * math.pi * k / n) for k in range(n // 2)]
    t = [w * v for w, v in zip(_TWIDDLE[n], o)]
    return [a + b for a, b in zip(e, t)] + [a - b for a, b in zip(e, t)]


def power_spectrum(x, size=2048):
    """Average power spectrum over Hann frames (half-overlapped, zero-padded at both ends)."""
    win = [0.5 - 0.5 * math.cos(2 * math.pi * i / size) for i in range(size)]
    half = size // 2
    x = [0.0] * half + list(x) + [0.0] * size
    acc = [0.0] * (half + 1)
    for start in range(0, len(x) - size + 1, half):
        frame = x[start:start + size]
        if max(map(abs, frame)) < 1e-5:
            continue
        spec = fft([a * b for a, b in zip(frame, win)])
        for k in range(half + 1):
            c = spec[k]
            acc[k] += c.real * c.real + c.imag * c.imag
    return acc


def loudest_window(x, rate, seconds):
    """Highest RMS over any window of `seconds`."""
    n = max(1, int(rate * seconds))
    if len(x) < n:
        return math.sqrt(sum(v * v for v in x) / n)
    hop = max(1, n // 8)
    csum = [0.0]
    s = 0.0
    for v in x:
        s += v * v
        csum.append(s)
    return math.sqrt(max(csum[i + n] - csum[i] for i in range(0, len(x) - n + 1, hop)) / n)


def measure(path):
    rate, ch, bits, chans = read_wav(path)
    l, r = chans[0], chans[-1]
    n = len(l)
    pk = max(max(map(abs, c)) for c in chans)
    rms = math.sqrt(sum(v * v for c in chans for v in c) / (n * ch))
    sll, srr, slr = sum(v * v for v in l), sum(v * v for v in r), sum(a * b for a, b in zip(l, r))
    mono = [(a + b) * 0.5 for a, b in zip(l, r)]

    spec = power_spectrum(mono)
    hz = rate / 2 / (len(spec) - 1)
    total = sum(spec) or 1e-12
    centroid = sum(k * hz * p for k, p in enumerate(spec)) / total
    above_8k = sum(p for k, p in enumerate(spec) if k * hz >= 8000) / total

    # Perceived level: roughly K-weighted, loudest 100 ms (about how long the ear integrates).
    if rate != SR:                         # the filters are tuned for SR
        raise ValueError(f"{path}: unsupported sample rate {rate}")
    k_weighted = biquad(biquad(mono, "hshelf", 1680, 0.71, 4.0), "hp", 60, 0.5)
    phone = biquad(biquad(mono, "hp", 450), "hp", 450)
    loud = loudest_window(k_weighted, SR, 0.1)
    phone_loss = to_db(loudest_window(phone, SR, 0.1)) - to_db(loudest_window(mono, SR, 0.1))

    half_peak = next(i for i in range(n) if max(abs(l[i]), abs(r[i])) >= pk * 0.5)
    first = next((i for i in range(n) if max(abs(l[i]), abs(r[i])) >= pk * 0.05), 0)
    tail = max(1, int(rate * 0.003))
    return {
        "rate": rate, "channels": ch, "bits": bits, "frames": n,
        "ms": 1000.0 * n / rate,
        "peak_db": to_db(pk),
        "rms_db": to_db(rms),
        "loud_db": to_db(loud),
        "centroid": centroid,
        "above_8k": above_8k,
        "dc": max(abs(sum(c) / n) for c in chans),
        "corr": slr / math.sqrt(sll * srr) if sll > 0 and srr > 0 else 1.0,
        "onset_ms": 1000.0 * first / rate,
        "half_peak_ms": 1000.0 * half_peak / rate,
        "tail_db": to_db(max(max(map(abs, c[-tail:])) for c in chans)),
        "phone_db": phone_loss,
        "kb": os.path.getsize(path) / 1024.0,
    }
