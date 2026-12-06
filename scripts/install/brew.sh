. "$(dirname "$0")/_common.sh"
[ -x "$BREW" ] && { echo "Homebrew già installato"; exit 0; }
URL=$(curl -fsSL https://api.github.com/repos/Homebrew/brew/releases/latest | /usr/bin/python3 -c 'import json,sys; print([a["browser_download_url"] for a in json.load(sys.stdin)["assets"] if a["name"].endswith(".pkg")][0])')
echo "Scarico $URL"
curl -fL "$URL" -o /tmp/RecompStudio-Homebrew.pkg
as_root installer -pkg /tmp/RecompStudio-Homebrew.pkg -target /
rm -f /tmp/RecompStudio-Homebrew.pkg
