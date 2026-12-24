#!/usr/bin/env python3
"""Christmas greeting soundtrack — an own music-box arrangement of "Jingle Bells" (James Lord Pierpont, 1857; public domain),
synthesised with NumPy/SciPy only (no samples, no recordings).

120 BPM (30 frames per beat at 60 fps, one bar = 2 s = 120 frames), 22 s, matches variant v5 in src/Hook.tsx:
bars 1-2 music box solo while the tree lights up (chime when the star lands) → bars 3-6 full arrangement under the app
scenes → bars 7-8 soft (thank you) → bar 9 impact on the end card, the melody resolves, warm final chord rings out.
Writes public/audio/xmas.wav (48 kHz, 16-bit stereo).
"""
import os
import wave
import numpy as np
from scipy.signal import lfilter, butter

SR, BEAT = 48000, 0.5
DUR = 22.0
N = int(SR * DUR)
t = np.arange(N) / SR
OUT = os.path.join(os.path.dirname(__file__), "..", "public", "audio")
def bar(b, beat=0.0): return (b - 1) * 4 * BEAT + beat * BEAT     # bar numbers start at 1
def hz(m): return 440.0 * 2 ** ((m - 69) / 12)
def lp(x, fc): a = np.exp(-2 * np.pi * fc / SR); return lfilter([1 - a], [1, -a], x)
def hp(x, fc): return x - lp(x, fc)
def bp(x, lo, hi): b, a = butter(2, [lo / (SR / 2), hi / (SR / 2)], "band"); return lfilter(b, a, x)
def noise(n, seed): return np.random.default_rng(seed).standard_normal(n)

class Bus:
    def __init__(self): self.L, self.R = np.zeros(N), np.zeros(N)
    def place(self, sig, at, g=1.0, pan=0.0):
        i = int(round(at * SR))
        if i >= N: return
        sig = sig[: N - i]; a = (pan + 1) * np.pi / 4
        self.L[i:i + len(sig)] += sig * g * np.cos(a); self.R[i:i + len(sig)] += sig * g * np.sin(a)

def musicbox(m, dur=1.6):
    n = int(dur * SR); tt = np.arange(n) / SR; f = hz(m)
    s = (np.sin(2 * np.pi * f * tt) * np.exp(-tt * 3.2) + 0.45 * np.sin(2 * np.pi * f * 4.0 * tt) * np.exp(-tt * 9)
         + 0.2 * np.sin(2 * np.pi * f * 6.3 * tt) * np.exp(-tt * 16))
    return s * (1 - np.exp(-tt * 900))
def celesta(m, dur=1.2):
    n = int(dur * SR); tt = np.arange(n) / SR; f = hz(m)
    return (np.sin(2 * np.pi * f * tt) + 0.3 * np.sin(2 * np.pi * 2 * f * tt) * np.exp(-tt * 4)) * np.exp(-tt * 2.6) * (1 - np.exp(-tt * 600))
def bass(m, dur):
    n = int(dur * SR); tt = np.arange(n) / SR; f = hz(m)
    return np.tanh(1.4 * np.sin(2 * np.pi * f * tt)) * (1 - np.exp(-tt * 200)) * np.exp(-tt * 1.4)
def pad(ms, dur, att=0.4):
    n = int(dur * SR); tt = np.arange(n) / SR; out = np.zeros(n)
    for m in ms:
        for d in (-0.08, 0.08):
            ph = 2 * np.pi * hz(m) * (1 + d / 100) * tt; out += (2 * ((ph / (2 * np.pi)) % 1) - 1)
    out = lp(lp(out / (2 * len(ms)), 1400), 1400)
    env = np.minimum(1, tt / att) * np.minimum(1, (dur - tt) / 0.5).clip(0)
    return out * env
def sleigh(seed, dur=0.14):
    n = int(dur * SR); tt = np.arange(n) / SR; x = noise(n, seed)
    jing = sum(np.sin(2 * np.pi * f * tt + k) for k, f in enumerate((5200, 6900, 8300, 9700)))
    return hp(x * 0.6 + jing * 0.25 * np.abs(noise(n, seed + 1)), 4500) * np.exp(-tt * 34)
def kick():
    n = int(0.3 * SR); tt = np.arange(n) / SR; f = 48 + 110 * np.exp(-tt * 30)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt * 11)
def snap(seed):
    n = int(0.12 * SR); tt = np.arange(n) / SR; return bp(noise(n, seed), 1500, 7000) * np.exp(-tt * 48)
def boom(dur=3.0, f0=70, f1=28, k=1.4):
    n = int(dur * SR); tt = np.arange(n) / SR; f = f1 + (f0 - f1) * np.exp(-tt * 8)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * (1 - np.exp(-tt * 300)) * np.exp(-tt * k)
def chime(freqs, dur=3.0, decay=1.0):
    n = int(dur * SR); tt = np.arange(n) / SR; out = np.zeros(n)
    for k, f in enumerate(freqs):
        for r, a, d in [(1, 1, 1), (2.76, 0.3, 2.2), (5.4, 0.12, 3.5)]:
            out += a * np.sin(2 * np.pi * f * r * tt + k) * np.exp(-tt * decay * d)
    return out * (1 - np.exp(-tt * 80)) / len(freqs)
def riser(dur, seed):
    n = int(dur * SR); u = np.linspace(0, 1, n); x = noise(n, seed); y = np.zeros(n)
    for s in range(0, n, 512): y[s:s + 512] = hp(lp(x[s:s + 512], 600 + 9000 * u[s] ** 2), 400)
    return y / (np.abs(y).max() + 1e-9) * u ** 2.2

