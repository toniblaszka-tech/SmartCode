"""Synthesises the SmartCode product-film soundtrack from scratch (NumPy only; no samples, no third-party audio).

Music: a calm, minimal bed — sub drone, evolving pads following a slow chord progression, a soft plucked arpeggio
       (enters in scene 2, thins out for the security scene, opens up for Windows + finale).
SFX:   particle shimmer, whooshes on scene changes, data chirps for packets, UI taps, server hum and fan air,
       an approval chime, and the final logo hit.
Event frames are 60 fps and mirror src/Film.tsx / the scene files.
Writes public/audio/soundtrack.wav (mix), public/audio/music.wav and public/audio/sfx.wav (stems); 48 kHz 16-bit stereo.
"""
import os
import wave
import numpy as np
from scipy.signal import lfilter

SR = 48000
FPS = 60.0
# SPEED > 1 plays the story timeline faster (German cut: SPEED=1.09375 → 96 s); SUFFIX names the output files.
SPEED = float(os.environ.get("SPEED", "1"))
SUFFIX = os.environ.get("SUFFIX", "")
DUR = 6300 / FPS / SPEED
N = int(SR * DUR)
t = np.arange(N) / SR
OUT = os.path.join(os.path.dirname(__file__), "..", "public", "audio")

# scene starts (frames)
S = dict(s01=0, s02=480, s03=1200, s04=1920, s05=2640, s06=3300, s07=3900, s08=4500, s09=5040, s10=5820)


def sec(frame):
    return frame / FPS / SPEED


class Bus:
    def __init__(self):
        self.L = np.zeros(N)
        self.R = np.zeros(N)

    def place(self, sig, at_s, gain=1.0, pan=0.0):
        i = int(at_s * SR)
        if i >= N:
            return
        if i < 0:
            sig, i = sig[-i:], 0
        sig = sig[: N - i]
        a = (pan + 1) * np.pi / 4
        self.L[i:i + len(sig)] += sig * gain * np.cos(a)
        self.R[i:i + len(sig)] += sig * gain * np.sin(a)


def lp(x, fc):
    a = np.exp(-2 * np.pi * fc / SR)
    return lfilter([1 - a], [1, -a], x)


def lp_var(x, fc):
    """time-varying one-pole low-pass, processed in blocks"""
    fc = np.broadcast_to(np.asarray(fc, float), x.shape)
    y = np.empty_like(x)
    zi = np.zeros(1)
    B = 256
    for s in range(0, len(x), B):
        a = np.exp(-2 * np.pi * fc[s] / SR)
        y[s:s + B], zi = lfilter([1 - a], [1, -a], x[s:s + B], zi=zi * 1.0)
    return y


def noise(n, seed):
    return np.random.default_rng(seed).standard_normal(n)


def bandnoise_var(dur, f_lo, f_hi, seed):
    n = int(dur * SR)
    x = noise(n, seed)
    return lp_var(x, f_hi) - lp_var(x, f_lo)


def whoosh(dur=1.0, peak=0.6, f0=250, f1=6000, seed=1):
    n = int(dur * SR)
    u = np.linspace(0, 1, n)
    shape = np.where(u < peak, (u / peak) ** 2.2, ((1 - u) / (1 - peak)) ** 1.7)
    fc = f0 * (f1 / f0) ** np.where(u < peak, u / peak, 1 - (u - peak) / (1 - peak) * 0.6)
    x = bandnoise_var(dur, fc * 0.35, fc, seed)
    return x / (np.max(np.abs(x)) + 1e-9) * shape


def bass_hit(dur=2.0, f0=70, f1=32):
    n = int(dur * SR)
    tt = np.arange(n) / SR
    f = f1 + (f0 - f1) * np.exp(-tt * 9)
    e = (1 - np.exp(-tt * 300)) * np.exp(-tt * 2.4)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * e


