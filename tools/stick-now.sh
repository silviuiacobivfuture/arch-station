#!/usr/bin/env bash
# stick-now.sh: one command: wipe the USB stick and build a fresh
# arch-station install stick from the committed repo, then check it.
#
#   bash tools/stick-now.sh            # picks the only USB disk; refuses if there are 0 or 2+
#   bash tools/stick-now.sh /dev/sdX   # or name it
#   bash tools/stick-now.sh --refresh  # existing stick: only re-copy the repo (seconds, no wipe)
#
# A disk that is not yet an install stick is wiped only after you type its name (--yes skips
# that for a removable stick). Asks for your sudo password once. No Ubuntu ISO (set WITH_UBUNTU=1 to add it). Both Pop!_OS
# ISOs for the "gaming machine" boot entries (WITH_POPOS=nvidia|intel|none changes that).
# Also lets your user switch tailnets without sudo (tailscale --operator), if tailscale is there.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
G=$'\033[1;32m' R=$'\033[1;31m' C=$'\033[1;36m' N=$'\033[0m'
say() { printf '%s==> %s%s\n' "$C" "$*" "$N"; }
die() { printf '%s✗ %s%s\n' "$R" "$*" "$N"; exit 1; }

REFRESH=0; YES=0; DEV=""
for a in "$@"; do
  case "$a" in --refresh) REFRESH=1 ;; --yes|-y) YES=1 ;; /dev/*) DEV="$a" ;; *) die "usage: $0 [--refresh] [--yes] [/dev/sdX]" ;; esac
done
if [ -z "$DEV" ]; then
  mapfile -t usb < <(lsblk -dpno NAME,TRAN | awk '$2=="usb"{print $1}')
  [ "${#usb[@]}" -eq 1 ] || die "found ${#usb[@]} USB disks (${usb[*]:-none}); plug in exactly one, or name it: $0 /dev/sdX"
  DEV="${usb[0]}"
fi
[ -b "$DEV" ] || die "$DEV is not a disk"
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk, refusing"
# Is it already one of our sticks? Then a wipe destroys nothing of value.
OURS=0
for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do
  if [ "$(lsblk -no LABEL "$p" 2>/dev/null)" = ARCHSTATION ]; then OURS=1; fi
done
[ -z "$(git -C "$ROOT" status --porcelain)" ] || die "repo has uncommitted changes; they would land on the stick. Commit or discard first."

if [ "$REFRESH" = 1 ]; then
  lsblk -lnpo LABEL "$DEV" | grep -qx ARCHSTATION || die "$DEV has no ARCHSTATION partition: build it first (without --refresh)"
  say "stick: $DEV  ($(lsblk -dno SIZE,MODEL "$DEV" | xargs))  -> refresh the repo only (no wipe)"
else
  say "stick: $DEV  ($(lsblk -dno SIZE,MODEL "$DEV" | xargs))  -> will be WIPED"
  if [ "$OURS" = 0 ]; then
    lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$DEV"
    RM="$(lsblk -dno RM "$DEV" | xargs)"
    [ "$RM" = 1 ] || printf '%s!! %s does not report itself as removable: it is possibly an external drive with data.%s\n' "$R" "$DEV" "$N"
    if [ "$YES" = 1 ] && [ "$RM" = 1 ]; then :
    else
      [ -t 0 ] || die "$DEV is not an install stick yet, and nobody is there to confirm the wipe. Run it in a terminal."
      read -r -p "It is not an install stick yet. EVERYTHING on it is erased. Type its name ($(basename "$DEV")) to confirm: " ok || ok=""
      [ "$ok" = "$(basename "$DEV")" ] || die "not confirmed: nothing was written"
    fi
  fi
fi
say "repo:  $(git -C "$ROOT" log -1 --format='%h %s')"
sudo -v || die "sudo needed to write the stick"

if command -v tailscale >/dev/null; then
  sudo tailscale set --operator="$USER" && say "tailscale: $USER can now switch tailnets without sudo"
fi

[ "$REFRESH" = 1 ] && say "refreshing the repo on the stick" \
  || say "building (downloads Ventoy + Arch ISO first, then writes the stick; ~5-15 min)"
sudo env SKIP_UBUNTU="$([ "${WITH_UBUNTU:-0}" = 1 ] && echo 0 || echo 1)" REFRESH="$REFRESH" WITH_POPOS="${WITH_POPOS:-both}" \
  CONFIRMED_DEV="$(basename "$DEV")" "$ROOT/install/prepare-stick.sh" "$DEV"

say "checking what landed on the stick"
P1="$(lsblk -lnpo NAME "$DEV" | sed -n 2p)"
P3="$(lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="ARCHSTATION"{print $1; exit}')"
[ -n "$P3" ] || die "no ARCHSTATION partition on $DEV"
# Reuse an existing mount (the desktop auto-mounts the stick); mount it ourselves otherwise.
MINE=()
mnt_ro() {  # <partition> -> sets MP to its mount point (no subshell, so MINE survives)
  MP="$(findmnt -nro TARGET -S "$1" | head -1)"
  if [ -z "$MP" ]; then MP="$(mktemp -d)"; sudo mount -o ro "$1" "$MP" || die "cannot mount $1"; MINE+=("$MP"); fi
}
mnt_ro "$P1"; M1="$MP"; mnt_ro "$P3"; M3="$MP"
fail=0
chk() { if [ -e "$1" ]; then printf '  %s✓%s %s\n' "$G" "$N" "$2"; else printf '  %s✗ missing:%s %s\n' "$R" "$N" "$2"; fail=1; fi; }
A="$(find "$M1" -maxdepth 1 -name 'archlinux-*.iso' | head -1)"
chk "${A:-$M1/archlinux-missing}" "Arch ISO: ${A##*/}"
chk "$M1/ventoy/ventoy.json" "Ventoy boot menu (dev machine / gaming machine)"
if [ "$REFRESH" = 0 ]; then
  case "${WITH_POPOS:-both}" in both) want=(intel nvidia) ;; none) want=() ;; *) want=("$WITH_POPOS") ;; esac
  for fl in "${want[@]}"; do
    F="$(find "$M1" -maxdepth 1 -name "pop-os_*_${fl}_*.iso" | head -1)"
    chk "${F:-$M1/pop-os-$fl-missing}" "Pop!_OS $fl ISO: ${F##*/}"
  done
  if [ "${WITH_UBUNTU:-0}" = 1 ]; then F="$(find "$M1" -maxdepth 1 -name 'ubuntu-*.iso' | head -1)"; chk "${F:-$M1/ubuntu-missing}" "Ubuntu ISO: ${F##*/}"; fi
fi
chk "$M3/go" "/go launcher"; chk "$M3/update" "/update launcher"
for f in install/wizard.sh install/live-install.sh install/first-boot.sh install/archinstall.json bootstrap.sh packages/pacman.txt; do
  chk "$M3/arch-station/$f" "$f"
done
stick_head="$(git -c safe.directory="*" -C "$M3/arch-station" log -1 --format=%h 2>/dev/null || echo '?')"
[ "$stick_head" = "$(git -C "$ROOT" log -1 --format=%h)" ] && printf '  %s✓%s repo on stick is %s (latest)\n' "$G" "$N" "$stick_head" \
  || { printf '  %s✗%s repo on stick is %s, expected %s\n' "$R" "$N" "$stick_head" "$(git -C "$ROOT" log -1 --format=%h)"; fail=1; }
for m in "${MINE[@]}"; do sudo umount "$m"; rmdir "$m"; done; sync

[ "$fail" = 0 ] || die "stick built but something is missing (see above)"
printf '\n%sStick ready.%s Boot it (UEFI, Secure Boot off). Dev machine: pick that entry, then type:\n' "$G" "$N"
printf '    mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go\n'
