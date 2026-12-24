#!/usr/bin/env bash
# SmartCode Beta Launch — render + export with FFmpeg.
#   ./render.sh EN 16x9   → export/SmartCode_Beta_EN_16x9.mp4 (4K60) + export/preview/SmartCode_Beta_EN_16x9_1080p.mp4
#   ./render.sh all       → all four versions (EN/DE × 16:9/9:16)
#   CUT=30 ./render.sh all → the 30 s cut (SmartCode_Beta_30s_<LANG>_<FMT>.mp4)
#   CUT=hook ./render.sh all → the 16 s hook trailer (SmartCode_Hook_<LANG>_<FMT>.mp4)
#   CUT=hook2 FORMATS=9x16 ./render.sh all → the 17.5 s "POV" hook for TikTok (SmartCode_Hook2_POV_<LANG>_9x16.mp4)
#   CUT=xmas FORMATS=9x16 ./render.sh all → the 22 s Christmas greeting (SmartCode_Christmas_<LANG>_9x16.mp4)
#   CUT=hook4 FORMATS=9x16 ./render.sh all → the long song cut, picture only (music: scripts/song_cut.sh)
#   CUT=hook3 FORMATS=9x16 ./render.sh all → the 28 s "10 things" phonk hook (SmartCode_Hook3_10Things_<LANG>_9x16.mp4)
# The exports carry music + sound effects, no voice; add the ElevenLabs voice with scripts/add_voice_scenes.py.
# Set REMOTION_BROWSER to a local Chrome headless shell if Remotion cannot download its own.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p export/.intermediate export/preview
if [ "${CUT:-}" = 30 ]; then COMP=SmartCodeBeta30; TAG=Beta_30s; WAV=public/audio/soundtrack_30.wav; TITLE="Beta Launch 30s"
elif [ "${CUT:-}" = hook ]; then COMP=SmartCodeHook; TAG=Hook; WAV=public/audio/hook.wav; TITLE="Hook Trailer"; GAIN=0dB; LIMIT=0.84
elif [ "${CUT:-}" = hook2 ]; then COMP=SmartCodeHook2; TAG=Hook2_POV; WAV=public/audio/hook2.wav; TITLE="Hook Trailer POV"; GAIN=0dB; LIMIT=0.84
elif [ "${CUT:-}" = hook3 ]; then COMP=SmartCodeHook3; TAG=Hook3_10Things; WAV=public/audio/hook3.wav; TITLE="Hook Trailer 10 Things"; GAIN=0dB; LIMIT=0.84
elif [ "${CUT:-}" = hook4 ]; then COMP=SmartCodeHook4; TAG=Hook4_Long; WAV=public/audio/silence_70s.wav; TITLE="Hook Trailer Long"; GAIN=0dB; LIMIT=0.84
elif [ "${CUT:-}" = xmas ]; then COMP=SmartCodeXmas; TAG=Christmas; WAV=public/audio/xmas.wav; TITLE="Merry Christmas"; GAIN=0dB; LIMIT=0.89
else COMP=SmartCodeBeta; TAG=Beta; WAV=public/audio/soundtrack.wav; TITLE="Beta Launch"; fi
if [ ! -f "$WAV" ]; then
  if [ "${CUT:-}" = hook ]; then python3 scripts/make_hook_audio.py
  elif [ "${CUT:-}" = hook2 ]; then VARIANT=v2 python3 scripts/make_hook_audio.py
  elif [ "${CUT:-}" = hook3 ]; then python3 scripts/make_phonk_audio.py
  elif [ "${CUT:-}" = xmas ]; then python3 scripts/make_xmas_audio.py
  elif [ "${CUT:-}" = hook4 ]; then ffmpeg -loglevel error -f lavfi -i anullsrc=r=48000:cl=stereo -t 70 "$WAV"; else CUT=${CUT:-} python3 scripts/make_audio.py; fi
fi

VF="scale=in_range=pc:out_range=tv:out_color_matrix=bt709,format=yuv420p"
TAGS=(-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv)

one() {
  local lang=$1 fmt=$2
  local name="SmartCode_${TAG}_${lang}_${fmt}" raw="export/.intermediate/SmartCode_${TAG}_${lang}_${fmt}.video.mp4"
  # Layout space 1920×1080 / 1080×1920 rendered at device scale 2 → native 3840×2160 / 2160×3840.
  npx remotion render "${COMP}-${lang}-${fmt}" "$raw" --scale=2 --muted --codec=h264 --crf=8 --jpeg-quality=95 \
    --concurrency="${CONCURRENCY:-4}" --gl=swangle --log=error --props='{"withAudio":false}'
  ffmpeg -loglevel error -y -i "$raw" -i "$WAV" -map 0:v:0 -map 1:a:0 \
    -vf "$VF" -c:v libx264 -preset slow -crf 16 -profile:v high -level:v 5.2 -g 60 "${TAGS[@]}" \
    -af "volume=${GAIN:-4.5dB},alimiter=limit=${LIMIT:-0.89}:level=false" -c:a aac -b:a 320k -ar 48000 \
    -shortest -movflags +faststart -metadata title="SmartCode – ${TITLE} (${lang})" "export/${name}.mp4"
  local sc=1920:1080; [ "$fmt" = 9x16 ] && sc=1080:1920
  ffmpeg -loglevel error -y -i "export/${name}.mp4" -vf "fps=30,scale=${sc}:flags=lanczos" -c:v libx264 -preset medium -crf 19 -profile:v high -g 30 "${TAGS[@]}" \
    -c:a aac -b:a 192k -movflags +faststart -metadata title="SmartCode – ${TITLE} (${lang}, preview)" "export/preview/${name}_1080p.mp4"
  echo "✓ export/${name}.mp4 + export/preview/${name}_1080p.mp4"
}

case "${1:-all}" in
  all) for f in ${FORMATS:-16x9 9x16}; do for l in EN DE; do one $l $f; done; done ;;
  EN|DE) one "$1" "${2:-16x9}" ;;
  *) echo "usage: $0 [all | EN|DE 16x9|9x16]"; exit 1 ;;
esac
