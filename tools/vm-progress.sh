#!/usr/bin/env bash
# vm-progress.sh <log> [banner]: live view of a bootstrap.sh log, for the vm-test window.
# [banner]: text file printed as the header (vm-test uses personal/brand.txt when present).
# Runs inside the VM (fullscreen terminal); vm-test.sh streams the host's log into <log>.
LOG="${1:-/tmp/bootstrap.log}"
BRAND="${2:-/tmp/brand.txt}"
STEPS=(pacman AUR flatpak vscode dotfiles "system files" services desktop secrets "personal overlay" vpn tailnet "done")
NAMES=("System packages" "AUR packages" "Flatpak apps" "VS Code extensions" "Dotfiles" "System files" "Services"
       "Desktop look & feel" "Secrets" "Personal overlay" "VPN split tunnel" "Tailnet" "Finished")
START=$(date +%s)
C=$'\e[38;5;117m' G=$'\e[38;5;114m' D=$'\e[38;5;240m' W=$'\e[1;97m' Y=$'\e[38;5;222m' R=$'\e[0m'

banner() {
  printf '%s' "$C"
  if [ -s "$BRAND" ]; then cat "$BRAND"; else printf '\n      arch-station\n'; fi
  printf '%s' "$R"
}

tput civis; trap 'tput cnorm' EXIT
while :; do
  heads=$(sed 's/\x1b\[[0-9;]*m//g' "$LOG" 2>/dev/null | grep -E '^==> [a-zA-Z ]+:|^==> done' | grep -vE '^==> (Making|Checking|Retrieving|Validating|Extracting|Starting|Entering|Tidying|Creating|Leaving|Removing|Finished|Installing)')
  cur=-1
  for i in "${!STEPS[@]}"; do grep -q "^==> ${STEPS[$i]}" <<<"$heads" && cur=$i; done
  el=$(( $(date +%s) - START ))
  cols=$(tput cols); lines=$(tput lines)
  frame=$({
    printf '\n'
    banner
    printf '\n      %sstation setup%s  %s·%s  %02d:%02d elapsed\n\n' "$W" "$R" "$D" "$R" $((el/60)) $((el%60))
    for i in "${!STEPS[@]}"; do
      if   [ "$i" -lt "$cur" ] || { [ "$i" -eq "$cur" ] && [ "${STEPS[$i]}" = "done" ]; }; then
        printf '      %s✔%s  %s\n' "$G" "$R" "${NAMES[$i]}"
      elif [ "$i" -eq "$cur" ]; then
        spin='◐◓◑◒'; s=${spin:$((el % 4)):1}
        printf '      %s%s%s  %s%s%s\n' "$Y" "$s" "$R" "$W" "${NAMES[$i]}" "$R"
      else
        printf '      %s·  %s%s\n' "$D" "${NAMES[$i]}" "$R"
      fi
    done
    printf '\n      %s%s%s\n' "$D" "$(printf '─%.0s' $(seq 1 $((cols > 20 ? cols - 12 : 8))))" "$R"
    n=$(( lines - 28 )); [ "$n" -lt 3 ] && n=3
    sed 's/\x1b\[[0-9;]*m//g; s/\r/\n/g' "$LOG" 2>/dev/null | grep -v '^\s*$' | tail -n "$n" \
      | cut -c1-$((cols - 8)) | sed "s/^/      $D/; s/\$/$R/"
  })
  printf '\e[H%s\e[J' "${frame//$'\n'/$'\e[K\n'}"   # redraw in place, no flicker
  [ "$cur" -ge 0 ] && [ "${STEPS[$cur]}" = "done" ] && { sleep 3; exit 0; }
  sleep 1
done
