#!/bin/bash
# Builds a universal "Elements.app" into ./build. Pass --install to copy it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Elements.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

BINS=()
for ARCH in arm64 x86_64; do
    TRIPLE="$ARCH-apple-macosx14.0"
    swift build -c release --triple "$TRIPLE" --product Elements
    # Both triples share one output folder, so copy each binary out before the next build overwrites it.
    cp "$(swift build -c release --triple "$TRIPLE" --show-bin-path)/Elements" "build/Elements-$ARCH"
    BINS+=("build/Elements-$ARCH")
done
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Elements"
rm -f "${BINS[@]}"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A stable local identity (scripts/setup-signing.sh) keeps macOS permissions across rebuilds;
# ad-hoc signing makes macOS treat every build as a new app.
IDENTITY="Elements Local Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --deep --options runtime --sign "$IDENTITY" "$APP"
else
    echo "warning: \"$IDENTITY\" not found; signing ad hoc (run scripts/setup-signing.sh to keep permissions across rebuilds)"
    codesign --force --deep --sign - "$APP"
fi
echo "Built $APP ($(du -sh "$APP" | cut -f1))"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$HOME/Applications"
    pkill -x Elements 2>/dev/null || true
    rm -rf "$HOME/Applications/Elements.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "Installed to ~/Applications/Elements.app"
fi
