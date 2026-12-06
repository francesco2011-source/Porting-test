. "$(dirname "$0")/_common.sh"
# Python 3.13 (lief 0.16.6 has wheels up to 3.13). The app includes one, already with capstone and lief: it is copied
# into the workspace ($WS/python), a stable path for the projects and for Claude Code. Otherwise it comes from Homebrew.
if [ -x "$BUNDLE/python/bin/python3" ]; then
  if [ -x "$WS/python/bin/python3" ] && cmp -s "$BUNDLE/python/VERSION" "$WS/python/VERSION"; then
    echo "Python incluso nell'app: già pronto"; "$WS/python/bin/python3" --version; exit 0
  fi
  mkdir -p "$WS"; rm -rf "$WS/python"
  ditto --noqtn "$BUNDLE/python" "$WS/python"
  xattr -dr com.apple.quarantine "$WS/python" 2>/dev/null || true
  "$WS/python/bin/python3" --version; exit 0
fi
/opt/homebrew/bin/python3.13 --version 2>/dev/null && exit 0
need_brew
"$BREW" install python@3.13
