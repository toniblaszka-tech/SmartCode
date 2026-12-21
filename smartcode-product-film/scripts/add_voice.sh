#!/usr/bin/env bash
# Mixes a finished voice-over (e.g. from ElevenLabs) into the exported film. Music/SFX duck automatically under the voice.
#   scripts/add_voice.sh voice.mp3 [delay_seconds] [16x9|9x16]
#   → export/SmartCode-Film-<format>-4K60-Voice.mp4
# One voice file for the whole film: delay = where its first word should start (default 3.0 s, see voiceover_en.txt).
set -euo pipefail
cd "$(dirname "$0")/.."
VOICE=${1:?voice file}; DELAY=${2:-3.0}; FMT=${3:-16x9}
SRC=${SRC:-export/SmartCode-Film-${FMT}-4K60.mp4}
OUT=${OUT:-export/SmartCode-Film-${FMT}-4K60-Voice.mp4}
MUSIC=${MUSIC:-public/audio/soundtrack.wav}
MS=$(python3 -c "print(int(float('$DELAY')*1000))")
ffmpeg -loglevel error -y -i "$SRC" -i "$MUSIC" -i "$VOICE" -filter_complex "
[2:a]aresample=48000,aformat=channel_layouts=stereo,adelay=${MS}|${MS},apad,loudnorm=I=-16:TP=-2:LRA=7,asplit=2[v][vk];
[1:a]volume=2dB[bed];
[bed][vk]sidechaincompress=threshold=0.03:ratio=6:attack=40:release=450:makeup=1[ducked];
[ducked][v]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.89:level=false[a]" \
  -map 0:v:0 -map "[a]" -c:v copy -c:a aac -b:a 320k -ar 48000 -shortest -movflags +faststart "$OUT"
echo "✓ $OUT"
