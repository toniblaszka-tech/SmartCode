#!/usr/bin/env bash
# Retimes the rendered "10 things" hook (144 BPM grid) to a user-supplied song and muxes the mix from mix_song.py.
# usage: [VARIANT=v4] scripts/song_cut.sh SONG_FILE START_SECONDS SONG_BPM NAME   → export/SmartCode_Hook3_10Things_<NAME>_<LANG>_9x16.mp4
#        (+ a version without music, …_<NAME>_NoMusic_…, for adding the sound inside TikTok)
set -euo pipefail
cd "$(dirname "$0")/.."
SONG=$1; START=$2; BPM=$3; NAME=$4
MIX=$(mktemp --suffix=.wav); trap 'rm -f "$MIX"' EXIT
VARIANT=${VARIANT:-v3}; BASE=$([ "$VARIANT" = v4 ] && echo Hook4_Long || echo Hook3_10Things)
python3 scripts/mix_song.py "$SONG" "$START" "$BPM" "$MIX" "$VARIANT"
K=$(python3 -c "print(144/$BPM)")
for L in EN DE; do
  SRC=export/SmartCode_${BASE}_${L}_9x16.mp4; OUT=export/SmartCode_${BASE}_${NAME}_${L}_9x16.mp4
  ffmpeg -v error -y -i "$SRC" -i "$MIX" -map 0:v -map 1:a -vf "setpts=PTS*$K,fps=60" -c:v libx264 -preset slow -crf 16 -pix_fmt yuv420p \
    -color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv -c:a aac -b:a 320k -shortest -movflags +faststart "$OUT"
  ffmpeg -v error -y -i "$OUT" -map 0:v -c copy -an -movflags +faststart "${OUT/_${NAME}_/_${NAME}_NoMusic_}"
  ffmpeg -v error -y -i "$OUT" -vf scale=1080:1920,fps=30 -c:v libx264 -preset medium -crf 20 -pix_fmt yuv420p -c:a aac -b:a 192k \
    "export/preview/$(basename "${OUT%.mp4}")_1080p.mp4"
  echo "✓ $OUT"
done
