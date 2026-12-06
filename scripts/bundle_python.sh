#!/bin/bash
# Puts a ready Python 3.13 for Apple Silicon (python-build-standalone, relocatable) in DIR, with capstone and lief
# installed: the app copies it into the workspace, so Homebrew is not needed for Python.
#   scripts/bundle_python.sh DIR        (GITHUB_TOKEN, if set, is used for the GitHub API)
set -euo pipefail
DIR=$1
API=https://api.github.com/repos/astral-sh/python-build-standalone/releases/latest
AUTH=(); [ -n "${GITHUB_TOKEN:-}" ] && AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN")
URL=$(curl -fsSL "${AUTH[@]}" "$API" | python3 -c '
import json, re, sys
for a in json.load(sys.stdin)["assets"]:
    if re.fullmatch(r"cpython-3\.13\.\d+\+\d+-aarch64-apple-darwin-install_only\.tar\.gz", a["name"]):
        print(a["browser_download_url"]); break')
[ -n "$URL" ] || { echo "Python per Apple Silicon non trovato in python-build-standalone" >&2; exit 1; }
echo "Scarico $URL"
TMP=$(mktemp -d)
curl -fsSL "$URL" -o "$TMP/python.tar.gz"
tar -xzf "$TMP/python.tar.gz" -C "$TMP"          # -> $TMP/python
rm -rf "$DIR"; mv "$TMP/python" "$DIR"; rm -rf "$TMP"
"$DIR/bin/python3" -m pip install -q --no-cache-dir --disable-pip-version-check capstone==5.0.6 lief==0.16.6
"$DIR/bin/python3" -c 'import capstone, lief; print("Python incluso:", __import__("sys").version.split()[0], "· capstone", capstone.__version__, "· lief", lief.__version__)'
# smaller: no tests, no caches, no Tk
rm -rf "$DIR"/lib/python3.13/test "$DIR"/lib/python3.13/idlelib "$DIR"/lib/python3.13/tkinter "$DIR"/lib/tcl* "$DIR"/lib/tk* "$DIR"/lib/itcl* 2>/dev/null || true
find "$DIR" -name __pycache__ -type d -prune -exec rm -rf {} +
# python.sh compares this file to know whether the copy in the workspace is current
basename "$URL" > "$DIR/VERSION"
du -sh "$DIR"
