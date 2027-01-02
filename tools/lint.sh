#!/usr/bin/env bash
# lint.sh: the checks CI runs (.github/workflows/check.yml). Run it before a push:
#
#   tools/lint.sh
#
# bash syntax + shellcheck (warnings and up) on every shell script, Python syntax, JSON
# validity, and tools/check-clean.sh (nothing personal in the repo).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
fail=0
bad() { echo "FAIL $*"; fail=1; }

mapfile -t sh < <(git ls-files | while IFS= read -r f; do
  [ -f "$f" ] || continue
  case "$f" in *.sh) echo "$f"; continue ;; esac
  head -c 64 "$f" 2>/dev/null | head -1 | grep -qE '^#!.*\b(ba)?sh\b' && echo "$f"
done)
for f in "${sh[@]}"; do bash -n "$f" || bad "syntax: $f"; done
if command -v shellcheck >/dev/null; then
  shellcheck -S warning "${sh[@]}" || bad "shellcheck"
else
  bad "shellcheck is not installed"
fi
mapfile -t py < <(git ls-files '*.py')
for f in "${py[@]}"; do python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$f" || bad "python: $f"; done
mapfile -t js < <(git ls-files '*.json')
for f in "${js[@]}"; do python3 -m json.tool "$f" >/dev/null || bad "json: $f"; done
tools/check-clean.sh || bad "check-clean"

[ "$fail" = 0 ] && echo "lint: ok (${#sh[@]} shell scripts, ${#py[@]} Python files, ${#js[@]} JSON files)"
exit "$fail"
