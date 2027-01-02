#!/usr/bin/env bash
# wizard.sh: guided, full-screen installer for the Arch live ISO (whiptail dialogs).
# From the Ventoy-booted Arch ISO (the Ventoy menu shows this line too):
#
#   mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go
#
# Asks everything up front (network, hostname, time zone, keyboard, graphics driver, user,
# password, disk, encryption), shows a summary, and only then runs install/live-install.sh unattended with those answers.
# Nothing touches a disk before the summary is confirmed. Without whiptail it falls back
# to live-install.sh's plain prompts.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root
# Run from RAM, like live-install.sh: the stick's mountpoint then doesn't matter.
if [ "$HERE" != /root/arch-station ]; then
  export ARCH_STATION_STICK="$HERE"   # where the stick's copy is: the stick updater starts there
  rm -rf /root/arch-station
  cp -r "$HERE" /root/arch-station
  exec bash /root/arch-station/install/wizard.sh "$@"
fi
[ "$(id -u)" -eq 0 ] || { echo "run as root (on the live ISO you already are: bash $0)"; exit 1; }
command -v whiptail >/dev/null || { echo "whiptail missing: using the plain installer"; exec bash "$HERE/install/live-install.sh"; }

# Readable on big screens: a larger Terminus console font (shipped on the ISO).
cols=$(tput cols 2>/dev/null || echo 80)
[ "$cols" -ge 200 ] && setfont ter-v24n 2>/dev/null && cols=$(tput cols 2>/dev/null || echo 80)
lines=$(tput lines 2>/dev/null || echo 24)
W=$(( cols > 96 ? 90 : cols - 4 ))
H=$(( lines > 30 ? 24 : lines - 4 ))
APP="arch-station installer"

