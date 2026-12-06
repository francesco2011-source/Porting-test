. "$(dirname "$0")/_common.sh"
xcode-select -p >/dev/null 2>&1 && { echo "Già installati"; exit 0; }
echo "Si apre la finestra di Apple: premi «Installa» e attendi."
xcode-select --install >/dev/null 2>&1 || true
for i in $(seq 1 720); do xcode-select -p >/dev/null 2>&1 && exit 0; sleep 5; done; exit 1
