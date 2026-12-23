#!/usr/bin/env python3
"""Mixes one ElevenLabs clip per voice line into the Beta Launch trailer, each at its own cue
(see voiceover_en.txt / voiceover_de.txt).

  python3 scripts/add_voice_scenes.py VOICE_DIR EN|DE [16x9|9x16]
  CUT=30 python3 scripts/add_voice_scenes.py VOICE_DIR EN|DE [16x9|9x16]   (30 s version, voiceover_30s_*.txt)
  CUT=hook python3 scripts/add_voice_scenes.py VOICE_DIR EN|DE [16x9|9x16] (hook trailer, voiceover_hook_*.txt, 01–10)
  CUT=hook2 python3 scripts/add_voice_scenes.py VOICE_DIR EN|DE 9x16     ("POV" hook, voiceover_hook2_*.txt, 01–10)
  CUT=hook3 python3 scripts/add_voice_scenes.py VOICE_DIR EN|DE 9x16     ("10 things" hook, voiceover_hook3_*.txt, 01–16)
  VOICE_DIR holds 01.mp3 … 09.mp3 (.wav/.m4a also work; missing lines are skipped).
  → export/SmartCode_Beta_<LANG>_<FMT>_Voice.mp4

A clip longer than its window is sped up gently (max. 8 %, pitch preserved); anything longer is reported
so the line can be regenerated more slowly or shortened. Music and SFX duck automatically under the voice.
The window 39.9–40.7 s (black screen, silence before the impact) is intentionally left free.
"""
import glob, os, subprocess, sys

# (cue in s, latest end in s) per voice line. Scene starts: 0 · 7 · 15 · 24 · 35 · 45 · 52 · 57 s, end 65 s.
CUES = [
    (0.8, 6.6),    # 01 The Beginning
    (7.6, 14.6),   # 02 Introducing SmartCode
    (15.6, 23.6),  # 03 Connected Intelligence
    (24.8, 34.4),  # 04 Discover More
    (40.8, 42.55), # 05 "The wait is over."      – with the text after the impact
    (42.8, 45.6),  # 06 "SmartCode Beta. Now open." – with the BETA reveal
    (46.0, 51.6),  # 07 Shape the Future
    (52.8, 56.7),  # 08 Windows – Coming Soon
    (58.3, 64.5),  # 09 Final Reveal
]
# 30 s cut. Scene starts: 0 · 3.4 · 6.75 · 10.1 · 14.6 · 20.1 · 23.2 · 25.5 s, end 30 s.
CUES_30 = [
    (0.4, 3.2),    # 01 The Beginning
    (3.6, 6.6),    # 02 Introducing SmartCode
    (6.9, 9.9),    # 03 Connected Intelligence
    (10.3, 14.3),  # 04 Discover More
    (16.8, 18.2),  # 05 "The wait is over."  – after the impact
    (18.4, 20.6),  # 06 "SmartCode Beta. Now open."
    (20.8, 23.2),  # 07 Shape the Future
    (23.4, 25.5),  # 08 Windows – Coming Soon
    (25.8, 29.6),  # 09 Final Reveal
]
# 16 s hook trailer (voiceover_hook_*.txt), 10 lines.
CUES_HOOK = [(0.1, 1.25), (1.3, 2.38), (2.55, 3.95), (4.05, 5.45), (5.55, 6.95), (7.05, 8.45),
             (8.55, 11.45), (11.9, 12.9), (12.95, 14.3), (14.4, 15.7)]
# 17.5 s "POV" hook (voiceover_hook2_*.txt), 10 lines.
CUES_HOOK2 = [(0.05, 1.9), (1.95, 2.4), (2.55, 3.95), (4.05, 5.45), (5.55, 6.95), (7.05, 8.45),
              (8.55, 11.45), (11.55, 12.95), (13.45, 14.4), (14.5, 17.3)]
# 28.3 s "10 things" phonk hook (voiceover_hook3_*.txt), 16 lines — items land on the bars (every 1.667 s).
CUES_HOOK3 = [(0.05, 1.6), (1.7, 3.25)] + [((200 + 100 * k) / 60 + 0.05, (300 + 100 * k) / 60 - 0.08) for k in range(9)] + \
             [(18.4, 19.9), (20.45, 21.6), (21.7, 24.1), (24.2, 25.75), (26.0, 27.9)]
