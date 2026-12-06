. "$(dirname "$0")/_common.sh"
# The Python environment of the translator ($WS/venv). With the app's Python (copied by python.sh) capstone and lief are
# already installed in it: the venv sees them, nothing is downloaded. Otherwise they come from pip.
if [ -z "${RS_PYTHON:-}" ] && [ -x "$WS/python/bin/python3" ]; then
  rm -rf "$WS/venv"
  "$WS/python/bin/python3" -m venv --system-site-packages "$WS/venv"
else
  PY="${RS_PYTHON:-/opt/homebrew/bin/python3.13}"
  rm -rf "$WS/venv"
  "$PY" -m venv "$WS/venv"
  "$WS/venv/bin/pip" install -q --upgrade pip
  "$WS/venv/bin/pip" install capstone==5.0.6 lief==0.16.6
fi
"$WS/venv/bin/python3" -c 'import capstone, lief; print("capstone", capstone.__version__, "· lief", lief.__version__)'
