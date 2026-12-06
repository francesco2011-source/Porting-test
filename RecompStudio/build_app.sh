#!/bin/zsh
# Builds Recomp Studio.app (Apple Silicon) from the Swift package. Needs the Xcode Command Line Tools.
#   ./build_app.sh            -> build/Recomp Studio.app
#   ./build_app.sh --install  -> also copies it into /Applications
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/RecompStudio"

APP="build/Recomp Studio.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RecompStudio"
cp Resources/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources/tools" && cp Tools/*.py "$APP/Contents/Resources/tools/" && cp -R Tools/install "$APP/Contents/Resources/tools/"

# icon from the SVG-free generator (pure Swift script → PNG → icns)
if [[ ! -f build/AppIcon.icns ]]; then
    ICONSET=build/AppIcon.iconset
    rm -rf "$ICONSET" && mkdir -p "$ICONSET"
    swift Resources/make_icon.swift build/icon_1024.png
    for s in 16 32 128 256 512; do
        sips -z $s $s build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s*2)) $((s*2)) build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP"
echo "Creata: $PWD/$APP"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf "/Applications/Recomp Studio.app"
    ditto "$APP" "/Applications/Recomp Studio.app"
    echo "Installata in /Applications"
fi
