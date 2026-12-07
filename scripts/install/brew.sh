. "$(dirname "$0")/_common.sh"
# Homebrew, from its official .pkg installer (no Terminal; macOS asks for the password).
[ -x "$BREW" ] && { echo "Homebrew già installato: $("$BREW" --version | head -1)"; exit 0; }
JSON=$(curl -fsSL https://api.github.com/repos/Homebrew/brew/releases/latest) || { echo "GitHub non risponde: controlla la connessione."; exit 1; }
URL=$(printf '%s' "$JSON" | grep -o '"browser_download_url": *"[^"]*\.pkg"' | head -1 | sed -E 's/.*"(https:[^"]*)"$/\1/')
[ -n "$URL" ] || { echo "Installer di Homebrew non trovato nella release."; exit 1; }
PKG=$(mktemp -d)/Homebrew.pkg
echo "Scarico $URL"
curl -fL --retry 3 "$URL" -o "$PKG"
echo "Installo Homebrew: macOS chiede la password del Mac."
as_root /usr/sbin/installer -pkg "$PKG" -target /
rm -f "$PKG"
[ -x "$BREW" ] || { echo "Homebrew non risulta in /opt/homebrew dopo l'installazione."; exit 1; }
"$BREW" --version | head -1
