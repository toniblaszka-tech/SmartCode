#!/usr/bin/env python3
"""Lays a user-supplied song under hook trailer v3 ("10 things") — the song file itself is never stored in the repo.

The video is retimed from its 144 BPM grid to the song's tempo (setpts in scripts/song_cut.sh); this script builds the
matching audio: song from START seconds, a hard mute on the black frame before #10, impacts on "THE WAIT IS OVER" and
"SMARTCODE BETA", fade-out on the end card. Loudness about -14 LUFS, peak below -1 dBFS.
usage: python3 scripts/mix_song.py SONG.mp3 START_SECONDS SONG_BPM OUT.wav [v3|v4]
"""
import subprocess, sys, wave
import numpy as np
from scipy.signal import lfilter

song, start, bpm, out = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
VAR = sys.argv[5] if len(sys.argv) > 5 else "v3"
# event frames on the 144 BPM grid of src/Hook.tsx: total length, black frame (mute), "THE WAIT IS OVER", "SMARTCODE BETA"
EV = {"v3": dict(total=1700, black=1198, hit=1225, beta=1300, recap=1100),
      "v4": dict(total=3600, black=1798, hit=1825, beta=1900, recap=1700)}[VAR]
SR, K = 48000, 144.0 / bpm                         # K: video time scale (output seconds per original second)
def T(frame): return frame / 60.0 * K              # original v3 frame -> output seconds
DUR = T(EV["total"]); N = int(round(DUR * SR))
raw = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{start:.4f}", "-t", f"{DUR + 0.5:.4f}", "-i", song,
                      "-ac", "2", "-ar", str(SR), "-f", "f32le", "-"], capture_output=True, check=True).stdout
x = np.frombuffer(raw, "<f4").reshape(-1, 2)[:N].astype(np.float64)
x = np.pad(x, ((0, N - len(x)), (0, 0)))
t = np.arange(N) / SR

def lp(s, fc): a = np.exp(-2 * np.pi * fc / SR); return lfilter([1 - a], [1, -a], s)
def boom(dur, f0, f1, k):
    n = int(dur * SR); tt = np.arange(n) / SR; f = f1 + (f0 - f1) * np.exp(-tt * 9)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * (1 - np.exp(-tt * 400)) * np.exp(-tt * k)
def whoosh(dur, seed):
    n = int(dur * SR); u = np.linspace(0, 1, n); z = np.random.default_rng(seed).standard_normal(n); y = np.zeros(n)
    for s in range(0, n, 512): y[s:s + 512] = lp(z[s:s + 512], 300 * 40 ** (u[s] ** 1.5))
    return y / (np.abs(y).max() + 1e-9) * u ** 2.5
fx = np.zeros(N)
def place(sig, at, g):
    i = int(at * SR); sig = sig[: N - i]; fx[i:i + len(sig)] += sig * g

# hard mute on the black frame (v3 frames 1198-1225), with 4 ms ramps
gate = np.ones(N); a, b = int(T(EV["black"]) * SR), int(T(EV["hit"]) * SR); r = int(0.004 * SR)
gate[a:b] = 0; gate[a - r:a] = np.linspace(1, 0, r); gate[b:b + r] = np.linspace(0, 1, r)
place(whoosh(0.6, 5), T(200) - 0.6, 0.18)               # swell into the drop (#1)
place(boom(2.2, 60, 26, 1.8), T(EV["hit"]), 0.55)            # "THE WAIT IS OVER."
place(boom(2.8, 70, 24, 1.4), T(EV["beta"]), 0.45)            # "SMARTCODE BETA"
fade = np.interp(t, [0, 0.01, DUR - 1.0, DUR], [0, 1, 1, 0])

# loudness: normalise the song part to about -14 LUFS (simple K-weighting-free RMS proxy, then verified with ebur128)
mix = x * gate[:, None]
rms = np.sqrt(np.mean(mix[int(T(200) * SR):int(T(EV["recap"]) * SR)] ** 2))
mix *= 10 ** (-13.4 / 20) / (rms + 1e-12)
mix += (fx * gate)[:, None]
mix *= fade[:, None]
mix = np.tanh(mix * 1.2) / 1.2
pk = np.abs(mix).max(); lim = 10 ** (-1.0 / 20)
if pk > lim: mix *= lim / pk
with wave.open(out, "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((np.clip(mix, -1, 1) * 32767).astype("<i2").tobytes())
print(f"wrote {out}  {DUR:.3f} s  video scale {K:.5f}")
