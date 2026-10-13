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
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$W/vars.fd"
qemu-system-x86_64 -enable-kvm -cpu host -m 4096 -smp 4 -machine q35 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
  -drive if=pflash,format=raw,file="$W/vars.fd" \
  -drive file="$DEV",format=raw,if=none,id=usb,readonly=on -device qemu-xhci -device usb-storage,drive=usb,bootindex=0 \
  -drive file="$W/disk.qcow2",if=virtio,format=qcow2 \
  -nic user,model=virtio-net-pci -vga virtio -display gtk
