#!/bin/zsh
# Builds Recomp Studio.app (Apple Silicon) from the Swift package in app/. Needs the Xcode Command Line Tools.
#   scripts/build_app.sh             -> build/Recomp Studio.app (engine and install scripts included)
#   scripts/build_app.sh --full      -> also includes a ready Python and the Recomp-Framework (the release build)
#   scripts/build_app.sh --install   -> also copies it into /Applications
# RS_VERSION sets the version shown in Finder (default 1.0).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FULL=0; INSTALL=0
for a in "$@"; do case $a in --full) FULL=1;; --install) INSTALL=1;; esac; done
cd "$ROOT"
mkdir -p build

swift build --package-path app -c release --arch arm64
BIN="$(swift build --package-path app -c release --arch arm64 --show-bin-path)/RecompStudio"

APP="build/Recomp Studio.app"
R="$APP/Contents/Resources"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$R/tools"
cp "$BIN" "$APP/Contents/MacOS/RecompStudio"
cp app/Resources/Info.plist "$APP/Contents/Info.plist"
V=${RS_VERSION:-1.0}
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $V" -c "Set :CFBundleVersion ${V##*.}" "$APP/Contents/Info.plist"
cp engine/*.py "$R/tools/"
cp -R scripts/install "$R/tools/"

if [[ $FULL == 1 ]]; then
    [[ -d build/python ]] || scripts/bundle_python.sh build/python
    ditto build/python "$R/python"
    scripts/bundle_framework.sh "$R/Recomp-Framework.bundle"
fi

# icon from the SVG-free generator (pure Swift script → PNG → icns)
if [[ ! -f build/AppIcon.icns ]]; then
    ICONSET=build/AppIcon.iconset
    rm -rf "$ICONSET" && mkdir -p "$ICONSET"
    swift app/Resources/make_icon.swift build/icon_1024.png
    for s in 16 32 128 256 512; do
        sips -z $s $s build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s*2)) $((s*2)) build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$R/AppIcon.icns"

# ad-hoc signature: every binary of the included Python first, then the app
if [[ -d "$R/python" ]]; then
    find "$R/python" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \) -print0 |
        xargs -0 file | grep 'Mach-O' | cut -d: -f1 | while read -r f; do codesign --force --sign - "$f"; done
fi
codesign --force --deep --sign - "$APP"
echo "Creata: $ROOT/$APP ($(du -sh "$APP" | cut -f1))"

if [[ $INSTALL == 1 ]]; then
    rm -rf "/Applications/Recomp Studio.app"
    ditto "$APP" "/Applications/Recomp Studio.app"
    echo "Installata in /Applications"
fi
