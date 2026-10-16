#!/usr/bin/env bash
# update.sh (station update): the weekly update in one go.
#   1. Arch news published since the last full upgrade (manual steps are announced there)
#   2. paru -Syu: official repos + AUR
#   3. flatpak update
#   4. afterwards: reboot needed? new .pacnew config files to merge?
set -uo pipefail
B=$'\e[1;36m' Y=$'\e[1;33m' G=$'\e[1;32m' R=$'\e[0m'
say() { printf '\n%s==> %s%s\n' "$B" "$*" "$R"; }

say "Arch news since the last upgrade"
last=$(grep -a 'starting full system upgrade' /var/log/pacman.log 2>/dev/null | tail -1 | grep -oE '^\[[^]]+\]' | tr -d '[]')
news=$(curl -fsS -m 10 https://archlinux.org/feeds/news/ 2>/dev/null | python3 -c '
import sys, email.utils, datetime, xml.etree.ElementTree as ET
last = sys.argv[1]
try: since = datetime.datetime.fromisoformat(last) if last else None
except ValueError: since = None
for it in ET.parse(sys.stdin).getroot().iter("item"):
    d = email.utils.parsedate_to_datetime(it.findtext("pubDate"))
    if since is None or d > (since if since.tzinfo else since.astimezone()):
        t, l = it.findtext("title"), it.findtext("link")
        print(f"  {d:%Y-%m-%d}  {t}\n              {l}")
' "$last" 2>/dev/null)
if [ -n "$news" ]; then
  printf '%s%s%s\n' "$Y" "$news" "$R"
  read -rp "Read the news above first. Continue with the upgrade? [Y/n] " a
  case "$a" in [nN]*) exit 0 ;; esac
else
  echo "  nothing new${last:+ since ${last%%T*}}"
fi

say "System + AUR packages (paru -Syu)"
running=$(uname -r)
paru -Syu || { echo "paru failed: nothing else done"; exit 1; }

if command -v flatpak >/dev/null && [ -n "$(flatpak list --app --columns=application 2>/dev/null)" ]; then
  say "Flatpak apps"
  flatpak update -y
fi

say "After the upgrade"
# The running kernel's modules disappear when its package is upgraded -> reboot to use the new one
if [ ! -d "/usr/lib/modules/$running" ]; then
  printf '  %sReboot needed%s: the kernel was upgraded (running %s)\n' "$Y" "$R" "$running"
else
  echo "  no reboot needed for the kernel"
fi
pacnew=$(pacdiff -o 2>/dev/null)
if [ -n "$pacnew" ]; then
  printf '  %sNew config versions to merge%s (sudo DIFFPROG="nvim -d" pacdiff):\n' "$Y" "$R"
  sed 's/^/    /' <<<"$pacnew"
fi
printf '  %sdone%s\n' "$G" "$R"
