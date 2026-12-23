#!/usr/bin/env python3
"""Synthesises the TikTok-style phonk beat for hook trailer v3 ("10 things. ONE app.") — NumPy/SciPy only, no samples.

144 BPM (25 frames per beat at 60 fps, one bar = 100 frames): distorted 808 with slides, 808-style cowbell melody,
punchy kick, half-time clap, hats with 32nd rolls. Intro (slots light up) → logo slam → drop with an impact on every
item (#1–#9, one per bar) → build-up with snare roll → dead silence on the black frame → impact on "THE WAIT IS OVER."
→ beat switch (double time) on "SMARTCODE BETA" → end chord. Event frames mirror src/Hook.tsx (variant v3).
Writes public/audio/hook3.wav (48 kHz, 16-bit stereo).
"""
import os
import wave
import numpy as np
from scipy.signal import lfilter, butter

SR, FPS = 48000, 60.0
DUR = 1700 / FPS
N = int(SR * DUR)
t = np.arange(N) / SR
OUT = os.path.join(os.path.dirname(__file__), "..", "public", "audio")
BEAT = 25 / FPS          # 0.41667 s
S16 = BEAT / 4
def fr(x): return x / FPS
DROP, BUILD, BLACK, HIT, BETA, END = 200, 1100, 1198, 1225, 1300, 1550
CUTS = list(range(300, 1101, 100)) + [1350, 1450, 1550]

def lp(x, fc):
    a = np.exp(-2 * np.pi * fc / SR); return lfilter([1 - a], [1, -a], x)
def hp(x, fc): return x - lp(x, fc)
def bp(x, lo, hi):
    b, a = butter(2, [lo / (SR / 2), hi / (SR / 2)], "band"); return lfilter(b, a, x)
def noise(n, seed): return np.random.default_rng(seed).standard_normal(n)
def ex(n, k): return np.exp(-np.arange(n) / SR * k)
def hz(m): return 440.0 * 2 ** ((m - 69) / 12)

class Bus:
    def __init__(self): self.L, self.R = np.zeros(N), np.zeros(N)
    def place(self, sig, at, gain=1.0, pan=0.0):
        i = int(round(at * SR))
        if i >= N: return
        if i < 0: sig, i = sig[-i:], 0
        sig = sig[: N - i]; a = (pan + 1) * np.pi / 4
        self.L[i:i + len(sig)] += sig * gain * np.cos(a); self.R[i:i + len(sig)] += sig * gain * np.sin(a)

def kick():
    n = int(0.28 * SR); tt = np.arange(n) / SR
    f = 50 + 190 * np.exp(-tt * 38)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt * 14)
    click = hp(noise(n, 1), 2500) * ex(n, 260) * 0.5
    return np.tanh((body + click) * 2.2)
def clap(seed, dur=0.3):
    n = int(dur * SR); x = bp(noise(n, seed), 900, 7000)
    e = sum(ex(n, 55) * (np.arange(n) >= int(d * SR)) for d in (0, 0.01, 0.021)) / 3
    return x * e * 1.6
def snare(seed):
    n = int(0.18 * SR); tt = np.arange(n) / SR
    return bp(noise(n, seed), 1200, 8000) * ex(n, 30) + 0.4 * np.sin(2 * np.pi * 190 * tt) * ex(n, 40)
def hat(seed, op=False): n = int((0.22 if op else 0.045) * SR); return hp(noise(n, seed), 8000) * ex(n, 18 if op else 120)
def cowbell(m, dur=0.16):
    n = int(dur * SR); tt = np.arange(n) / SR
    f1 = hz(m); f2 = f1 * 1.48
    sq = np.sign(np.sin(2 * np.pi * f1 * tt)) + np.sign(np.sin(2 * np.pi * f2 * tt))
    return bp(sq, f1 * 0.8, f2 * 2.5) * (ex(n, 30) * 0.7 + ex(n, 8) * 0.3)
def boom(dur=2.0, f0=90, f1=30, k=2.2):
    n = int(dur * SR); tt = np.arange(n) / SR; f = f1 + (f0 - f1) * np.exp(-tt * 9)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * (1 - np.exp(-tt * 400)) * np.exp(-tt * k)
def whoosh(dur, seed, rev=True):
    n = int(dur * SR); u = np.linspace(0, 1, n); x = noise(n, seed); y = np.zeros(n)
    for s in range(0, n, 512): y[s:s + 512] = lp(x[s:s + 512], 300 * (12000 / 300) ** (u[s] ** 1.5 if rev else 1 - u[s]))
    return y / (np.max(np.abs(y)) + 1e-9) * (u ** 2.5 if rev else (1 - u) ** 2)
def bell(freqs, dur=3.0, decay=1.0):
    n = int(dur * SR); tt = np.arange(n) / SR; out = np.zeros(n)
    for k, f in enumerate(freqs):
        for r, a, d in [(1, 1, 1), (2.0, 0.33, 1.7), (2.76, 0.16, 2.6)]:
            out += a * np.sin(2 * np.pi * f * r * tt + k) * np.exp(-tt * decay * d)
    return out * (1 - np.exp(-tt * 60)) / len(freqs)

