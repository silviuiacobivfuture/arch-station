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
# tools/stick-test.sh builds on a loop device (a file), and only there is a non-USB disk accepted.
if [[ "${STICK_TEST_LOOP:-}" = 1 && "$DEV" = /dev/loop* ]]; then :
else
  [ "$(lsblk -dno TRAN "$DEV")" = "usb" ] || { echo "$DEV is not a USB device — refusing."; exit 1; }
  [ "$(lsblk -dno TYPE "$DEV")" = "disk" ] || { echo "$DEV is not a whole disk (give /dev/sdX, not a partition)."; exit 1; }
fi
# Never the disk that holds the running system, this repo or the download cache.
for keep in / /boot /home "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; do
  src="$(findmnt -no SOURCE -T "$keep" 2>/dev/null | head -1 || true)"
  [ -b "$src" ] && [ "/dev/$(lsblk -no PKNAME "$src" 2>/dev/null | head -1)" = "$DEV" ] \
    && { echo "$DEV holds $keep of this machine: refusing."; exit 1; }
done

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

# The extensions (docs/extensions.md): the lock must match the list and the folders. As above,
# checked before anything is written. (The fetch itself runs as the user: station ext fetch.)
if [ -f "$HERE/personal/extensions.txt" ] || [ -f "$HERE/personal/extensions.lock" ]; then
  STATION_PERSONAL="$HERE/personal" bash "$HERE/tools/ext.sh" check \
    || { echo "The extensions do not match their lock (above). Run 'station ext fetch' as your user, then build the stick again."
         echo "Nothing was written to $DEV."; exit 1; }
fi

# shellcheck disable=SC1091
. "$HERE/install/stick-lib.sh"
bundle_part() { part_by_label "$DEV" ARCHSTATION; }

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
read -r _ VDIR < <(ventoy_get "$CACHE") || VDIR=""
[ -n "${VDIR:-}" ] || { echo "Ventoy: download or checksum failed (see above). Nothing was written to $DEV."; exit 1; }

# --- Arch ISO (install/iso.sh: the same download and checks tools/vm-test.sh uses)
# shellcheck disable=SC1091
. "$HERE/install/iso.sh"
AISO="$(arch_iso "$CACHE")" || { echo "Arch ISO: download or checksum failed (see above). Nothing was written to $DEV."; exit 1; }

# --- Pop!_OS ISOs: the "gaming machine" entries of the boot menu
PISOS=(); PFLAV=()
case "${WITH_POPOS:-both}" in
  none) ;;
  both) PFLAV=(intel nvidia) ;;
  intel|nvidia) PFLAV=("$WITH_POPOS") ;;
  *) echo "WITH_POPOS must be both, intel, nvidia or none"; exit 1 ;;
esac
for fl in "${PFLAV[@]}"; do
  f="$(popos_iso "$fl" "$CACHE")" && [ -n "$f" ] \
    || { echo "Pop!_OS $fl: download or checksum failed (see above). Nothing was written to $DEV."
         echo "Run again (the download resumes), or leave it out: WITH_POPOS=none."; exit 1; }
  PISOS+=("$f")
done

# --- Ubuntu ISO (newest 24.04.x desktop)
UISO=""
if [ "${SKIP_UBUNTU:-0}" != 1 ]; then
  UISO="$(ubuntu_iso "$CACHE")" && [ -n "$UISO" ] \
    || { echo "Ubuntu ISO: download or checksum failed (see above). Nothing was written to $DEV. Leave it out: SKIP_UBUNTU=1."; exit 1; }
fi

# All of it must fit: checked before the wipe.
need=$(( 512 * 1024 * 1024 ))   # the ARCHSTATION partition, Ventoy's own partition, file system overhead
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
  read -r -p "ERASE everything on $DEV and install Ventoy? Type the device name ($(basename "$DEV")) to confirm: " ok || ok=""
  [ "$ok" = "$(basename "$DEV")" ] || { echo "Not confirmed: nothing was written to $DEV."; exit 1; }
fi

for p in $(lsblk -lnpo NAME "$DEV" | tail -n +2); do
  while m="$(findmnt -nro TARGET -S "$p" | head -1)" && [ -n "$m" ]; do
    umount "$m" || { echo "$p is in use at $m (a file manager or a terminal?). Close it and run again. Nothing was written."; exit 1; }
  done
