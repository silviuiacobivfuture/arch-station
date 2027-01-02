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
# Optional, wizard or by hand (defaults in brackets):
#   ARCH_STATION_USER [dev], ARCH_STATION_TZ [archinstall.json], ARCH_STATION_KEYMAP [archinstall.json]
#   ARCH_STATION_GFX [open]: "nvidia" also installs NVIDIA's driver (nvidia-open-dkms)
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
trap 'rm -f "$WORK/creds.json"' EXIT   # the disk passphrase is in it
# Everything this script prints also goes to a file; diag.sh copies it to the stick.
# archinstall itself keeps the real terminal (descriptors 3 and 4) and writes its own log.
LOG=/var/log/arch-station-install.log
exec 3>&1 4>&2
exec > >(tee -a "$LOG") 2>&1

[ "$(id -u)" -eq 0 ] || { echo "run as root (you are on the live ISO, so just: bash $0)"; exit 1; }
[ -d /sys/firmware/efi ] || { echo "Not booted in UEFI mode — systemd-boot needs UEFI. Re-boot the stick in UEFI mode."; exit 1; }

if ! curl -fsI -m 10 https://geo.mirror.pkgbuild.com >/dev/null 2>&1; then
  echo "No internet. For Wi-Fi run:  iwctl  ->  station wlan0 connect <SSID>   then re-run this script."
  exit 1
fi

