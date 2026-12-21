#!/usr/bin/env bash
# Mixes ONE voice file for the whole trailer (ElevenLabs fallback block with <break> tags) into an export.
#   scripts/add_voice.sh voice.mp3 EN|DE [16x9|9x16] [delay_seconds]
#   → export/SmartCode_Beta_<LANG>_<FMT>_Voice.mp4
# Preferred: one clip per line with scripts/add_voice_scenes.py (exact sync to every scene).
set -euo pipefail
cd "$(dirname "$0")/.."
VOICE=${1:?voice file}; LANG_=${2:?EN or DE}; FMT=${3:-16x9}; DELAY=${4:-0.8}
SRC=${SRC:-export/SmartCode_Beta_${LANG_}_${FMT}.mp4}
OUT=${OUT:-export/SmartCode_Beta_${LANG_}_${FMT}_Voice.mp4}
MUSIC=${MUSIC:-public/audio/soundtrack.wav}
MS=$(python3 -c "print(int(float('$DELAY')*1000))")
ffmpeg -loglevel error -y -i "$SRC" -i "$MUSIC" -i "$VOICE" -filter_complex "
[2:a]aresample=48000,aformat=channel_layouts=stereo,adelay=${MS}|${MS},apad,loudnorm=I=-16:TP=-2:LRA=7,asplit=2[v][vk];
[1:a]volume=4.5dB[bed];
[bed][vk]sidechaincompress=threshold=0.03:ratio=6:attack=40:release=450:makeup=1[ducked];
[ducked][v]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.89:level=false[a]" \
  -map 0:v:0 -map "[a]" -c:v copy -c:a aac -b:a 320k -ar 48000 -shortest -movflags +faststart "$OUT"
echo "✓ $OUT"
