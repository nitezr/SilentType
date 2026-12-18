#!/bin/bash
# Builds dist/SilentType.app: the menu bar app, the `silenttype` command (for AI agents) and the
# compiled lip-reading models.
#
#   scripts/build-app.sh [--models DIR] [--install]
#
# DIR holds LipEncoder.mlpackage, LipDecoder.mlpackage and vocab.txt from tools/model/export_coreml.py
# (default: ./models). --install copies the app to /Applications and opens it.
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
for f in LipEncoder.mlpackage LipDecoder.mlpackage vocab.txt; do
    [ -e "$MODELS/$f" ] || { echo "Missing $MODELS/$f. Run tools/model/export_coreml.py first."; exit 1; }
done

swift build -c release --product SilentTypeApp
swift build -c release --product silenttype
BIN=$(swift build -c release --show-bin-path)

APP=dist/SilentType.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/Models"
cp "$BIN/SilentTypeApp" "$APP/Contents/MacOS/SilentType"
cp "$BIN/silenttype" "$APP/Contents/Helpers/silenttype"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

echo "Compiling models…"
for m in LipEncoder LipDecoder; do
    xcrun coremlcompiler compile "$MODELS/$m.mlpackage" "$APP/Contents/Resources/Models" >/dev/null
done
cp "$MODELS/vocab.txt" "$APP/Contents/Resources/Models/"

# Ad-hoc signature so macOS remembers the permissions you grant between builds.
# Sign with a stable identity so macOS permissions (Input Monitoring, Accessibility) survive
# rebuilds. Uses SILENTTYPE_SIGN_ID, else the first Apple Development identity, else ad hoc.
SIGN_ID="${SILENTTYPE_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')}"
SIGN_ID="${SIGN_ID:--}"
echo "Signing with: $SIGN_ID"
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