def blip(freq=880, dur=0.22, bright=0.25, decay=18):
    n = int(dur * SR)
    tt = np.arange(n) / SR
    e = (1 - np.exp(-tt * 900)) * np.exp(-tt * decay)
    return (np.sin(2 * np.pi * freq * tt) + bright * np.sin(2 * np.pi * freq * 2.01 * tt)) * e


def chirp(f0=1800, f1=3200, dur=0.07):
    n = int(dur * SR)
    tt = np.arange(n) / SR
    f = np.linspace(f0, f1, n)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.sin(np.pi * np.linspace(0, 1, n)) ** 2


def tap(seed=3):
    n = int(0.04 * SR)
    tt = np.arange(n) / SR
    return np.sin(2 * np.pi * 2300 * tt) * np.exp(-tt * 160) + noise(n, seed) * np.exp(-tt * 450) * 0.3


def bell(freqs, dur=5.0, decay=0.8):
    n = int(dur * SR)
    tt = np.arange(n) / SR
    out = np.zeros(n)
    for k, f in enumerate(freqs):
        for r, a, d in [(1, 1, 1), (2.0, 0.33, 1.7), (2.76, 0.16, 2.6), (5.4, 0.05, 4.0)]:
            out += a * np.sin(2 * np.pi * f * r * tt + k) * np.exp(-tt * decay * d)
    return out * (1 - np.exp(-tt * 60)) / len(freqs)


def riser(dur=1.8, f0=300, f1=7000, seed=9):
    n = int(dur * SR)
    u = np.linspace(0, 1, n)
    fc = f0 * (f1 / f0) ** (u ** 1.5)
    x = bandnoise_var(dur, fc * 0.5, fc, seed)
    return x / (np.max(np.abs(x)) + 1e-9) * u ** 2.4


def shimmer(dur, seed):
    """sparkling granular dust for the particle intro"""
    n = int(dur * SR)
    out = np.zeros(n)
    rng = np.random.default_rng(seed)
    for _ in range(int(dur * 22)):
        f = rng.choice([1760, 2093, 2349.3, 2637, 3136, 3520])
        g = blip(f * (1 + rng.normal(0, 0.002)), 0.5, 0.0, decay=9) * rng.uniform(0.2, 1.0)
        i = int(rng.uniform(0, n - len(g)))
        out[i:i + len(g)] += g
    return out


music, sfx = Bus(), Bus()

# ───────────────────────────── MUSIC ─────────────────────────────
# chord progression (A minor colour): Am – F – C – G, ~6.0 s per chord; root frequencies of pads
def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)

CHORDS = [[57, 60, 64, 69], [53, 57, 60, 65], [48, 55, 60, 64], [55, 59, 62, 67]]  # Am F C G (MIDI)
BAR = 6.0

pad = np.zeros(N)
for ci in range(int(DUR / BAR) + 1):
    ch = CHORDS[ci % 4]
    st = ci * BAR
    seg_n = int((BAR + 2.5) * SR)
    tt = np.arange(seg_n) / SR
    env = np.clip(tt / 1.8, 0, 1) * np.clip((BAR + 2.5 - tt) / 2.4, 0, 1)
    seg = np.zeros(seg_n)
    for k, m in enumerate(ch):
        f = hz(m)
        for det in (-0.12, 0.0, 0.13):
            seg += np.sin(2 * np.pi * f * (1 + det / 100) * tt + k + det) * (0.9 if det == 0 else 0.5)
        seg += 0.18 * np.sin(2 * np.pi * f * 2 * tt + k)
    seg = lp(seg, 1600) * env
    i = int(st * SR)
    m_ = min(seg_n, N - i)
    if m_ > 0:
        pad[i:i + m_] += seg[:m_]
pad /= np.max(np.abs(pad)) + 1e-9

