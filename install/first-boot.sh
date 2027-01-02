#!/usr/bin/env bash
# first-boot.sh: guided station setup on the first login after install/wizard.sh.
# Opened automatically by ~/.xprofile (written by the installer) until it succeeds; then it
# removes that hook. Re-run by hand any time:  bash ~/arch-station/install/first-boot.sh
# It gets the machine online (nmtui), then runs bootstrap.sh with a log, and says what's next.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root (~/arch-station)
DONE="$HOME/.config/arch-station/first-boot-done"
LOG="$HOME/arch-station-setup.log"
APP="arch-station setup"
W=86; H=22

# Inner mode, run inside script(1)'s terminal: sudo caches the password per terminal, so the
# prompt and the keep-alive must live in the same terminal as bootstrap.sh itself.
if [ "${1:-}" = --inner ]; then
  sudo -v || exit 1
  ( while sleep 50; do sudo -n -v 2>/dev/null || exit; done ) & KEEP=$!
  bash "$HERE/bootstrap.sh"; rc=$?
  kill "$KEEP" 2>/dev/null
  exit "$rc"
fi

have_wt() { command -v whiptail >/dev/null; }
box() { if have_wt; then whiptail --backtitle "$APP" --title "$1" --msgbox "$2" "$H" "$W"; else printf '\n== %s ==\n%b\n' "$1" "$2"; read -r -p "Enter to continue " _; fi; }
ask() {  # ask title text yes-label no-label
  if have_wt; then whiptail --backtitle "$APP" --title "$1" --yes-button "$3" --no-button "$4" --yesno "$2" "$H" "$W"
  else printf '\n== %s ==\n%b\n' "$1" "$2"; local a; read -r -p "[$3 = y / $4 = n] " a; [[ "$a" =~ ^[Yy] ]]; fi
}
online() { curl -fsI -m 8 https://archlinux.org >/dev/null 2>&1; }
unhook() {  # remove the auto-start, but only the file the installer wrote
  grep -q 'arch-station first-boot hook' "$HOME/.xprofile" 2>/dev/null && rm -f "$HOME/.xprofile"
}

[ -f "$DONE" ] && { box "Already done" "The station setup already finished on this machine.\nTo re-apply it:  ~/arch-station/bootstrap.sh"; unhook; exit 0; }
# shellcheck disable=SC2088  # a path shown to the reader, not expanded
[ -x "$HERE/bootstrap.sh" ] || [ -f "$HERE/bootstrap.sh" ] || { box "Repo missing" "~/arch-station/bootstrap.sh is not there.\nCopy the repo off the stick (label ARCHSTATION) to ~/arch-station and run this again."; exit 1; }

ask "Welcome" "The base system is installed. Now the station setup installs the rest:

  * packages and apps (pacman, AUR, flatpak)
  * dotfiles: i3, bar, terminal, shell, editor
  * system tuning, firewall, services
  * your keys / VPN / tailnet, if the stick carried a personal overlay

It takes 20-30 minutes and asks for your password (sudo) now and then.
Leave this window open until it says it's done." "Start" "Later" \
  || { box "Later" "OK. This window opens again at your next login.\nOr run it any time:  bash ~/arch-station/install/first-boot.sh"; exit 0; }

# --- network ----------------------------------------------------------------------------
until online; do
  if ask "Network" "This machine is not online. The setup downloads a lot, so it needs internet.\n\nOpen the network settings (nmtui) to pick a Wi-Fi network?\nOn a cable it usually connects by itself: choose Retry after plugging it in." "Wi-Fi settings" "Retry"; then
    nmtui-connect 2>/dev/null || nmtui
  else
    sleep 3
  fi
done

# --- bootstrap ---------------------------------------------------------------------------
clear
echo "==> Station setup: bootstrap.sh (log: $LOG)"
echo "    It asks for your password (sudo) once, right now. Don't close this window."
echo
# No screen blanking / auto-lock while it runs (the stock i3 config locks after 10 min idle,
# hiding this window). The station's own settings apply after the re-login at the end.
xset s off -dpms 2>/dev/null || true
# `script` keeps a real terminal (so pacman/makepkg still draw progress bars; a plain
# `| tee` makes them think nobody is watching) and records everything to the log.
# --inner asks for sudo once and keeps the ticket fresh for the whole run.
script -qefc "bash '$HERE/install/first-boot.sh' --inner" "$LOG"
rc=$?

if [ "$rc" -eq 0 ]; then
  mkdir -p "$(dirname "$DONE")"; date -Is > "$DONE"; unhook
  if ask "Done" "The station is set up.

Log out and back in so i3, the bar, fonts and groups apply.
After that: Super+Enter terminal, Super+d launcher, and the 'station' command
lists everything the repo can do (verify, capture, stick...).

Log: $LOG" "Log out now" "Stay"; then
    i3-msg exit >/dev/null 2>&1 || loginctl terminate-session "${XDG_SESSION_ID:-}"
  fi
else
  box "Setup stopped (code $rc)" "A step failed. The last lines above (and $LOG) say which one.

Common causes: no internet for a moment, a typo in a password, an AUR build hiccup.
It is safe to run again; finished steps are skipped or redone harmlessly:

  bash ~/arch-station/install/first-boot.sh

(This window also opens again at your next login.)"
  exit "$rc"
fi