drums, bass, cow, sfx = Bus(), Bus(), Bus(), Bus()

# ── 808 with slides: hits are (time, midi); the note glides to the next one, amplitude retriggers ──
hits = []
ROOTS = [42, 42, 38, 40]                       # F#2 F#2 D2 E2 (one per bar)
KPAT = [0, 6, 10]                              # kick / 808 hits in 16ths
def bar_hits(b0, roots_i, double=False):
    out = []
    pat = [0, 3, 6, 8, 10, 14] if double else KPAT
    for s in pat:
        m = ROOTS[roots_i % 4] + (12 if (double and s == 14) else 0)
        out.append((b0 + s * S16, m))
    return out
# drop bars (#1–#9)
for b in range(9):
    hits += bar_hits(fr(DROP + b * 100), b)
# beat switch after BETA (double time) until the end card
for b in range(int((END - BETA) / 100) + 1):
    b0 = fr(BETA + b * 100)
    if b0 < fr(END) - 1e-6: hits += bar_hits(b0, b, double=True)
hits += [(fr(END), 30)]                         # final low 808 under the logo
hits.sort()
f808 = np.zeros(N); a808 = np.zeros(N)
for j, (at, m) in enumerate(hits):
    i0 = int(at * SR); i1 = int(hits[j + 1][0] * SR) if j + 1 < len(hits) else N
    seg = np.arange(i1 - i0) / SR
    prev = hz(hits[j - 1][1]) if j > 0 else hz(m)
    f808[i0:i1] = hz(m) + (prev - hz(m)) * np.exp(-seg / 0.035)        # 35 ms slide from the previous note
    a808[i0:i1] = (1 - np.exp(-seg * 500)) * np.exp(-seg * (1.2 if (at >= fr(END)) else 2.6))
sl = f808 > 0
ph = np.cumsum(np.where(sl, f808, 0)) / SR
b808 = np.tanh(2.8 * np.sin(2 * np.pi * ph)) * a808
b808 = lp(b808, 2500)
gate_drop = ((t >= fr(DROP)) & (t < fr(BUILD))) | ((t >= fr(BETA)) & (t < DUR))
bass.place(b808 * gate_drop, 0, 0.55)

# ── drums ──
def bar_drums(b0, k, double=False):
    for s in KPAT if not double else [0, 3, 6, 8, 10, 14]:
        drums.place(kick(), b0 + s * S16, 0.75)
    drums.place(clap(70 + k), b0 + 8 * S16, 0.42)                 # half-time clap on beat 3
    if double: drums.place(clap(170 + k), b0 + 4 * S16, 0.25); drums.place(clap(270 + k), b0 + 12 * S16, 0.25)
    for s in range(0, 16, 1 if double else 2):
        drums.place(hat(300 + k * 16 + s), b0 + s * S16, 0.16 if s % 4 else 0.22, 0.3)
    if k % 2 == 1:                                               # 32nd roll into the next bar
        for r in range(8): drums.place(hat(600 + k * 8 + r), b0 + 14 * S16 + r * S16 / 4, 0.1 + 0.015 * r, -0.2)
    drums.place(hat(900 + k, op=True), b0 + 7 * S16, 0.12, -0.3)
for b in range(9): bar_drums(fr(DROP + b * 100), b)
for b in range(3): 
    if fr(BETA + b * 100) < fr(END) - 1e-6: bar_drums(fr(BETA + b * 100), 20 + b, double=True)

# ── cowbell melody (16ths) ──
MEL = [[0, None, 0, None, 3, None, 0, None, 5, None, 3, None, 0, None, -2, None],
       [0, None, 0, None, 3, None, 7, None, 5, None, 3, None, 0, None, 3, None]]
BASE = 66                                                         # F#4
def bar_cow(b0, k, octave=0, gain=1.0, filt=None):
    seq = MEL[k % 2]
    for s, n in enumerate(seq):
        if n is None: continue
        sig = cowbell(BASE + n + octave)
        if filt: sig = lp(sig, filt)
        cow.place(sig, b0 + s * S16, 0.22 * gain, -0.25 if s % 4 == 0 else 0.25)
bar_cow(0, 0, gain=0.8, filt=1800)                                # intro: filtered
bar_cow(fr(100), 1, gain=0.9, filt=3500)                          # logo bar
for b in range(9): bar_cow(fr(DROP + b * 100), b)
bar_cow(fr(BUILD), 0, gain=0.7, filt=2200)                        # build: filtered
for b in range(3):
    if fr(BETA + b * 100) < fr(END) - 1e-6: bar_cow(fr(BETA + b * 100), b, octave=12, gain=1.1)
bar_cow(fr(END), 1, gain=0.7)                                     # end: last phrase rings out

