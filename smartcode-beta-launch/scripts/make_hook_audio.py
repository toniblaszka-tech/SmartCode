#!/usr/bin/env python3
"""Synthesises the soundtrack of the 16 s hook trailer (NumPy/SciPy only — no samples, no third-party audio).

120 BPM: tense ticking pulse under the tool-window chaos, a suck-out into silence, the logo slam, a full drop for the
montage (kick, clap, hats, bass, arpeggio, a hit on every cut), dead silence on the black frame, the impact on
"THE WAIT IS OVER.", the peak on "SMARTCODE BETA" and a ringing end chord. Event frames mirror src/Hook.tsx.
Writes public/audio/hook.wav (48 kHz, 16-bit stereo). VARIANT=v2 → public/audio/hook2.wav for the "POV" hook
(app-switcher swipes in the intro, Windows teaser in the montage, 17.5 s).
"""
import os
import wave
import numpy as np
from scipy.signal import lfilter

SR, FPS = 48000, 60.0
VARIANT = os.environ.get("VARIANT", "v1")
V2 = VARIANT == "v2"
DUR = (1050 if V2 else 960) / FPS
N = int(SR * DUR)
t = np.arange(N) / SR
OUT = os.path.join(os.path.dirname(__file__), "..", "public", "audio")
rng = np.random.default_rng(7)

def sec(fr): return fr / FPS
# key frames (src/Hook.tsx): chaos → logo → drop → black → hit → beta → end card
SUCK, LOGO, DROP, BLACK, END = 74, 150, 240, 690, 840
CUTS = [330, 420, 510, 555, 600, 645]
if V2:   # src/hook/V2Switch.tsx: swipes every 22 frames from 10, "Or…" at 116; montage gains the Windows teaser
    SUCK, BLACK, END = 120, 780, 930
    CUTS = [330, 420, 510, 555, 600, 645, 690]
SP5 = (580 - 296) / 150
HIT, BETA, OPEN = BLACK + (340 - 296) / SP5, BLACK + (458 - 296) / SP5, BLACK + (504 - 296) / SP5
BEAT = 0.5

def lp(x, fc):
    a = np.exp(-2 * np.pi * fc / SR); return lfilter([1 - a], [1, -a], x)
def hp(x, fc): return x - lp(x, fc)
def noise(n, seed): return np.random.default_rng(seed).standard_normal(n)
def env_exp(n, k): return np.exp(-np.arange(n) / SR * k)
def hz(m): return 440.0 * 2 ** ((m - 69) / 12)

class Bus:
    def __init__(self): self.L, self.R = np.zeros(N), np.zeros(N)
    def place(self, sig, at, gain=1.0, pan=0.0):
        i = int(at * SR)
        if i >= N: return
        if i < 0: sig, i = sig[-i:], 0
        sig = sig[: N - i]; a = (pan + 1) * np.pi / 4
        self.L[i:i + len(sig)] += sig * gain * np.cos(a); self.R[i:i + len(sig)] += sig * gain * np.sin(a)

def boom(dur=2.0, f0=80, f1=30, k=2.4):
    n = int(dur * SR); tt = np.arange(n) / SR; f = f1 + (f0 - f1) * np.exp(-tt * 9)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * (1 - np.exp(-tt * 400)) * np.exp(-tt * k)
def kick(): return boom(0.4, 150, 45, 9) + 0.25 * hp(noise(int(0.4 * SR), 1), 3000) * env_exp(int(0.4 * SR), 120)
def clap(seed):
    n = int(0.25 * SR); x = hp(lp(noise(n, seed), 6000), 900)
    e = sum(env_exp(n, 60) * (np.arange(n) >= int(d * SR)) for d in (0, 0.011, 0.022)) / 3
    return x * e
def hat(seed, open_=False): n = int((0.18 if open_ else 0.05) * SR); return hp(noise(n, seed), 7000) * env_exp(n, 25 if open_ else 110)
def blip(f, dur=0.2, decay=18, bright=0.3):
    n = int(dur * SR); tt = np.arange(n) / SR
    return (np.sin(2 * np.pi * f * tt) + bright * np.sin(2 * np.pi * f * 2.01 * tt)) * (1 - np.exp(-tt * 900)) * np.exp(-tt * decay)
def whoosh(dur, seed, rev=False):
    n = int(dur * SR); u = np.linspace(0, 1, n); x = noise(n, seed)
    y = np.zeros(n); B = 512
    for s in range(0, n, B):
        fc = 300 * (9000 / 300) ** (u[s] if not rev else u[s] ** 2); y[s:s + B] = lp(x[s:s + B], fc)
    sh = u ** 2.2 if rev else np.where(u < 0.35, (u / 0.35) ** 2, ((1 - u) / 0.65) ** 1.6)
    return y / (np.max(np.abs(y)) + 1e-9) * sh
