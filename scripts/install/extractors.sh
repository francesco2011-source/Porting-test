. "$(dirname "$0")/_common.sh"
# 7-Zip and innoextract: Recomp Studio uses them to open games distributed as setup programs (NSIS, Inno Setup)
# without running them.
need_brew
"$BREW" install sevenzip innoextract
