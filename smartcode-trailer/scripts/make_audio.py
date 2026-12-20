"""Synthesises the SmartCode trailer soundtrack from scratch (no samples, no third-party audio).

All sounds are generated with NumPy: an atmospheric drone bed, cinematic whooshes (filtered noise),
deep bass impulses (pitch-dropping sines), soft digital clicks / blips, risers and a bell-like logo chord.
Event times are in video frames at 60 fps and mirror the scene timing in src/Trailer.tsx.
Output: public/audio/soundtrack.wav (48 kHz, 16-bit stereo, 30 s).
"""
import os
import wave
import numpy as np

SR = 48000
DUR = 30.0
N = int(SR * DUR)
rng = np.random.default_rng(7)
L = np.zeros(N)
R = np.zeros(N)
FPS = 60.0


def t_of(frame):
    return frame / FPS


def place(sig, at_s, gain=1.0, pan=0.0):
    """Mix a mono signal at time `at_s` with constant-power pan (-1..1)."""
    i = int(at_s * SR)
    if i >= N:
        return
    if i < 0:
        sig = sig[-i:]
        i = 0
    sig = sig[: N - i]
    a = (pan + 1) * np.pi / 4
    L[i:i + len(sig)] += sig * gain * np.cos(a)
    R[i:i + len(sig)] += sig * gain * np.sin(a)


def onepole_lp(x, fc):
    """Time-varying one-pole low-pass (fc may be an array)."""
    fc = np.broadcast_to(np.asarray(fc, dtype=float), x.shape)
    a = np.exp(-2 * np.pi * fc / SR)
    y = np.empty_like(x)
    s = 0.0
    for n in range(len(x)):
        s = (1 - a[n]) * x[n] + a[n] * s
        y[n] = s
    return y


def bandnoise(dur, f_lo, f_hi, seed=0):
    """Noise swept through a resonant band (two cascaded one-poles: LP minus LP)."""
    n = int(dur * SR)
    noise = np.random.default_rng(seed).standard_normal(n)
    lo = onepole_lp(noise, f_lo)
    hi = onepole_lp(noise, f_hi)
    return hi - lo


def env_adsr(n, a, d_curve=4.0):
    t = np.linspace(0, 1, n)
    att = np.clip(t / max(a, 1e-4), 0, 1)
    return att * np.exp(-d_curve * t)


def whoosh(dur=0.9, peak=0.55, f0=300, f1=5000, seed=1):
    n = int(dur * SR)
    t = np.linspace(0, 1, n)
    shape = np.where(t < peak, (t / peak) ** 2.2, ((1 - t) / (1 - peak)) ** 1.6)
    fc = f0 * (f1 / f0) ** np.where(t < peak, t / peak, 1 - (t - peak) / (1 - peak) * 0.6)
    x = bandnoise(dur, fc * 0.35, fc, seed)
    x = x / (np.max(np.abs(x)) + 1e-9)
    return x * shape


