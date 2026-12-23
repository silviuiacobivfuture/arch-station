#!/usr/bin/env bash
# The install engine. Normally started by the guided installer (install/wizard.sh):
#
#   mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go
#
# Run on its own (plain prompts), from the Arch live ISO as root with internet:
#   bash /s/arch-station/install/live-install.sh
#
# Pre-fills archinstall with install/archinstall.json (i3, NM, pipewire, systemd-boot,
# Europe/Bucharest, user "dev" with sudo) plus the disk: the internal drive you pick,
# wiped, EFI /boot + ext4 / encrypted with LUKS (passphrase asked at every boot).
# Answers can come pre-filled from the wizard (then archinstall runs --silent):
#   ARCH_STATION_HOST, ARCH_STATION_PW_HASH (sha512-crypt), ARCH_STATION_DISK, ARCH_STATION_LUKS_PW
# Otherwise it asks, and in the archinstall menu you only review and choose "Install".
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

WIZARD=""; [ -n "${ARCH_STATION_DISK:-}" ] && WIZARD=1   # answers pre-filled by install/wizard.sh

HOST="${ARCH_STATION_HOST:-}"
if [ -z "$HOST" ]; then
  read -r -p "Hostname [arch-station]: " HOST
  HOST="${HOST:-arch-station}"
fi

if [ -n "${ARCH_STATION_PW_HASH:-}" ]; then
  HASH="$ARCH_STATION_PW_HASH"
else
  while :; do
    read -r -s -p "Password for user 'dev' (also used for root): " P1; echo
    read -r -s -p "Repeat: " P2; echo
    [ -n "$P1" ] && [ "$P1" = "$P2" ] && break
    echo "Empty or mismatch, try again."
  done
  HASH="$(openssl passwd -6 -stdin <<<"$P1")"
  unset P1 P2
fi
unset ARCH_STATION_PW_HASH

# Disk + encryption. VM runs pass ARCH_STATION_DISK_JSON (unencrypted, nobody at the console).
DISK_JSON="$WORK/disk.json"
LUKS_PW=""
if [ -n "${ARCH_STATION_DISK_JSON:-}" ]; then
  cp "$ARCH_STATION_DISK_JSON" "$DISK_JSON"
  [ -s "$DISK_JSON" ] || { echo "ARCH_STATION_DISK_JSON is empty: the disk layout step failed."; exit 1; }
elif [ -n "$WIZARD" ]; then
  # Disk chosen and erase confirmed in the wizard.
  DISK="$ARCH_STATION_DISK"
  [ -b "$DISK" ] || { echo "ARCH_STATION_DISK=$DISK is not a block device."; exit 1; }
  LUKS_PW="${ARCH_STATION_LUKS_PW:-}"
  [ "${#LUKS_PW}" -ge 8 ] || { echo "wizard gave no encryption passphrase (min 8 chars)."; exit 1; }
  unset ARCH_STATION_LUKS_PW
  python3 "$HERE/install/disk-layout.py" "$DISK" luks > "$DISK_JSON"
  [ -s "$DISK_JSON" ] || { echo "disk-layout.py produced no layout for $DISK."; exit 1; }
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
[ -n "$WIZARD" ] && AI_ARGS+=(--silent)   # the wizard already showed the summary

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

if [ -z "$WIZARD" ]; then
  cat <<MSG

==> Starting archinstall with your pre-made config.
    Everything is pre-filled, including the disk (wiped, LUKS-encrypted ext4).
    Review "Disk configuration" if you like, then choose:  Install
MSG
  read -r -p "Press Enter to continue..."
else
  echo "==> archinstall: partitioning, encrypting and installing (output below)"
fi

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
  # First graphical login opens the guided station setup (install/first-boot.sh) once.
  # LightDM's Xsession sources ~/.xprofile. Not for VM test runs (no one at the screen).
  if [ -z "${ARCH_STATION_DISK_JSON:-}" ] && [ ! -e "$TARGET/home/dev/.xprofile" ]; then
    cat > "$TARGET/home/dev/.xprofile" <<'XP'
# arch-station first-boot hook: opens the guided station setup at login until it succeeds.
# Written by install/live-install.sh; install/first-boot.sh deletes this file when done.
if [ ! -e "$HOME/.config/arch-station/first-boot-done" ] && [ -f "$HOME/arch-station/install/first-boot.sh" ]; then
  for t in xterm xfce4-terminal alacritty kitty; do command -v "$t" >/dev/null && break; done
  case "$t" in
    xterm) (sleep 3; xterm -title "station setup" -geometry 150x45 -fa Monospace -fs 11 -e bash "$HOME/arch-station/install/first-boot.sh") & ;;
    *)     (sleep 3; "$t" -e bash "$HOME/arch-station/install/first-boot.sh") & ;;
  esac
fi
XP
    chown 1000:1000 "$TARGET/home/dev/.xprofile"
    # Stock i3 config minus its first-run wizard, so no "generate a config?" popup covers the
    # setup window. bootstrap.sh replaces it with the station's config (backing this one up).
    if [ -f "$TARGET/etc/i3/config" ] && [ ! -e "$TARGET/home/dev/.config/i3/config" ]; then
      install -d -o 1000 -g 1000 "$TARGET/home/dev/.config" "$TARGET/home/dev/.config/i3"
      sed '/i3-config-wizard/d' "$TARGET/etc/i3/config" > "$TARGET/home/dev/.config/i3/config"
      chown 1000:1000 "$TARGET/home/dev/.config/i3/config"
    fi
    echo "==> First login will open the guided station setup."
  fi
else
  echo "==> Could not find the mounted target. After reboot, copy the bundle off the stick:"
  echo "      sudo mount /dev/disk/by-label/ARCHSTATION /mnt && cp -r /mnt/arch-station ~ && sudo umount /mnt"
  echo "      chmod +x ~/arch-station/*.sh"
fi

[ -n "$WIZARD" ] && exit 0   # the wizard shows its own "installed, reboot?" screen
cat <<MSG

==> Done. Reboot, remove the stick, log in as 'dev' (i3 session). The station setup window
    opens by itself. If it doesn't, open a terminal (Super+Enter) and run:
      bash ~/arch-station/install/first-boot.sh
MSG
