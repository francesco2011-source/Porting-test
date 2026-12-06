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
freedoom() { gh_get freedoom/freedoom 'freedoom-[0-9]*.zip' && unpack freedoom-[0-9]*.zip "$GAMES/_freedoom" && find "$GAMES/_freedoom" -name 'freedoom*.wad' -exec cp {} "$1/" \; ; }

case $G in
  woof)        gh_get fabiangreffrath/woof '*win64*.zip' && unpack Woof*win64*.zip "$D"; freedoom "$(dirname "$(find "$D" -iname 'woof.exe' | head -1)")";;
  gzdoom)      gh_get ZDoom/gzdoom '*windows*.zip' '*Windows*.zip' '*win64*.zip' 'gzdoom-*.zip' || gh_get UZDoom/UZDoom '*windows*.zip' '*Windows*.zip'
               unpack "$(ls -t *zdoom*.zip *ZDoom*.zip 2>/dev/null | head -1)" "$D"; freedoom "$(dirname "$(find "$D" -iname '*zdoom.exe' | head -1)")";;
  vkquake)     gh_get Novum/vkQuake '*win64*.zip' '*windows*.zip' && unpack "$(ls -t vkquake*.zip vkQuake*.zip 2>/dev/null | head -1)" "$D"
               # LibreQuake: free replacement data
               gh_get lavenderdotpet/LibreQuake 'full.zip' '*full*.zip' '*.zip' && mkdir -p "$GAMES/_lq" && unpack "$(ls -t *.zip | grep -iv vkquake | head -1)" "$GAMES/_lq" \
                 && Q=$(dirname "$(find "$D" -iname 'vkquake.exe' | head -1)") && P=$(find "$GAMES/_lq" -iname 'pak0.pak' | head -1) && [ -n "$P" ] && cp -R "$(dirname "$P")" "$Q/id1";;
  yquake2)     V=$(curl -fsSL https://deponie.yamagi.org/quake2/windows/x64/ | grep -o 'quake2-[0-9_]*-win64\.zip' | sort -V | tail -1)
               [ -n "$V" ] || V=$(curl -fsSL https://deponie.yamagi.org/quake2/windows/ | grep -o 'quake2-[0-9_.]*[-_]win64\.zip' | sort -V | tail -1)
               echo "yquake2: $V"; curl -fL "https://deponie.yamagi.org/quake2/windows/x64/$V" -o yq2.zip || curl -fL "https://deponie.yamagi.org/quake2/windows/$V" -o yq2.zip
               unpack yq2.zip "$D";;
  openttd)     V=$(curl -fsSL https://cdn.openttd.org/openttd-releases/latest.yaml | grep -m1 -o 'version: *[0-9.]*' | grep -o '[0-9.]*$'); V=${V:-14.1}; echo "openttd $V"
               curl -fL "https://cdn.openttd.org/openttd-releases/$V/openttd-$V-windows-win64.zip" -o ottd.zip && unpack ottd.zip "$D"
               curl -fL https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip -o ogfx.zip && B=$(dirname "$(find "$D" -iname 'openttd.exe' | head -1)") && mkdir -p "$B/baseset" && unpack ogfx.zip "$B/baseset";;
  supertuxkart) gh_get supertuxkart/stk-code '*win*64*.zip' '*windows*.zip' '*win*.zip' && unpack "$(ls -t SuperTuxKart*.zip supertuxkart*.zip 2>/dev/null | head -1)" "$D";;
  rigsofrods)  gh_get RigsOfRods/rigs-of-rods '*windows*.zip' '*win*64*.zip' '*Windows*.zip' '*win*.zip' && unpack "$(ls -t *.zip | head -1)" "$D";;
  openmw)      gh_get OpenMW/openmw '*win64*.exe' '*win64*.zip' && unpack "$(ls -t OpenMW*win64* | head -1)" "$D";;
  *) echo "gioco sconosciuto: $G"; exit 2;;
esac
echo "== $G: eseguibili Windows trovati"
find "$D" -iname '*.exe' -size +100k | head -20
