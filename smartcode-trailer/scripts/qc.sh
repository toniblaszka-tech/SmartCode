#!/usr/bin/env bash
# Quality control for the exported trailers: format, duration, black / frozen frames, audio loudness.
set -uo pipefail
cd "$(dirname "$0")/.."
for f in export/*.mp4; do
  echo "== $f"
  ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height,r_frame_rate,pix_fmt,nb_frames,bit_rate -of default=nw=1 "$f"
  ffprobe -v error -select_streams a:0 -show_entries stream=codec_name,sample_rate,channels,bit_rate -of default=nw=1 "$f"
  ffprobe -v error -show_entries format=duration,size -of default=nw=1 "$f"
  echo "-- black frames (pic_th=0.98, min 1 frame):"
  ffmpeg -hide_banner -nostats -i "$f" -vf "blackdetect=d=0.016:pic_th=0.98:pix_th=0.04" -an -f null - 2>&1 | grep blackdetect || echo "   none"
  echo "-- frozen segments (>0.6 s):"
  ffmpeg -hide_banner -nostats -i "$f" -vf "scale=480:-2,freezedetect=n=0.0005:d=0.6" -an -f null - 2>&1 | grep -E "freeze_(start|duration)" || echo "   none"
  echo "-- loudness:"
  ffmpeg -hide_banner -nostats -i "$f" -vn -af ebur128=peak=true -f null - 2>&1 | grep -E "^\s+(I|Peak|LRA):" | tr -s ' '
done
