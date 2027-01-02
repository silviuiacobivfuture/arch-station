#!/usr/bin/env bash
# secure-boot.sh: Secure Boot with your own keys (sbctl) and signed unified kernel images.
# NOT tested on hardware yet: read each step, it asks before every change.
#
#   station secure-boot status   what the firmware and sbctl report
#   station secure-boot setup    keys, unified kernel images, signatures (Secure Boot stays
#                                off until you switch it on in the firmware at the end)
#
# Why unified kernel images: a signed kernel alone leaves the initramfs and the kernel command
# line unsigned. One signed file per kernel (kernel + initramfs + command line) closes that,
# and it is what makes TPM disk unlock (station tpm-unlock) safe.
# The old boot entries stay: with Secure Boot off they still work, "safe graphics" too.
# Before "setup": in the firmware, put Secure Boot in Setup Mode (Dell: F2 -> Boot
# Configuration -> Secure Boot -> Expert Key Management -> Enable Custom Mode -> Delete All Keys).
set -euo pipefail
say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mxx  %s\033[0m\n' "$*"; exit 1; }
ask() { local a; read -r -p "    $1 [y/N] " a; [[ "$a" =~ ^[Yy] ]]; }

[ "$(id -u)" -ne 0 ] || die "run as your user (sudo is used where needed)"
[ -d /sys/firmware/efi ] || die "this machine did not boot in UEFI mode"
command -v sbctl >/dev/null || { say "installing sbctl"; sudo pacman -S --needed --noconfirm sbctl; }

case "${1:-status}" in
  status) sudo sbctl status; sudo sbctl verify 2>/dev/null || true; exit 0 ;;
  setup) ;;
  *) die "usage: station secure-boot status | setup" ;;
esac

ESP="$(bootctl -p 2>/dev/null)"; [ -d "$ESP" ] || die "no EFI system partition found (bootctl -p)"
st="$(sudo sbctl status --json)"
grep -q '"setup_mode": *true' <<<"$st" || grep -q '"installed": *true' <<<"$st" \
  || die "the firmware is not in Setup Mode (see the top of tools/secure-boot.sh), and no sbctl keys exist"
grep -qw nomodeset /proc/cmdline && die "this boot used the 'safe graphics' entry: boot the normal entry first (its command line goes into the signed image)"
free_mb=$(( $(df -B1M --output=avail "$ESP" | tail -1) ))
[ "$free_mb" -ge 300 ] || die "only $free_mb MB free on $ESP: the unified images need about 300 MB"

say "1/4  Kernel command line -> /etc/kernel/cmdline"
cmdline="$(sed -E 's/(^| )(initrd|BOOT_IMAGE)=[^ ]*//g; s/^ +//' /proc/cmdline)"
echo "    $cmdline"
ask "Use this command line for the signed images?" || die "stopped, nothing changed"
echo "$cmdline" | sudo tee /etc/kernel/cmdline >/dev/null

say "2/4  Unified kernel images in $ESP/EFI/Linux"
sudo mkdir -p "$ESP/EFI/Linux"
for p in /etc/mkinitcpio.d/*.preset; do
  sudo cp -n "$p" "$p.before-secure-boot"
  sudo sed -i -E "s|^#?(default_uki=\")/efi/|\\1$ESP/|" "$p"
done
sudo mkinitcpio -P
ls "$ESP"/EFI/Linux/*.efi >/dev/null 2>&1 || die "mkinitcpio built no unified image (see above); presets are saved as *.before-secure-boot"

say "3/4  Keys: create, then enroll in the firmware (with Microsoft's, so firmware and option ROMs keep working)"
sudo test -d /var/lib/sbctl/keys || sudo sbctl create-keys
if grep -q '"setup_mode": *true' <<<"$st"; then
  ask "Enroll the keys in this machine's firmware now?" || die "stopped before the firmware was changed"
  sudo sbctl enroll-keys -m
fi

say "4/4  Sign (sbctl's pacman hook signs again after every kernel or boot loader update)"
for f in "$ESP"/EFI/Linux/*.efi "$ESP/EFI/systemd/systemd-bootx64.efi" "$ESP/EFI/BOOT/BOOTX64.EFI"; do
  [ -f "$f" ] && sudo sbctl sign -s "$f"
done
sudo sbctl sign -s -o /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed /usr/lib/systemd/boot/efi/systemd-bootx64.efi
# Boot the signed image by default (the unsigned entries stop at "access denied" once Secure Boot is on).
uki=arch-linux.efi; case "$(uname -r)" in *lts*) uki=arch-linux-lts.efi ;; esac
if [ -f "$ESP/EFI/Linux/$uki" ]; then
  sudo cp -n "$ESP/loader/loader.conf" "$ESP/loader/loader.conf.before-secure-boot"
  { sudo grep -v '^default' "$ESP/loader/loader.conf"; echo "default $uki"; } | sudo tee "$ESP/loader/loader.conf.new" >/dev/null
  sudo mv "$ESP/loader/loader.conf.new" "$ESP/loader/loader.conf"
fi
sudo sbctl verify || true
cat <<MSG

Done. Now:
  1. Reboot once with Secure Boot still off. The boot menu's default is the new signed image.
     Check that it starts and asks for the disk passphrase.
  2. Reboot into the firmware and switch Secure Boot ON.
  3. station secure-boot status     -> "Secure Boot: Enabled"
  4. Optional: station tpm-unlock enroll
Back out: restore *.before-secure-boot in /etc/mkinitcpio.d and $ESP/loader, run sudo mkinitcpio -P.
MSG
