#!/usr/bin/env bash
# Renders both trailer versions in 4K / 60 fps and muxes the synthesized soundtrack with FFmpeg.
#   ./render.sh            → export/SmartCode-Trailer-16x9-4K60.mp4 and export/SmartCode-Trailer-9x16-4K60.mp4
#   ./render.sh de         → German version: export/SmartCode-Trailer-DE-16x9-4K60.mp4 and …-DE-9x16-4K60.mp4
# Set REMOTION_BROWSER to a local Chrome/Chromium headless shell if Remotion cannot download its own.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p export/.intermediate
[ -f public/audio/soundtrack.wav ] || python3 scripts/make_audio.py

render() {
  local comp=$1 name=$2
  local raw="export/.intermediate/${name}.video.mp4"
  # Layout space 1920×1080 / 1080×1920, rendered at device scale 2 → 3840×2160 / 2160×3840.
  npx remotion render "$comp" "$raw" --scale=2 --muted --codec=h264 --crf=8 \
    --jpeg-quality=95 --concurrency="${CONCURRENCY:-4}" --gl=swangle --log=error
  # Final export with FFmpeg: re-encode the near-lossless master to H.264 High (BT.709, limited range, yuv420p), add AAC 320 kb/s audio (+3 dB, true-peak limited), web-ready.
  ffmpeg -loglevel error -y -i "$raw" -i public/audio/soundtrack.wav \
    -map 0:v:0 -map 1:a:0 \
    -vf "scale=in_range=pc:out_range=tv:out_color_matrix=bt709,format=yuv420p" \
    -c:v libx264 -preset slow -crf 16 -profile:v high -level:v 5.2 -g 60 \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
    -af "volume=3dB,alimiter=limit=0.89:level=false" -c:a aac -b:a 320k -ar 48000 \
    -shortest -movflags +faststart \
    -metadata title="${3:-SmartCode – Product Trailer}" \
    "export/${name}.mp4"
  echo "✓ export/${name}.mp4"
}

if [ "${1:-en}" = de ]; then
  render SmartCode-DE-16x9 SmartCode-Trailer-DE-16x9-4K60 "SmartCode – Trailer"
  render SmartCode-DE-9x16 SmartCode-Trailer-DE-9x16-4K60 "SmartCode – Trailer"
else
  render SmartCode-16x9 SmartCode-Trailer-16x9-4K60
  render SmartCode-9x16 SmartCode-Trailer-9x16-4K60
fi
