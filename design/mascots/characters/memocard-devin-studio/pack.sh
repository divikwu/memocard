#!/usr/bin/env bash
# Pack whole painted poses with ImageMagick 7. One 360px cell per pose.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dest=../../../../apps/ui/mascot-fixtures/memocard-devin-studio

pack() {
  local name=$1 side=$2 alpha=$3
  shift 3
  local anchors=("$@") frame x y
  local fade=(-alpha on)
  magick "$name.png" -channel A -level "$alpha%,98%" +channel -crop 3x3@ +repage "$work/src-%d.png"
  for i in {0..8}; do
    # Register a portrait by its collar and eye line, a standing pose by the soles.
    x=${anchors[i]%,*}
    y=${anchors[i]#*,}
    if [[ $name == portrait-* ]]; then
      fade=(-channel A -fx 'a*(0.5+0.5*cos(pi*clamp(((j%360)-276)/32)))' +channel)
    else
      x=$((x + side/30))
      y=$((side*334/360-y))
    fi
    frame="$work/frame-$i.png"
    magick "$work/src-$i.png" -background none -extent "${side}x${side}+$((x-side/2))-$y" -resize 360x360 "$frame"
  done
  # The front and open-eye frames share a single rendering.
  if [[ $name == *reactions ]]; then
    cp "$work/frame-5.png" "$work/$name.png"
  elif [[ $name == *directions ]]; then
    cp "$work/${name%directions}reactions.png" "$work/frame-4.png"
  fi
  magick "$work"/frame-?.png +append +repage -crop 1080x360 +repage -append \
    "${fade[@]}" -strip -quality 95 -define webp:method=6 "$dest-$name.webp"
}

pack portrait-reactions 470 9 208,22 211,22 212,22 211,22 212,22 213,22 225,22 214,22 220,22
pack portrait-directions 472 9 206,22 212,22 230,22 211,24 213,24 230,24 216,26 214,26 227,26
pack portrait-props 435 38 219,14 219,14 219,14 219,14 219,14 219,14 224,12 225,12 226,12
pack portrait-lift 456 9 223,24 223,24 223,24 223,24 223,24 223,24 223,24 223,24 223,24
pack portrait-signs 464 9 237,25 230,25 230,25 231,27 232,27 240,27 241,25 241,25 240,25
pack portrait-social 452 9 215,22 216,22 222,22 216,22 217,22 223,22 216,21 207,21 222,21
pack portrait-motion 464 9 234,23 229,23 226,23 229,27 222,27 213,27 222,32 215,32 214,32
pack portrait-beats 466 9 219,27 216,27 217,27 225,28 225,28 218,28 225,30 219,30 221,30

pack reactions 580 9 177,503 156,503 134,503 177,503 156,503 134,503 177,502 156,502 134,502
pack directions 552 9 146,488 151,488 156,488 146,487 152,487 156,487 146,487 151,487 156,487
pack leisure 568 9 163,503 158,503 152,503 163,503 158,503 152,503 163,502 158,502 152,502
pack depart 582 9 175,506 158,506 164,507 175,507 158,508 161,508 176,507 157,508 155,508
pack travel 558 9 159,496 153,496 152,496 161,496 153,496 152,496 162,496 153,496 152,496
pack sketch 556 9 149,489 154,490 155,489 151,489 156,490 158,489 154,490 159,490 159,490
pack social 568 9 161,496 155,496 147,496 163,495 158,495 152,496 165,495 159,495 155,495
pack beats 570 9 165,500 161,500 168,500 166,499 170,500 171,500 166,499 167,499 166,499
pack outing 584 9 166,509 153,510 138,509 166,509 154,510 154,510 166,507 158,505 179,508
pack greet 568 9 152,502 157,501 165,501 157,500 160,499 164,500 156,499 160,499 164,499
magick accents.png -channel A -level 15%,98% +channel -resize 360x360 -strip -quality 96 "$dest-accents.webp"