def bell(freqs, dur=4.0, decay=0.9):
    n = int(dur * SR); tt = np.arange(n) / SR; out = np.zeros(n)
    for k, f in enumerate(freqs):
        for r, a, d in [(1, 1, 1), (2.0, 0.33, 1.7), (2.76, 0.16, 2.6)]:
            out += a * np.sin(2 * np.pi * f * r * tt + k) * np.exp(-tt * decay * d)
    return out * (1 - np.exp(-tt * 60)) / len(freqs)
def saw(f, n):
    ph = np.cumsum(np.full(n, f) / SR) % 1.0; return 2 * ph - 1

music, sfx = Bus(), Bus()
CH = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]   # Am F C G, one bar (2 s) each
def chord_at(x): return CH[int(max(0, x - sec(DROP)) // 2) % 4]

# ── 1 · chaos: ticking 16th pulse, rising filter, pops for every window ──
tdrop = sec(DROP)
pulse = np.zeros(N)
for k in range(int(sec(LOGO) / 0.125)):
    at = k * 0.125; n = int(0.12 * SR); i = int(at * SR)
    fc = 300 + 2600 * (at / sec(LOGO)) ** 2
    pulse[i:i + n] += lp(saw(hz(45), n), fc) * env_exp(n, 22)
music.place(pulse, 0, 0.55)
for k in range(int(sec(SUCK) / 0.25)):
    sfx.place(hat(200 + k), k * 0.25, 0.32, 0.3 if k % 2 else -0.3)
sfx.place(boom(1.6, 90, 32), 0.0, 0.9)                       # hard open
sfx.place(hp(noise(int(0.3 * SR), 3), 1500) * env_exp(int(0.3 * SR), 18), 0.0, 0.25)
if not V2:
    for i in range(16):                                       # every window pops
        at = sec(2 + i * 2.6)
        sfx.place(blip(1200 + 90 * (i % 6), 0.12, 30), at, 0.12, -0.7 + 0.09 * i)
        sfx.place(blip(2400, 0.05, 60, 0), at + 0.13, 0.05, 0.7 - 0.09 * i)   # notification badge
else:
    sfx.place(boom(0.8, 140, 50, 5), sec(2), 0.5)             # "POV:"
    for k in range(4):                                        # app-switcher swipes + counter tick
        at = sec(10 + k * 22)
        sfx.place(whoosh(0.28, 20 + k), at - 0.04, 0.32, 0.5 if k % 2 else -0.5)
        sfx.place(blip(1600 + 200 * k, 0.08, 40, 0.1), at + 0.2, 0.12)
    sfx.place(boom(1.2, 110, 36, 3), sec(116), 0.7)           # "Or…"
sfx.place(whoosh(sec(LOGO - 6) - sec(SUCK), 11, rev=True), sec(SUCK), 0.35)  # suck-in
# 0.1 s of silence on the flash, then the slam
# ── 2 · logo slam ──
tl = sec(LOGO)
sfx.place(boom(3.0, 70, 26, 1.6), tl, 1.0)
sfx.place(bell([110.0, 220.0, 329.63, 440.0, 659.25], 3.5, 0.9), tl, 0.32)
sfx.place(hp(noise(int(0.6 * SR), 4), 2500) * env_exp(int(0.6 * SR), 8), tl, 0.12)
riser_n = int((tdrop - tl - 0.2) * SR)
u = np.linspace(0, 1, riser_n)
rz = np.zeros(riser_n); x = noise(riser_n, 5)
for s in range(0, riser_n, 512): rz[s:s + 512] = hp(lp(x[s:s + 512], 400 + 9000 * u[s] ** 2), 200)
sfx.place(rz / np.max(np.abs(rz)) * u ** 3, tl + 0.2, 0.22)
for k in range(8):                                            # snare roll into the drop
    sfx.place(clap(40 + k), tdrop - 1.0 + k * 0.125, 0.12 + 0.03 * k)

# ── 3 · drop: kick / clap / hats / bass / arpeggio, a hit on every cut ──
tb = sec(BLACK)
x = tdrop; k = 0
while x < tb - 0.01:
    music.place(kick(), x, 0.85)
    if k % 2 == 1: music.place(clap(60 + k), x, 0.35)
    for h in range(4):
        music.place(hat(300 + k * 4 + h, open_=(h == 2)), x + h * 0.125, 0.12 if h != 2 else 0.1, 0.25)
    ch = chord_at(x)
    for h in range(4):                                        # 8th/16th bass
        n = int(0.11 * SR)
        music.place(lp(saw(hz(ch[0] - 24), n), 900) * env_exp(n, 14), x + h * 0.125, 0.30)
    for h, idx in enumerate([0, 1, 2, 1]):                    # arpeggio
        music.place(lp(blip(hz(ch[idx] + 12), 0.2, 14, 0.4), 4000), x + h * 0.125, 0.09, -0.4 if h % 2 else 0.4)
    x += BEAT; k += 1
pad = np.zeros(N)
for b in range(int((tb - tdrop) / 2) + 1):
    st = tdrop + 2 * b; n = int(2.0 * SR); tt = np.arange(n) / SR
    seg = sum(saw(hz(m) * (1 + d), n) for m in chord_at(st) for d in (-0.003, 0.003))
    seg = lp(seg, 2200) * np.clip(tt / 0.05, 0, 1) * np.clip((2.0 - tt) / 0.05, 0, 1)
    i = int(st * SR); m_ = min(n, int(tb * SR) - i)
    if m_ > 0: pad[i:i + m_] += seg[:m_]
music.place(pad / (np.max(np.abs(pad)) + 1e-9), 0, 0.12)
sfx.place(boom(2.0, 95, 30, 2.2), tdrop, 0.9)                # the drop
for c in CUTS:                                                # every cut / word
    sfx.place(whoosh(0.35, 70 + c, rev=True), sec(c) - 0.35, 0.22)
    sfx.place(boom(0.7, 120, 40, 6), sec(c), 0.45)
sfx.place(whoosh(0.4, 99, rev=True), tb - 0.4, 0.3)           # suck-out into black

# ── 4 · black → impact → BETA ──
th, tB, to = sec(HIT), sec(BETA), sec(OPEN)
sfx.place(boom(2.5, 55, 26, 1.8), th, 0.95)
sfx.place(bell([55.0, 110.0, 164.81], 2.5, 0.8), th, 0.3)
rn = int((tB - th - 0.1) * SR); u = np.linspace(0, 1, rn); rz = np.zeros(rn); x = noise(rn, 8)
for s in range(0, rn, 512): rz[s:s + 512] = hp(lp(x[s:s + 512], 500 + 10000 * u[s] ** 2), 300)
sfx.place(rz / np.max(np.abs(rz)) * u ** 2.5, th + 0.1, 0.28)
sfx.place(boom(4.0, 64, 24, 1.2), tB, 1.15)                   # the peak
sfx.place(bell([110.0, 220.0, 277.18, 329.63, 440.0, 659.25, 880.0], 4.5, 0.6), tB, 0.42)
sfx.place(hp(noise(int(1.0 * SR), 9), 3000) * env_exp(int(1.0 * SR), 4), tB, 0.15)
sfx.place(bell([880.0, 1318.5], 1.5, 1.8), to, 0.1)
x = tB; k = 0                                                 # driving half-time pulse under the reveal
while x < sec(END) - 0.01:
    if k > 0: music.place(kick(), x, 0.55)
    music.place(hat(900 + k), x + 0.25, 0.08)
    x += BEAT; k += 1

# ── 5 · end card ──
te = sec(END)
sfx.place(boom(3.0, 60, 26, 1.5), te, 0.7)
end_pad = np.zeros(N)
n = int((DUR - te) * SR); tt = np.arange(n) / SR
seg = sum(np.sin(2 * np.pi * hz(m) * tt) + 0.3 * np.sin(2 * np.pi * hz(m) * 2 * tt) for m in [45, 57, 60, 64, 69, 76])
end_pad[int(te * SR):int(te * SR) + n] = seg * np.clip(tt / 0.3, 0, 1)
music.place(end_pad / np.max(np.abs(end_pad)), 0, 0.14)
sfx.place(bell([220.0, 277.18, 329.63, 440.0, 659.25], 2.0, 1.2), te + 0.1, 0.25)
sfx.place(blip(1318.5, 0.6, 6), sec(END + 12), 0.06)  # "Join the Beta." pill

# ── master ──
def reverb(x, seconds=1.8, seed=5):
    n = int(seconds * SR); ir = lp(noise(n, seed) * np.exp(-np.arange(n) / SR * 4.0), 6000); ir /= np.sqrt(np.sum(ir ** 2))
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    return np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]
gate = np.interp(t, [0, sec(LOGO - 6) - 0.001, sec(LOGO - 6), sec(LOGO) - 0.001, sec(LOGO), tb - 0.001, tb, th - 0.001, th, DUR],
                    [1, 1, 0, 0, 1, 1, 0, 0, 1, 1])           # hard silences: flash, black frame
L = (music.L + 0.22 * reverb(music.L, seed=5) + sfx.L + 0.25 * reverb(sfx.L, seed=6)) * gate
R = (music.R + 0.22 * reverb(music.R, seed=7) + sfx.R + 0.25 * reverb(sfx.R, seed=8)) * gate
L, R = hp(L, 25) * gate, hp(R, 25) * gate
fade = np.interp(t, [0, 0.003, DUR - 0.8, DUR], [0, 1, 1, 0])
L, R = np.tanh(L * fade * 1.3), np.tanh(R * fade * 1.3)
g = 10 ** (-1 / 20) / max(np.max(np.abs(L)), np.max(np.abs(R)))
os.makedirs(OUT, exist_ok=True)
path = os.path.join(OUT, "hook2.wav" if V2 else "hook.wav")
with wave.open(path, "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((np.clip(np.stack([L * g, R * g], 1), -1, 1) * 32767).astype("<i2").tobytes())
print("wrote", os.path.abspath(path))
