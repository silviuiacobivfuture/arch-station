#!/usr/bin/env bash
# make-stick.sh: guided USB-stick builder. Run as your user (it asks for sudo only to write the stick):
#
#   ~/Documents/system/install/make-stick.sh
#
# Walks through: tools check -> repo up to date? -> secrets fresh? -> pick the USB stick ->
# full build (wipe) or quick refresh -> Ubuntu ISO yes/no -> summary + typed confirmation ->
# build -> check what landed on the stick -> optional VM boot test.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
C=$'\033[1;36m' G=$'\033[1;32m' Y=$'\033[1;33m' R=$'\033[1;31m' D=$'\033[2m' N=$'\033[0m'
step() { printf '\n%s━━ %s%s\n' "$C" "$*" "$N"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
die()  { printf '\n%s✗ %s%s\n' "$R" "$*" "$N"; exit 1; }
ask()  { local a; read -r -p "  $1 [${2}] " a; a="${a:-$2}"; [[ "$a" =~ ^[Yy] ]]; }   # ask "question" Y|N

[ "$(id -u)" -ne 0 ] || die "run as your user, not with sudo (the wizard calls sudo itself)"
printf '%s\n  arch-station USB stick wizard%s\n  %sBuilds a bootable stick: Ventoy + Arch ISO + this repo (+ your personal overlay).%s\n' "$C" "$N" "$D" "$N"

# 1 ── tools
step "1/7  Tools"
missing=()
for t in sgdisk:gptfdisk mkfs.vfat:dosfstools partprobe:parted curl:curl lsblk:util-linux; do
  command -v "${t%%:*}" >/dev/null || missing+=("${t#*:}")
done
if [ ${#missing[@]} -gt 0 ]; then
  warn "missing: ${missing[*]}"
  ask "Install them now (sudo pacman)?" Y && sudo pacman -S --needed --noconfirm "${missing[@]}" || die "can't continue without them"
fi
ok "gptfdisk, dosfstools, parted, curl"

# 2 ── repo
step "2/7  Repo"
cd "$ROOT"
if git rev-parse --git-dir >/dev/null 2>&1; then
  timeout 20 git fetch -q 2>/dev/null || warn "could not reach the git server (offline, or not on its tailnet?)"
  behind=$(git rev-list --count "HEAD..@{u}" 2>/dev/null || echo 0)
  [ "$behind" -gt 0 ] && { warn "$behind commit(s) on the git server not pulled yet"; ask "git pull now?" Y && git pull -q --ff-only; }
  ok "on $(git rev-parse --abbrev-ref HEAD) @ $(git log -1 --format='%h %s' | cut -c1-60)"
fi
# Capture only makes sense on an arch-station itself; never pull another OS's config in.
if [ -f /etc/arch-release ] && { [ -f "$HOME/.config/station/repo" ] || [ -f "$HOME/.config/arch-station/repo" ]; }; then
  if ask "Capture this machine's current config into the repo first (tools/capture.sh)?" N; then
    tools/capture.sh | sed 's/^/    /'
  fi
else
  ok "not an arch-station machine: skipping capture (the stick gets the repo as committed)"
fi
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
  warn "uncommitted changes (they WILL go onto the stick):"; git status --short | sed 's/^/      /' | head -15
  if ask "Commit and push them now?" N; then
    git add -A && git commit -q -m "Update from make-stick wizard" && git push -q && ok "committed and pushed"
  fi
fi

# 3 ── personal overlay + secrets
step "3/7  Personal overlay and secrets"
if [ -d "$ROOT/personal" ]; then
  ok "personal/ present: $(find "$ROOT/personal" -type f | wc -l) files (private bindings, aliases, git identity, VPN toggle)"
  # Extensions first (docs/extensions.md): a changed one makes the sealed archive stale, below.
  if [ -f "$ROOT/personal/extensions.txt" ]; then
    bash "$ROOT/tools/ext.sh" fetch | sed 's/^/    /'; [ "${PIPESTATUS[0]}" = 0 ] || die "the extensions were not fetched (above): nothing was built"
    ok "extensions locked: $(awk '$1=="ext" {printf "%s ", $2}' "$ROOT/personal/extensions.lock")"
  fi
  S="$ROOT/personal/secrets.tar.gpg"
  MC="$HOME/.config/Moonlight Game Streaming Project/Moonlight.conf"
  if [ ! -f "$S" ]; then
    warn "no secrets.tar.gpg: SSH keys, VPN configs and Moonlight pairing would NOT be on the stick"
    ask "Create it now (tools/make-secrets.sh, asks sudo + a new passphrase)?" Y && tools/make-secrets.sh
  else
    newer=$( { find "$HOME/.ssh" /etc/openvpn/client "$MC" -newer "$S" -type f 2>/dev/null
               find "$ROOT/personal" -newer "$S" -type f ! -name 'secrets.tar.gpg*' ! -name '.overlay-sealed' 2>/dev/null
               [ -f "$ROOT/personal/.overlay-sealed" ] || echo "the overlay is not sealed in the archive yet"; } | head -3 || true)
    age_d=$(( ( $(date +%s) - $(date -r "$S" +%s) ) / 86400 ))
    ok "secrets.tar.gpg from $(date -r "$S" +%F) (${age_d} days old)"
    [ -n "$newer" ] && warn "keys/VPN/Moonlight/overlay changed since then, e.g. ${newer//$'\n'/, }"
    if ask "Rebuild secrets now so the stick has the latest (asks sudo + passphrase)?" "$([ -n "$newer" ] && echo Y || echo N)"; then
      tools/make-secrets.sh
    fi
  fi
else
  warn "no personal/ overlay: the stick builds a generic station (no keys, VPN, private bindings)"
fi

# 4 ── pick the stick
step "4/7  USB stick"
mapfile -t sticks < <(lsblk -dpno NAME,TRAN,SIZE,MODEL | awk '$2=="usb"{n=$1; $1=$2=""; sub(/^ +/,""); print n"|"$0}')
[ ${#sticks[@]} -gt 0 ] || die "no USB stick found. Plug one in and re-run."
i=1; for s in "${sticks[@]}"; do
  dev="${s%%|*}"; lab=$(lsblk -lnpo LABEL "$dev" | grep -c ARCHSTATION || true)
  printf '    %d) %-10s %s %s\n' "$i" "$dev" "${s#*|}" "$([ "$lab" -gt 0 ] && echo "${G}(already an arch-station stick)${N}")"
  i=$((i+1))
done
read -r -p "  Which one? [1] " n; n="${n:-1}"
[[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#sticks[@]} ] || die "invalid choice"
DEV="${sticks[$((n-1))]%%|*}"
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$DEV" | sed 's/^/    /'

# 5 ── mode
step "5/7  What to do"
MODE=full
if lsblk -lnpo LABEL "$DEV" | grep -q '^ARCHSTATION$'; then
  echo "    1) Refresh: only update the repo on the stick (seconds, keeps ISOs, no wipe)"
  echo "    2) Full rebuild: wipe, fresh Ventoy + latest Arch ISO + repo"
  read -r -p "  Choice [1] " m; [ "${m:-1}" = 2 ] || MODE=refresh
fi
SKIP_UBUNTU=1 WITH_POPOS=none
if [ "$MODE" = full ]; then
  echo "    The stick's boot menu asks what the machine is for. 'Gaming machine' = Pop!_OS:"
  echo "      1) both Pop!_OS ISOs: NVIDIA + Intel/AMD graphics (+6.6 GB, stick of 16 GB or more)"
  echo "      2) NVIDIA only (+3.7 GB)     3) Intel/AMD only (+3 GB)     4) none: dev machine only"
  read -r -p "  Choice [1] " g
  case "${g:-1}" in 2) WITH_POPOS=nvidia ;; 3) WITH_POPOS=intel ;; 4) WITH_POPOS=none ;; *) WITH_POPOS=both ;; esac
  ask "Also put an Ubuntu 24.04 ISO on it (rescue / other machines, +6 GB download)?" N && SKIP_UBUNTU=0
fi

# 6 ── confirm
step "6/7  Summary"
echo "    stick:    $DEV  ($(lsblk -dno SIZE,MODEL "$DEV" | xargs))"
if [ "$MODE" = refresh ]; then
  echo "    action:   refresh the repo on the ARCHSTATION partition (nothing wiped)"
else
  echo "    action:   ${R}WIPE THE WHOLE STICK${N}, install Ventoy, Arch ISO$([ $WITH_POPOS != none ] && echo " + Pop!_OS ($WITH_POPOS)")$([ $SKIP_UBUNTU = 0 ] && echo ' + Ubuntu ISO'), repo"
fi
echo "    repo:     $ROOT  ($(git -C "$ROOT" log -1 --format=%h 2>/dev/null))"
echo "    personal: $([ -d "$ROOT/personal" ] && echo included || echo none)"
if [ "$MODE" = full ]; then
  read -r -p "  Type the device name ($(basename "$DEV")) to confirm the wipe: " c
  [ "$c" = "$(basename "$DEV")" ] || die "aborted, nothing changed"
else
  ask "Go?" Y || die "aborted, nothing changed"
fi

# 7 ── build + check
step "7/7  Building"
sudo env SKIP_UBUNTU="$SKIP_UBUNTU" WITH_POPOS="$WITH_POPOS" REFRESH="$([ "$MODE" = refresh ] && echo 1 || echo 0)" \
     CONFIRMED_DEV="$(basename "$DEV")" "$ROOT/install/prepare-stick.sh" "$DEV"

P="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="ARCHSTATION"{print $1; exit}')"
MNT="$(mktemp -d)"; sudo mount -o ro "$P" "$MNT"
for f in install/live-install.sh bootstrap.sh install/archinstall.json packages/pacman.txt; do
  [ -f "$MNT/arch-station/$f" ] && ok "on stick: $f" || warn "MISSING on stick: $f"
done
[ -d "$ROOT/personal" ] && { [ -d "$MNT/arch-station/personal" ] && ok "on stick: personal/ overlay" || warn "personal/ overlay missing on stick"; }
sudo umount "$MNT"; rmdir "$MNT"
ok "stick ready: $DEV"

if command -v qemu-system-x86_64 >/dev/null && ask "Boot the stick in a VM now to check it starts (close the window when done)?" N; then
  sudo "$ROOT/install/test-stick-in-vm.sh" "$DEV"
fi

cat <<MSG

${G}Done.${N} On the target machine:
  1. Firmware: Secure Boot OFF, boot the stick in UEFI mode. The boot menu asks what the
     machine is for: "Dev machine" (Arch + i3, steps 2-3) or "Gaming machine" (Pop!_OS, its
     own installer; afterwards: bash /media/\$USER/ARCHSTATION/gaming).
  2. At the root prompt:  mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go
     (the Ventoy menu shows this line too). The guided installer does Wi-Fi, disk,
     encryption and the install, then reboots.
  3. Log in: the station setup window opens by itself and runs bootstrap.sh.
  Later, to update the stick without a rebuild:  sudo bash <stick>/update
MSG
