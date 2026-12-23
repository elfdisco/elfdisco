#!/bin/zsh
# Prototype of the "Liquid Glass" edge treatment.
# Builds: padded squircle + inner rim light (directional, with an ambient floor) + soft outer shadow.
set -e
SRC="$1"            # source PNG (square, with transparent corners / squircle)
OUT="$2"            # output PNG
SIZE=1024
FLOOR="${3:-50}"    # ambient floor % (how lit the "dead" corners stay). higher = less black/white
PEAK="${4:-100}"    # brightest rim %
RIM="${5:-9}"       # rim thickness in px (erode radius)
BLUR="${6:-5}"      # rim softness
DIR="${7:-vertical}" # vertical | diagonal

work=$(mktemp -d)

# normalise to SIZE on transparent canvas
magick "$SRC" -resize ${SIZE}x${SIZE} -background none -gravity center -extent ${SIZE}x${SIZE} "$work/base.png"

# shape mask from alpha
magick "$work/base.png" -alpha extract "$work/shape.png"

# shrink shape to get inner band = shape - eroded(shape)
magick "$work/shape.png" -morphology Erode Disk:${RIM} "$work/shrunk.png"
magick "$work/shape.png" "$work/shrunk.png" -compose Difference -composite -blur 0x${BLUR} "$work/band.png"

# directional intensity gradient (PEAK -> FLOOR)
if [ "$DIR" = "diagonal" ]; then
  # bright along top-left..bottom-right diagonal
  magick -size ${SIZE}x${SIZE} gradient:"gray(${PEAK}%)"-"gray(${FLOOR}%)" -rotate 45 \
     -gravity center -extent ${SIZE}x${SIZE} "$work/grad.png"
else
  magick -size ${SIZE}x${SIZE} gradient:"gray(${PEAK}%)"-"gray(${FLOOR}%)" "$work/grad.png"
fi

# rim opacity = band * gradient  (band = WHERE the rim is; gradient = HOW bright, PEAK->FLOOR)
# normalise both to [0,1] grayscale and multiply so FLOOR genuinely scales brightness
magick "$work/band.png" "$work/grad.png" -compose Multiply -composite "$work/rimA.png"

# paint a WHITE rim over the icon, with opacity = rimA.
# plain "over" (not screen) so the opacity — and therefore FLOOR — actually changes the pixels
magick "$work/base.png" \
  \( -size ${SIZE}x${SIZE} xc:white "$work/rimA.png" -alpha off -compose CopyOpacity -composite \) \
  -compose over -composite \
  "$work/lit.png"

# re-apply original shape so screen doesn't bleed past edges
magick "$work/lit.png" "$work/shape.png" -alpha off -compose CopyOpacity -composite "$work/litShaped.png"

# soft outer shadow for separation, on transparent bg
magick "$work/litShaped.png" \
  \( +clone -background black -shadow 35x12+0+6 \) \
  +swap -background none -layers merge +repage \
  -gravity center -extent ${SIZE}x${SIZE} \
  "$OUT"

rm -rf "$work"
echo "wrote $OUT"
