#!/usr/bin/env bash
# Run from the Arch live ISO, as root, after connecting to the internet.
#
#   mkdir -p /root/usb && mount -o ro /dev/disk/by-label/ARCHSTATION /root/usb
#   bash /root/usb/arch-station/install/live-install.sh
#
# Pre-fills archinstall with archinstall/user_configuration.json (i3, NM, pipewire,
# systemd-boot, Europe/Bucharest, user "dev" with sudo). The ONLY things left to pick
# in the archinstall menu are the disk ("Disk configuration" -> best-effort default
# layout -> pick the laptop's drive -> ext4) and then "Install".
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

# Test hook (VM runs only): ARCH_STATION_DISK_JSON=<file with a disk_config> pre-answers the
# disk question and makes archinstall run --silent. Never set it on the real laptop.
python3 - "$CFG_SRC" "$WORK/config.json" "$HOST" "${ARCH_STATION_DISK_JSON:-}" <<'PY'
import json, sys
src, dst, host, disk = sys.argv[1:]
cfg = json.load(open(src))
cfg["hostname"] = host
if disk:
    cfg["disk_config"] = json.load(open(disk))
json.dump(cfg, open(dst, "w"), indent=2)
PY
AI_ARGS=()
[ -n "${ARCH_STATION_DISK_JSON:-}" ] && AI_ARGS+=(--silent)

python3 - "$WORK/creds.json" "$HASH" <<'PY'
import json, sys
dst, h = sys.argv[1:]
json.dump({"users": [{"username": "dev", "enc_password": h, "sudo": True, "groups": ["wheel"]}],
           "root_enc_password": h}, open(dst, "w"), indent=2)
PY
chmod 600 "$WORK/creds.json"

cat <<MSG

==> Starting archinstall with your pre-made config.
    In the menu:  Disk configuration -> "Use a best-effort default partition layout"
                  -> select the laptop's internal drive (it WILL be wiped) -> ext4
                  -> (separate /home: your call, "No" is simplest)
    Then choose:  Install
MSG
read -r -p "Press Enter to continue..."

archinstall --config "$WORK/config.json" --creds "$WORK/creds.json" "${AI_ARGS[@]}"
rm -f "$WORK/creds.json"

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
