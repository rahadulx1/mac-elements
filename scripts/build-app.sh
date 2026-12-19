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
# The Cleaner's fixed admin-side remover (run as root via osascript). Copied before codesign.
cp Resources/clean-admin.sh "$APP/Contents/Resources/clean-admin.sh"
chmod 755 "$APP/Contents/Resources/clean-admin.sh"
cp Resources/install-admin-helper.sh "$APP/Contents/Resources/install-admin-helper.sh"
chmod 755 "$APP/Contents/Resources/install-admin-helper.sh"

# A stable local identity keeps macOS permissions (Accessibility, Input Monitoring) across rebuilds;
# ad-hoc signing makes macOS treat every build as a different app, so stale permission entries stop working.
# Prefers "Elements Local Signing" (scripts/setup-signing.sh); falls back to the local certificates made for the
# earlier Make Magic / G102 Lights apps if present.
IDENTITY=""
for NAME in "Elements Local Signing" "Make Magic Local Signing" "G102 Lights Local Signing"; do
    if security find-certificate -c "$NAME" >/dev/null 2>&1; then IDENTITY="$NAME"; break; fi
done
if [[ -n "$IDENTITY" ]]; then
    echo "Signing with \"$IDENTITY\""
    codesign --force --deep --sign "$IDENTITY" "$APP"
else
    echo "warning: no local signing certificate found; signing ad hoc (run scripts/setup-signing.sh)"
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
