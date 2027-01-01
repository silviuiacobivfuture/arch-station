#!/usr/bin/env bash
# Run on any Linux machine with the repo:  sudo install/prepare-stick.sh /dev/sdX
#
# 1. Downloads + sha256-verifies Ventoy and the Arch ISO (versions and checksums pinned in
#    install/versions.env) and the Ubuntu 24.04 desktop ISO
#    (into ./cache, BEFORE touching the stick — a failed download never leaves you
#    with a blank stick).
# 2. WIPES /dev/sdX and installs Ventoy (GPT).
# 3. Copies both ISOs onto the Ventoy partition, and this arch-station bundle onto a small
#    extra FAT32 partition labelled ARCHSTATION at the end of the stick (including the
#    gitignored personal/ overlay, so the stick is complete while the repo stays clean). (Inside an ISO
#    booted by Ventoy the Ventoy partition itself is usually locked by Ventoy's
#    device-mapper, so the live environment mounts ARCHSTATION instead.)
#
# Env knobs (install/make-stick.sh, the wizard, sets these for you):
#   SKIP_UBUNTU=1        leave the Ubuntu ISO out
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

bundle_part() { lsblk -lnpo NAME,LABEL "$DEV" | awk '$2=="ARCHSTATION"{print $1; exit}'; }
copy_bundle() {  # <partition>: replace arch-station/ on it with the current repo (+ personal/)
  local mnt; mnt="$(mktemp -d)"
  mount "$1" "$mnt"
  rm -rf "$mnt/arch-station"; mkdir -p "$mnt/arch-station"
  local overlay=()
  [ "$OVERLAY" = sealed ] && overlay=(--exclude='./personal/*')
  tar -C "$HERE" --exclude=./cache --exclude='__pycache__' "${overlay[@]}" -cf - . \
    | tar -C "$mnt/arch-station" --no-same-owner --no-same-permissions -xf -
  if [ ${#overlay[@]} -gt 0 ]; then
    mkdir -p "$mnt/arch-station/personal"
    cp "$HERE/personal/secrets.tar.gpg" "$HERE/personal/.overlay-sealed" "$mnt/arch-station/personal/"
  fi
  # Short entry point, typed on the live ISO:  mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go
  printf '%s\n' '# arch-station: start the guided installer from the Arch live ISO:  bash /s/go' \
    'exec bash "$(dirname "$0")/arch-station/install/wizard.sh" "$@"' > "$mnt/go"
  sync
  echo "    $(find "$mnt/arch-station" -type f | wc -l) files, $(du -sh "$mnt/arch-station" | cut -f1)" \
       "$( if [ ${#overlay[@]} -gt 0 ]; then echo '(personal overlay: encrypted archive only)'; elif [ -d "$mnt/arch-station/personal" ]; then echo '(personal overlay included, NOT encrypted)'; else echo '(no personal overlay)'; fi )"
  umount "$mnt"; rmdir "$mnt"
}

if [ "${REFRESH:-0}" = 1 ]; then
  P="$(bundle_part)"
  [ -n "$P" ] || { echo "no ARCHSTATION partition on $DEV: build the stick first (without REFRESH)"; exit 1; }
  echo "==> refreshing the bundle on $P (ISOs untouched)"
  copy_bundle "$P"
  echo "==> Stick refreshed."
  exit 0
fi

for t in sgdisk mkfs.vfat partprobe curl sha256sum; do
  command -v "$t" >/dev/null || { echo "missing $t: sudo pacman -S --needed gptfdisk dosfstools parted curl"; exit 1; }
done

mkdir -p "$CACHE"; cd "$CACHE"
fetch() {  # url file — skip if already cached (sha256 check below catches a bad cache; delete ./cache to redo)
  [ -s "$2" ] && return 0
  curl -fL --retry 3 -o "$2.part" "$1"
  mv "$2.part" "$2"
}

# --- Ventoy (version + checksum pinned in install/versions.env; "latest" = newest release)
# shellcheck disable=SC1091
. "$HERE/install/versions.env"
VTAG="${VENTOY_VERSION:-latest}"
if [ "$VTAG" = latest ]; then
  VTAG="$(curl -fsSL https://api.github.com/repos/ventoy/Ventoy/releases/latest | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p')"
  VENTOY_SHA256=""
fi
VTGZ="ventoy-$VTAG-linux.tar.gz"
fetch "https://github.com/ventoy/Ventoy/releases/download/v$VTAG/$VTGZ" "$VTGZ"
if [ -n "${VENTOY_SHA256:-}" ]; then
  echo "$VENTOY_SHA256  $VTGZ" | sha256sum -c -
else
  curl -fsSL "https://github.com/ventoy/Ventoy/releases/download/v$VTAG/sha256.txt" -o ventoy-sha256.txt
  grep " $VTGZ\$" ventoy-sha256.txt | sha256sum -c -
fi
rm -rf "ventoy-$VTAG"; tar xzf "$VTGZ"

# --- Arch ISO (install/iso.sh: the same download and checks tools/vm-test.sh uses)
# shellcheck disable=SC1091
. "$HERE/install/iso.sh"
AISO="$(arch_iso "$CACHE")"

# --- Ubuntu ISO (newest 24.04.x desktop)
UISO=""
if [ "${SKIP_UBUNTU:-0}" != 1 ]; then
  UMIR="https://releases.ubuntu.com/24.04"
  curl -fsSL "$UMIR/SHA256SUMS" -o ubuntu-SHA256SUMS
  UISO="$(grep -oE 'ubuntu-24\.04[0-9.]*-desktop-amd64\.iso' ubuntu-SHA256SUMS | sort -V | tail -1)"
  fetch "$UMIR/$UISO" "$UISO"
  grep "[ *]$UISO\$" ubuntu-SHA256SUMS | sed 's/ \*/  /' | sha256sum -c -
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
  (cd "ventoy-$VTAG" && printf 'y\ny\n' | ./Ventoy2Disk.sh -I -g -r 256 "$DEV")
else
  (cd "ventoy-$VTAG" && ./Ventoy2Disk.sh -I -g -r 256 "$DEV")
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
[ -n "$UISO" ] && cp "$CACHE/$UISO" "$MNT/"
# Ventoy menu tip under the Arch entry: the one line to type once the live ISO is up.
mkdir -p "$MNT/ventoy"
cat > "$MNT/ventoy/ventoy.json" <<JSON
{
  "menu_tip": {
    "left": "5%", "top": "78%", "color": "green",
    "tips": [
      { "image": "/$AISO",
        "tip1": "arch-station: boot this, wait for the root prompt, then type:",
        "tip2": "mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go" }
    ]
  }
}
JSON
sync; ls -la "$MNT"; umount "$MNT"

rmdir "$MNT"
echo "==> copying the repo to the ARCHSTATION partition"
copy_bundle "$(bundle_part)"
echo "==> Stick ready. Boot the machine from it (UEFI), pick the Arch ISO in the Ventoy menu, then:"
echo "      mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go"
