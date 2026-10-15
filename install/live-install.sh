#!/usr/bin/env bash
# Run from the Arch live ISO, as root, after connecting to the internet.
#
#   mkdir -p /root/usb && mount -o ro /dev/disk/by-label/ARCHSTATION /root/usb
#   bash /root/usb/arch-station/install/live-install.sh
#
# Pre-fills archinstall with install/archinstall.json (i3, NM, pipewire, systemd-boot,
# Europe/Bucharest, user "dev" with sudo) plus the disk: the internal drive you pick here,
# wiped, EFI /boot + ext4 / encrypted with LUKS (passphrase asked at every boot).
# In the archinstall menu you only review and choose "Install".
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root
# Relocate into RAM first: the stick's mountpoint then doesn't matter (archinstall
# owns /mnt) and the final copy into the new system never reads from the stick.
if [ "$HERE" != /root/arch-station ]; then
  rm -rf /root/arch-station
  cp -r "$HERE" /root/arch-station
  exec bash /root/arch-station/install/live-install.sh "$@"
fi
CFG_SRC="$HERE/install/archinstall.json"
WORK=/tmp/arch-station-install
mkdir -p "$WORK"; chmod 700 "$WORK"

[ "$(id -u)" -eq 0 ] || { echo "run as root (you are on the live ISO, so just: bash $0)"; exit 1; }
[ -d /sys/firmware/efi ] || { echo "Not booted in UEFI mode — systemd-boot needs UEFI. Re-boot the stick in UEFI mode."; exit 1; }

if ! curl -fsI -m 10 https://geo.mirror.pkgbuild.com >/dev/null 2>&1; then
  echo "No internet. For Wi-Fi run:  iwctl  ->  station wlan0 connect <SSID>   then re-run this script."
  exit 1
fi

read -r -p "Hostname [arch-station]: " HOST
HOST="${HOST:-arch-station}"

while :; do
  read -r -s -p "Password for user 'dev' (also used for root): " P1; echo
  read -r -s -p "Repeat: " P2; echo
  [ -n "$P1" ] && [ "$P1" = "$P2" ] && break
  echo "Empty or mismatch, try again."
done
HASH="$(openssl passwd -6 -stdin <<<"$P1")"
unset P1 P2

# Disk + encryption. VM runs pass ARCH_STATION_DISK_JSON (unencrypted, nobody at the console).
DISK_JSON="$WORK/disk.json"
LUKS_PW=""
if [ -n "${ARCH_STATION_DISK_JSON:-}" ]; then
  cp "$ARCH_STATION_DISK_JSON" "$DISK_JSON"
  [ -s "$DISK_JSON" ] || { echo "ARCH_STATION_DISK_JSON is empty: the disk layout step failed."; exit 1; }
else
  mapfile -t DISKS < <(lsblk -dnpo NAME,TYPE,RM,TRAN | awk '$2 == "disk" && $3 == 0 && $4 != "usb" { print $1 }')
  [ "${#DISKS[@]}" -gt 0 ] || { echo "No internal disk found (lsblk)."; exit 1; }
  echo; echo "Internal disks:"
  lsblk -dno NAME,SIZE,MODEL "${DISKS[@]}" | nl -w2 -s') '
  while :; do
    read -r -p "Install on which disk [1]: " N; N="${N:-1}"
    [[ "$N" =~ ^[0-9]+$ ]] && [ "$N" -ge 1 ] && [ "$N" -le "${#DISKS[@]}" ] && break
  done
  DISK="${DISKS[$((N-1))]}"
  read -r -p "EVERYTHING on $DISK will be erased. Type the disk name ($(basename "$DISK")) to confirm: " C
  [ "$C" = "$(basename "$DISK")" ] || { echo "Not confirmed, nothing touched."; exit 1; }

  echo; echo "Disk encryption passphrase: asked at every boot, before login. Lose it and the data is gone."
  while :; do
    read -r -s -p "Encryption passphrase (min 8 chars): " L1; echo
    read -r -s -p "Repeat: " L2; echo
    [ "${#L1}" -ge 8 ] && [ "$L1" = "$L2" ] && break
    echo "Too short or mismatch, try again."
  done
  LUKS_PW="$L1"; unset L1 L2
  python3 "$HERE/install/disk-layout.py" "$DISK" luks > "$DISK_JSON"
fi

