#!/usr/bin/env python3
"""Mixes one voice clip per scene into the German 1:36 film, each at its own cue (see voiceover_de_1m36.txt).

  python3 scripts/add_voice_scenes.py VOICE_DIR [16x9|9x16]
  VOICE_DIR holds 01.mp3 … 10.mp3 (one ElevenLabs generation per scene; .wav/.m4a also work, missing scenes are skipped).
  → export/SmartCode-Film-DE-<format>-4K60-Voice.mp4

A clip that is longer than its scene window is sped up gently (max. 8 %, pitch preserved); anything longer is
reported so the line can be regenerated more slowly or shortened. Music and SFX duck automatically under the voice.
"""
import glob, os, subprocess, sys

# (cue in s, latest end in s) per scene — German cut, 96 s.
# Scene starts: 0 · 7.3 · 18.3 · 29.3 · 40.2 · 50.3 · 59.4 · 68.6 · 76.8 · 88.7 s
CUES = [(2.7, 7.0), (8.6, 17.9), (19.5, 28.9), (30.5, 39.8), (41.5, 49.9),
        (51.5, 59.0), (60.7, 68.2), (69.8, 76.4), (78.0, 88.3), (90.0, 95.6)]
MAX_TEMPO = 1.08

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
vdir = sys.argv[1] if len(sys.argv) > 1 else sys.exit(__doc__)
fmt = sys.argv[2] if len(sys.argv) > 2 else "16x9"
src = os.environ.get("SRC", f"export/SmartCode-Film-DE-{fmt}-4K60.mp4")
out = os.environ.get("OUT", f"export/SmartCode-Film-DE-{fmt}-4K60-Voice.mp4")
music = os.environ.get("MUSIC", "public/audio/soundtrack_de.wav")

def dur(p):
    return float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p]).decode())

inputs, chains, labels, problems = [], [], [], []
for i, (cue, end) in enumerate(CUES, 1):
    found = [f for f in glob.glob(os.path.join(vdir, f"{i:02d}.*")) if f.lower().endswith((".mp3", ".wav", ".m4a"))]
    if not found:
        print(f"  Szene {i:2d}: keine Datei – übersprungen"); continue
    f = found[0]; d = dur(f); win = end - cue; tempo = 1.0
    if d > win:
        tempo = d / win
        if tempo > MAX_TEMPO:
            problems.append(f"Szene {i}: {d:.1f} s gesprochen, Platz {win:.1f} s")
            tempo = MAX_TEMPO
    k = len(inputs) // 2 + 2
    inputs += ["-i", f]
    ms = int(cue * 1000)
    tf = f",atempo={tempo:.4f}" if tempo > 1.0 else ""
    chains.append(f"[{k}:a]aresample=48000,aformat=channel_layouts=stereo{tf},adelay={ms}|{ms}[c{i}]")
    labels.append(f"[c{i}]")
    print(f"  Szene {i:2d}: {d:4.1f} s in {win:4.1f} s Platz" + (f"  → {tempo:.2f}× gestrafft" if tempo > 1 else "  ✓"))
if not labels:
    sys.exit("Keine Sprachdateien gefunden (erwartet 01.mp3 … 10.mp3).")

fc = ";".join(chains) + ";" + "".join(labels) + f"amix=inputs={len(labels)}:duration=longest:normalize=0,apad," \
     "loudnorm=I=-16:TP=-2:LRA=7,asplit=2[v][vk];[1:a]volume=2dB[bed];" \
     "[bed][vk]sidechaincompress=threshold=0.03:ratio=6:attack=40:release=450:makeup=1[ducked];" \
     "[ducked][v]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.89:level=false[a]"
subprocess.check_call(["ffmpeg", "-loglevel", "error", "-y", "-i", src, "-i", music, *inputs, "-filter_complex", fc,
                       "-map", "0:v:0", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "320k", "-ar", "48000",
                       "-shortest", "-movflags", "+faststart", out])
print(f"✓ {out}")
for p in problems:
    print(f"  ⚠ {p} – Zeile mit Speed 0.9–1.0 neu erzeugen oder kürzen.")
