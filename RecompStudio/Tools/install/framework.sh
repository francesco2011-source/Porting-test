. "$(dirname "$0")/_common.sh"
mkdir -p "$WS"
if [ -f "$WS/Recomp-Framework/recomp.mk" ]; then git -C "$WS/Recomp-Framework" pull --ff-only; exit 0; fi
git clone https://github.com/NightSightProductions/Recomp-Framework.git "$WS/Recomp-Framework"
