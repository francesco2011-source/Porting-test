. "$(dirname "$0")/_common.sh"
# lief 0.16.6 has wheels up to Python 3.13
/opt/homebrew/bin/python3.13 --version 2>/dev/null && exit 0
"$BREW" install python@3.13
