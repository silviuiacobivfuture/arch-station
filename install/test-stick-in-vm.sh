#!/usr/bin/env bash
# Boot the REAL prepared stick in a VM before touching the laptop:
#   sudo install/test-stick-in-vm.sh /dev/sdX
# Gives you a window with the Ventoy menu -> Arch ISO. Then do exactly the laptop steps
# (mount ARCHSTATION, install/live-install.sh, pick the 24G virtual disk /dev/vda, Install).
# The stick is attached read-only; the throwaway disk is deleted afterwards.
set -euo pipefail
DEV="${1:-}"
[ "$(id -u)" -eq 0 ] || { echo "run with sudo (needs raw access to the stick)"; exit 1; }
[ -b "$DEV" ] && [ "$(lsblk -dno TRAN "$DEV")" = usb ] || { echo "usage: sudo $0 /dev/sdX (USB stick)"; exit 1; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
qemu-img create -f qcow2 "$W/disk.qcow2" 24G >/dev/null
for d in /usr/share/edk2/x64:OVMF_CODE.4m.fd:OVMF_VARS.4m.fd /usr/share/OVMF:OVMF_CODE_4M.fd:OVMF_VARS_4M.fd; do
  IFS=: read -r dir code vars <<<"$d"
  [ -f "$dir/$code" ] && { OVMF_CODE="$dir/$code"; OVMF_VARS="$dir/$vars"; break; }
done
[ -n "${OVMF_CODE:-}" ] || { echo "UEFI firmware not found: sudo pacman -S edk2-ovmf (Arch) / apt install ovmf"; exit 1; }
command -v qemu-system-x86_64 >/dev/null || { echo "qemu missing: sudo pacman -S qemu-base"; exit 1; }
cp "$OVMF_VARS" "$W/vars.fd"
qemu-system-x86_64 -enable-kvm -cpu host -m 4096 -smp 4 -machine q35 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
  -drive if=pflash,format=raw,file="$W/vars.fd" \
  -drive file="$DEV",format=raw,if=none,id=usb,readonly=on -device qemu-xhci -device usb-storage,drive=usb,bootindex=0 \
  -drive file="$W/disk.qcow2",if=virtio,format=qcow2 \
  -nic user,model=virtio-net-pci -vga virtio -display gtk
