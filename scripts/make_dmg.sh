#!/bin/bash
# Recomp Studio.dmg: the app and a link to Applicazioni, to drag it there.
#   scripts/make_dmg.sh "build/Recomp Studio.app" build/RecompStudio.dmg
set -euo pipefail
APP=$1; OUT=$2
STAGE=$(mktemp -d)
ditto "$APP" "$STAGE/Recomp Studio.app"
ln -s /Applications "$STAGE/Applicazioni"
cat > "$STAGE/LEGGIMI.txt" <<'TXT'
Recomp Studio

1. Trascina «Recomp Studio» su «Applicazioni».
2. La prima volta: in Applicazioni fai clic destro su Recomp Studio › Apri › Apri.
   (L'app non è firmata con un account sviluppatore Apple; se macOS non mostra «Apri», vai in
   Impostazioni di Sistema › Privacy e sicurezza › Apri comunque.)
3. Nella pagina Configurazione premi «Installa tutto».
TXT
rm -f "$OUT"
hdiutil create -volname "Recomp Studio" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
rm -rf "$STAGE"
echo "Creato: $OUT ($(du -h "$OUT" | cut -f1))"
