#!/usr/bin/env bash
# check-clean.sh: fail if anything that would be committed contains secrets or personal markers.
#   tools/check-clean.sh            # scan every file git would track (tracked + untracked, not ignored)
#   tools/check-clean.sh --staged   # scan staged files (pre-commit hook)
# Generic patterns live here. Person-specific words (names, hostnames, IPs, domains) go in
# personal/denylist.txt, one per line; that file is itself never committed.
# A line can opt out of the IP/email checks with the marker  check-clean:ok
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

if [ "${1:-}" = --staged ]; then
  mapfile -t FILES < <(git diff --cached --name-only --diff-filter=ACM)
else
  mapfile -t FILES < <(git ls-files --cached --others --exclude-standard 2>/dev/null || find . -type f -not -path './.git/*' -not -path './personal/*' -not -path './cache/*')
fi
[ ${#FILES[@]} -gt 0 ] || { echo "check-clean: nothing to scan"; exit 0; }

fail=0
hit() { echo "  $1"; fail=1; }

# 1. personal/ must never be committed
for f in "${FILES[@]}"; do case "$f" in personal/*|*/personal/*) hit "personal file staged: $f";; esac; done

TEXT=()
for f in "${FILES[@]}"; do [ -f "$f" ] && grep -Iq . "$f" 2>/dev/null && TEXT+=("$f"); done

scan() {  # <label> <pattern> [grep mode flags, default -E] [strict: ignore the ok-marker]
  local out; out=$(grep -Hn ${3:--E} -- "$2" "${TEXT[@]}" 2>/dev/null | grep -v '^tools/check-clean.sh:')
  [ -n "${4:-}" ] || out=$(grep -v 'check-clean:ok' <<<"$out")
  [ -n "$out" ] && { echo "[$1]"; echo "$out" | sed 's/^/    /' | head -20; fail=1; }
}
# 2. key material and tokens
scan "private key"   'BEGIN [A-Z ]*PRIVATE KEY'
scan "token"         '(ghp_|gho_|github_pat_|sk-ant-|xox[bp]-|AKIA[0-9A-Z]{16}|glpat-)[A-Za-z0-9_-]{8,}'
scan "password/secret assignment" '(password|passwd|secret|api[_-]?key|token)\s*[:=]\s*["'"'"']?[A-Za-z0-9+/_-]{8,}' -iE
# 3. IPv4 addresses other than loopback / any / broadcast-style examples
ips=$(grep -HnEo '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' "${TEXT[@]}" 2>/dev/null | grep -vE ':(127\.0\.0\.1|0\.0\.0\.0|255\.255\.255\.[0-9]+|10\.0\.2\.2)$' | grep -v '^tools/check-clean.sh:')
if [ -n "$ips" ]; then
  ips=$(while IFS= read -r l; do f=${l%%:*}; rest=${l#*:}; n=${rest%%:*}; sed -n "${n}p" "$f" | grep -q 'check-clean:ok' || echo "$l"; done <<<"$ips")
  [ -n "$ips" ] && { echo "[IPv4 address]"; echo "$ips" | sed 's/^/    /' | head -20; fail=1; }
fi
# 4. email addresses
scan "email"         '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
# 5. person-specific words
if [ -f personal/denylist.txt ]; then
  while IFS= read -r w; do
    [ -z "$w" ] || [[ "$w" == \#* ]] && continue
    scan "denylist: $w" "$w" -iF strict
  done < personal/denylist.txt
fi

if [ $fail -ne 0 ]; then
  echo "check-clean: FAILED. Move personal bits to personal/, or mark a harmless line with 'check-clean:ok'."
  exit 1
fi
echo "check-clean: ok (${#TEXT[@]} text files scanned)"