# sub drone following chord roots
sub = np.zeros(N)
roots = np.array([hz(CHORDS[int(x // BAR) % 4][0] - 24) for x in t])
sub = np.sin(2 * np.pi * np.cumsum(lp(roots, 2)) / SR)

# soft pluck arpeggio (eighths at 100 BPM => 0.3 s)
arp = np.zeros(N)
STEP = 0.3
pattern = [0, 2, 1, 3, 2, 1, 3, 2]
k = 0
x = sec(S["s02"]) + 0.2
while x < DUR - 1.5:
    ch = CHORDS[int(x // BAR) % 4]
    m = ch[pattern[k % 8]] + 12
    g = blip(hz(m), 0.9, 0.18, decay=6.5)
    g = lp(g, 3200)
    i = int(x * SR)
    arp[i:i + len(g)] += g[: max(0, N - i)] * (0.9 if k % 2 == 0 else 0.6)
    k += 1
    x += STEP

# arrangement envelopes (seconds)
def curve(points):
    xs, ys = zip(*points)
    return np.interp(t, xs, ys)

s = {k_: sec(v) for k_, v in S.items()}
pad_env = curve([(0, 0), (3, 0.5), (8, 0.7), (s["s08"], 0.7), (s["s08"] + 1, 0.55), (s["s09"], 0.6), (s["s10"], 0.85), (DUR - 3, 0.7), (DUR, 0)])
sub_env = curve([(0, 0), (6, 0.35), (s["s03"], 0.5), (s["s08"], 0.5), (s["s08"] + 1, 0.3), (s["s09"] + 2, 0.55), (DUR - 2.5, 0.5), (DUR, 0)])
arp_env = curve([(0, 0), (s["s02"], 0), (s["s02"] + 3, 0.5), (s["s04"], 0.65), (s["s07"], 0.8), (s["s08"], 0.8), (s["s08"] + 1.5, 0.3),
                 (s["s09"], 0.35), (s["s09"] + 5, 0.75), (s["s10"], 0.75), (s["s10"] + 3, 0.0), (DUR, 0)])
music.L += 0.2 * pad * pad_env + 0.16 * sub * sub_env + 0.09 * arp * arp_env
music.R += 0.2 * np.roll(pad, 600) * pad_env + 0.16 * sub * sub_env + 0.09 * np.roll(arp, 900) * arp_env

# ───────────────────────────── SFX ─────────────────────────────
# Scene 1: shimmer of particles, swell, logo settle, phone turn, dive
sfx.place(shimmer(3.6, 1), 0.2, 0.09, -0.2)
sfx.place(shimmer(3.6, 2), 0.3, 0.09, 0.2)
sfx.place(riser(2.6, 250, 5000, 11), sec(110), 0.10)
sfx.place(bass_hit(2.6, 55, 30), sec(176), 0.45)
sfx.place(bell([220.0, 277.18, 329.63, 440.0], 5, 0.8), sec(176), 0.22)
sfx.place(whoosh(1.2, 0.6, 200, 4000, 3), sec(296) - 0.2, 0.18, 0.4)
sfx.place(riser(1.4, 400, 9000, 12), sec(396), 0.16)

# scene transitions
for i, name in enumerate(["s02", "s03", "s04", "s05", "s06", "s07", "s08", "s09", "s10"]):
    fr = S[name]
    sfx.place(whoosh(1.0, 0.62, 220, 7000, 30 + i), sec(fr) - 0.62, 0.30, -0.4 + 0.1 * i)
    sfx.place(bass_hit(1.6, 70, 36), sec(fr) + 0.05, 0.32)

# Scene 2: network packets, taps, typing, check, models
b = S["s02"]
for j in range(26):
    sfx.place(chirp(1600 + 90 * (j % 7), 2600 + 120 * (j % 5)), sec(b + 40) + j * 0.17, 0.035, -0.7 + 0.054 * j)
for lf in [316, 436, 496, 578, 652]:
    sfx.place(tap(lf), sec(b + lf), 0.22, 0.25)
for j in range(14):
    sfx.place(tap(100 + j) * 0.5, sec(b + 380) + j * 0.05, 0.06, 0.25)
sfx.place(blip(1318.5, 0.4, 0.2), sec(b + 546), 0.12, 0.25)
for j in range(5):
    sfx.place(blip(1760 + 196 * j, 0.14, 0.0), sec(b + 584) + j * 0.1, 0.04, 0.25)

# Scene 3: prompt typing, packet into engine, step ticks, routing
b = S["s03"]
for j in range(24):
    sfx.place(tap(200 + j) * 0.5, sec(b + 26) + j * 0.055, 0.05)
sfx.place(whoosh(0.5, 0.4, 600, 5000, 50), sec(b + 112), 0.16)
sfx.place(bass_hit(1.4, 90, 45), sec(b + 138), 0.22)
for j in range(8):
    sfx.place(blip([659.25, 739.99, 880.0, 987.77][j % 4] * (1 + (j // 4)), 0.2, 0.1), sec(b + 120 + j * 34), 0.07, -0.3)
for j in range(5):
    sfx.place(chirp(2000, 3400), sec(b + 412 + j * 22), 0.06, 0.4)

# Scene 4: delegation + results
b = S["s04"]
for j in range(7):
    sfx.place(chirp(1500 + 120 * j, 2800 + 120 * j), sec(b + 70 + j * 16), 0.06, -0.6 + 0.2 * j)
    sfx.place(blip(880 * 2 ** (j / 12 * 2), 0.18, 0.0), sec(b + 70 + j * 16 + 150 + (j % 3) * 18 + 34), 0.05, 0.6 - 0.2 * j)
sfx.place(bell([440.0, 554.37, 659.25], 2.5, 1.5), sec(b + 360), 0.1)
sfx.place(whoosh(0.9, 0.6, 250, 4000, 55), sec(b + 410), 0.16, 0.4)

# Scene 5: app closes, server hum, notification
b = S["s05"]
sfx.place(whoosh(0.4, 0.3, 1500, 300, 60), sec(b + 150), 0.16, -0.4)
hum_n = int((sec(S["s07"]) - sec(b + 60)) * SR)
ht = np.arange(hum_n) / SR
hum = (0.6 * np.sin(2 * np.pi * 60 * ht) + 0.3 * np.sin(2 * np.pi * 120 * ht) + 0.12 * np.sin(2 * np.pi * 180 * ht))
fan = lp(noise(hum_n, 61), 700) - lp(noise(hum_n, 61), 120)
fan = lp(lp(fan, 600), 900)
fan /= np.max(np.abs(fan))
hum_env = np.interp(ht, [0, 1.5, hum_n / SR - 1.5, hum_n / SR], [0, 1, 1, 0])
sfx.place((hum * 0.5 + fan * 0.9) * hum_env, sec(b + 60), 0.06, 0.3)
for j in range(10):
    sfx.place(chirp(2200, 1600, 0.05), sec(b + 220) + j * 0.45, 0.03, 0.4)
sfx.place(blip(1046.5, 0.5, 0.2), sec(b + 520), 0.12, -0.4)
sfx.place(blip(1318.5, 0.6, 0.2), sec(b + 528), 0.12, -0.4)

# Scene 6: connect, approval sheet, allow
b = S["s06"]
for j in range(26):
    sfx.place(tap(300 + j) * 0.5, sec(b + 40) + j * 0.035, 0.04, -0.3)
sfx.place(tap(400), sec(b + 150), 0.22, -0.3)
sfx.place(blip(1318.5, 0.4, 0.2), sec(b + 194), 0.1, 0.3)
sfx.place(whoosh(0.5, 0.5, 700, 4000, 65), sec(b + 330), 0.12, -0.3)
sfx.place(tap(401), sec(b + 468), 0.24, -0.3)
sfx.place(bell([659.25, 987.77], 1.6, 2.2), sec(b + 474), 0.10, 0.2)

# Scene 7: tile groups
b = S["s07"]
for g, at in enumerate([20, 210, 400]):
    for j in range(3):
        sfx.place(blip([523.25, 659.25, 783.99][j] * 2 ** (g * 2 / 12), 0.3, 0.25), sec(b + at) + j * 0.09, 0.07, [-0.5, 0, 0.5][j])
    sfx.place(whoosh(0.6, 0.5, 400, 5000, 70 + g), sec(b + at) - 0.25, 0.10)

# Scene 8: privacy lines, Face ID toggle
b = S["s08"]
for j in range(5):
    sfx.place(blip(880, 0.12, 0.0), sec(b + 40) + j * 0.47, 0.035, -0.4)
sfx.place(tap(500), sec(b + 300), 0.18, -0.4)
sfx.place(blip(1567.98, 0.3, 0.1), sec(b + 306), 0.06, -0.4)

# Scene 9: pull back, monitor rises, data stream, network
b = S["s09"]
sfx.place(whoosh(2.4, 0.5, 120, 2500, 80), sec(b + 110), 0.2)
sfx.place(bass_hit(2.2, 50, 30), sec(b + 220), 0.3)
for j in range(16):
    sfx.place(chirp(1400 + 80 * j, 2400 + 80 * j, 0.06), sec(b + 300) + j * 0.09, 0.05, -0.6 + 0.08 * j)
sfx.place(bell([659.25, 880.0], 1.8, 1.8), sec(b + 388), 0.08, 0.4)
sfx.place(riser(1.8, 300, 6000, 81), sec(b + 528) - 1.0, 0.1)
sfx.place(bell([220.0, 329.63, 440.0, 554.37], 4, 0.9), sec(b + 528), 0.16)

# Scene 10: constellation collapse → logo hit
b = S["s10"]
sfx.place(shimmer(2.4, 9), sec(b + 10), 0.06)
sfx.place(riser(2.2, 250, 9000, 90), sec(b + 200) - 2.2, 0.16, -0.15)
sfx.place(riser(2.2, 280, 9200, 91), sec(b + 200) - 2.2, 0.16, 0.15)
sfx.place(bass_hit(4.0, 58, 27), sec(b + 200), 0.85)
sfx.place(bell([110.0, 220.0, 277.18, 329.63, 440.0, 659.25], 5.5, 0.6), sec(b + 200), 0.34)
sfx.place(whoosh(0.9, 0.5, 300, 4000, 92), sec(b + 250), 0.1, 0.5)


# ───────────────────────────── MASTER ─────────────────────────────
def reverb(x, seconds=2.8, seed=5):
    n = int(seconds * SR)
    tt = np.arange(n) / SR
    ir = lp(noise(n, seed) * np.exp(-tt * 3.0), 5000)
    ir /= np.sqrt(np.sum(ir ** 2))
    size = 1 << int(np.ceil(np.log2(len(x) + n)))
    return np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)[: len(x)]


def finish(L, R, wet=0.3):
    L = L + wet * reverb(L, seed=5)
    R = R + wet * reverb(R, seed=6)
    L, R = L - lp(L, 25), R - lp(R, 25)
    fade = np.interp(t, [0, 0.01, DUR - 1.2, DUR], [0, 1, 1, 0])
    return L * fade, R * fade


mL, mR = finish(music.L, music.R, 0.35)
fL, fR = finish(sfx.L, sfx.R, 0.25)
xL, xR = np.tanh((mL + fL) * 1.15), np.tanh((mR + fR) * 1.15)
g = 10 ** (-1 / 20) / max(np.max(np.abs(xL)), np.max(np.abs(xR)))


def write(name, L, R, gain):
    pcm = (np.clip(np.stack([L * gain, R * gain], axis=1), -1, 1) * 32767).astype("<i2")
    path = os.path.join(OUT, name)
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())
    print("wrote", os.path.abspath(path))


os.makedirs(OUT, exist_ok=True)
write(f"soundtrack{SUFFIX}.wav", xL, xR, g)
write(f"music{SUFFIX}.wav", mL, mR, g)
write(f"sfx{SUFFIX}.wav", fL, fR, g)
