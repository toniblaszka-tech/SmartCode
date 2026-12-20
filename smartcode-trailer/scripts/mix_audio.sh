#!/usr/bin/env bash
# Puts music and/or a voiceover under the rendered trailers (FFmpeg).
#   scripts/mix_audio.sh --music song.mp3 [--music-start 12.5] [--voice voice.mp3] [--voice-delay 0] [--keep-sfx]
# Music is trimmed to 30 s from --music-start, faded in/out and ducked under the voice.
# --keep-sfx keeps the trailer's own sound design quietly underneath.
set -euo pipefail
cd "$(dirname "$0")/.."
MUSIC=""; MSTART=0; VOICE=""; VDELAY=0; SFX=0; TAG=""
while [ $# -gt 0 ]; do case $1 in
  --music) MUSIC=$2; shift 2;; --music-start) MSTART=$2; shift 2;;
  --voice) VOICE=$2; shift 2;; --voice-delay) VDELAY=$2; shift 2;;
  --keep-sfx) SFX=1; shift;; *) echo "unknown $1"; exit 1;; esac; done
[ -n "$MUSIC" ] && TAG="${TAG}-Music"; [ -n "$VOICE" ] && TAG="${TAG}-Voice"
for v in 16x9 9x16; do
  IN="export/SmartCode-Trailer-$v-4K60.mp4"; OUT="export/SmartCode-Trailer-$v-4K60$TAG.mp4"
  args=(-y -loglevel error -i "$IN"); f=""; mix=""; n=0
  if [ -n "$MUSIC" ]; then args+=(-ss "$MSTART" -t 30 -i "$MUSIC"); n=$((n+1)); f+="[$n:a]aresample=48000,afade=t=in:d=0.6,afade=t=out:st=28.2:d=1.8,volume=0.9[mus];"; fi
  if [ -n "$VOICE" ]; then args+=(-i "$VOICE"); n=$((n+1)); ms=$(python3 -c "print(int($VDELAY*1000))"); f+="[$n:a]aresample=48000,adelay=${ms}|${ms},volume=1.6,asplit=2[vo][vokey];"; fi
  if [ -n "$MUSIC" ] && [ -n "$VOICE" ]; then f+="[mus][vokey]sidechaincompress=threshold=0.03:ratio=6:attack=20:release=350[mus];"; fi
  [ -n "$MUSIC" ] && mix+="[mus]"; [ -n "$VOICE" ] && mix+="[vo]"
  if [ $SFX = 1 ] || [ -z "$mix" ]; then f+="[0:a]volume=0.35[sfx];"; mix+="[sfx]"; fi
  cnt=$(echo "$mix" | grep -o "\[" | wc -l)
  f+="${mix}amix=inputs=$cnt:duration=first:normalize=0,alimiter=limit=0.89:level=false,atrim=0:30[a]"
  ffmpeg "${args[@]}" -filter_complex "$f" -map 0:v -map "[a]" -c:v copy -c:a aac -b:a 320k -movflags +faststart -shortest "$OUT"
  echo "✓ $OUT"
done
