. "$(dirname "$0")/_common.sh"
# The framework, at its latest version, plus Recomp Studio's small runtime patches (fwpatches/*.patch) on a local
# branch "recompstudio". The patches only add hooks (see each file); a patch that no longer applies is skipped.
mkdir -p "$WS"
F="$WS/Recomp-Framework"
if [ ! -f "$F/recomp.mk" ]; then git clone https://github.com/NightSightProductions/Recomp-Framework.git "$F"; fi
cd "$F"
git fetch -q origin
UP=$(git rev-parse --abbrev-ref origin/HEAD 2>/dev/null || echo origin/main)
git reset -q --hard
git checkout -q -B recompstudio "$UP"
for p in "$(dirname "$0")"/fwpatches/*.patch; do
  [ -f "$p" ] || continue
  if git apply --check "$p" 2>/dev/null; then git apply "$p"; echo "patch applicata: $(basename "$p")"
  else echo "patch saltata (il framework è cambiato): $(basename "$p")"; fi
done
git log -1 --format='Framework aggiornato: %h del %cd' --date=short
