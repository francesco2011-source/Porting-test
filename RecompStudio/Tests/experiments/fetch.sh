#!/bin/bash
# Downloads an open-source game's Windows x86-64 release (and free data to play it) into $GAMES/<game>.
# Usage: fetch.sh <game>   (needs gh with GH_TOKEN for GitHub releases)
set -u
G=$1; GAMES=${GAMES:-$HOME/Games}; D="$GAMES/$G"; mkdir -p "$D" "$GAMES/_dl"; cd "$GAMES/_dl"

gh_get() {   # repo pattern... : first asset matching one of the patterns
  local repo=$1; shift
  for p in "$@"; do
    if gh release download -R "$repo" -p "$p" --clobber 2>/dev/null; then echo "scaricato $repo ($p)"; return 0; fi
  done
  echo "!! nessun asset di $repo corrisponde a: $*"; gh release view -R "$repo" --json tagName,assets -q '.tagName, (.assets[].name)' | head -30
  return 1
}
unpack() { case "$1" in *.zip) ditto -x -k "$1" "$2";; *.7z|*.exe) 7zz x -y -o"$2" "$1" >/dev/null;; *.tar.*) tar -xf "$1" -C "$2";; esac; }
installer() {   # a setup program (NSIS / Inno Setup), as users often have: extracted without running it
  case "$1" in *.zip) unpack "$1" "$2"; return;; esac
  if 7zz x -y -o"$2" "$1" >/dev/null 2>&1 && [ -n "$(find "$2" -iname '*.exe' -size +500k)" ]; then echo "installer estratto con 7-Zip"; return; fi
  command -v innoextract >/dev/null || brew install -q innoextract >/dev/null
  innoextract -s -d "$2" "$1" && echo "installer estratto con innoextract" && return
  echo "installer non estratto: lo passo così com'è a Recomp Studio"; cp "$1" "$2/"
}
freedoom() { gh_get freedoom/freedoom 'freedoom-[0-9]*.zip' && unpack freedoom-[0-9]*.zip "$GAMES/_freedoom" && find "$GAMES/_freedoom" -name 'freedoom*.wad' -exec cp {} "$1/" \; ; }

case $G in
  woof)        gh_get fabiangreffrath/woof '*win64*.zip' && unpack Woof*win64*.zip "$D"; freedoom "$(dirname "$(find "$D" -iname 'woof.exe' | head -1)")";;
  gzdoom)      gh_get ZDoom/gzdoom '*windows*.zip' '*Windows*.zip' '*win64*.zip' 'gzdoom-*.zip' || gh_get UZDoom/UZDoom '*windows*.zip' '*Windows*.zip'
               unpack "$(ls -t *zdoom*.zip *ZDoom*.zip 2>/dev/null | head -1)" "$D"; freedoom "$(dirname "$(find "$D" -iname '*zdoom.exe' | head -1)")";;
  vkquake)     gh_get Novum/vkQuake '*win64*.zip' '*windows*x64*.zip' '*x64*.zip' '*windows*.zip' && unpack "$(ls -t vkquake*.zip vkQuake*.zip 2>/dev/null | grep -iv arm | head -1)" "$D"
               # LibreQuake: free replacement data
               gh_get lavenderdotpet/LibreQuake 'full.zip' '*full*.zip' '*.zip' && mkdir -p "$GAMES/_lq" && unpack "$(ls -t *.zip | grep -iv vkquake | head -1)" "$GAMES/_lq" \
                 && Q=$(dirname "$(find "$D" -iname 'vkquake.exe' | head -1)") && P=$(find "$GAMES/_lq" -iname 'pak0.pak' | head -1) && [ -n "$P" ] && cp -R "$(dirname "$P")" "$Q/id1";;
  yquake2)     L=$(curl -fsSL https://deponie.yamagi.org/quake2/windows/ | grep -oE 'href="[^"]+"' | sed 's/href="//; s/"$//')
               echo "yquake2, elenco:"; echo "$L" | tail -15
               V=$(echo "$L" | grep -iE '\.zip$' | grep -iE 'win.?64|x64|amd64' | sort -V | tail -1)
               [ -n "$V" ] || V=$(echo "$L" | grep -E '^quake2-[0-9][0-9a-z.]*\.zip$' | grep -v RC | sort -V | tail -1)
               [ -n "$V" ] || { SUB=$(echo "$L" | grep -iE '^(x64|win64|amd64)/?$' | head -1); [ -n "$SUB" ] && V="$SUB$(curl -fsSL "https://deponie.yamagi.org/quake2/windows/$SUB" | grep -oE 'href="[^"]+\.zip"' | sed 's/href="//; s/"$//' | sort -V | tail -1)"; }
               echo "yquake2: $V"
               if [ -n "$V" ] && curl -fL "https://deponie.yamagi.org/quake2/windows/${V#/}" -o yq2.zip; then unpack yq2.zip "$D"
               else gh_get yquake2/yquake2 '*win*64*.zip' '*windows*.zip' && unpack "$(ls -t *.zip | head -1)" "$D"; fi;;
  openttd)     V=$(curl -fsSL https://cdn.openttd.org/openttd-releases/latest.yaml | grep -m1 -o 'version: *[0-9.]*' | grep -o '[0-9.]*$'); V=${V:-14.1}; echo "openttd $V"
               curl -fL "https://cdn.openttd.org/openttd-releases/$V/openttd-$V-windows-win64.zip" -o ottd.zip && unpack ottd.zip "$D"
               curl -fL https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip -o ogfx.zip && B=$(dirname "$(find "$D" -iname 'openttd.exe' | head -1)") && mkdir -p "$B/baseset" && unpack ogfx.zip "$B/baseset";;
  supertuxkart) gh_get supertuxkart/stk-code '*win*64*.zip' '*windows*.zip' '*win*.zip' && unpack "$(ls -t SuperTuxKart*.zip supertuxkart*.zip 2>/dev/null | head -1)" "$D";;
  rigsofrods)  gh_get RigsOfRods/rigs-of-rods '*windows*.zip' '*win*64*.zip' '*Windows*.zip' '*win*.zip' '*.exe' && installer "$(ls -t *.zip *.exe 2>/dev/null | head -1)" "$D";;
  openmw)      gh_get OpenMW/openmw '*Windows-x64.exe' '*win64*.exe' '*win64*.zip' && installer "$(ls -t OpenMW*Windows* OpenMW*win64* 2>/dev/null | head -1)" "$D";;
  *) echo "gioco sconosciuto: $G"; exit 2;;
esac
echo "== $G: eseguibili Windows trovati"
find "$D" -iname '*.exe' -size +100k | head -20