# ── SFX / structure ──
sfx.place(boom(1.4, 110, 38, 3), 0, 0.8); drums.place(clap(1), 0, 0.5)          # hook starts on a hit
for i in range(10): sfx.place(cowbell(90 + (i % 5), 0.05), fr(4 + i * 6.25), 0.05, -0.6 + 0.13 * i)  # slots light up
sfx.place(boom(2.5, 75, 26, 1.6), fr(100), 0.95); sfx.place(bell([92.5, 185.0, 277.18, 369.99], 2.5, 1.0), fr(100), 0.25)
for r in range(16): drums.place(snare(40 + r), fr(150) + r * S16 / 2 * (1 if r < 8 else 1), 0.08 + 0.02 * r)  # roll into the drop
sfx.place(whoosh(0.6, 5), fr(DROP) - 0.6, 0.3)
sfx.place(boom(2.0, 100, 32, 2.0), fr(DROP), 0.9)
for c in CUTS:                                                    # every item / cut: reverse swell + impact
    sfx.place(whoosh(0.35, 10 + c), fr(c) - 0.35, 0.22)
    sfx.place(boom(0.6, 140, 45, 7), fr(c), 0.45)
    sfx.place(hp(noise(int(0.25 * SR), c), 3000) * ex(int(0.25 * SR), 14), fr(c), 0.12)
# build-up: accelerating snare roll + riser + 808 dive
for r in range(24):
    at = fr(BUILD) + (r / 24) ** 0.7 * (fr(BLACK) - fr(BUILD) - 0.05)
    drums.place(snare(500 + r), at, 0.06 + 0.012 * r)
rn = int((fr(BLACK) - fr(BUILD)) * SR); u = np.linspace(0, 1, rn); rz = np.zeros(rn); x = noise(rn, 77)
for s in range(0, rn, 512): rz[s:s + 512] = hp(lp(x[s:s + 512], 400 + 11000 * u[s] ** 2), 300)
sfx.place(rz / np.max(np.abs(rz)) * u ** 2.2, fr(BUILD), 0.3)
# "THE WAIT IS OVER." / "SMARTCODE BETA"
sfx.place(boom(2.5, 60, 26, 1.7), fr(HIT), 1.0); sfx.place(bell([46.25, 92.5, 138.59], 2.0, 0.9), fr(HIT), 0.3)
for k in range(3): drums.place(kick(), fr(HIT + 25 + 25 * k), 0.4 + 0.1 * k)   # heartbeat towards the switch
rn = int((fr(BETA) - fr(HIT) - 0.1) * SR); u = np.linspace(0, 1, rn); rz = np.zeros(rn); x = noise(rn, 78)
for s in range(0, rn, 512): rz[s:s + 512] = hp(lp(x[s:s + 512], 500 + 12000 * u[s] ** 2), 400)
sfx.place(rz / np.max(np.abs(rz)) * u ** 2.5, fr(HIT) + 0.1, 0.3)
sfx.place(boom(3.5, 70, 24, 1.3), fr(BETA), 1.15)
sfx.place(bell([92.5, 185.0, 220.0, 277.18, 369.99, 554.37, 739.99], 3.5, 0.8), fr(BETA), 0.38)
sfx.place(boom(3.0, 62, 24, 1.3), fr(END), 0.85)
sfx.place(bell([185.0, 220.0, 277.18, 369.99, 554.37], 2.4, 1.1), fr(END), 0.3)

# ── master ──
def reverb(x, seconds=1.4, seed=5):
    n = int(seconds * SR); ir = lp(noise(n, seed) * np.exp(-np.arange(n) / SR * 5.0), 7000); ir /= np.sqrt(np.sum(ir ** 2))
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    return np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]
# sidechain pump: cowbell + sfx tails duck under every kick-driven 808 hit (classic TikTok/phonk feel)
duck = np.ones(N)
for at, _ in hits:
    i = int(at * SR); n = min(int(0.2 * SR), N - i)
    duck[i:i + n] = np.minimum(duck[i:i + n], 0.45 + 0.55 * (np.arange(n) / n) ** 0.6)
gate = np.ones(N)
gate[int(fr(BLACK) * SR):int(fr(HIT) * SR)] = 0                 # dead silence on the black frame
mixL = drums.L + bass.L + (cow.L + 0.25 * reverb(cow.L, seed=3)) * duck + sfx.L + 0.25 * reverb(sfx.L, seed=6)
mixR = drums.R + bass.R + (cow.R + 0.25 * reverb(cow.R, seed=4)) * duck + sfx.R + 0.25 * reverb(sfx.R, seed=7)
mixL, mixR = hp(mixL, 28) * gate, hp(mixR, 28) * gate
fade = np.interp(t, [0, 0.002, DUR - 1.0, DUR], [0, 1, 1, 0])
L, R = np.tanh(mixL * fade * 1.5), np.tanh(mixR * fade * 1.5)
# loudness: aim for about -14 LUFS (TikTok normalises there), peaks below -1 dBFS
g = 10 ** (-1.2 / 20) / max(np.max(np.abs(L)), np.max(np.abs(R))) * 10 ** (-3.8 / 20)
os.makedirs(OUT, exist_ok=True)
path = os.path.join(OUT, "hook3.wav")
with wave.open(path, "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((np.clip(np.stack([L * g, R * g], 1), -1, 1) * 32767).astype("<i2").tobytes())
print("wrote", os.path.abspath(path))
