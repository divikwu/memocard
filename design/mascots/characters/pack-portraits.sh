#!/usr/bin/env bash
# Build portraits directly from the full-resolution character PNGs with ImageMagick 7.
set -euo pipefail
cd "$(dirname "$0")"
runtime=../../../apps/ui/mascot-fixtures
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

pack_portrait() {
  local name=$1 kind=$2
  shift 2
  local anchors=("$@")
  # Match head scale between sheets and keep Xiaojing's camera above the fade.
  local side=360 baseline=454 fade_start=240 fade_end=300 sheet="$kind"
  local alpha=(-alpha on)
  case "$name-$kind" in
    atuo-directions) side=364; baseline=444 ;;
    atuo-reactions) side=376; baseline=454 ;;
    xiaojing-directions) side=390; baseline=455; fade_start=253 ;;
    xiaojing-reactions) baseline=438; fade_start=253 ;;
    jianwei-breeze-directions|jianwei-breeze-reactions|mia-*|devin-v2-*|coco-*)
      sheet="portrait-$kind"; side=504; baseline=350; fade_start=286; fade_end=308
      case "$name-$kind" in
        devin-v2-props) side=492 ;;
        devin-v2-hands) side=486; alpha=(-channel A -level 26%,98% +channel) ;;
      esac ;;
    yubai-directions) sheet="portrait-$kind"; side=468; baseline=377; fade_start=280; fade_end=313 ;;
    yubai-reactions) sheet="portrait-$kind"; side=450; baseline=363; fade_start=280; fade_end=313 ;;
    devin-*)
      sheet="portrait-$kind"; baseline=398; fade_start=280; fade_end=313
      case "$kind" in
        directions) side=468 ;;
        reactions) side=452 ;;
        props) side=480 ;;
        hands) side=448 ;;
      esac ;;
    zhixing-*)
      # Finish the shared fade before the rounded lower edge of the shortest pose.
      sheet="portrait-$kind"; side=514; baseline=407; fade_start=261; fade_end=294
      if [[ $kind == directions ]]; then
        side=478; baseline=383
        # Separate the low-opacity matte from the silhouette before resampling.
        alpha=(-channel A -level 48%,96% +channel)
      elif [[ $kind == gaze || $kind == turn ]]; then
        side=494; baseline=392
      fi ;;
  esac
  magick "memocard-$name/$sheet.png" "${alpha[@]}" -crop 3x3@ +repage "$work/source-%d.png"
  # Fit the refined coffee arc into unused cells instead of loading a third prop atlas.
  if [[ $name-$kind == zhixing-lift || $name-$kind == zhixing-motion ]]; then
    magick memocard-zhixing/portrait-sip.png -crop 3x3@ +repage "$work/sip-%d.png"
    if [[ $kind == lift ]]; then
      cp "$work/sip-1.png" "$work/source-1.png"
      cp "$work/sip-3.png" "$work/source-2.png"
      cp "$work/sip-7.png" "$work/source-6.png"
    else
      cp "$work/sip-5.png" "$work/source-7.png"
      cp "$work/sip-6.png" "$work/source-8.png"
    fi
  fi
  for i in {0..8}; do
    # Anchor at the soles for full figures, the scarf knot for Jianwei or the pendant for Yubai.
    # Keep the native pixel density and leave room for gestures on both sides.
    x=${anchors[i]%,*}
    y=${anchors[i]#*,}
    if [[ $name-$kind == zhixing-gaze || $name-$kind == zhixing-turn ]]; then
      # The columns are closer together here. Exclude the next shoulder.
      magick "$work/source-$i.png" -background none -extent "388x418+$((x-194))+0" "$work/source-$i.png"
      x=194
    fi
    magick "$work/source-$i.png" -background none \
      -extent "${side}x${side}+$((x-side/2))-$((baseline-y))" -resize '360x360>' "$work/frame-$i.png"
  done
  if [[ ($name == coco || $name == devin-v2) && ($kind == directions || $kind == reactions) ]]; then
    local rest=4
    if [[ $kind == reactions ]]; then rest=5; fi
    local portrait=portrait-candidate-v2.png extent=1510x1510-122-105
    if [[ $name == devin-v2 ]]; then portrait=portrait-candidate-v3.png; extent=1410x1410-64-82; fi
    magick "memocard-$name/$portrait" -background none \
      -extent "$extent" -resize 360x360 "$work/frame-$rest.png"
  elif [[ $name-$kind == devin-directions || $name-$kind == mia-directions ]]; then
    # Use the open eyes from the blink row as the exact resting pose.
    cp "$work/$name-rest.png" "$work/frame-4.png"
  elif [[ $name-$kind == devin-reactions || $name-$kind == mia-reactions ]]; then
    cp "$work/frame-5.png" "$work/$name-rest.png"
  elif [[ $name == yubai || ($name == zhixing && ($kind == directions || $kind == reactions)) ]]; then
    # Hold the approved portrait at rest and at the end of the gesture.
    local rest=4
    if [[ $kind == reactions ]]; then rest=5; fi
    magick "memocard-$name/portrait.png" -background none \
      -extent 1470x1470-98-89 -resize 360x360 "$work/frame-$rest.png"
  fi
  # Ease the alpha to zero over the shoulders without softening facial features.
  magick "$work"/frame-?.png +append +repage -crop 1080x360 +repage -append \
    -channel A -fx "a<8/255 ? 0 : a*(0.5+0.5*cos(pi*clamp(((j%360)-$fade_start)/($fade_end-$fade_start))))" +channel \
    -strip -quality 97 -define webp:method=6 "$runtime/memocard-$name-portrait-$kind.webp"
}

