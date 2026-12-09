#!/bin/zsh
# Builds elfdisco Links and installs it in /Applications.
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
xcodebuild -project ElfdiscoLinks.xcodeproj -scheme ElfdiscoLinks -configuration Release \
  -derivedDataPath build -destination 'platform=macOS' -skipPackagePluginValidation -quiet build

app="build/Build/Products/Release/elfdisco Links.app"
pkill -x "elfdisco Links" 2>/dev/null && sleep 0.5 || true
rm -rf "/Applications/elfdisco Links.app"
ditto "$app" "/Applications/elfdisco Links.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/elfdisco Links.app"
/System/Library/CoreServices/pbs -update 2>/dev/null || true   # refresh the Services menu
echo "Installed /Applications/elfdisco Links.app"
[[ "${1:-}" == "--no-run" ]] || open "/Applications/elfdisco Links.app"
