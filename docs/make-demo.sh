#!/usr/bin/env bash
# Builds docs/demo.gif for the README.
#
# Needs: vhs, ffmpeg, gifsicle (brew install vhs gifsicle), bc (comes with macOS),
# and boo on PATH.
# Run from the repository root:  docs/make-demo.sh
# RECORD=0 docs/make-demo.sh reuses docs/demo-raw.mp4 instead of recording again.
set -euo pipefail

cd "$(dirname "$0")/.."

RECORD=${RECORD:-1}
WIDTH=${WIDTH:-800}   # GIF width in pixels
FPS=${FPS:-12}        # GIF frame rate
FADE=${FADE:-0.3}     # seconds of the dip to black where the loop wraps around
COLORS=${COLORS:-64}
LOSSY=${LOSSY:-100}

raw=docs/demo-raw.mp4
if [ "$RECORD" = 1 ] || [ ! -f "$raw" ]; then
  vhs docs/demo.tape
fi

len=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$raw")
offset=$(echo "$len - 2 * $FADE" | bc -l)

# Loop trick: play the clip from FADE to the end, and over its last FADE seconds
# dip through black into the first FADE seconds. The GIF then ends exactly where
# it starts, so the wrap-around is hidden in a short dark frame.
ffmpeg -v error -y -i "$raw" -filter_complex "
  [0:v]split[a][b];
  [a]trim=start=${FADE},setpts=PTS-STARTPTS[body];
  [b]trim=end=${FADE},setpts=PTS-STARTPTS[head];
  [body][head]xfade=transition=fadeblack:duration=${FADE}:offset=${offset},
  fps=${FPS},scale=${WIDTH}:-1:flags=lanczos,split[c][d];
  [c]palettegen=max_colors=${COLORS}:stats_mode=diff[p];
  [d][p]paletteuse=dither=none:diff_mode=rectangle" \
  docs/demo.unopt.gif

gifsicle -O3 --lossy="${LOSSY}" docs/demo.unopt.gif -o docs/demo.gif
rm docs/demo.unopt.gif

echo "docs/demo.gif: $(du -h docs/demo.gif | cut -f1)"
