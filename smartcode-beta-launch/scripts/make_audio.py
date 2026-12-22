"""Synthesises the SmartCode product-film soundtrack from scratch (NumPy only; no samples, no third-party audio).

Music: a calm, minimal bed — sub drone, evolving pads following a slow chord progression, a soft plucked arpeggio
       (enters in scene 2, thins out for the security scene, opens up for Windows + finale).
SFX:   particle shimmer, whooshes on scene changes, data chirps for packets, UI taps, server hum and fan air,
       an approval chime, and the final logo hit.
Event frames are 60 fps and mirror src/Film.tsx / the scene files.
SmartCode Beta launch soundtrack (65 s), fully synthesised — no samples, no third-party material.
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
CUT = os.environ.get("CUT", "")  # "30" → 30 s cut, timing from src/cut30.json
DUR = 3900 / FPS / SPEED
OUT = os.path.join(os.path.dirname(__file__), "..", "public", "audio")

# scene starts (frames)
S = dict(b1=0, b2=420, b3=900, b4=1440, b5=2100, b6=2700, b7=3120, b8=3420)
# key moments inside scene 5 (frames): screen to black, "THE WAIT IS OVER.", "SMARTCODE BETA"
BLACK, HIT, BETA = 2100 + 292, 2100 + 340, 2100 + 458


def sec(frame):
    return frame / FPS / SPEED


if CUT == "30":
    # Map story frames to the 30 s cut: each scene starts at story frame `off` and plays at `speed`.
    # Events that fall before a scene's cut-in are dropped (NaN), Bus.place skips them.
    import json
    _cut = json.load(open(os.path.join(os.path.dirname(__file__), "..", "src", "cut30.json")))["scenes"]
    _at, CUTMAP = 0, {}
    for c in _cut:
        ln = round((c["dur"] - c["off"]) / c["speed"])
        CUTMAP[c["id"]] = (_at, c["off"], c["speed"], ln)
        _at += ln
    DUR = _at / FPS
    _story = S.copy()

    def sec(frame):  # noqa: F811
        name = max((k for k in _story if _story[k] <= frame), key=lambda k: _story[k])
        at, off, sp, ln = CUTMAP[name]
        local = frame - _story[name]
        if local < off - 1:
            return float("nan")
        return (at + (local - off) / sp) / FPS

    def scene_start(name):
        return CUTMAP[name][0] / FPS
    SUFFIX = SUFFIX or "_30"
else:
    def scene_start(name):
        return sec(S[name])


N = int(SR * DUR)
t = np.arange(N) / SR


class Bus:
    def __init__(self):
        self.L = np.zeros(N)
        self.R = np.zeros(N)

    def place(self, sig, at_s, gain=1.0, pan=0.0):
        if at_s != at_s:  # NaN: event cut away in the 30 s version
            return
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
def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)

# Am – F – C – G, 4.8 s per chord (2 bars at 100 BPM)
CHORDS = [[57, 60, 64, 69], [53, 57, 60, 65], [48, 55, 60, 64], [55, 59, 62, 67]]
BAR = 4.8
BEAT = 0.6

def pad_layer(bright):
    out = np.zeros(N)
    for ci in range(int(DUR / BAR) + 1):
        ch = CHORDS[ci % 4]
        st = ci * BAR
        seg_n = int((BAR + 2.5) * SR)
        tt = np.arange(seg_n) / SR
        env = np.clip(tt / 1.5, 0, 1) * np.clip((BAR + 2.5 - tt) / 2.4, 0, 1)
        seg = np.zeros(seg_n)
        for k, m in enumerate(ch):
            f = hz(m)
            for det in (-0.12, 0.0, 0.13):
                seg += np.sin(2 * np.pi * f * (1 + det / 100) * tt + k + det) * (0.9 if det == 0 else 0.5)
            seg += bright * np.sin(2 * np.pi * f * 2 * tt + k) + bright * 0.5 * np.sin(2 * np.pi * f * 3 * tt + k)
        seg = lp(seg, 1400 + 2600 * bright) * env
        i = int(st * SR)
        m_ = min(seg_n, N - i)
        if m_ > 0:
            out[i:i + m_] += seg[:m_]
    return out / (np.max(np.abs(out)) + 1e-9)

pad = pad_layer(0.18)
pad_hi = pad_layer(0.6)
roots = np.array([hz(CHORDS[int(x // BAR) % 4][0] - 24) for x in t])
sub = np.sin(2 * np.pi * np.cumsum(lp(roots, 2)) / SR)

def sequence(step, start, end, make):
    out = np.zeros(N)
    x, k = start, 0
    while x < end:
        g = make(k, x)
        i = int(x * SR)
        m_ = min(len(g), N - i)
        if m_ > 0:
            out[i:i + m_] += g[:m_]
        x += step
        k += 1
    return out

s = {k_: scene_start(k_) for k_ in S}
tBLACK, tHIT, tBETA = sec(BLACK), sec(HIT), sec(BETA)

pattern = [0, 2, 1, 3, 2, 1, 3, 2]
arp = sequence(0.3, s["b2"] + 0.1, DUR - 1.5, lambda k, x: lp(blip(hz(CHORDS[int(x // BAR) % 4][pattern[k % 8]] + 12), 0.9, 0.18, decay=6.5), 3200) * (0.9 if k % 2 == 0 else 0.6))
kick = sequence(BEAT, s["b3"], DUR, lambda k, x: bass_hit(0.45, 120, 45) * (1.0 if k % 4 == 0 else 0.75))
hat = sequence(BEAT / 2, s["b4"], DUR, lambda k, x: (noise(int(0.05 * SR), 300 + k) - lp(noise(int(0.05 * SR), 300 + k), 6000)) * np.exp(-np.arange(int(0.05 * SR)) / SR * 90) * (1.0 if k % 2 else 0.55))

def curve(points):
    xs, ys = zip(*points)
    return np.interp(t, xs, ys)

gap = lambda v: [(tBLACK - 0.05, v), (tBLACK, 0), (tBETA - 0.02, 0)]  # silence between black and the beta impact
pad_env = curve([(0, 0), (2, 0.45), (s["b3"], 0.6), (s["b5"], 0.7), (tBLACK - 1, 0.85)] + gap(0.85) + [(tBETA, 1.0), (s["b6"], 0.8), (s["b7"], 0.7), (s["b8"], 0.85), (DUR - 2.5, 0.6), (DUR, 0)])
hi_env = curve([(0, 0), (s["b4"], 0), (s["b5"], 0.3), (tBLACK - 0.5, 0.55)] + gap(0.55) + [(tBETA, 0.9), (tBETA + 4 if CUT != "30" else min(tBETA + 4, s["b6"] - 0.3), 0.5), (s["b6"], 0.35), (s["b8"], 0.4), (DUR - 2, 0), (DUR, 0)])
sub_env = curve([(0, 0), (4, 0.3), (s["b3"], 0.45), (tBLACK - 0.1, 0.6)] + gap(0.6) + [(tBETA, 0.75), (s["b6"], 0.5), (DUR - 2.5, 0.45), (DUR, 0)])
arp_env = curve([(0, 0), (s["b2"], 0), (s["b2"] + 2, 0.45), (s["b3"], 0.6), (s["b4"], 0.8), (tBLACK - 0.1, 0.9)] + gap(0.9) + [(tBETA + 1.5, 0), (s["b6"], 0.6), (s["b8"], 0.6), (s["b8"] + 3, 0), (DUR, 0)])
kick_env = curve([(0, 0), (s["b3"], 0.25), (s["b4"], 0.55), (s["b5"], 0.7), (s["b5"] + 2.5, 0.0), (tBETA, 0), (tBETA + 0.01, 0.8), (s["b6"], 0.45), (s["b7"], 0.4), (s["b8"], 0), (DUR, 0)])
hat_env = curve([(0, 0), (s["b4"], 0.35), (s["b5"], 0.45), (s["b5"] + 2, 0), (tBETA + 0.6, 0), (tBETA + 1, 0.4), (s["b6"], 0.25), (s["b8"], 0), (DUR, 0)])

mono = 0.16 * sub * sub_env + 0.16 * kick * kick_env
music.L += 0.19 * pad * pad_env + 0.07 * pad_hi * hi_env + 0.085 * arp * arp_env + 0.03 * hat * hat_env + mono
music.R += 0.19 * np.roll(pad, 600) * pad_env + 0.07 * np.roll(pad_hi, 400) * hi_env + 0.085 * np.roll(arp, 900) * arp_env + 0.03 * np.roll(hat, 300) * hat_env + mono

# ───────────────────────────── SFX ─────────────────────────────
# 1 · particles gather, logo settles
sfx.place(shimmer(4.2, 1), 0.2, 0.09, -0.2)
sfx.place(shimmer(4.2, 2), 0.3, 0.09, 0.2)
sfx.place(riser(2.8, 250, 5000, 11), sec(190) - 2.6, 0.10)
sfx.place(bass_hit(2.6, 55, 30), sec(190), 0.45)
sfx.place(bell([220.0, 277.18, 329.63, 440.0], 5, 0.8), sec(190), 0.2)

# scene transitions: whoosh + low impact
for i, name in enumerate(["b2", "b3", "b4", "b6", "b7", "b8"]):
    sfx.place(whoosh(1.0, 0.62, 220, 7000, 30 + i), s[name] - 0.62, 0.28, -0.4 + 0.15 * i)
    sfx.place(bass_hit(1.4, 70, 36), s[name] + 0.05, 0.28)

# 2 · phone rises, UI elements lift off
b = S["b2"]
sfx.place(whoosh(1.6, 0.6, 150, 3000, 40), s["b2"], 0.16)
for j, at in enumerate([96, 130, 214, 318]):
    sfx.place(whoosh(0.5, 0.35, 800, 6000, 41 + j), sec(b + at), 0.08, [-0.6, 0.6, -0.6, 0.6][j])
    sfx.place(blip([1318.5, 1567.98, 1174.66, 1760.0][j], 0.25, 0.2), sec(b + at + 20), 0.05, [-0.6, 0.6, -0.6, 0.6][j])
for lf in [70, 175, 290]:
    sfx.place(tap(lf), sec(b + lf), 0.15, 0.1)

# 3 · providers dock (data chirps), engine, agents
b = S["b3"]
for j in range(10):
    sfx.place(chirp(1500 + 110 * j, 2700 + 110 * j), sec(b + 70 + j * 9), 0.05, -0.8 + 0.17 * j)
for j in range(24):
    sfx.place(chirp(2200, 3000, 0.04), sec(b + 150) + j * 0.11, 0.02, -0.5 + 0.04 * j)
for j in range(5):
    sfx.place(blip([659.25, 739.99, 880.0, 987.77, 1174.66][j], 0.2, 0.1), sec(b + 60 + j * 42), 0.06, 0.0)
sfx.place(whoosh(0.8, 0.5, 300, 5000, 48), sec(b + 260), 0.14)
for j in range(7):
    sfx.place(chirp(1500 + 120 * j, 2800 + 120 * j), sec(b + 292 + 40 + j * 10), 0.05, -0.6 + 0.2 * j)
    sfx.place(blip(880 * 2 ** (j / 6), 0.18, 0.0), sec(b + 292 + 40 + j * 10 + 26 + 70 + (j % 3) * 12 + 24), 0.045, 0.6 - 0.2 * j)

# 4 · flight past the feature modules
b = S["b4"]
for j in range(11):
    at = sec(b + 34 + j * 54) + 0.15
    sfx.place(whoosh(0.7, 0.55, 300, 6500, 70 + j), at, 0.13, -0.5 if j % 2 == 0 else 0.5)
    sfx.place(blip([523.25, 587.33, 659.25, 783.99][j % 4] * 2, 0.25, 0.2), at + 0.45, 0.04, -0.3 if j % 2 == 0 else 0.3)

# 5 · convergence → black → announcement
b = S["b5"]
sfx.place(shimmer(2.0, 9), sec(b + 10), 0.06)
sfx.place(riser(2.0, 250, 9000, 90), sec(b + 170) - 2.0, 0.16, -0.15)
sfx.place(riser(2.0, 280, 9200, 91), sec(b + 170) - 2.0, 0.16, 0.15)
sfx.place(bass_hit(3.0, 58, 27), sec(b + 170), 0.55)
sfx.place(bell([110.0, 220.0, 329.63, 440.0], 3.0, 0.9), sec(b + 170), 0.2)
sfx.place(whoosh(0.5, 0.8, 4000, 200, 93), tBLACK - 0.35, 0.14)          # suck-out into black
sfx.place(bass_hit(3.5, 48, 26), tHIT, 0.8)                               # "THE WAIT IS OVER."
sfx.place(bell([55.0, 110.0, 164.81], 3.0, 0.7), tHIT, 0.25)
sfx.place(riser(1.6, 300, 8000, 94), tBETA - 1.6, 0.2, -0.1)
sfx.place(riser(1.6, 320, 8200, 95), tBETA - 1.6, 0.2, 0.1)
sfx.place(bass_hit(4.5, 60, 25), tBETA, 1.0)                              # "SMARTCODE BETA" — the peak
sfx.place(bell([110.0, 220.0, 277.18, 329.63, 440.0, 659.25, 880.0], 6.0, 0.5), tBETA, 0.38)
sfx.place(whoosh(1.4, 0.15, 6000, 300, 96), tBETA, 0.16)
sfx.place(bell([880.0, 1318.5], 2.0, 1.6), sec(BETA + 46), 0.08)          # "NOW OPEN."

# 6 · beta badge, loop
b = S["b6"]
sfx.place(blip(1567.98, 0.5, 0.25), sec(b + 46), 0.09, -0.3)
sfx.place(blip(2093.0, 0.5, 0.15), sec(b + 52), 0.06, -0.3)
for j in range(4):
    sfx.place(blip([659.25, 783.99, 880.0, 1046.5][j], 0.35, 0.2), sec(b + 70 + j * 26), 0.07, [0.2, 0.5, 0.2, -0.1][j])
for j in range(12):
    sfx.place(chirp(1900, 2600, 0.04), sec(b + 200) + j * 0.33, 0.02, -0.2)

# 7 · pull back, monitor, data stream
b = S["b7"]
sfx.place(whoosh(1.8, 0.5, 120, 2500, 80), sec(b + 24), 0.18)
sfx.place(bass_hit(1.8, 50, 30), sec(b + 110), 0.25)
for j in range(14):
    sfx.place(chirp(1400 + 80 * j, 2400 + 80 * j, 0.05), sec(b + 120) + j * 0.08, 0.04, -0.6 + 0.09 * j)
sfx.place(bell([659.25, 880.0], 1.8, 1.8), sec(b + 104), 0.08)

# 8 · final logo
b = S["b8"]
sfx.place(bass_hit(4.0, 58, 27), s["b8"] + 0.1, 0.6)
sfx.place(bell([110.0, 220.0, 277.18, 329.63, 440.0, 659.25], 6.0, 0.55), s["b8"] + 0.1, 0.3)
sfx.place(shimmer(3.0, 12), sec(b + 20), 0.05)
sfx.place(blip(1318.5, 0.6, 0.2), sec(b + 210), 0.07)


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
