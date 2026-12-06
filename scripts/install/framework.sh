. "$(dirname "$0")/_common.sh"
# The framework at its latest version plus Recomp Studio's small runtime patches (fwpatches/*.patch), committed on a
# local branch "recompstudio". The patches only add hooks (see each file); one that no longer applies is skipped.
# Work by Claude Code (other branches, uncommitted changes) is never touched: then the update is skipped.
mkdir -p "$WS"
F="$WS/Recomp-Framework"
URL=https://github.com/NightSightProductions/Recomp-Framework.git
if [ ! -f "$F/recomp.mk" ]; then
  rmdir "$F" 2>/dev/null || true   # an empty folder only: anything else is never deleted
  if [ -f "$BUNDLE/Recomp-Framework.bundle" ]; then
    # the copy included in the app (already on the recompstudio branch, with the patches): works without network
    git clone -q -b recompstudio "$BUNDLE/Recomp-Framework.bundle" "$F"
    git -C "$F" remote set-url origin "$URL"
    echo "Framework copiato dall'app"
  else
    git clone "$URL" "$F"
  fi
fi
cd "$F"
BR=$(git rev-parse --abbrev-ref HEAD)
if [ -n "$(git status --porcelain --untracked-files=no)" ] || { [ "$BR" != recompstudio ] && [ "$BR" != main ] && [ "$BR" != master ]; }; then
  echo "Il framework contiene modifiche (branch $BR): non lo aggiorno per non perderle."
  git log -1 --format='Framework: %h del %cd' --date=short
  exit 0
fi
if ! git fetch -q --prune origin 2>/dev/null; then
  git log -1 --format='Nessuna rete: uso il framework presente (%h del %cd)' --date=short; exit 0
fi
git remote set-head origin -a >/dev/null 2>&1 || true
UP=$(git rev-parse --abbrev-ref origin/HEAD 2>/dev/null || echo origin/main)
git checkout -q -B recompstudio "$UP"
for p in "$(dirname "$0")"/fwpatches/*.patch; do
  [ -f "$p" ] || continue
  if git apply --check "$p" 2>/dev/null; then
    git apply "$p" && git -c user.name='Recomp Studio' -c user.email='recompstudio@localhost' commit -qam "Recomp Studio: $(basename "$p" .patch)"
    echo "patch applicata: $(basename "$p")"
  else echo "patch saltata (il framework è cambiato): $(basename "$p")"; fi
done
git log -1 --format='Framework aggiornato: %h del %cd' --date=short
