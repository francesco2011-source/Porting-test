#!/bin/bash
# One experiment: the game in $GAMES/<game> through Recomp Studio's engine, exactly as the app does it:
#   rs.py new → ./rs build → ./rs run, then the report, the readable errors and Claude Code's task, into the log.
set -u
G=$1; NAME=${2:-$1}; GAMES=${GAMES:-$HOME/Games}; WS=${RS_WORKSPACE:-$HOME/RecompStudio}
PY="$WS/venv/bin/python3"; RS="$WS/tools/rs.py"
BUILD_MIN=${BUILD_MIN:-200}; RUN_S=${RUN_S:-40}
section() { echo; echo "=================== $G · $* ==================="; }

section "rs new"
OUT=$("$PY" "$RS" new "$GAMES/$G" --workspace "$WS" --name "$NAME" 2>&1); echo "$OUT"
P=$(echo "$OUT" | sed -n 's/^@@project //p' | tail -1)
[ -n "$P" ] || { echo "EXPERIMENT-RESULT $G: progetto non creato"; exit 0; }
section "report"; sed -n '1,200p' "$P/Report/fattibilita.md"

section "build"
cd "$P/Sorgente"
T0=$(date +%s)
perl -e 'alarm shift; exec @ARGV' $((BUILD_MIN*60)) ./rs build 2>&1 | grep -v '^@@progress' | awk '{ if (length($0) > 400) print substr($0,1,400) "…"; else print }' | tail -400
BS=${PIPESTATUS[0]}; T1=$(date +%s)
echo "build: codice $BS in $(( (T1-T0)/60 )) min"

if ls -d "$P"/*.app >/dev/null 2>&1; then
  section "run ($RUN_S s)"
  ./rs run --seconds "$RUN_S" 2>&1 | grep -v '^@@progress' | tail -150
  LAST=$(ls -d "$P/Log/test/"* 2>/dev/null | tail -1)
  section "game log (tail)"; [ -n "$LAST" ] && tail -80 "$LAST/run.log"; [ -f "$LAST/crash_report.txt" ] && { section "crash report"; cat "$LAST/crash_report.txt"; }
  F=$(ls "$LAST"/frame* "$LAST"/shot_* 2>/dev/null | head -1)
  if [ -n "$F" ]; then
    "$PY" "$(dirname "$0")/topng.py" "$F" /tmp/$G-frame.png && sips --resampleWidth 640 /tmp/$G-frame.png --out /tmp/$G-small.png >/dev/null \
      && { echo "FRAME-$G-BEGIN"; base64 -i /tmp/$G-small.png; echo "FRAME-$G-END"; }
  fi
fi
section "ERRORI.md"; sed -n '1,160p' "$P/Errori/ERRORI.md"
section "ATTIVITA.md"; cat "$P/Claude/ATTIVITA.md"
section "CLAUDE.md (stato)"; sed -n '1,25p' "$P/CLAUDE.md"
OUTCOME=$(ls "$P/Log/test/"*/result.json 2>/dev/null | tail -1 | xargs -I{} "$PY" -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r["outcome"], "| frame:", r["frame_captured"], "| bloccanti:", r["blockers"], "| mancanti:", r["missing"])' {})
VERD=$("$PY" -c 'import json,sys; a=json.load(open(sys.argv[1])); print(a["verdict"], a["score"])' "$P/Report/analisi.json")
echo "EXPERIMENT-RESULT $G: analisi=$VERD · build=$BS ($(( (T1-T0)/60 )) min) · prova=${OUTCOME:-nessuna}"
exit 0