# melody in C major: (beat offset within bar, midi, length in beats)
E, F, G, D, C, A = 64, 65, 67, 62, 60, 69
M = {1: [(0, E, 1), (1, E, 1), (2, E, 2)], 2: [(0, E, 1), (1, E, 1), (2, E, 2)],
     3: [(0, E, 1), (1, G, 1), (2, C, 1.5), (3.5, D, 0.5)], 4: [(0, E, 4)],
     5: [(0, F, 1), (1, F, 1), (2, F, 1.5), (3.5, F, 0.5)], 6: [(0, F, 1), (1, E, 1), (2, E, 1), (3, E, 0.5), (3.5, E, 0.5)],
     "7b": [(0, G, 1), (1, G, 1), (2, F, 1), (3, D, 1)], "8b": [(0, C, 4)]}
CH = {1: [48, 52, 55], 2: [48, 52, 55], 3: [48, 52, 55], 4: [48, 52, 55, 58], 5: [53, 57, 60], 6: [48, 52, 55], "7b": [43, 47, 50, 53], "8b": [48, 52, 55, 60]}
ROOT = {1: 36, 2: 36, 3: 36, 4: 36, 5: 41, 6: 36, "7b": 43, "8b": 36}

mel, band, drums, fx = Bus(), Bus(), Bus(), Bus()
# timeline: (video bar, melody bar, section)
PLAN = [(1, 1, "solo"), (2, 2, "solo"), (3, 1, "full"), (4, 2, "full"), (5, 3, "full"), (6, 4, "full"),
        (7, 5, "soft"), (8, 6, "soft"), (9, "7b", "end"), (10, "8b", "end")]
for vb, mb, sec in PLAN:
    oct_ = 12 if sec in ("solo", "soft") else 12
    for (bo, m, ln) in M[mb]:
        at = bar(vb, bo)
        mel.place(musicbox(m + oct_, 1.8), at, 0.32 if sec == "solo" else 0.3, -0.15)
        if sec in ("full", "end"): mel.place(celesta(m + 24, 1.0), at, 0.12, 0.3)
    if sec in ("full", "soft", "end"):
        band.place(pad([x + 12 for x in CH[mb]], 4 * BEAT + (2.5 if mb == "8b" else 0.15), 0.3), bar(vb), 0.22 if sec != "soft" else 0.16)
    if sec in ("full", "end"):
        for k in (0, 2) if mb != "8b" else (0,):
            band.place(bass(ROOT[mb], 2 * BEAT if mb != "8b" else 4.0), bar(vb, k), 0.38)
    if sec == "solo":                                                    # music-box arpeggio underneath
        for k, m in enumerate([60, 64, 67, 72, 67, 64, 60, 64]):
            mel.place(musicbox(m + 12, 0.9), bar(vb, k * 0.5), 0.07 + 0.02 * vb, 0.35)

# drums under the app scenes (bars 3-6): soft kick on 1 and 3, snap on 2 and 4, sleigh bells on the 8ths
for vb in range(3, 7):
    for k in range(4):
        if k in (0, 2): drums.place(kick(), bar(vb, k), 0.55)
        else: drums.place(snap(vb * 10 + k), bar(vb, k), 0.28, 0.1)
    for e in range(8): drums.place(sleigh(vb * 100 + e), bar(vb, e * 0.5), 0.13 if e % 2 else 0.2, 0.35)
# sleigh bells swell through the intro, and a light shake in the soft part
for e in range(16): drums.place(sleigh(500 + e), bar(1, e * 0.5), 0.03 + 0.008 * e, 0.4)
for vb in (7, 8):
    for e in range(0, 8, 2): drums.place(sleigh(700 + vb * 8 + e), bar(vb, e * 0.5), 0.07, 0.4)

# structure / fx
fx.place(chime([523.25, 659.25, 783.99, 1046.5], 3.5, 0.9), 210 / 60, 0.32)     # star lands
fx.place(riser(1.2, 3), bar(3) - 1.2, 0.08)
fx.place(boom(2.0, 80, 32, 2.2), bar(3), 0.45)                                     # into the app scenes
fx.place(chime([392.0, 523.25, 659.25], 3.0, 1.2), bar(7), 0.22)                     # thank you
fx.place(riser(1.6, 4), bar(9) - 1.6, 0.1)
fx.place(boom(3.5, 70, 26, 1.2), bar(9), 0.7)                                       # end card
fx.place(chime([261.63, 329.63, 392.0, 523.25, 659.25, 1046.5], 5.0, 0.6), bar(10), 0.3)
for e in range(6): fx.place(sleigh(900 + e), bar(10, 0.5 * e), 0.06 - 0.008 * e, 0.4)

def reverb(x, seconds=2.2, seed=5):
    n = int(seconds * SR); ir = lp(noise(n, seed) * np.exp(-np.arange(n) / SR * 3.2), 6000); ir /= np.sqrt(np.sum(ir ** 2))
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    return np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]
wet = 0.35
L = mel.L + band.L + drums.L + fx.L + wet * reverb(mel.L + 0.6 * band.L + fx.L, seed=3)
R = mel.R + band.R + drums.R + fx.R + wet * reverb(mel.R + 0.6 * band.R + fx.R, seed=4)
L, R = hp(L, 30), hp(R, 30)
fade = np.interp(t, [0, 0.01, DUR - 2.0, DUR], [0, 1, 1, 0])
L, R = np.tanh(L * fade * 1.3), np.tanh(R * fade * 1.3)
g = 10 ** (-1.2 / 20) / max(np.abs(L).max(), np.abs(R).max())
os.makedirs(OUT, exist_ok=True)
path = os.path.join(OUT, "xmas.wav")
with wave.open(path, "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((np.clip(np.stack([L * g, R * g], 1), -1, 1) * 32767).astype("<i2").tobytes())
print("wrote", os.path.abspath(path))
