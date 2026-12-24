#!/bin/zsh
# Checks the Mac renderer against the web tool's reference output for the test icon.
# Needs ImageMagick. Both images are laid on a dark background (as they'd be seen) and compared:
#   overall   = RMS difference across the whole image
#   off       = share of pixels more than 2% different
# The only expected differences are on the icon's outline, where Chrome and Core Graphics scale
# the artwork with slightly different anti-aliasing.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
T=../../../icon-auto/design/test
out=$(mktemp -d)
swiftc -O -o "$out/parity" IconAuto/Core/Recipe.swift IconAuto/Core/Renderer.swift IconAuto/Core/IconIO.swift Tests/main.swift
"$out/parity" "$T/fixture-dark.png" "$out"
fail=0
for m in web mac web-light; do
  magick "$T/expected-$m-1024.png" -background '#15151a' -flatten "$out/a.png"
  magick "$out/mac-$m-1024.png" -background '#15151a' -flatten "$out/b.png"
  rmse=$( (compare -metric RMSE "$out/a.png" "$out/b.png" null: 2>&1 || true) | sed -E 's/.*\(([0-9.e-]+)\).*/\1/')
  off=$(magick "$out/a.png" "$out/b.png" -compose difference -composite -separate -evaluate-sequence max -threshold 2% -format '%[fx:mean]' info:)
  ok=$(python3 -c "print('ok' if $rmse <= 0.003 and $off <= 0.005 else 'FAIL')")
  printf "%-4s overall %.3f%%   off by >2%%: %.3f%% of pixels   %s\n" $m $(python3 -c "print($rmse*100)") $(python3 -c "print($off*100)") $ok
  [[ $ok == ok ]] || fail=1
done
iconutil --convert iconset --output "$out/check.iconset" "$out/test.icns"
echo "icns: $(ls "$out/check.iconset" | wc -l | tr -d ' ') sizes, $(sips -g profile "$out/check.iconset/icon_512x512@2x.png" | tail -1 | sed 's/ *profile: //')"
echo "outputs in $out"
exit $fail
