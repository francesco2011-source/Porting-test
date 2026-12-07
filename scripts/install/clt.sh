. "$(dirname "$0")/_common.sh"
# Apple's Command Line Tools (clang, make, git). First the way Homebrew's installer does it: Software Update, without
# dialogs (macOS asks for the password); if that finds nothing, Apple's own window.
ready() { xcode-select -p >/dev/null 2>&1 && [ -x "$(xcode-select -p)/usr/bin/git" -o -x /Library/Developer/CommandLineTools/usr/bin/git ]; }
ready && { echo "Già installati: $(xcode-select -p)"; exit 0; }
echo "Cerco gli strumenti per sviluppatori in Aggiornamento Software (può richiedere qualche minuto)…"
FLAG=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
touch "$FLAG"
LABEL=$(/usr/sbin/softwareupdate -l 2>/dev/null | grep -B 1 -E 'Command Line Tools' | awk -F'*' '/^ *\*/ {print $2}' |
        sed -e 's/^ *Label: //' -e 's/^ *//' | sort -V | tail -n1)
if [ -n "$LABEL" ]; then
  echo "Installo «$LABEL»: macOS chiede la password del Mac."
  as_root /usr/sbin/softwareupdate -i "$LABEL" --verbose || echo "Aggiornamento Software non è riuscito: provo con la finestra di Apple."
  as_root /usr/bin/xcode-select --switch /Library/Developer/CommandLineTools 2>/dev/null || true
fi
rm -f "$FLAG"
ready && { echo "Installati: $(xcode-select -p)"; exit 0; }
echo "Si apre la finestra di Apple: premi «Installa» e attendi (fino a un'ora, a seconda della connessione)."
xcode-select --install >/dev/null 2>&1 || true
for i in $(seq 1 720); do ready && { echo "Installati: $(xcode-select -p)"; exit 0; }; sleep 5; done
echo "Gli strumenti per sviluppatori non risultano installati dopo un'ora."
exit 1
