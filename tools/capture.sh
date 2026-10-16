#!/usr/bin/env bash
# capture.sh: copy this machine's current config into the repo.
#   tools/capture.sh        # generic files (home.list, system.list) + personal overlay if present
# Then review with `git diff`, and commit. The pre-commit hook (tools/check-clean.sh)
# refuses commits that contain secrets or personal markers.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
list() { grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'; }

copy_set() {  # <list> <src-root> <dst-dir>
  local f n=0
  while IFS= read -r f; do
    SUDO="sudo"; [ -t 0 ] || SUDO="sudo -n"
    if [ ! -e "$2/$f" ] && ! { [ -z "$2" ] && $SUDO test -e "/$f" 2>/dev/null; }; then echo "  skipped (missing, or needs sudo): $2/$f"; continue; fi
    mkdir -p "$3/$(dirname "$f")"
    if [ -r "$2/$f" ]; then cp -p "$2/$f" "$3/$f"; else $SUDO cat "$2/$f" > "$3/$f"; fi
    n=$((n+1))
  done < <(list "$1")
  echo "  $n files -> ${3#$ROOT/}/"
}

echo "generic:"
copy_set "$ROOT/home.list" "$HOME" "$ROOT/home"
copy_set "$ROOT/system.list" "" "$ROOT/system"
if [ -d "$ROOT/personal" ]; then
  echo "personal overlay (not committed):"
  [ -f "$ROOT/personal/home.list" ] && copy_set "$ROOT/personal/home.list" "$HOME" "$ROOT/personal/home"
  [ -f "$ROOT/personal/system.list" ] && copy_set "$ROOT/personal/system.list" "" "$ROOT/personal/system"
fi
pacman -Qqem > "$ROOT/packages/.installed-aur.txt" 2>/dev/null || true
if command -v code >/dev/null; then   # VS Code extensions: keep the header, replace the list
  { grep '^#' "$ROOT/packages/vscode-extensions.txt"; code --list-extensions 2>/dev/null | sort -f; } > "$ROOT/packages/vscode-extensions.txt.new" \
    && mv "$ROOT/packages/vscode-extensions.txt.new" "$ROOT/packages/vscode-extensions.txt" && echo "  vscode extensions -> packages/vscode-extensions.txt"
fi
MC="$HOME/.config/Moonlight Game Streaming Project/Moonlight.conf"   # native moonlight-qt
[ -f "$MC" ] && python3 "$ROOT/tools/moonlight-settings.py" export "$MC" "$ROOT/config/moonlight.ini" && echo "  moonlight stream settings -> config/moonlight.ini"
python3 "$ROOT/tools/render-cheatsheet.py"
"$ROOT/tools/check-clean.sh"
