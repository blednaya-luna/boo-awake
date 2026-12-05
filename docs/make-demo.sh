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
FADE=${FADE:-0.3}     # seconds of each dip to black: between the cuts and where the loop wraps
COLORS=${COLORS:-64}
LOSSY=${LOSSY:-100}
# Cuts from the recording, in seconds of the video (see demo.tape). The video runs about
# 0.45 s behind boo's own clock, so faces switch at about 5.5, 11.5 and 17.5 s and the timer
# ends at about 22.7 s.
#   o o while the head turns, ^ ^ while it turns back, > < with the open mouth,
#   heart eyes falling asleep, until all three z are up.
CUTS=${CUTS:-"0.1-2.6 7.75-10.25 12.35-14.85 20.55-26.5"}

raw=docs/demo-raw.mp4
if [ "$RECORD" = 1 ] || [ ! -f "$raw" ]; then
  vhs docs/demo.tape
fi

# Join the cuts, each through a dip to black.
read -r -a cuts <<< "$CUTS"
n=${#cuts[@]}
graph="[0:v]split=${n}"
for i in "${!cuts[@]}"; do graph+="[s$i]"; done
graph+=";"
len=0
for i in "${!cuts[@]}"; do
  start=${cuts[$i]%-*}
  end=${cuts[$i]#*-}
  graph+="[s$i]trim=start=${start}:end=${end},setpts=PTS-STARTPTS[c$i];"
  piece=$(echo "$end - $start" | bc -l)
  if [ "$i" = 0 ]; then
    len=$piece
    last="c0"
  else
    offset=$(echo "$len - $FADE" | bc -l)
    graph+="[$last][c$i]xfade=transition=fadeblack:duration=${FADE}:offset=${offset}[j$i];"
    len=$(echo "$len + $piece - $FADE" | bc -l)
    last="j$i"
  fi
done

# Loop trick: play the montage from FADE to the end, and over its last FADE seconds
# dip through black into the first FADE seconds. The GIF then ends exactly where
# it starts, so the wrap-around looks like one more cut.
offset=$(echo "$len - 2 * $FADE" | bc -l)
graph+="[$last]split[a][b];
  [a]trim=start=${FADE},setpts=PTS-STARTPTS[body];
  [b]trim=end=${FADE},setpts=PTS-STARTPTS[head];
  [body][head]xfade=transition=fadeblack:duration=${FADE}:offset=${offset},
  fps=${FPS},scale=${WIDTH}:-1:flags=lanczos,split[c][d];
  [c]palettegen=max_colors=${COLORS}:stats_mode=diff[p];
  [d][p]paletteuse=dither=none:diff_mode=rectangle"

ffmpeg -v error -y -i "$raw" -filter_complex "$graph" docs/demo.unopt.gif

gifsicle -O3 --lossy="${LOSSY}" docs/demo.unopt.gif -o docs/demo.gif
rm docs/demo.unopt.gif

echo "docs/demo.gif: $(du -h docs/demo.gif | cut -f1)"
