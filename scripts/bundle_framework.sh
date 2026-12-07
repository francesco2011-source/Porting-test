#!/bin/bash
# Makes Recomp-Framework.bundle: Recomp-Framework exactly as it is on GitHub (its default branch, unmodified), as one
# git bundle file the app carries. The app's framework.sh clones it when there is no framework yet, so the first setup
# works without downloading it.
#   scripts/bundle_framework.sh OUT.bundle
set -euo pipefail
OUT=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
TMP=$(mktemp -d)
git clone -q https://github.com/NightSightProductions/Recomp-Framework.git "$TMP/fw"
BR=$(git -C "$TMP/fw" rev-parse --abbrev-ref HEAD)
git -C "$TMP/fw" bundle create "$OUT" HEAD "$BR"
git -C "$TMP/fw" bundle verify "$OUT" >/dev/null
echo "Framework incluso (originale, $BR $(git -C "$TMP/fw" log -1 --format=%h)): $OUT ($(du -h "$OUT" | cut -f1))"
rm -rf "$TMP"