def bass_hit(dur=1.8, f_start=70, f_end=34, gain=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    f = f_end + (f_start - f_end) * np.exp(-t * 9)
    ph = 2 * np.pi * np.cumsum(f) / SR
    e = (1 - np.exp(-t * 300)) * np.exp(-t * 2.6)
    body = np.sin(ph) * e
    click = bandnoise(0.03, 800, 4000, 3)
    click = np.pad(click / (np.max(np.abs(click)) + 1e-9) * np.exp(-np.linspace(0, 8, len(click))), (0, n - len(click)))
    return (body + 0.08 * click) * gain


def click(freq=2400, dur=0.05, seed=4):
    n = int(dur * SR)
    t = np.arange(n) / SR
    tone = np.sin(2 * np.pi * freq * t) * np.exp(-t * 140)
    nz = np.random.default_rng(seed).standard_normal(n) * np.exp(-t * 400) * 0.35
    return tone + nz


def blip(freq=880, dur=0.25, bright=0.3):
    n = int(dur * SR)
    t = np.arange(n) / SR
    e = (1 - np.exp(-t * 900)) * np.exp(-t * 16)
    return (np.sin(2 * np.pi * freq * t) + bright * np.sin(2 * np.pi * freq * 2.01 * t)) * e


def bell(freqs, dur=5.0, decay=0.9):
    n = int(dur * SR)
    t = np.arange(n) / SR
    out = np.zeros(n)
    for k, f in enumerate(freqs):
        for ratio, amp, dk in [(1, 1, 1), (2.0, 0.35, 1.7), (2.76, 0.18, 2.6), (5.4, 0.06, 4.0)]:
            out += amp * np.sin(2 * np.pi * f * ratio * t + k) * np.exp(-t * decay * dk)
    out *= (1 - np.exp(-t * 60))
    return out / len(freqs)


def riser(dur=1.6, f0=400, f1=7000, seed=9):
    n = int(dur * SR)
    t = np.linspace(0, 1, n)
    fc = f0 * (f1 / f0) ** (t ** 1.5)
    x = bandnoise(dur, fc * 0.5, fc, seed)
    x = x / (np.max(np.abs(x)) + 1e-9)
    tone = np.sin(2 * np.pi * np.cumsum(220 * 2 ** (t * 2)) / SR) * 0.25
    return (x + tone) * t ** 2.4


# ── Drone bed (A minor colour, slowly breathing) ──
t = np.arange(N) / SR
bed = np.zeros(N)
for f, a in [(55, 0.5), (82.41, 0.28), (110, 0.22), (164.81, 0.08), (220, 0.05)]:
    lfo = 0.75 + 0.25 * np.sin(2 * np.pi * t / (7 + f % 5) + f)
    bed += a * np.sin(2 * np.pi * f * t + 0.3 * np.sin(2 * np.pi * 0.11 * t)) * lfo
air = onepole_lp(rng.standard_normal(N), 900) * 0.18
bed_env = np.interp(t, [0, 2.5, 4, 25.5, 26.2, 28.5, 30], [0, 0.55, 0.7, 0.7, 0.35, 0.6, 0])
L += (bed + air) * bed_env * 0.16
R += (bed * 0.98 + np.roll(air, 1200)) * bed_env * 0.16

# ── Scene 1: logo reveal ──
place(bass_hit(2.4, 55, 30), 0.12, 0.4)
place(riser(2.0, 300, 6000, 11), 0.2, 0.10, -0.2)
place(riser(2.0, 350, 6500, 12), 0.2, 0.10, 0.2)
place(bell([220.0, 277.18, 329.63, 440.0], 6, 0.8), 2.05, 0.30)
place(bass_hit(2.0, 48, 30), 2.05, 0.35)
place(whoosh(0.7, 0.5, 500, 6000, 21), t_of(140), 0.10)

# ── Transitions between scenes: whoosh into the cut + bass impulse on it ──
for i, fr in enumerate([240, 540, 900, 1200]):
    place(whoosh(1.0, 0.62, 220, 7000, 30 + i), t_of(fr) - 0.62, 0.42, -0.35 + 0.23 * i)
    place(bass_hit(1.6, 72, 36), t_of(fr), 0.55)

# ── Scene 2 (from frame 230): phone in, UI taps, typing, answer stream ──
S2 = 230
place(whoosh(1.3, 0.7, 150, 3000, 40), t_of(S2 + 6), 0.18, 0.4)
for lf, fq in [(76, 2300), (132, 2600), (226, 2100)]:
    place(click(fq), t_of(S2 + lf), 0.30, 0.25)
place(whoosh(0.45, 0.6, 800, 5000, 41), t_of(S2 + 80), 0.10, 0.3)   # sheet up
place(whoosh(0.45, 0.4, 800, 4000, 42), t_of(S2 + 150), 0.08, 0.3)  # sheet down
for k, lf in enumerate(range(178, 224, 4)):
    place(click(3200 + 300 * (k % 3), 0.025, 50 + k), t_of(S2 + lf), 0.06, 0.3)
place(blip(1318.5, 0.35, 0.2), t_of(S2 + 230), 0.16, 0.3)
for k in range(6):
    place(blip(1760 + 220 * (k % 3), 0.15, 0.1), t_of(S2 + 262 + k * 9), 0.035, 0.3)

# ── Scene 3 (from frame 530): agents ──
S3 = 530
pent = [440.0, 493.88, 554.37, 659.25, 739.99, 880.0, 987.77]
place(blip(329.63, 0.6, 0.4), t_of(S3 + 26), 0.22)
for i in range(7):
    place(blip(pent[i], 0.3, 0.25), t_of(S3 + 60 + i * 9), 0.11, -0.6 + 0.2 * i)
    place(blip(pent[i] * 2, 0.12, 0.0), t_of(S3 + 128 + i * 7), 0.045, -0.6 + 0.2 * i)
for i in range(7):
    place(blip(pent[6 - i], 0.14, 0.0), t_of(S3 + 230 + i * 6), 0.04, 0.6 - 0.2 * i)
place(bell([440.0, 554.37, 659.25], 2.5, 1.6), t_of(S3 + 300), 0.16)

# ── Scene 4 (from frame 890): sidebar, projects, tools ──
S4 = 890
for lf in [38, 124, 172, 196, 220, 244]:
    place(click(2400, 0.05, lf), t_of(S4 + lf), 0.24, 0.0)
for i, lf in enumerate([172, 196, 220, 244]):
    place(whoosh(0.5, 0.45, 600, 6000, 60 + i), t_of(S4 + lf), 0.12, -0.6 if i % 2 == 0 else 0.6)
place(whoosh(0.5, 0.5, 500, 4000, 59), t_of(S4 + 150), 0.10, 0.4)

# ── Scene 5 (from frame 1190): feature tiles, two groups ──
S5 = 1190
for g, base in enumerate([20, 186]):
    for s in range(4):
        place(blip([523.25, 659.25, 783.99, 1046.5][s] * (1.122 if g else 1), 0.35, 0.3), t_of(S5 + base + s * 7), 0.09, [-0.5, 0.5, -0.5, 0.5][s])
place(whoosh(0.9, 0.55, 250, 6500, 70), t_of(S5 + 176) - 0.4, 0.30)
place(bass_hit(1.2, 64, 38), t_of(S5 + 186), 0.30)

# ── Scene 6 (from frame 1550): riser into the final logo hit ──
S6 = 1550
place(riser(1.9, 250, 8000, 80), t_of(S6 + 20) - 1.9, 0.20, -0.15)
place(riser(1.9, 280, 8200, 81), t_of(S6 + 20) - 1.9, 0.20, 0.15)
place(bass_hit(3.5, 60, 28, 1.0), t_of(S6 + 20), 0.85)
place(bell([110.0, 220.0, 277.18, 329.63, 440.0, 659.25], 4.4, 0.75), t_of(S6 + 20), 0.36)
place(whoosh(0.8, 0.5, 400, 5000, 82), t_of(S6 + 62) - 0.2, 0.10)
place(blip(1760, 0.8, 0.2), t_of(S6 + 98), 0.05)

# ── Reverb (FFT convolution with a decorrelated exponential noise tail) ──
def reverb(x, seconds=2.6, seed=5):
    n = int(seconds * SR)
    tt = np.arange(n) / SR
    ir = np.random.default_rng(seed).standard_normal(n) * np.exp(-tt * 3.2)
    ir = onepole_lp(ir, 5000)
    ir /= np.sqrt(np.sum(ir ** 2))
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    y = np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]
    return y

wetL, wetR = reverb(L, seed=5), reverb(R, seed=6)
outL = L + 0.32 * wetL
outR = R + 0.32 * wetR

# master: gentle high-pass at ~25 Hz, soft clip, final fade, normalise to -1 dBFS
def hp(x, fc=25):
    return x - onepole_lp(x, fc)

outL, outR = hp(outL), hp(outR)
fade = np.interp(t, [0, 0.01, 28.6, 30], [0, 1, 1, 0])
outL, outR = np.tanh(outL * 1.2) * fade, np.tanh(outR * 1.2) * fade
peak = max(np.max(np.abs(outL)), np.max(np.abs(outR)))
g = 10 ** (-1 / 20) / peak
pcm = np.stack([outL * g, outR * g], axis=1)
pcm = (np.clip(pcm, -1, 1) * 32767).astype("<i2")

out = os.path.join(os.path.dirname(__file__), "..", "public", "audio", "soundtrack.wav")
with wave.open(out, "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(pcm.tobytes())
print("wrote", os.path.abspath(out))