done
# From here the stick is being written. A stop in the middle leaves a stick that is not usable.
STEP="install Ventoy"; MNT=""
broken() {
  rc=$?; trap - EXIT
  if [ -n "$MNT" ]; then umount "$MNT" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; fi
  if [ "$rc" -ne 0 ]; then
    echo
    echo "xx  The build stopped at: $STEP (code $rc). The lines above give the cause."
    echo "xx  The stick is NOT usable as it is. Correct the cause and run the same command again:"
    echo "xx  the downloads are in cache/, so the second run only writes the stick."
  fi
  exit "$rc"
}
trap broken EXIT
trap 'echo; echo "interrupted"; exit 130' INT TERM
# Ventoy2Disk asks its own two "y" confirmations.
# -r 256: keep 256 MiB free at the end for the ARCHSTATION partition.
if [ "${CONFIRMED_DEV:-}" = "$(basename "$DEV")" ]; then
  (cd "$VDIR" && printf 'y\ny\n' | ./Ventoy2Disk.sh -I -g -r 256 "$DEV")
else
  (cd "$VDIR" && ./Ventoy2Disk.sh -I -g -r 256 "$DEV")
fi
settle() { partprobe "$DEV" 2>/dev/null || true; udevadm settle 2>/dev/null || true; sleep 2; }
settle
# Ventoy's installer must have made its two partitions: nothing else is formatted otherwise.
PV="$(part_by_label "$DEV" Ventoy)"; PE="$(part_by_label "$DEV" VTOYEFI)"
[ -n "$PV" ] && [ -n "$PE" ] || { echo "Ventoy did not install on $DEV (no 'Ventoy' and 'VTOYEFI' partitions)."; exit 1; }
[ "$(lsblk -lnpo NAME "$DEV" | tail -n +2 | wc -l)" -eq 2 ] || { echo "$DEV has not exactly the 2 Ventoy partitions: stopping before a third is made."; exit 1; }
STEP="make the ARCHSTATION partition"
sgdisk -n 3:0:0 -t 3:0700 -c 3:ARCHSTATION "$DEV"
settle
P3="$(lsblk -lnpo NAME "$DEV" | sed -n 4p)"   # disk, ventoy data, VTOYEFI, then ours
[ -b "$P3" ] && [ "$P3" != "$PV" ] && [ "$P3" != "$PE" ] || { echo "the new third partition did not appear on $DEV."; exit 1; }
mkfs.vfat -F 32 -n ARCHSTATION "$P3"
settle

MNT="$(mktemp -d)"
mount "$PV" "$MNT"
echo "==> copying the ISOs (this takes a few minutes)"
for f in "$AISO" "${PISOS[@]}" $UISO; do
  STEP="copy $f to the stick"; echo "    $f"
  cp "$CACHE/$f" "$MNT/"
done
# The Ventoy boot menu: entries named by purpose (dev machine / gaming machine).
STEP="write the boot menu"
write_ventoy_json "$MNT"
sync
# Read every ISO back from the stick: a bad or fake-capacity stick shows here, not on the Dell.
# (Unmount and mount again, so the read comes from the stick and not from memory.)
umount "$MNT"; mount -o ro "$PV" "$MNT"
for f in "$AISO" "${PISOS[@]}" $UISO; do
  STEP="read $f back from the stick"; echo "    verifying $f on the stick..."
  cmp -s "$CACHE/$f" "$MNT/$f" || { echo "$f on the stick is not equal to the download: the stick is defective (or a fake-capacity stick)."; exit 1; }
done
ls -la "$MNT"; umount "$MNT"; rmdir "$MNT"; MNT=""
STEP="copy the repo to the ARCHSTATION partition"
echo "==> copying the repo to the ARCHSTATION partition"
copy_bundle "$(bundle_part)" "$HERE" "$OVERLAY"
STEP="done"
echo "==> Stick ready. Boot the machine from it (UEFI). The boot menu asks what the machine is for:"
echo "      Dev machine     -> Arch live ISO; at the root prompt type:"
echo "                         mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go"
echo "      Gaming machine  -> Pop!_OS installer (its own guided install)"
echo "    Update the stick later without a rebuild:  sudo bash <stick>/update"