# Test hook (VM runs only): ARCH_STATION_DISK_JSON=<file with a disk_config> replaces the disk
# questions (no encryption) and makes archinstall run --silent. Never set it on the real laptop.
python3 - "$CFG_SRC" "$WORK/config.json" "$HOST" "$DISK_JSON" <<'PY'
import json, sys
src, dst, host, disk = sys.argv[1:]
cfg = json.load(open(src))
cfg["hostname"] = host
cfg["disk_config"] = json.load(open(disk))
json.dump(cfg, open(dst, "w"), indent=2)
PY
AI_ARGS=()
[ -n "${ARCH_STATION_DISK_JSON:-}" ] && AI_ARGS+=(--silent)

(umask 077; LUKS_PW="$LUKS_PW" python3 - "$WORK/creds.json" "$HASH" <<'PY'
import json, os, sys
dst, h = sys.argv[1:]
creds = {"users": [{"username": "dev", "enc_password": h, "sudo": True, "groups": ["wheel"]}],
         "root_enc_password": h}
if os.environ.get("LUKS_PW"):
    creds["encryption_password"] = os.environ["LUKS_PW"]   # read by archinstall for disk_encryption
json.dump(creds, open(dst, "w"), indent=2)
PY
)
unset LUKS_PW

cat <<MSG

==> Starting archinstall with your pre-made config.
    Everything is pre-filled, including the disk (wiped, LUKS-encrypted ext4).
    Review "Disk configuration" if you like, then choose:  Install
MSG
read -r -p "Press Enter to continue..."

archinstall --config "$WORK/config.json" --creds "$WORK/creds.json" "${AI_ARGS[@]}"
rm -f "$WORK/creds.json"

# archinstall silently skips encryption if it gets no passphrase, so check the result.
if [ -n "${DISK:-}" ]; then
  if lsblk -no FSTYPE "$DISK" | grep -qx crypto_LUKS; then
    echo "==> Root partition on $DISK is LUKS-encrypted."
  else
    echo "!!! WARNING: no LUKS partition found on $DISK. The install is NOT encrypted."
    read -r -p "Press Enter to continue anyway, or Ctrl+C and re-run live-install.sh..."
  fi
fi

# Drop the bundle into the new system so bootstrap.sh is waiting in ~/arch-station.
TARGET=""
for m in /mnt /mnt/archinstall; do
  [ -f "$m/etc/arch-release" ] && { TARGET="$m"; break; }
done
if [ -n "$TARGET" ] && [ -d "$TARGET/home/dev" ]; then
  cp -a "$HERE" "$TARGET/home/dev/arch-station"
  chown -R 1000:1000 "$TARGET/home/dev/arch-station"
  # exFAT on the stick has no real permission bits — normalise them.
  find "$TARGET/home/dev/arch-station" -type d -exec chmod 755 {} +
  find "$TARGET/home/dev/arch-station" -type f -exec chmod 644 {} +
  chmod 755 "$TARGET"/home/dev/arch-station/*.sh "$TARGET"/home/dev/arch-station/install/*.sh "$TARGET"/home/dev/arch-station/tools/*.sh "$TARGET"/home/dev/arch-station/tools/hooks/*
  find "$TARGET/home/dev/arch-station" -path "*/.local/bin/*" -type f -exec chmod 755 {} +
  # Any other script (shebang), e.g. ~/.fehbg, which i3 runs at login to set the wallpaper
  find "$TARGET/home/dev/arch-station" -path "*/.git" -prune -o -type f -size -1024k \
    -exec sh -c 'for f; do [ "$(head -c2 "$f")" = "#!" ] && chmod 755 "$f"; done; true' _ {} +
  [ -d "$TARGET/home/dev/arch-station/personal" ] && chmod -R go-rwx "$TARGET/home/dev/arch-station/personal"
  echo "==> Bundle copied to /home/dev/arch-station on the new system."
else
  echo "==> Could not find the mounted target. After reboot, copy the bundle off the stick:"
  echo "      sudo mount /dev/disk/by-label/ARCHSTATION /mnt && cp -r /mnt/arch-station ~ && sudo umount /mnt"
  echo "      chmod +x ~/arch-station/*.sh"
fi

cat <<MSG

==> Done. Reboot, remove the stick, log in as 'dev' (i3 session), open a terminal (Super+Enter):
      nmtui                       # connect Wi-Fi if needed
      ~/arch-station/bootstrap.sh  # packages, dotfiles, secrets, tailnet, VPN
MSG
