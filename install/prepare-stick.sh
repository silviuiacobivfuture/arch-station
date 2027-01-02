#!/usr/bin/env bash
# Run on any Linux machine with the repo:  sudo install/prepare-stick.sh /dev/sdX
#
# 1. Downloads + sha256-verifies Ventoy and the Arch ISO (versions and checksums pinned in
#    install/versions.env), the newest Pop!_OS ISOs and the Ubuntu 24.04 desktop ISO
#    (into ./cache, BEFORE touching the stick — a failed download never leaves you
#    with a blank stick).
# 2. WIPES /dev/sdX and installs Ventoy (GPT).
# 3. Copies the ISOs onto the Ventoy partition, and this arch-station bundle onto a small
#    extra FAT32 partition labelled ARCHSTATION at the end of the stick (including the
#    gitignored personal/ overlay, so the stick is complete while the repo stays clean). (Inside an ISO
#    booted by Ventoy the Ventoy partition itself is usually locked by Ventoy's
#    device-mapper, so the live environment mounts ARCHSTATION instead.)
#
# Env knobs (install/make-stick.sh, the wizard, sets these for you):
#   SKIP_UBUNTU=1        leave the Ubuntu ISO out
#   WITH_POPOS=both|intel|nvidia|none   Pop!_OS ISOs for the "gaming machine" boot entries [both]
#   REFRESH=1            don't wipe: only re-copy the repo onto the existing ARCHSTATION partition
#   CONFIRMED_DEV=sdX    the wizard already got the typed confirmation; don't ask again
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root
CACHE="$HERE/cache"
DEV="${1:-}"

[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }
[ -b "$DEV" ] || { echo "usage: sudo $0 /dev/sdX   (see lsblk)"; exit 1; }
[ "$(lsblk -dno TRAN "$DEV")" = "usb" ] || { echo "$DEV is not a USB device — refusing."; exit 1; }
[ "$(lsblk -dno TYPE "$DEV")" = "disk" ] || { echo "$DEV is not a whole disk (give /dev/sdX, not a partition)."; exit 1; }

# The stick's file system has no permissions and no encryption. When the overlay is sealed
# inside personal/secrets.tar.gpg (tools/make-secrets.sh), only that archive goes on the stick.
# Checked here, before anything is written: a stale archive must not cost a wiped stick.
OVERLAY=none; P="$HERE/personal"
if [ -f "$P/.overlay-sealed" ] && [ -f "$P/secrets.tar.gpg" ]; then
  stale="$(find "$P" -type f -newer "$P/secrets.tar.gpg" ! -name 'secrets.tar.gpg*' ! -name '.overlay-sealed' | head -3)"
  if [ -n "$stale" ]; then
    echo "personal/ changed after the archive was made (e.g. ${stale//$'\n'/, })."
    echo "Run 'station secrets' (tools/make-secrets.sh) first, then build the stick again."
    exit 1
  fi
  OVERLAY=sealed
elif [ -d "$P" ]; then
  OVERLAY=clear
  echo "!!  personal/ is not sealed in the archive: it goes onto the stick UNENCRYPTED."
  echo "    Run 'station secrets' (tools/make-secrets.sh) once to seal it."
fi

# shellcheck disable=SC1091
. "$HERE/install/stick-lib.sh"
bundle_part() { lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="ARCHSTATION"{print $1; exit}'; }

if [ "${REFRESH:-0}" = 1 ]; then
  P="$(bundle_part)"
  [ -n "$P" ] || { echo "no ARCHSTATION partition on $DEV: build the stick first (without REFRESH)"; exit 1; }
  echo "==> refreshing the bundle on $P (ISOs untouched)"
  copy_bundle "$P" "$HERE" "$OVERLAY"
  echo "==> Stick refreshed."
  exit 0
fi

for t in sgdisk mkfs.vfat partprobe curl sha256sum; do
  command -v "$t" >/dev/null || { echo "missing $t: sudo pacman -S --needed gptfdisk dosfstools parted curl"; exit 1; }
done

mkdir -p "$CACHE"; cd "$CACHE"

# --- Ventoy (version + checksum pinned in install/versions.env; "latest" = newest release)
read -r _ VDIR < <(ventoy_get "$CACHE")
[ -n "${VDIR:-}" ] || { echo "Ventoy download failed"; exit 1; }

# --- Arch ISO (install/iso.sh: the same download and checks tools/vm-test.sh uses)
# shellcheck disable=SC1091
. "$HERE/install/iso.sh"
AISO="$(arch_iso "$CACHE")"

# --- Pop!_OS ISOs: the "gaming machine" entries of the boot menu
PISOS=()
case "${WITH_POPOS:-both}" in
  none) ;;
  both) PISOS+=("$(popos_iso intel "$CACHE")" "$(popos_iso nvidia "$CACHE")") ;;
  intel|nvidia) PISOS+=("$(popos_iso "$WITH_POPOS" "$CACHE")") ;;
  *) echo "WITH_POPOS must be both, intel, nvidia or none"; exit 1 ;;
