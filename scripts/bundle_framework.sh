#!/bin/bash
# Makes Recomp-Framework.bundle: the framework's latest version with Recomp Studio's patches (install/fwpatches)
# committed on the "recompstudio" branch, as one git bundle file the app carries. The app's framework.sh clones it
# when there is no framework yet, so the first setup works without downloading it.
#   scripts/bundle_framework.sh OUT.bundle
set -euo pipefail
OUT=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
RS_WORKSPACE="$TMP" RS_BUNDLE= /bin/zsh "$HERE/install/framework.sh"
git -C "$TMP/Recomp-Framework" bundle create "$OUT" recompstudio
git -C "$TMP/Recomp-Framework" bundle verify "$OUT" >/dev/null
rm -rf "$TMP"
echo "Framework incluso: $OUT ($(du -h "$OUT" | cut -f1))"
