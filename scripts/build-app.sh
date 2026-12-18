#!/bin/bash
# Builds dist/SilentType.app: the menu bar app and the `silenttype` command (for AI agents).
# No models are bundled; they download inside the app when the user clicks Download.
#
#   scripts/build-app.sh [--install]
#
# --install copies the app to /Applications and opens it. (--models is accepted and ignored,
# for old commands; use scripts/install-lip-model.sh to install a local lip model.)
set -euo pipefail
cd "$(dirname "$0")/.."

MODELS=models
INSTALL=0
while [ $# -gt 0 ]; do
    case "$1" in
        --models) MODELS="$2"; shift 2 ;;
        --install) INSTALL=1; shift ;;
        *) echo "Unknown option $1"; exit 1 ;;
    esac
done

swift build -c release --product SilentTypeApp
swift build -c release --product silenttype
BIN=$(swift build -c release --show-bin-path)

APP=dist/SilentType.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/SilentTypeApp" "$APP/Contents/MacOS/SilentType"
cp "$BIN/silenttype" "$APP/Contents/Helpers/silenttype"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# llama.cpp runs built-in cleanup models. Ship only the Apple silicon slice to keep the app small.
mkdir -p "$APP/Contents/Frameworks"
cp -R "$BIN/llama.framework" "$APP/Contents/Frameworks/"
LLAMA_BIN="$APP/Contents/Frameworks/llama.framework/Versions/A/llama"
if lipo -info "$LLAMA_BIN" | grep -q x86_64; then lipo -thin arm64 "$LLAMA_BIN" -output "$LLAMA_BIN.thin" && mv "$LLAMA_BIN.thin" "$LLAMA_BIN"; fi
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/SilentType" 2>/dev/null || true

# No models ship inside the app: every model downloads only when the user clicks Download.
# For development, scripts/install-lip-model.sh puts a local lip model where the app looks.

# Ad-hoc signature so macOS remembers the permissions you grant between builds.
# Sign with a stable identity so macOS permissions (Input Monitoring, Accessibility) survive
# rebuilds. Uses SILENTTYPE_SIGN_ID, else the first Apple Development identity, else ad hoc.
SIGN_ID="${SILENTTYPE_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')}"
SIGN_ID="${SIGN_ID:--}"
echo "Signing with: $SIGN_ID"
codesign --force --options runtime --timestamp=none --sign "$SIGN_ID" "$APP/Contents/Frameworks/llama.framework"
codesign --force --options runtime --timestamp=none --sign "$SIGN_ID" "$APP/Contents/Helpers/silenttype"
codesign --force --options runtime --timestamp=none --sign "$SIGN_ID" --entitlements Resources/SilentType.entitlements "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1))"

if [ "$INSTALL" = 1 ]; then
    pkill -x SilentType 2>/dev/null || true
    rm -rf /Applications/SilentType.app
    cp -R "$APP" /Applications/
    open /Applications/SilentType.app
    echo "Installed to /Applications"
fi
