. "$(dirname "$0")/_common.sh"
# Recomp-Framework exactly as it is on GitHub (no changes of any kind): the app's included copy the first time, then
# updated with a fast-forward pull. A framework with local changes or on another branch is never touched.
mkdir -p "$WS"
F="$WS/Recomp-Framework"
URL=https://github.com/NightSightProductions/Recomp-Framework.git
if [ ! -f "$F/recomp.mk" ]; then
  rmdir "$F" 2>/dev/null || true   # an empty folder only: anything else is never deleted
  if [ -f "$BUNDLE/Recomp-Framework.bundle" ]; then
    # the copy included in the app (the original, unmodified): works without network
    git clone -q "$BUNDLE/Recomp-Framework.bundle" "$F"
    git -C "$F" remote set-url origin "$URL"
    echo "Framework copiato dall'app (originale, senza modifiche)"
  else
    git clone "$URL" "$F"
  fi
fi
cd "$F"
if ! git fetch -q --prune origin 2>/dev/null; then
  git log -1 --format='Nessuna rete: uso il framework presente (%h del %cd)' --date=short; exit 0
fi
git remote set-head origin -a >/dev/null 2>&1 || true
UP=$(git rev-parse --abbrev-ref origin/HEAD 2>/dev/null || echo origin/main)
DEF=${UP#origin/}
BR=$(git rev-parse --abbrev-ref HEAD)
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "Il framework ha modifiche locali: non lo aggiorno per non perderle. Con «git -C $F status» si vedono."
  exit 0
fi
if [ "$BR" = recompstudio ]; then
  # older Recomp Studio versions kept their patches on this branch: back to the original
  git checkout -q -B "$DEF" "$UP" && git branch -q -D recompstudio
  echo "Tolte le patch delle versioni precedenti di Recomp Studio: il framework ora è l'originale."
elif [ "$BR" != "$DEF" ]; then
  echo "Il framework è sul branch $BR: non lo aggiorno."; exit 0
fi
git merge -q --ff-only "$UP" 2>/dev/null || { echo "Il framework ha commit locali: non lo aggiorno."; exit 0; }
if [ -n "$(git diff --stat "$UP" HEAD)" ]; then echo "Attenzione: il framework differisce dall'originale ($UP)."; fi
git log -1 --format='Framework originale aggiornato: %h del %cd' --date=short
