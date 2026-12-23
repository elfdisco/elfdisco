#!/bin/zsh
# Builds IconAuto and installs it in /Applications. ./test.sh checks the renderer against the web tool.
#   ./build.sh          build, install, (re)launch
#   ./build.sh --no-run build and install only
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# signing team, read from the "Apple Development" certificate in the keychain (kept out of git)
if [[ ! -f Config/Signing.xcconfig ]]; then
  team=$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject -nameopt multiline | awk -F' = ' '/organizationalUnitName/{print $2; exit}')
  [[ -n "$team" ]] || { echo "No Apple Development certificate found in the keychain." >&2; exit 1; }
  echo "DEVELOPMENT_TEAM = $team" > Config/Signing.xcconfig
fi

xcodegen generate --quiet
xcodebuild -project IconAuto.xcodeproj -scheme IconAuto -configuration Release \
  -derivedDataPath build -destination 'platform=macOS' -skipPackagePluginValidation -quiet build

app="build/Build/Products/Release/IconAuto.app"
pkill -x "IconAuto" 2>/dev/null && sleep 0.5 || true
rm -rf "/Applications/IconAuto.app"
ditto "$app" "/Applications/IconAuto.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/IconAuto.app"

echo "Installed /Applications/IconAuto.app"
[[ "${1:-}" == "--no-run" ]] || open "/Applications/IconAuto.app"
