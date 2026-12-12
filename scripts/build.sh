#!/bin/bash
# Builds Booth (Release) into build/. Pass --install to copy it to /Applications and relaunch it.
#   ./scripts/build.sh
#   ./scripts/build.sh --install
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
  esac
done

xcodegen generate --quiet
mkdir -p build
xcodebuild -project Booth.xcodeproj -scheme Booth -configuration Release -allowProvisioningUpdates build -quiet
PRODUCTS="$(xcodebuild -project Booth.xcodeproj -scheme Booth -configuration Release -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $2; exit}')"
rm -rf build/Booth.app
ditto "$PRODUCTS/Booth.app" build/Booth.app
echo "Built build/Booth.app"

if [[ $INSTALL -eq 1 ]]; then
  RUNNING="/Applications/Booth.app/Contents/MacOS/Booth"
  # Ask only a running copy to quit: telling an app that is not running to quit would launch it first.
  if pgrep -f "$RUNNING" >/dev/null; then
    osascript -e 'tell application id "com.pats.booth" to quit' >/dev/null 2>&1 || true
    # Wait for it to go. If it stays (a dialog is open, a recording is being saved), stop here:
    # replacing the app under it would leave the old copy running and look like a success.
    for _ in $(seq 1 100); do
      pgrep -f "$RUNNING" >/dev/null || break
      sleep 0.2
    done
    if pgrep -f "$RUNNING" >/dev/null; then
      echo "Booth is still running and did not quit. Quit it, then run this again." >&2
      exit 1
    fi
  fi
  rm -rf /Applications/Booth.app
  ditto build/Booth.app /Applications/Booth.app
  open /Applications/Booth.app
  echo "Installed to /Applications/Booth.app"
fi
