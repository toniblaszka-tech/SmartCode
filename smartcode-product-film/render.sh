#!/usr/bin/env bash
# SmartCode product film — render + export with FFmpeg.
#   ./render.sh preview   → export/SmartCode-Film-Preview-1080p30.mp4   (fast check render, 1920×1080 @ 30 fps)
#   ./render.sh 16x9      → export/SmartCode-Film-16x9-4K60.mp4 + …-NoAudio.mp4
#   ./render.sh 9x16      → export/SmartCode-Film-9x16-4K60.mp4 + …-NoAudio.mp4
#   ./render.sh all       → everything above
#   ./render.sh de-16x9 | de-9x16 | de  → German cut (1:36): export/SmartCode-Film-DE-*-4K60.mp4 + …-NoAudio.mp4
# Set REMOTION_BROWSER to a local Chrome headless shell if Remotion cannot download its own.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p export/.intermediate
[ -f public/audio/soundtrack.wav ] || python3 scripts/make_audio.py
[ -f public/audio/soundtrack_de.wav ] || SPEED=1.09375 SUFFIX=_de python3 scripts/make_audio.py

VF="scale=in_range=pc:out_range=tv:out_color_matrix=bt709,format=yuv420p"
TAGS=(-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv)
AUD=(-af "volume=3dB,alimiter=limit=0.89:level=false" -c:a aac -b:a 320k -ar 48000)

preview() {
  # Fast path: derive the preview from the finished 4K master if it exists.
  if [ -f export/SmartCode-Film-16x9-4K60.mp4 ]; then
    ffmpeg -loglevel error -y -i export/SmartCode-Film-16x9-4K60.mp4 -vf "fps=30,scale=1920:1080:flags=lanczos" \
      -c:v libx264 -preset medium -crf 19 -profile:v high -g 30 "${TAGS[@]}" -c:a copy -movflags +faststart \
      -metadata title="SmartCode – Product Film (preview)" export/SmartCode-Film-Preview-1080p30.mp4
    echo "✓ export/SmartCode-Film-Preview-1080p30.mp4 (from 4K master)"; return
  fi
  local raw=export/.intermediate/preview.video.mp4
  npx remotion render SmartCodeFilm-16x9 "$raw" --scale=1 --muted --codec=h264 --crf=12 --jpeg-quality=92 \
    --concurrency="${CONCURRENCY:-4}" --gl=swangle --log=error --props='{"withAudio":false}'
  ffmpeg -loglevel error -y -i "$raw" -i public/audio/soundtrack.wav -map 0:v:0 -map 1:a:0 \
    -vf "fps=30,$VF" -c:v libx264 -preset medium -crf 20 -profile:v high -g 30 "${TAGS[@]}" "${AUD[@]}" \
    -shortest -movflags +faststart -metadata title="SmartCode – Product Film (preview)" export/SmartCode-Film-Preview-1080p30.mp4
  echo "✓ export/SmartCode-Film-Preview-1080p30.mp4"
}

master() {
  local comp=$1 name=$2 audio=${3:-public/audio/soundtrack.wav} title=${4:-"SmartCode – Product Film"}
  local raw="export/.intermediate/${name}.video.mp4"
  # Layout space 1920×1080 / 1080×1920 rendered at device scale 2 → native 3840×2160 / 2160×3840.
  npx remotion render "$comp" "$raw" --scale=2 --muted --codec=h264 --crf=8 --jpeg-quality=95 \
    --concurrency="${CONCURRENCY:-4}" --gl=swangle --log=error --props='{"withAudio":false}'
  ffmpeg -loglevel error -y -i "$raw" -i "$audio" -map 0:v:0 -map 1:a:0 \
    -vf "$VF" -c:v libx264 -preset slow -crf 16 -profile:v high -level:v 5.2 -g 60 "${TAGS[@]}" "${AUD[@]}" \
    -shortest -movflags +faststart -metadata title="$title" "export/${name}.mp4"
  # Version without music and sound effects (for voice-over / audio post): same picture, no audio track.
  ffmpeg -loglevel error -y -i "export/${name}.mp4" -map 0:v:0 -c:v copy -an -movflags +faststart \
    -metadata title="$title (no audio)" "export/${name}-NoAudio.mp4"
  echo "✓ export/${name}.mp4 + export/${name}-NoAudio.mp4"
}

case "${1:-all}" in
  preview) preview ;;
  16x9) master SmartCodeFilm-16x9 SmartCode-Film-16x9-4K60 ;;
  9x16) master SmartCodeFilm-9x16 SmartCode-Film-9x16-4K60 ;;
  all) master SmartCodeFilm-16x9 SmartCode-Film-16x9-4K60; master SmartCodeFilm-9x16 SmartCode-Film-9x16-4K60; preview ;;
  de-16x9) master SmartCodeFilm-DE-16x9 SmartCode-Film-DE-16x9-4K60 public/audio/soundtrack_de.wav "SmartCode – Produktfilm" ;;
  de-9x16) master SmartCodeFilm-DE-9x16 SmartCode-Film-DE-9x16-4K60 public/audio/soundtrack_de.wav "SmartCode – Produktfilm" ;;
  de) "$0" de-16x9; "$0" de-9x16 ;;
  *) echo "usage: $0 [preview|16x9|9x16|all|de-16x9|de-9x16|de]"; exit 1 ;;
esac