# --- dialog helpers (answers go to stdout; whiptail draws on the terminal) ----------
box()   { whiptail --backtitle "$APP" --title "$1" --msgbox "$2" "$H" "$W"; }
info()  { whiptail --backtitle "$APP" --title "$1" --infobox "$2" 10 "$W"; }
ask()   { local t="$1" m="$2"; shift 2; whiptail --backtitle "$APP" --title "$t" "$@" --yesno "$m" "$H" "$W"; }
input() { whiptail --backtitle "$APP" --title "$1" --inputbox "$2" 12 "$W" "${3:-}" 3>&1 1>&2 2>&3; }
secret(){ whiptail --backtitle "$APP" --title "$1" --passwordbox "$2" 12 "$W" 3>&1 1>&2 2>&3; }
menu()  { local t="$1" m="$2"; shift 2; whiptail --backtitle "$APP" --title "$t" --menu "$m" "$H" "$W" $(( H - 9 )) "$@" 3>&1 1>&2 2>&3; }
quit_or_back() {  # called when a dialog is cancelled
  if ask "Quit?" "Quit the installer?\n\nNothing has been changed on any disk." --yes-button "Quit" --no-button "Back"; then
    clear; echo "Installer stopped. Start it again with:  bash /s/go"; exit 1
  fi
}
online() { curl -fsI -m 8 https://geo.mirror.pkgbuild.com >/dev/null 2>&1; }
noansi() { sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g'; }

# --- 0. welcome + UEFI ---------------------------------------------------------------
box "Welcome" "This installs the arch-station: Arch Linux + i3, set up like the station.

  1. Network        Wi-Fi or cable
  2. Machine        its name, time zone and keyboard
  3. User           your user name and password (sudo; root gets the same)
  4. Disk           the internal drive to install on (it gets ERASED)
  5. Encryption     disk passphrase, asked at every boot
  6. Summary        nothing is written before you confirm here
  7. Install        about 10 minutes, then reboot

Arrow keys / Tab move, Enter selects. Esc asks: quit, or stay on this question."

if [ ! -d /sys/firmware/efi ]; then
  box "Not booted in UEFI mode" "This machine started the stick in legacy BIOS mode. The station uses systemd-boot, which needs UEFI.

Reboot, open the firmware boot menu (F12 on Dell, F11/F8 on many others) and pick the
stick's 'UEFI:' entry. Also make sure Secure Boot is OFF."
  clear; exit 1
fi

# Secure Boot ON: the stick starts (Ventoy is signed) but the installed system does not.
# The firmware refuses its boot loader, and many machines then show only a black screen.
if [ "$(od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-* 2>/dev/null | tr -d ' ')" = 1 ]; then
  ask "Secure Boot is ON" "The firmware has Secure Boot enabled. The installed system will NOT start
like this: the screen stays black or the machine returns to the firmware.

Set Secure Boot to OFF first (Dell: F2 -> Boot Configuration -> Secure Boot -> OFF),
then start the stick again.

After the install, 'station secure-boot setup' can enable it with your own keys." \
    --yes-button "Quit" --no-button "Continue anyway" && { clear; echo "Set Secure Boot to OFF in the firmware, then: bash /s/go"; exit 1; }
fi

# --- what to do: install, or one of the two service jobs ---------------------------------
JOB=$(menu "What do you want to do?" "This stick installs the dev machine (Arch Linux + i3).
For a gaming machine, reboot and pick a 'Gaming machine' entry in the stick's boot menu." \
        install "Install the dev machine on this computer" \
        rescue  "An install shows a black screen: copy its boot logs to the stick" \
        update  "Update this stick from the internet (installer, then ISOs where possible)") || { clear; exit 1; }
if [ "$JOB" = rescue ]; then
  clear; bash "$HERE/install/diag.sh" rescue
  echo; echo "Read them on another machine, in install-logs/ on the stick. Back to the installer: bash /s/go"; exit 0
fi

# --- 1. network ----------------------------------------------------------------------
wifi_connect() {
  local dev nets=() line ssid pw choice
  dev=$(iwctl device list 2>/dev/null | noansi | awk '$1 ~ /^wl/ {print $1; exit}')
  [ -n "$dev" ] || { box "No Wi-Fi adapter" "No Wi-Fi adapter was found. Plug in a network cable and choose 'Try again'."; return 1; }
  iwctl device "$dev" set-property Powered on >/dev/null 2>&1
  info "Wi-Fi" "Scanning for networks on $dev..."
  iwctl station "$dev" scan >/dev/null 2>&1; sleep 4
  declare -A SEC=()
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]>]*}"}"            # strip leading spaces and the '>' marker
    if [[ "$line" =~ ^(.*[^[:space:]])[[:space:]]+(psk|open|8021x|wep|owe)[[:space:]]+([*]+)[[:space:]]*$ ]]; then
      ssid="${BASH_REMATCH[1]}"; [ -n "${SEC[$ssid]:-}" ] && continue
      SEC[$ssid]="${BASH_REMATCH[2]}"
      nets+=("$ssid" "${BASH_REMATCH[2]}  ${BASH_REMATCH[3]}")
    fi
  done < <(iwctl station "$dev" get-networks 2>/dev/null | noansi)
  nets+=("[hidden]" "network not in the list (type its name)")
  choice=$(menu "Wi-Fi" "Pick your network (signal: more * is stronger)." "${nets[@]}") || return 1
  if [ "$choice" = "[hidden]" ]; then
    ssid=$(input "Hidden network" "Network name (SSID):") || return 1
    pw=$(input "Hidden network" "Password for '$ssid' (leave empty if open). It is shown: the keyboard layout is still US here.") || return 1
    info "Wi-Fi" "Connecting to $ssid..."
    if [ -n "$pw" ]; then iwctl --passphrase "$pw" station "$dev" connect-hidden "$ssid" >/dev/null 2>&1
    else iwctl station "$dev" connect-hidden "$ssid" >/dev/null 2>&1; fi
  else
    ssid="$choice"
    if [ "${SEC[$ssid]}" = open ]; then
      info "Wi-Fi" "Connecting to $ssid..."; iwctl station "$dev" connect "$ssid" >/dev/null 2>&1
    else
      pw=$(input "Wi-Fi" "Password for '$ssid'. It is shown: the keyboard layout is still US here.") || return 1
      info "Wi-Fi" "Connecting to $ssid..."; iwctl --passphrase "$pw" station "$dev" connect "$ssid" >/dev/null 2>&1
    fi
  fi
  unset pw
  for _ in $(seq 1 15); do online && return 0; sleep 1; done
  box "Wi-Fi" "Could not get online through '$ssid'. Wrong password, or the network needs a login page.\nTry again or pick another network."
  return 1
}

