# Shared by the install scripts. RS_WORKSPACE: the workspace (default ~/RecompStudio).
# as_root CMD...: runs CMD as administrator; macOS asks for the password with its own window
# (with RS_NONINTERACTIVE=1, e.g. on CI, sudo -n is used instead).
set -e
WS="${RS_WORKSPACE:-$HOME/RecompStudio}"
BREW=/opt/homebrew/bin/brew
as_root() {
  if [ "${RS_NONINTERACTIVE:-}" = 1 ]; then sudo -n "$@"; return; fi
  local f; f=$(mktemp -t recompstudio)
  printf '%q ' "$@" > "$f"
  /usr/bin/osascript -e "do shell script \"/bin/zsh $f\" with administrator privileges"
  local st=$?; rm -f "$f"; return $st
}