pack_portrait qingye directions 210,407 210,407 210,407 210,407 210,407 210,407 210,407 210,407 210,407
pack_portrait qingye reactions 226,411 210,411 209,411 226,411 210,411 209,411 227,411 210,411 210,411
pack_portrait xiaoman directions 212,403 210,403 197,403 212,403 210,403 198,403 212,403 210,403 199,403
pack_portrait xiaoman reactions 240,409 208,409 196,409 240,406 209,406 196,406 240,402 209,402 197,403

pack_portrait atuo directions 212,403 210,403 210,403 212,402 210,402 210,402 212,402 210,402 210,402
pack_portrait atuo reactions 232,410 207,410 185,410 233,409 208,409 186,409 233,406 209,406 188,406
pack_portrait xiaojing directions 224,416 208,416 198,416 224,416 208,416 198,416 224,416 208,416 198,416
pack_portrait xiaojing reactions 238,405 212,405 186,405 238,405 212,405 186,405 238,405 212,406 185,406
pack_portrait jianwei-breeze directions 211,302 212,303 212,303 212,307 212,307 212,308 212,315 212,316 212,315
pack_portrait jianwei-breeze reactions 212,307 195,307 214,318 212,317 212,317 213,317 212,317 212,307 212,307

# Register Coco at the scarf knot, using the collar when a prop covers the scarf.
pack_portrait coco directions 189,310 207,310 222,310 204,314 211,314 223,314 208,317 211,317 224,317
pack_portrait coco reactions 222,314 222,314 222,314 222,315 222,315 222,315 222,315 224,315 225,315
pack_portrait coco hands 214,305 214,305 215,305 214,305 214,305 232,305 214,305 214,305 217,305
pack_portrait coco emotions 196,317 211,317 217,317 219,317 226,317 238,317 241,324 227,324 235,324
pack_portrait coco breeze 214,310 214,310 214,310 214,310 214,310 214,310 226,310 226,310 226,310
pack_portrait yubai directions 196,352 212,352 227,352 197,352 212,352 227,352 201,354 212,354 227,354
pack_portrait yubai reactions 217,352 213,352 211,352 217,351 213,351 211,351 217,351 213,351 211,351

