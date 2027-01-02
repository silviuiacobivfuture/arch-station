#!/usr/bin/env bash
# stick-now.sh: one command, no questions: wipe the USB stick and build a fresh
# arch-station install stick from the committed repo, then check it.
#
#   bash tools/stick-now.sh            # picks the only USB disk; refuses if there are 0 or 2+
#   bash tools/stick-now.sh /dev/sdX   # or name it
#   bash tools/stick-now.sh --refresh  # existing stick: only re-copy the repo (seconds, no wipe)
#
# Asks for your sudo password once. No Ubuntu ISO (set WITH_UBUNTU=1 to add it). Both Pop!_OS
# ISOs for the "gaming machine" boot entries (WITH_POPOS=nvidia|intel|none changes that).
# Also lets your user switch tailnets without sudo (tailscale --operator), if tailscale is there.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
G=$'\033[1;32m' R=$'\033[1;31m' C=$'\033[1;36m' N=$'\033[0m'
say() { printf '%s==> %s%s\n' "$C" "$*" "$N"; }
die() { printf '%s✗ %s%s\n' "$R" "$*" "$N"; exit 1; }

REFRESH=0
[ "${1:-}" = --refresh ] && { REFRESH=1; shift; }
DEV="${1:-}"
if [ -z "$DEV" ]; then
  mapfile -t usb < <(lsblk -dpno NAME,TRAN | awk '$2=="usb"{print $1}')
  [ "${#usb[@]}" -eq 1 ] || die "found ${#usb[@]} USB disks (${usb[*]:-none}); plug in exactly one, or name it: $0 /dev/sdX"
  DEV="${usb[0]}"
fi
[ "$(lsblk -dno TRAN "$DEV")" = usb ] || die "$DEV is not a USB disk, refusing"
[ -z "$(git -C "$ROOT" status --porcelain)" ] || die "repo has uncommitted changes; they would land on the stick. Commit or discard first."

if [ "$REFRESH" = 1 ]; then
  lsblk -lnpo LABEL "$DEV" | grep -qx ARCHSTATION || die "$DEV has no ARCHSTATION partition: build it first (without --refresh)"
  say "stick: $DEV  ($(lsblk -dno SIZE,MODEL "$DEV" | xargs))  -> refresh the repo only (no wipe)"
else
  say "stick: $DEV  ($(lsblk -dno SIZE,MODEL "$DEV" | xargs))  -> will be WIPED"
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
chk "$(ls "$M1"/archlinux-*.iso 2>/dev/null | head -1)" "Arch ISO: $(basename "$(ls "$M1"/archlinux-*.iso 2>/dev/null | head -1)")"
chk "$M1/ventoy/ventoy.json" "Ventoy boot menu (dev machine / gaming machine)"
if [ "$REFRESH" = 0 ] && [ "${WITH_POPOS:-both}" != none ]; then
  chk "$(ls "$M1"/pop-os_*.iso 2>/dev/null | head -1)" "Pop!_OS ISO(s): $(find "$M1" -maxdepth 1 -name 'pop-os_*.iso' -printf '%f ')"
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