U="${ARCH_STATION_USER:-dev}"
[[ "$U" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "ARCH_STATION_USER='$U' is not a valid user name."; exit 1; }
TZ_NAME="${ARCH_STATION_TZ:-}"; KEYMAP="${ARCH_STATION_KEYMAP:-}"
[ -z "$TZ_NAME" ] || [ -f "/usr/share/zoneinfo/$TZ_NAME" ] || { echo "ARCH_STATION_TZ='$TZ_NAME' is not a time zone."; exit 1; }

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
    read -r -s -p "Password for user '$U' (also used for root): " P1; echo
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
python3 - "$CFG_SRC" "$WORK/config.json" "$HOST" "$DISK_JSON" "$TZ_NAME" "$KEYMAP" <<'PY'
import json, sys
src, dst, host, disk, tz, keymap = sys.argv[1:]
cfg = json.load(open(src))
cfg["hostname"] = host
if tz:
    cfg["timezone"] = tz
if keymap:
    cfg["locale_config"]["kb_layout"] = keymap
cfg["disk_config"] = json.load(open(disk))
json.dump(cfg, open(dst, "w"), indent=2)
PY
AI_ARGS=()
[ -n "${ARCH_STATION_DISK_JSON:-}" ] && AI_ARGS+=(--silent)
[ -n "$WIZARD" ] && AI_ARGS+=(--silent)   # the wizard already showed the summary

(umask 077; LUKS_PW="$LUKS_PW" python3 - "$WORK/creds.json" "$HASH" "$U" <<'PY'
import json, os, sys
dst, h, user = sys.argv[1:]
creds = {"users": [{"username": user, "enc_password": h, "sudo": True, "groups": ["wheel"]}],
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

# An ISO that is some months old has an old package keyring: the install then stops at
# "invalid or corrupted package (PGP signature)". The clock must be right for that too.
timedatectl set-ntp true 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -qx yes && break; sleep 1; done
timedatectl show -p NTPSynchronized --value 2>/dev/null | grep -qx yes || echo "!!  The clock is not synchronised (date: $(date)). A wrong clock makes downloads fail."
pacman -Sy --noconfirm --needed archlinux-keyring >/dev/null 2>&1 || echo "!!  Could not refresh the package keyring (continuing with the ISO's own)."

ai_rc=0
archinstall --config "$WORK/config.json" --creds "$WORK/creds.json" "${AI_ARGS[@]}" >&3 2>&4 || ai_rc=$?
rm -f "$WORK/creds.json"
if [ "$ai_rc" -ne 0 ]; then
  echo "xx  archinstall stopped with code $ai_rc. Its last lines:"
  tail -15 /var/log/archinstall/install.log 2>/dev/null | sed 's/^/    /' || true
  exit "$ai_rc"
fi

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

# First-boot hardening: the known causes of a black screen after the reboot.
if [ -n "$TARGET" ]; then
  # 0. An NVIDIA card on the open nouveau driver. The wizard detects the card and asks;
  #    "nvidia" installs NVIDIA's own driver, built for both kernels (dkms). archinstall's
  #    own driver choice stays "All open-source": its names change between releases.
  if [ "${ARCH_STATION_GFX:-open}" = nvidia ]; then
    echo "==> Graphics: installing NVIDIA's driver (nvidia-open-dkms) for linux and linux-lts"
    if arch-chroot "$TARGET" pacman -S --noconfirm --needed linux-headers linux-lts-headers nvidia-open-dkms nvidia-utils; then
      # Early mode-setting would load nouveau from the initramfs before NVIDIA's module.
      sed -i -E '/^HOOKS=/ s/ kms( |\))/\1/' "$TARGET/etc/mkinitcpio.conf"
      arch-chroot "$TARGET" mkinitcpio -P || echo "!!  mkinitcpio failed: boot the 'safe graphics' entry and run: sudo mkinitcpio -P"
      # The module must exist for each kernel: a kernel without it has no graphics driver at all.
      for kv in "$TARGET"/usr/lib/modules/*/; do
        kv="$(basename "$kv")"
        if ! arch-chroot "$TARGET" modinfo -k "$kv" nvidia >/dev/null 2>&1; then
          echo "!!  NVIDIA module NOT built for kernel $kv: that kernel's boot entry shows a black screen. Use the other kernel, or 'safe graphics'."
          BOOT_BAD=1
        fi
      done
    else
      echo "!!  NVIDIA driver not installed (see above). The system keeps the open driver."
    fi
  fi
  # 1. LightDM can start before the graphics driver is ready (fast NVMe): it then shows
  #    nothing. With this setting it waits for a graphical seat.
  if [ -f "$TARGET/etc/lightdm/lightdm.conf" ]; then
    sed -i -E 's/^#?logind-check-graphical=.*/logind-check-graphical=true/' "$TARGET/etc/lightdm/lightdm.conf"
  fi
  # 2. A graphics driver that fails at kernel mode-setting blanks the screen before the disk
  #    passphrase prompt. A second boot entry without mode-setting always shows the console.
  E="$TARGET/boot/loader/entries"
  if [ -d "$E" ]; then
    SRC="$(grep -lE '^linux .*vmlinuz-linux-lts' "$E"/*.conf 2>/dev/null | grep -v fallback | head -1 || true)"
    [ -n "$SRC" ] || SRC="$(find "$E" -maxdepth 1 -name '*.conf' ! -name '*fallback*' | sort | head -1)"
    if [ -n "$SRC" ] && [ ! -e "$E/safe-graphics.conf" ]; then
      # Text console as well: Xorg has no driver without mode-setting, so LightDM would
      # show a second black screen. The console always works, and the logs are there.
      sed -E 's/^title .*/title Arch Linux (safe graphics: pick this if the screen stays black)/; s/^(options .*)$/\1 nomodeset systemd.unit=multi-user.target/' \
        "$SRC" > "$E/safe-graphics.conf"
      echo "==> Boot menu: added 'safe graphics' (no kernel mode-setting, text console)."
    fi
    L="$TARGET/boot/loader/loader.conf"   # the menu must stay visible long enough to pick it
    if ! grep -qE '^timeout +[1-9]' "$L" 2>/dev/null; then
      { grep -vE '^timeout' "$L" 2>/dev/null || true; echo "timeout 5"; } > "$L.new" && mv "$L.new" "$L"
    fi
  fi
fi

# Boot check: a machine that restarts into a black screen often has no usable boot path.
# Every line is also in the log that the wizard saves on the stick.
if [ -n "$TARGET" ]; then
  echo "==> Boot check"
  BOOT_BAD="${BOOT_BAD:-0}"
  bc() { if [ "$1" = ok ]; then echo "    ok    $2"; else echo "    FAIL  $2"; BOOT_BAD=1; fi; }
  B="$TARGET/boot"
  [ -s "$B/EFI/systemd/systemd-bootx64.efi" ] && bc ok "boot loader on the EFI partition" || bc fail "boot loader missing: $B/EFI/systemd/systemd-bootx64.efi"
  # The fallback path: firmware that loses its boot entry (seen on Dell) starts this file.
  if [ ! -s "$B/EFI/BOOT/BOOTX64.EFI" ] && [ -s "$B/EFI/systemd/systemd-bootx64.efi" ]; then
    mkdir -p "$B/EFI/BOOT" && cp "$B/EFI/systemd/systemd-bootx64.efi" "$B/EFI/BOOT/BOOTX64.EFI"
  fi
  [ -s "$B/EFI/BOOT/BOOTX64.EFI" ] && bc ok "fallback boot loader (EFI/BOOT/BOOTX64.EFI)" || bc fail "fallback boot loader missing"
  n=0
  for f in "$B"/loader/entries/*.conf; do
    [ -f "$f" ] || continue; n=$((n+1))
    for k in $(awk '$1 == "linux" || $1 == "initrd" { print $2 }' "$f"); do
      [ -s "$B$k" ] || bc fail "$(basename "$f") names a missing file: $k"
    done
    grep -qE '^options .*(root=|cryptdevice=|rd\.luks)' "$f" || bc fail "$(basename "$f") has no root= option"
  done
  [ "$n" -gt 0 ] && bc ok "$n boot entries" || bc fail "no boot entries in $B/loader/entries"
  if command -v efibootmgr >/dev/null; then
    efibootmgr 2>/dev/null | grep -qi 'Linux Boot Manager' && bc ok "firmware boot entry 'Linux Boot Manager'" \
      || echo "    note  no firmware boot entry: the machine uses the fallback boot loader"
  fi
  if [ "$BOOT_BAD" = 1 ]; then
    echo "!!! The boot check found a defect. The new system will possibly not start."
    echo "    Do not remove the stick. The log on the stick has the lines above."
    [ -n "$WIZARD" ] || read -r -p "Press Enter to continue..."
  fi
fi

if [ -n "$TARGET" ] && [ -d "$TARGET/home/$U" ]; then
  cp -a "$HERE" "$TARGET/home/$U/arch-station"
  chown -R 1000:1000 "$TARGET/home/$U/arch-station"
  # exFAT on the stick has no real permission bits — normalise them.
  find "$TARGET/home/$U/arch-station" -type d -exec chmod 755 {} +
  find "$TARGET/home/$U/arch-station" -type f -exec chmod 644 {} +
  chmod 755 "$TARGET"/home/"$U"/arch-station/*.sh "$TARGET"/home/"$U"/arch-station/install/*.sh "$TARGET"/home/"$U"/arch-station/tools/*.sh "$TARGET"/home/"$U"/arch-station/tools/hooks/*
  find "$TARGET/home/$U/arch-station" -path "*/.local/bin/*" -type f -exec chmod 755 {} +
  # Any other script (shebang), e.g. ~/.fehbg, which i3 runs at login to set the wallpaper
  find "$TARGET/home/$U/arch-station" -path "*/.git" -prune -o -type f -size -1024k \
    -exec sh -c 'for f; do [ "$(head -c2 "$f")" = "#!" ] && chmod 755 "$f"; done; true' _ {} +
  [ -d "$TARGET/home/$U/arch-station/personal" ] && chmod -R go-rwx "$TARGET/home/$U/arch-station/personal"
  echo "==> Bundle copied to /home/$U/arch-station on the new system."
  # First graphical login opens the guided station setup (install/first-boot.sh) once.
  # LightDM's Xsession sources ~/.xprofile. Not for VM test runs (no one at the screen).
  if [ -z "${ARCH_STATION_DISK_JSON:-}" ] && [ ! -e "$TARGET/home/$U/.xprofile" ]; then
    cat > "$TARGET/home/$U/.xprofile" <<'XP'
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
    chown 1000:1000 "$TARGET/home/$U/.xprofile"
    # Stock i3 config minus its first-run wizard, so no "generate a config?" popup covers the
    # setup window. bootstrap.sh replaces it with the station's config (backing this one up).
    if [ -f "$TARGET/etc/i3/config" ] && [ ! -e "$TARGET/home/$U/.config/i3/config" ]; then
      install -d -o 1000 -g 1000 "$TARGET/home/$U/.config" "$TARGET/home/$U/.config/i3"
      sed '/i3-config-wizard/d' "$TARGET/etc/i3/config" > "$TARGET/home/$U/.config/i3/config"
      chown 1000:1000 "$TARGET/home/$U/.config/i3/config"
    fi
    echo "==> First login will open the guided station setup."
  fi
else
  NO_BUNDLE=1
  echo "!!! The new system's home folder was not found: the repo was NOT copied into it."
  echo "    After reboot, copy the bundle off the stick:"
  echo "      sudo mount /dev/disk/by-label/ARCHSTATION /mnt && cp -r /mnt/arch-station ~ && sudo umount /mnt"
  echo "      chmod +x ~/arch-station/*.sh"
fi

# The wizard shows its own end screen. 3 = boot check failed, 4 = repo not copied.
if [ -n "$WIZARD" ]; then
  [ "${BOOT_BAD:-0}" = 1 ] && exit 3
  [ "${NO_BUNDLE:-0}" = 1 ] && exit 4
  exit 0
fi
cat <<MSG

==> Done. Reboot, remove the stick, log in as '$U' (i3 session). The station setup window
    opens by itself. If it doesn't, open a terminal (Super+Enter) and run:
      bash ~/arch-station/install/first-boot.sh
MSG