esac

# --- Ubuntu ISO (newest 24.04.x desktop)
UISO=""
[ "${SKIP_UBUNTU:-0}" = 1 ] || UISO="$(ubuntu_iso "$CACHE")"

# All of it must fit: checked before the wipe.
need=$(( 300 * 1024 * 1024 ))
for f in "$AISO" "${PISOS[@]}" $UISO; do need=$(( need + $(stat -c %s "$CACHE/$f") )); done
have="$(lsblk -bdno SIZE "$DEV")"
if [ "$need" -gt "$have" ]; then
  echo "$DEV is too small: the ISOs need $(( need / 1024 / 1024 / 1024 + 1 )) GB, the stick has $(( have / 1024 / 1024 / 1024 )) GB."
  echo "Use a larger stick, or leave ISOs out: WITH_POPOS=intel|nvidia|none, SKIP_UBUNTU=1."
  exit 1
fi

echo
lsblk -o NAME,SIZE,MODEL,LABEL,MOUNTPOINTS "$DEV"
echo
if [ "${CONFIRMED_DEV:-}" != "$(basename "$DEV")" ]; then
  read -r -p "ERASE everything on $DEV and install Ventoy? Type the device name ($(basename "$DEV")) to confirm: " ok
  [ "$ok" = "$(basename "$DEV")" ] || { echo "aborted"; exit 1; }
fi

for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do umount "$p" 2>/dev/null || true; done
# Ventoy2Disk asks its own two "y" confirmations.
# -r 256: keep 256 MiB free at the end for the ARCHSTATION partition.
if [ "${CONFIRMED_DEV:-}" = "$(basename "$DEV")" ]; then
  (cd "$VDIR" && printf 'y\ny\n' | ./Ventoy2Disk.sh -I -g -r 256 "$DEV")
else
  (cd "$VDIR" && ./Ventoy2Disk.sh -I -g -r 256 "$DEV")
fi
partprobe "$DEV" || true; sleep 2
sgdisk -n 3:0:0 -t 3:0700 -c 3:ARCHSTATION "$DEV"
partprobe "$DEV" || true; sleep 2
P3="$(lsblk -lnpo NAME "$DEV" | sed -n 4p)"   # disk, ventoy data, VTOYEFI, then ours
mkfs.vfat -F 32 -n ARCHSTATION "$P3"

partprobe "$DEV" || true; sleep 3
MNT="$(mktemp -d)"
mount "$(lsblk -lnpo NAME "$DEV" | sed -n 2p)" "$MNT"
echo "==> copying ISOs + bundle (this takes a few minutes)"
cp "$CACHE/$AISO" "$MNT/"
for f in "${PISOS[@]}" $UISO; do cp "$CACHE/$f" "$MNT/"; done
# The Ventoy boot menu: entries named by purpose (dev machine / gaming machine).
write_ventoy_json "$MNT"
sync; ls -la "$MNT"; umount "$MNT"

rmdir "$MNT"
echo "==> copying the repo to the ARCHSTATION partition"
copy_bundle "$(bundle_part)" "$HERE" "$OVERLAY"
echo "==> Stick ready. Boot the machine from it (UEFI). The boot menu asks what the machine is for:"
echo "      Dev machine     -> Arch live ISO; at the root prompt type:"
echo "                         mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go"
echo "      Gaming machine  -> Pop!_OS installer (its own guided install)"
echo "    Update the stick later without a rebuild:  sudo bash <stick>/update"