info "Network" "Checking the internet connection..."
until online; do
  c=$(menu "1/7  Network" "This machine is not online yet. The install downloads packages, so it needs internet." \
        wifi  "Connect to Wi-Fi" \
        retry "Try again (e.g. after plugging in a cable)" \
        shell "Open a shell to fix it by hand (type 'exit' to come back)") || { quit_or_back; continue; }
  case "$c" in
    wifi)  wifi_connect ;;
    retry) info "Network" "Checking..."; sleep 2 ;;
    shell) clear; echo "Fix the network, then type 'exit' to return to the installer."; bash -i ;;
  esac
done

if [ "$JOB" = update ]; then
  clear; bash "${ARCH_STATION_STICK:-/s/arch-station}/install/update-stick.sh"
  echo; echo "Start the installer again (it now runs the updated copy): bash /s/go"; exit 0
fi

# --- 2. hostname ---------------------------------------------------------------------
HOST=arch-station
while :; do
  HOST=$(input "2/7  Hostname" "Name for this machine (lowercase letters, digits, dashes):" "$HOST") || { quit_or_back; HOST=arch-station; continue; }
  [[ "$HOST" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] && break
  box "Hostname" "'$HOST' is not a valid hostname. Use lowercase letters, digits and dashes (not at the start or end)."
  HOST=arch-station
done

# Time zone and keyboard: the defaults are the ones in install/archinstall.json.
cfg_default() { python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); print(c["timezone"] if sys.argv[2]=="tz" else c["locale_config"]["kb_layout"])' "$HERE/install/archinstall.json" "$1"; }
TZ_NAME="$(cfg_default tz)"
while :; do
  v=$(input "2/7  Time zone" "Time zone, as Region/City (for example Europe/Bucharest, Europe/London, America/New_York):" "$TZ_NAME") || { quit_or_back; continue; }
  TZ_NAME="$v"
  [[ "$TZ_NAME" =~ ^[A-Za-z_]+(/[A-Za-z0-9_+-]+)*$ ]] && [ -f "/usr/share/zoneinfo/$TZ_NAME" ] && break
  box "Time zone" "'$TZ_NAME' is not a time zone this system knows. Examples: Europe/Bucharest, Europe/Berlin, UTC."
  TZ_NAME="$(cfg_default tz)"
done
KEYMAP="$(cfg_default kb)"
KEYMAPS="$(localectl list-keymaps 2>/dev/null || true)"
while :; do
  v=$(input "2/7  Keyboard" "Keyboard layout (us, uk, de, fr, ro, es, it ...). The disk passphrase is typed with this layout too." "$KEYMAP") || { quit_or_back; continue; }
  KEYMAP="$v"
  grep -qxF -- "$KEYMAP" <<<"$KEYMAPS" && break
  box "Keyboard" "'$KEYMAP' is not a keyboard layout this system knows (see: localectl list-keymaps)."
  KEYMAP="$(cfg_default kb)"
done
loadkeys "$KEYMAP" 2>/dev/null || true   # the passwords below are typed with the chosen layout

# Graphics driver: asked only when an NVIDIA card is there. The open driver for NVIDIA
# (nouveau) is the usual cause of a black screen after the install.
GFX=open; GFX_NOTE="open drivers (Mesa)"
if bash "$HERE/install/diag.sh" gpu | grep -q '^nvidia '; then
  rec="$(bash "$HERE/install/diag.sh" gpu | sed -n 's/^recommended driver: //p')"
  [ "$rec" = nvidia ] && rec_txt="This card is new enough for NVIDIA's own driver: take it." \
    || rec_txt="This card is too old for the driver in Arch's repos: keep the open driver.
If the screen stays black after the install, use the 'safe graphics' boot entry."
  while :; do
    GFX=$(whiptail --backtitle "$APP" --title "2/7  Graphics" --default-item "$rec" --menu "This machine has an NVIDIA graphics card.\n\n$rec_txt" "$H" "$W" 2 \
            nvidia "NVIDIA's driver (nvidia-open, built for both kernels)" \
            open   "Open driver (nouveau): works on old cards, weak on new ones" 3>&1 1>&2 2>&3) && break
    quit_or_back
  done
  [ "$GFX" = nvidia ] && GFX_NOTE="NVIDIA driver (nvidia-open)" || GFX_NOTE="open driver (nouveau)"
fi

# --- 3. user + password --------------------------------------------------------------
USERNAME=dev
while :; do
  USERNAME=$(input "3/7  User" "Your user name (lowercase letters, digits, dash, underscore):" "$USERNAME") || { quit_or_back; USERNAME=dev; continue; }
  [[ "$USERNAME" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && [ "$USERNAME" != root ] && break
  box "User" "'$USERNAME' is not a valid user name."
  USERNAME=dev
done
while :; do
  P1=$(secret "3/7  Password" "Password for user '$USERNAME' (sudo). Root gets the same password.") || { quit_or_back; continue; }
  P2=$(secret "3/7  Password" "Type the same password again.") || { quit_or_back; continue; }
  if [ -z "$P1" ]; then box "Password" "The password can't be empty."
  elif [ "$P1" != "$P2" ]; then box "Password" "The two passwords don't match. Try again."
  else break; fi
done
PW_HASH="$(openssl passwd -6 -stdin <<<"$P1")"; unset P1 P2

# --- 4. disk -------------------------------------------------------------------------
while :; do
  # Never the stick itself, whatever it reports about its transport.
  STICK_DISK="$(lsblk -no PKNAME "$(blkid -L ARCHSTATION 2>/dev/null)" 2>/dev/null | head -1 || true)"
  mapfile -t DISKS < <(lsblk -dnpo NAME,TYPE,RM,TRAN | awk -v s="/dev/$STICK_DISK" '$2 == "disk" && $3 == 0 && $4 != "usb" && $1 != s { print $1 }')
  # Intel RST / VMD "RAID" storage mode (the Dell factory setting): the NVMe drive is then
  # hidden from Linux, or only a second drive shows.
  RAID_NOTE=""
  if grep -qsE '^0x0104' /sys/bus/pci/devices/*/class; then
    RAID_NOTE="The firmware has the storage controller in RAID mode (Intel RST/VMD). A drive can be
hidden from this installer in that mode. To see every drive: reboot, open the firmware
(Dell: F2 -> Storage -> SATA/NVMe Operation), choose AHCI/NVMe, save, start the stick again.
(An installed Windows then needs its own preparation before it starts again.)"
  fi
  if [ "${#DISKS[@]}" -eq 0 ]; then
    bash "$HERE/install/diag.sh" save "no-disk" >/dev/null 2>&1 || true
    ask "4/7  Disk" "No internal drive was found.\n\n${RAID_NOTE:-Make sure the drive is connected. On some laptops the storage mode in the firmware must be AHCI, not RAID.}\n\nA hardware report is on the stick (install-logs/)." \
      --yes-button "Look again" --no-button "Quit" && continue
    clear; exit 1
  fi
  [ -z "$RAID_NOTE" ] || box "4/7  Disk: RAID mode" "$RAID_NOTE\n\nThe next screen lists the drives that are visible now. If your drive is not there, quit and change the mode."
  items=()
  for d in "${DISKS[@]}"; do
    size=$(lsblk -dno SIZE "$d" | xargs); model=$(lsblk -dno MODEL "$d" | xargs)
    has=$(lsblk -lno FSTYPE "$d" | awk 'NF' | sort -u | paste -sd, -)
    items+=("$d" "$size  ${model:-unknown model}  ${has:+(has: $has)}")
  done
  DISK=$(menu "4/7  Disk" "Install on which drive? (USB drives are never listed.)" "${items[@]}") || { quit_or_back; continue; }
  # The full station (packages, AUR builds, flatpaks) needs ~40 GB; a 24 GB test disk filled up.
  if [ "$(lsblk -bdno SIZE "$DISK")" -lt $((64 * 1024 * 1024 * 1024)) ]; then
    ask "Small drive" "$DISK is only $(lsblk -dno SIZE "$DISK" | xargs). The full station needs about 40 GB once
everything is installed, so under 64 GB it will likely run out of space during setup." \
      --defaultno --yes-button "Use it anyway" --no-button "Pick another" || continue
  fi
  detail=$(lsblk -o NAME,SIZE,FSTYPE,LABEL "$DISK" 2>/dev/null)
  other=""
  lsblk -lno FSTYPE "$DISK" | grep -qiE 'ntfs|bitlocker' && other="\n\nThis drive holds WINDOWS (ntfs/BitLocker). It will be gone."
  ask "ERASE $DISK?" "EVERYTHING on this drive will be destroyed:\n\n$detail$other\n\nAll partitions, all operating systems, all files on it." \
      --scrolltext --defaultno --yes-button "Erase it" --no-button "Pick another" || continue
  c=$(input "Confirm erase" "Type the drive name to confirm:  $(basename "$DISK")") || continue
  [ "$c" = "$(basename "$DISK")" ] && break
  box "Confirm erase" "That didn't match '$(basename "$DISK")'. Nothing was touched."
done

# --- 5. encryption -------------------------------------------------------------------
box "5/7  Disk encryption" "The whole system is encrypted (LUKS). You will type this passphrase:

  * at EVERY boot, before anything else starts,
  * at the machine's own keyboard (the network isn't up yet at that point).

If it is lost, the data on the drive is gone for good: there is no reset.
Write it down somewhere safe (password manager), not on a sticky note on the case."
while :; do
  L1=$(secret "5/7  Encryption passphrase" "Disk passphrase (at least 8 characters):") || { quit_or_back; continue; }
  L2=$(secret "5/7  Encryption passphrase" "Type the same passphrase again.") || { quit_or_back; continue; }
  if [ "${#L1}" -lt 8 ]; then box "Encryption" "Too short: use at least 8 characters."
  elif [ "$L1" != "$L2" ]; then box "Encryption" "The two passphrases don't match. Try again."
  else break; fi
done
LUKS="$L1"; unset L1 L2

# --- 6. summary ----------------------------------------------------------------------
ask "6/7  Summary" "Ready to install. Last chance to stop: nothing has been written yet.

  Hostname     $HOST
  User         $USERNAME  (sudo; root has the same password)
  Drive        $DISK  $(lsblk -dno SIZE,MODEL "$DISK" | xargs)  ->  ERASED
  Layout       EFI /boot + encrypted ext4 /  (LUKS)
  System       Arch Linux, i3, NetworkManager, PipeWire, systemd-boot
  Time zone    $TZ_NAME, keyboard $KEYMAP
  Graphics     $GFX_NOTE

After the install: reboot, remove the stick, log in as '$USERNAME'. A setup window opens
by itself and installs the rest of the station (about 20-30 min)." \
  --yes-button "Install" --no-button "Quit" || { clear; echo "Stopped before installing. Nothing was changed."; exit 1; }

# --- 7. install ----------------------------------------------------------------------
clear
echo "==> 7/7  Installing on $DISK as '$HOST'. This takes about 10 minutes."
ARCH_STATION_HOST="$HOST" ARCH_STATION_PW_HASH="$PW_HASH" ARCH_STATION_DISK="$DISK" ARCH_STATION_LUKS_PW="$LUKS" \
ARCH_STATION_USER="$USERNAME" ARCH_STATION_TZ="$TZ_NAME" ARCH_STATION_KEYMAP="$KEYMAP" ARCH_STATION_GFX="$GFX" \
  bash "$HERE/install/live-install.sh"
rc=$?
unset LUKS PW_HASH
# Evidence on the stick after every run: the hardware report and the installer's log.
SAVED="$(bash "$HERE/install/diag.sh" save "$([ "$rc" -eq 0 ] && echo installed || echo failed)-$HOST" 2>/dev/null | tail -1)" || SAVED=""
# A failed install leaves the target mounted and the encrypted volume open: free them, so a
# second run finds the drive free.
if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ] && [ "$rc" -ne 4 ]; then
  umount -R /mnt 2>/dev/null || true
  for m in $(lsblk -lnpo NAME,TYPE "$DISK" | awk '$2 == "crypt" { print $1 }'); do cryptsetup close "$m" 2>/dev/null || true; done
fi

if [ "$rc" -eq 0 ]; then
  if ask "Installed" "The base system is installed on $DISK.\n\nNext:\n  1. Reboot and REMOVE THE STICK when the screen goes dark.\n  2. Type the disk passphrase.\n  3. Log in as '$USERNAME'. The station setup window opens by itself.\n\nIf the screen stays black after the reboot: restart, and in the boot menu\npick 'Arch Linux (safe graphics ...)'. If that does not help, boot the stick,\nstart the installer and choose 'copy its boot logs to the stick'." \
       --yes-button "Reboot now" --no-button "Stay here"; then
    clear; umount -R /mnt 2>/dev/null; reboot
  fi
  clear; echo "Reboot when ready:  reboot"
elif [ "$rc" -eq 4 ]; then
  box "Installed, but the station repo was not copied" "The base system is on $DISK and starts, but the setup window will NOT open
by itself: the repo was not copied into the new system.

After the reboot, log in, open a terminal (Super+Enter) and type:
  sudo mount LABEL=ARCHSTATION /mnt && cp -r /mnt/arch-station ~ && sudo umount /mnt
  bash ~/arch-station/install/first-boot.sh
${SAVED:+
The log is on the stick: $SAVED}"
  clear; echo "Reboot when ready:  reboot"; exit 4
elif [ "$rc" -eq 3 ]; then
  box "Installed, but the boot check failed" "The system is on $DISK, but its boot files are not complete.
It will possibly not start: the screen can stay black after the reboot.

$(grep -E 'FAIL|NOT built' /var/log/arch-station-install.log 2>/dev/null | tail -6)
${SAVED:+The log and a hardware report are on the stick: $SAVED
}Keep the stick in. Start again with:  bash /s/go"
  clear; echo "Boot check failed. Log on the stick: ${SAVED:-not saved}   Restart: bash /s/go"; exit 3
else
  box "Install failed" "The installer stopped with an error (code $rc).

Last lines:
$(tail -8 /var/log/arch-station-install.log 2>/dev/null | noansi | cut -c1-84)

Logs here: /var/log/arch-station-install.log and /var/log/archinstall/install.log
${SAVED:+A copy, with a hardware report, is on the stick: $SAVED
}Look at the last lines on screen, fix the cause, then start again:  bash /s/go"
  clear; echo "Log: /var/log/archinstall/install.log   Restart: bash /s/go"; exit "$rc"
fi