CUT = os.environ.get("CUT", "")
if CUT == "hook3":
    CUES = CUES_HOOK3
elif CUT == "hook2":
    CUES = CUES_HOOK2
elif CUT == "30":
    CUES = CUES_30
elif CUT == "hook":
    CUES = CUES_HOOK
TAG = {"30": "Beta_30s", "hook": "Hook", "hook2": "Hook2_POV", "hook3": "Hook3_10Things"}.get(CUT, "Beta")
MAX_TEMPO = 1.08

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
if len(sys.argv) < 3 or sys.argv[2].upper() not in ("EN", "DE"):
    sys.exit(__doc__)
vdir, lang = sys.argv[1], sys.argv[2].upper()
fmt = sys.argv[3] if len(sys.argv) > 3 else "16x9"
src = os.environ.get("SRC", f"export/SmartCode_{TAG}_{lang}_{fmt}.mp4")
out = os.environ.get("OUT", f"export/SmartCode_{TAG}_{lang}_{fmt}_Voice.mp4")
music = os.environ.get("MUSIC", {"30": "public/audio/soundtrack_30.wav", "hook": "public/audio/hook.wav", "hook2": "public/audio/hook2.wav", "hook3": "public/audio/hook3.wav"}.get(CUT, "public/audio/soundtrack.wav"))
if not os.path.exists(music):
    script = {"hook": "scripts/make_hook_audio.py", "hook2": "scripts/make_hook_audio.py", "hook3": "scripts/make_phonk_audio.py"}.get(CUT, "scripts/make_audio.py")
    subprocess.check_call([sys.executable, script], env={**os.environ, "CUT": CUT, "VARIANT": "v2" if CUT == "hook2" else "v1"})

def dur(p):
    return float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p]).decode())

inputs, chains, labels, problems = [], [], [], []
for i, (cue, end) in enumerate(CUES, 1):
    found = sorted(f for f in glob.glob(os.path.join(vdir, f"{i:02d}.*")) if f.lower().endswith((".mp3", ".wav", ".m4a")))
    if not found:
        print(f"  Zeile {i}: keine Datei – übersprungen"); continue
    f = found[0]; d = dur(f); win = end - cue; tempo = 1.0
    if d > win:
        tempo = d / win
        if tempo > MAX_TEMPO:
            problems.append(f"Zeile {i:02d}: {d:.1f} s gesprochen, Platz {win:.1f} s")
            tempo = MAX_TEMPO
    k = len(inputs) // 2 + 2          # input 0 = video, 1 = music, voice clips from 2
    inputs += ["-i", f]
    ms = int(cue * 1000)
    tf = f",atempo={tempo:.4f}" if tempo > 1.0 else ""
    chains.append(f"[{k}:a]aresample=48000,aformat=channel_layouts=stereo{tf},adelay={ms}|{ms}[c{i}]")
    labels.append(f"[c{i}]")
    print(f"  Zeile {i}: {d:4.1f} s in {win:4.1f} s Platz" + (f"  → {tempo:.2f}× gestrafft" if tempo > 1 else "  ✓"))
if not labels:
    sys.exit(f"Keine Sprachdateien gefunden (erwartet 01.mp3 … {len(CUES):02d}.mp3).")

fc = ";".join(chains) + ";" + "".join(labels) + f"amix=inputs={len(labels)}:duration=longest:normalize=0,apad," \
     "loudnorm=I=-16:TP=-2:LRA=7,asplit=2[v][vk];[1:a]volume=4.5dB[bed];" \
     "[bed][vk]sidechaincompress=threshold=0.03:ratio=6:attack=40:release=450:makeup=1[ducked];" \
     "[ducked][v]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.89:level=false[a]"
subprocess.check_call(["ffmpeg", "-loglevel", "error", "-y", "-i", src, "-i", music, *inputs, "-filter_complex", fc,
                       "-map", "0:v:0", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "320k", "-ar", "48000",
                       "-shortest", "-movflags", "+faststart", out])
print(f"✓ {out}")
for p in problems:
    print(f"  ⚠ {p} – Zeile mit Speed 0.9–1.0 neu erzeugen oder kürzen.")
