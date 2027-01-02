#!/usr/bin/env bash
# diag.sh: evidence for a failed install or a black screen. Used by install/wizard.sh on the
# Arch live ISO; usable by hand there too.
#
#   bash diag.sh gpu           list the graphics cards and the driver the station recommends
#   bash diag.sh save <label>  write the hardware report + the installer log to the stick
#   bash diag.sh rescue        unlock an installed station and copy its boot logs to the stick
#
# Everything lands in install-logs/<time>-<label>/ on the ARCHSTATION partition of the stick,
# readable on any other machine. The logs hold hardware and package names, no passwords.
set -uo pipefail

# gpu_list: one line per graphics card: "<vendor> <device id> <driver in use>"
gpu_list() {
  local d v
  for d in /sys/bus/pci/devices/*; do
    [ -r "$d/class" ] || continue
    case "$(cat "$d/class")" in 0x03*) ;; *) continue ;; esac
    case "$(cat "$d/vendor")" in
      0x10de) v=nvidia ;; 0x8086) v=intel ;; 0x1002) v=amd ;; *) v=other ;;
    esac
    printf '%s %s %s\n' "$v" "$(cat "$d/device")" "$(basename "$(readlink "$d/driver" 2>/dev/null)" 2>/dev/null)"
  done
}
# gpu_recommend: "nvidia" when an NVIDIA card of the RTX 20 / GTX 16 generation or newer is there
# (device id 0x1e00 and up: the ones the nvidia-open driver supports), else "open".
gpu_recommend() {
  local v id _drv rec=open
  while read -r v id _drv; do
    [ "$v" = nvidia ] && [ $(( id )) -ge $(( 0x1e00 )) ] && rec=nvidia
  done < <(gpu_list)
  echo "$rec"
}

stick_dir() {  # <label>: a writable folder on the stick. Sets STICK_OUT / STICK_MNT / STICK_OWN.
  # Call it directly, not in $(...): a subshell would lose the variables.
  local part mp
  part="$(blkid -L ARCHSTATION 2>/dev/null)" || true
  [ -n "$part" ] || { echo "diag: no ARCHSTATION partition (is the stick plugged in?)" >&2; return 1; }
  mp="$(findmnt -nro TARGET -S "$part" | head -1)"; STICK_OWN=0
  if [ -n "$mp" ]; then mount -o remount,rw "$part" "$mp" || return 1
  else mp="$(mktemp -d)"; mount "$part" "$mp" || return 1; STICK_OWN=1; fi
  STICK_MNT="$mp"
  local out; out="$mp/install-logs/$(date +%Y%m%d-%H%M%S)-$1"
  mkdir -p "$out" && STICK_OUT="$out"
}
stick_done() {
  sync; [ -n "${STICK_MNT:-}" ] || return 0
  if [ "${STICK_OWN:-0}" = 1 ]; then umount "$STICK_MNT"; else mount -o remount,ro "$STICK_MNT" 2>/dev/null; fi; true
}

hardware_report() {  # <dir>
  {
    echo "== machine";  cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name /sys/class/dmi/id/bios_version 2>/dev/null
    echo "== firmware"; [ -d /sys/firmware/efi ] && echo UEFI || echo BIOS
    od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-* 2>/dev/null | sed 's/^ */secure boot: /'
    echo "== graphics (vendor, device id, driver)"; gpu_list; echo "recommended driver: $(gpu_recommend)"
    echo "== lspci";    lspci -nnk 2>/dev/null | grep -A3 -E 'VGA|3D|Display' || true
    echo "== disks";    lsblk -o NAME,SIZE,TYPE,TRAN,FSTYPE,LABEL,MODEL
    echo "== kernel";   uname -a; cat /proc/cmdline
  } > "$1/hardware.txt" 2>&1
  dmesg > "$1/dmesg.txt" 2>/dev/null || true
}

cmd_save() {
  local d f; stick_dir "${1:-install}" || return 1; d="$STICK_OUT"
  hardware_report "$d"
  for f in /var/log/archinstall/install.log /var/log/arch-station-install.log; do
    # Password hashes and passphrases never go onto the stick (it has no encryption).
    if [ -f "$f" ]; then grep -avE '\$6\$|[Pp]assword|[Pp]assphrase' "$f" > "$d/${f##*/}" || true; fi
  done
  stick_done; echo "${d#"$STICK_MNT"/}"
}

cmd_rescue() {
  local part="" p root=/mnt/rescue d
  [ "$(id -u)" -eq 0 ] || { echo "run as root"; return 1; }
  for p in $(lsblk -lnpo NAME,FSTYPE,TRAN | awk '$2=="crypto_LUKS"{print $1}'); do
    [ "$(lsblk -dno TRAN "/dev/$(lsblk -no PKNAME "$p" | head -1)")" = usb ] || { part="$p"; break; }
  done
  mkdir -p "$root"
  # Left over from a run that stopped: close it, or the open below fails.
  umount "$root" 2>/dev/null || true; cryptsetup close rescue 2>/dev/null || true
  rescue_close() { umount "$root" 2>/dev/null || true; cryptsetup close rescue 2>/dev/null || true; }
  if [ -n "$part" ]; then
    echo "Encrypted system found on $part. Type its disk passphrase:"
    cryptsetup open "$part" rescue || return 1
    mount -o ro /dev/mapper/rescue "$root" || { rescue_close; return 1; }
  else
    p="$(lsblk -lnpo NAME,FSTYPE,TRAN | awk '$2=="ext4" && $3!="usb"{print $1; exit}')"
    [ -n "$p" ] || { echo "No installed system found (no LUKS or ext4 partition on an internal disk)."; return 1; }
    mount -o ro "$p" "$root" || return 1
  fi
  stick_dir rescue || { rescue_close; return 1; }; d="$STICK_OUT"
  hardware_report "$d"
  # The last 3 boots of the installed system: kernel, graphics driver, login screen.
  local b
  for b in 0 1 2; do
    journalctl -D "$root/var/log/journal" -b "-$b" --no-pager > "$d/journal-boot-$b.txt" 2>/dev/null || rm -f "$d/journal-boot-$b.txt"
  done
  cp -r "$root/var/log/lightdm" "$d/lightdm" 2>/dev/null || true
  cp "$root"/var/log/Xorg.*.log "$d/" 2>/dev/null || true
  find "$root/home" -maxdepth 5 -path '*/.local/share/xorg/*.log' -exec cp {} "$d/" \; 2>/dev/null || true
  cp "$root"/boot/loader/entries/*.conf "$d/" 2>/dev/null || true
  cat "$root/etc/mkinitcpio.conf" > "$d/mkinitcpio.conf" 2>/dev/null || true
  # A first reading, so the cause is on screen and not only in the files.
  {
    echo "== errors of the last boot (graphics, login screen)"
    grep -ihE 'nouveau|nvidia|i915|amdgpu|drm|lightdm|Xorg|segfault|failed to start' "$d/journal-boot-0.txt" 2>/dev/null \
      | grep -iE 'fail|error|timeout|unable|cannot|segfault|no screens' | tail -40
  } > "$d/summary.txt"
  cat "$d/summary.txt"
  rescue_close
  stick_done
  echo; echo "Logs saved on the stick: ${d#"$STICK_MNT"/}"
}

case "${1:-}" in
  gpu)    gpu_list; echo "recommended driver: $(gpu_recommend)" ;;
  save)   shift; cmd_save "$@" ;;
  rescue) cmd_rescue ;;
  "")     : ;;   # sourced for its functions
  *)      echo "usage: diag.sh gpu | save <label> | rescue"; exit 1 ;;
esac
