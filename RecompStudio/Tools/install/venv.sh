. "$(dirname "$0")/_common.sh"
PY="${RS_PYTHON:-/opt/homebrew/bin/python3.13}"
rm -rf "$WS/venv"
"$PY" -m venv "$WS/venv"
"$WS/venv/bin/pip" install -q --upgrade pip
"$WS/venv/bin/pip" install capstone==5.0.6 lief==0.16.6
"$WS/venv/bin/python3" -c 'import capstone, lief; print("capstone", capstone.__version__, "· lief", lief.__version__)'
