#!/bin/bash
# The workspace as the app's Configurazione page makes it, with the same install scripts.
set -e
R=$(cd "$(dirname "$0")/../.." && pwd)
WS=${RS_WORKSPACE:-$HOME/RecompStudio}; mkdir -p "$WS/tools" "$WS/Giochi"
cp "$R"/engine/*.py "$WS/tools/"; cp -R "$R/scripts/install" "$WS/tools/"
export RS_WORKSPACE=$WS RS_NONINTERACTIVE=1
/bin/zsh "$WS/tools/install/framework.sh"
/bin/zsh "$WS/tools/install/venv.sh"
git -C "$WS/Recomp-Framework" log -1 --format='framework %h %cd'