pack_portrait mia reactions 226,313 212,313 204,313 226,314 212,314 204,314 226,315 212,315 205,315
pack_portrait mia directions 205,313 211,313 219,313 205,317 211,317 219,317 206,317 211,317 219,317
pack_portrait mia hands 224,313 211,313 220,313 224,313 211,313 220,313 226,314 214,314 218,314
pack_portrait mia emotions 225,314 218,314 220,314 226,314 221,314 228,314 235,315 219,315 222,315

# Register Devin's turns at the collar and the front-facing poses at the glasses.
pack_portrait devin reactions 223,379 214,379 202,379 228,379 216,379 202,379 228,373 211,375 204,371
pack_portrait devin directions 207,372 217,373 232,372 208,373 217,374 231,373 207,371 217,372 232,371
pack_portrait devin props 221,381 221,381 221,381 223,381 222,381 222,381 224,381 225,381 228,381
pack_portrait devin hands 224,379 224,379 225,379 224,380 224,380 225,380 226,381 227,381 230,381

pack_portrait devin-v2 reactions 220,315 216,315 216,315 220,317 218,317 218,317 222,315 227,315 219,315
pack_portrait devin-v2 directions 205,318 211,318 226,318 211,312 211,312 226,312 215,312 212,312 224,312
pack_portrait devin-v2 props 225,317 214,317 218,317 224,312 214,312 214,312 225,315 214,315 218,315
pack_portrait devin-v2 hands 221,320 215,320 230,320 221,316 215,316 230,316 233,312 225,312 230,312

# Keep Zhixing's collar centered while he turns, and register his glasses for the blink.
pack_portrait zhixing directions 200,362 209,362 219,362 200,362 209,362 219,362 201,362 209,362 218,362
pack_portrait zhixing reactions 220,383 220,383 220,383 220,388 220,388 220,388 220,383 220,383 220,383
pack_portrait zhixing moments 220,383 218,383 217,383 220,383 221,383 225,383 220,383 220,383 223,383
pack_portrait zhixing emotions 221,383 217,383 214,383 223,383 222,383 239,383 224,383 230,383 232,383
pack_portrait zhixing beats 222,383 217,383 211,383 243,383 239,383 223,383 233,383 231,383 228,383
pack_portrait zhixing daily 221,383 218,383 214,383 225,383 221,383 218,383 220,383 232,383 219,383
pack_portrait zhixing lift 221,382 221,382 221,383 216,383 224,383 221,383 225,383 220,382 224,382
pack_portrait zhixing motion 220,382 220,382 220,382 225,383 231,383 218,383 221,383 217,383 224,383
pack_portrait zhixing hands 220,382 220,382 220,382 233,383 226,383 237,383 230,383 240,384 238,385
pack_portrait zhixing gaze 228,368 202,368 175,368 228,368 202,368 175,368 228,368 202,368 175,368
pack_portrait zhixing turn 227,364 202,364 192,364 227,364 202,364 194,364 227,364 202,364 194,364

# Keep the symbols separate so each flash can sit on its camera.
magick memocard-zhixing/marks.png -channel A -level 35%,98% +channel \
  -crop 3x3@ +repage -resize 120x120 +append -crop 360x120 +repage -append \
  -strip -quality 94 -define webp:method=6 "$runtime/memocard-zhixing-marks.webp"

for name in qingye xiaoman atuo xiaojing; do
  fade_start=386
  case "$name" in
    qingye) crop=662x662+296+75 ;;
    xiaoman) crop=710x710+272+67 ;;
    atuo) crop=692x692+281+44 ;;
    xiaojing) crop=808x808+222+30; fade_start=426 ;;
  esac
  magick "memocard-$name/front.png" -crop "$crop" +repage -resize 512x512 \
    -channel A -fx "a<8/255 ? 0 : a*(0.5+0.5*cos(pi*clamp((j-$fade_start)/(499-$fade_start))))" +channel \
    -strip "memocard-$name/portrait.png"
done
