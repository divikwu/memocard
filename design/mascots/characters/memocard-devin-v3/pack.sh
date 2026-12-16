#!/usr/bin/env bash
# Align whole portraits at the collar, keeping intentional head tilts.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dest=../../../../apps/ui/mascot-fixtures/memocard-devin-v3

pack() {
  local name=$1 side=$2 top=$3
  shift 3
  local centers=("$@") x y
  magick "$name.png" -channel A -level 15%,97% +channel -crop 3x3@ +repage "$work/src-%d.png"
  if [[ $name == signs ]]; then
    # The last sleeve starts six pixels before the grid boundary.
    magick "$name.png" -channel A -level 15%,97% +channel \
      -crop 412x418+418+836 +repage "$work/src-7.png"
    magick "$name.png" -channel A -level 15%,97% +channel \
      -crop 424x418+830+836 +repage "$work/src-8.png"
  fi
  for i in {0..8}; do
    x=${centers[i]:-${centers[0]}}
    # Match the glasses bridge as the smile relaxes and the hand drops.
    y=$top
    case "$name:$i" in
      social:3) x=$((x+2)); y=$((top+1)) ;;
      glasses:8) y=$((top+3)) ;;
      lift:0) y=$((top+1)) ;;
    esac
    magick "$work/src-$i.png" -background none -extent "${side}x${side}+$((x-side/2))-$y" \
      -resize 360x360 "$work/frame-$i.png"
  done
  if [[ $name == directions || $name == half || $name == closed ]]; then
    local source=front-$name.png
    if [[ $name == directions ]]; then source=portrait.png; fi
    magick "$source" -channel A -level 15%,97% +channel -background none \
      -extent 1300x1300-15-34 -resize 360x360 "$work/frame-4.png"
  fi
  # Fade below the collar over the same 22px as Mia, ending at the shortest breathing frame.
  magick "$work"/frame-?.png +append +repage -crop 1080x360 +repage -append \
    -channel A -fx 'a*(0.5+0.5*cos(pi*clamp(((j%360)-300)/22)))' +channel \
    -strip -quality 95 -define webp:method=6 "$dest-$name.webp"
}

for name in directions half closed; do pack "$name" 488 37 210; done
pack gaze 438 23 216
pack camera 436 16 213
pack coffee 458 18 207
pack glasses 420 18 215 213 212 217 215 215 218 215 214
pack signs 442 12 220 195 192 220 195 193 223 211 224
pack social 436 20 216
pack mood 464 17 217 213 209 224 214 210 217 213 211
pack nap 446 20 217 208 202 220 220 220 220 215 204
pack lift 440 24 234 212 217 234 217 214 234 213 213
