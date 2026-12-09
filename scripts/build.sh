#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "Building LiteTab (release)..."
swift build -c release

APP_DIR="$ROOT_DIR/build/LiteTab.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"

cp "$ROOT_DIR/.build/release/LiteTab" "$APP_DIR/Contents/MacOS/LiteTab"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
chmod +x "$APP_DIR/Contents/MacOS/LiteTab"

CERT_NAME="LiteTab Local Signing"
if security find-identity -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; then
    echo "Signing with '$CERT_NAME'..."
    if ! codesign --force --options runtime -s "$CERT_NAME" "$APP_DIR"; then
        echo "Warning: Signing with '$CERT_NAME' failed; falling back to ad-hoc signing."
        codesign --force -s - "$APP_DIR"
        echo "Warning: Ad-hoc signed builds lose TCC permissions after rebuild."
        echo "If needed, reset permissions with:"
        echo "  tccutil reset ScreenCapture com.pkq.LiteTab; tccutil reset Accessibility com.pkq.LiteTab"
    fi
else
    echo "Warning: Signing identity '$CERT_NAME' not found; using ad-hoc signing."
    codesign --force -s - "$APP_DIR"
    echo "Warning: Ad-hoc signed builds lose TCC permissions after rebuild."
    echo "If needed, reset permissions with:"
    echo "  tccutil reset ScreenCapture com.pkq.LiteTab; tccutil reset Accessibility com.pkq.LiteTab"
fi

echo "Built bundle:"
du -sh "$APP_DIR"
