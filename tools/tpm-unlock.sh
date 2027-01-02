#!/usr/bin/env bash
# tpm-unlock.sh: let the TPM unlock the encrypted disk at boot. The passphrase stays valid
# (recovery, and whenever the TPM refuses). NOT tested on hardware yet.
#
#   station tpm-unlock enroll   add the TPM as a second way to unlock
#   station tpm-unlock remove   take it away again
#
# The TPM releases the key only while the Secure Boot state (PCR 7) is unchanged. That protects
# the disk only when Secure Boot is ON with your own keys (station secure-boot setup): with
# Secure Boot off, anybody can boot another system on this machine and ask the TPM for the key.
# So without Secure Boot this script enrolls the TPM only together with a PIN.
set -euo pipefail
say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mxx  %s\033[0m\n' "$*"; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run as your user (sudo is used where needed)"
map="$(findmnt -no SOURCE / | sed 's|^/dev/mapper/||')"
DEV="$(sudo cryptsetup status "$map" 2>/dev/null | awk '$1=="device:"{print $2}')"
[ -b "${DEV:-}" ] || die "the root file system is not on an encrypted (LUKS) disk"
UUID="$(sudo blkid -s UUID -o value "$DEV")"

opt_line="rd.luks.options=$UUID=tpm2-device=auto"
set_opt() {  # add | del: the initramfs must be told to ask the TPM first
  local f
  for f in /etc/kernel/cmdline "$(bootctl -p)"/loader/entries/*.conf; do
    sudo test -f "$f" || continue
    sudo sed -i -E "s| rd\\.luks\\.options=$UUID=tpm2-device=auto||" "$f"
    if [ "$1" = add ]; then
      case "$f" in */cmdline) sudo sed -i -E "1 s|\$| $opt_line|" "$f" ;; *) sudo sed -i -E "/^options / s|\$| $opt_line|" "$f" ;; esac
    fi
  done
  sudo test -f /etc/kernel/cmdline && sudo mkinitcpio -P
  return 0
}

case "${1:-}" in
  remove)
    sudo systemd-cryptenroll --wipe-slot=tpm2 "$DEV"; set_opt del
    say "TPM unlock removed. The passphrase is asked at every boot again." ;;
  enroll)
    [ -c /dev/tpmrm0 ] || die "no TPM 2.0 found (or it is switched off in the firmware)"
    grep -qE '^HOOKS=.*sd-encrypt' /etc/mkinitcpio.conf \
      || die "the initramfs uses the 'encrypt' hook, which cannot ask a TPM. It needs the systemd hooks (systemd, sd-vconsole, sd-encrypt)."
    sudo pacman -S --needed --noconfirm tpm2-tss >/dev/null
    pin=()
    if ! bootctl status 2>/dev/null | grep -q 'Secure Boot: enabled'; then
      echo "Secure Boot is OFF. Without it the TPM alone does not protect the disk (see the top of"
      echo "tools/tpm-unlock.sh). The TPM is enrolled with a PIN: you type the PIN at boot, not the passphrase."
      read -r -p "    Continue with a PIN? [y/N] " a; [[ "$a" =~ ^[Yy] ]] || die "stopped. Run 'station secure-boot setup' first for unlock without typing."
      pin=(--tpm2-with-pin=yes)
    fi
    say "enrolling the TPM on $DEV (asks for the current disk passphrase)"
    sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 "${pin[@]}" "$DEV"
    set_opt add
    say "Done. Reboot: the disk unlocks $([ ${#pin[@]} -gt 0 ] && echo 'with the PIN' || echo 'by itself'). The passphrase still works."
    echo "    After a firmware update or a key change the TPM refuses once: type the passphrase, then run enroll again." ;;
  *) die "usage: station tpm-unlock enroll | remove" ;;
esac
