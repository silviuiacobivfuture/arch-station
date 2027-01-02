#!/usr/bin/env bash
# vm-test.sh: end-to-end test of the whole station in a throwaway VM, no USB stick needed.
#
#   tools/vm-test.sh            # install -> bootstrap -> verify -> screenshot (40-90 min, ~4 GB download)
#   tools/vm-test.sh verify     # re-run only the checks against the VM disk from the last run
#   tools/vm-test.sh open       # boot the VM from the last run (kept without --clean) to try it by hand
#   tools/vm-test.sh clean      # delete the VM disk, work files and cached Arch ISOs
#
# Options (any order):  --window  show the VM in a window (needs qemu-ui-gtk); at the end the
#                                 installed desktop stays open until you close the window
#                       --luks    install the way the guided installer does: the answers
#                                 come pre-filled, the disk is LUKS-encrypted, and the test
#                                 types the disk passphrase at every boot of the VM
#                       --clean   when the test ends, delete the VM and work files (logs are kept in
#                                 <work dir>-logs; the ISO is deleted only after a passing run)
#
# 1. Boots the official Arch ISO (sha256-verified, cached in ./cache) with UEFI firmware.
# 2. The ISO's own `script=` hook runs install/live-install.sh exactly as on the stick:
#    hostname + password prompts answered, archinstall run unattended on the VM disk.
# 3. Boots the installed system, runs the FULL bootstrap.sh over SSH as the user, with a
#    synthetic personal overlay + dummy secrets (no real keys or hosts ever enter the VM).
# 4. Verifies packages, dotfiles, system files, services, firewall, kernels, overlay, secrets.
# 5. Logs in graphically (lightdm autologin, test only) and saves a screenshot.
#
# Needs: qemu-base, edk2-ovmf, KVM. No root. Work dir: ${VMTEST_DIR:-~/.cache/arch-station-vmtest}
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
W="${VMTEST_DIR:-$HOME/.cache/arch-station-vmtest}"
CACHE="$ROOT/cache"
SSH_PORT=2299 HTTP_PORT=8799 PW=vmtest

WINDOW=0 CLEAN=0 LUKS=0 ARGS=()
for a in "$@"; do
  case "$a" in --window) WINDOW=1 ;; --clean) CLEAN=1 ;; --luks) LUKS=1 ;; *) ARGS+=("$a") ;; esac
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

LOGS="$W-logs"   # survives --clean: logs and screenshots of the last run
clean() {  # [exit-code]: after a failed run keep the ISO (logs are always saved first)
  local rc="${1:-0}"
  [ -f "$W/qemu.pid" ] && kill "$(cat "$W/qemu.pid")" 2>/dev/null || true
  if [ -d "$W" ]; then
    rm -rf "$LOGS"; mkdir -p "$LOGS"
    cp -f "$W"/*.log "$W"/*.png "$LOGS"/ 2>/dev/null || true
    chmod -R u+w "$W" && rm -rf "$W"
  fi
  if [ "$rc" -eq 0 ]; then
    rm -f "$CACHE"/archlinux-*.iso "$CACHE"/archlinux-*.iso.part "$CACHE"/arch-sha256sums.txt
    echo "[vm-test] cleaned: VM, work files and the cached Arch ISO. Logs kept in $LOGS"
  else
    echo "[vm-test] cleaned: VM and work files. Kept the ISO for the rerun; logs in $LOGS"
  fi
}
if [ "${1:-}" = clean ]; then clean; exit 0; fi
mkdir -p "$W" "$CACHE"

log()  { printf '\n\033[1;36m[vm-test %(%H:%M:%S)T] %s\033[0m\n' -1 "$*"; }
die()  { printf '\033[1;31m[vm-test] %s\033[0m\n' "$*"; exit 1; }
for t in qemu-system-x86_64 qemu-img bsdtar curl python3 ssh ssh-keygen gpg; do command -v $t >/dev/null || die "missing $t (sudo pacman -S qemu-base edk2-ovmf)"; done
[ -w /dev/kvm ] || die "/dev/kvm not writable"
[ -w /dev/vhost-vsock ] || die "/dev/vhost-vsock not writable (sudo modprobe vhost_vsock)"
[ -x /usr/lib/systemd/systemd-ssh-proxy ] || die "systemd-ssh-proxy missing (systemd >= 256 needed)"
OVMF_CODE=/usr/share/edk2/x64/OVMF_CODE.4m.fd OVMF_VARS=/usr/share/edk2/x64/OVMF_VARS.4m.fd
[ -f "$OVMF_CODE" ] || die "UEFI firmware missing: sudo pacman -S edk2-ovmf"
[ "${1:-}" = open ] && WINDOW=1
DISPLAY_OPT=(-display none) VGA=(-vga std)
if [ "$WINDOW" = 1 ]; then
  qemu-system-x86_64 -display help 2>/dev/null | grep -qx gtk || die "--window needs the QEMU window: sudo pacman -S qemu-ui-gtk"
  # Fullscreen at the native size of the monitor it opens on (i3's focused output), so nothing
  # is stretched. grab-on-hover: the keyboard belongs to the VM while the pointer is over it, so
  # Super+... reaches the VM's i3 and not this one. Ctrl+Alt+F leaves fullscreen.
  RES=$(python3 -c 'import json,subprocess as sp
q=lambda t: json.loads(sp.run(["i3-msg","-t",t],capture_output=True,text=True).stdout)
o=[w["output"] for w in q("get_workspaces") if w["focused"]]
r=[x["rect"] for x in q("get_outputs") if o and x["name"]==o[0]]
print("%dx%d" % (r[0]["width"], r[0]["height"]) if r else "")' 2>/dev/null) || RES=""
  RES="${VMTEST_RES:-${RES:-1920x1080}}"
  # shellcheck disable=SC2054  # one QEMU option, its commas belong to it
  DISPLAY_OPT=(-display gtk,zoom-to-fit=on,grab-on-hover=on,show-tabs=off -full-screen)
  VGA=(-vga none -device "VGA,edid=on,xres=${RES%x*},yres=${RES#*x}")
fi

# SSH over AF_VSOCK (systemd-ssh-generator binds sshd to vsock port 22 inside VMs): it bypasses
# the guest's network and firewall, so the station's own nftables rules (inbound SSH closed)
# stay exactly as on real hardware. The port forward on $SSH_PORT is kept for manual use.
VSOCK_CID=3
SSH=(ssh -i "$W/id_test" -o ProxyCommand="/usr/lib/systemd/systemd-ssh-proxy vsock/$VSOCK_CID 22" -o ProxyUseFdpass=yes
     -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 "dev@vsock/$VSOCK_CID")
SSH_TCP=(ssh -i "$W/id_test" -p "$SSH_PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
         -o ConnectTimeout=5 dev@127.0.0.1)
# shellcheck disable=SC2054
QEMU_COMMON=(-enable-kvm -cpu host -m 6144 -smp 4 -machine q35
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE"
  -drive if=pflash,format=raw,file="$W/vars.fd"
  -drive file="$W/disk.qcow2",if=virtio,format=qcow2
  "${VGA[@]}" "${DISPLAY_OPT[@]}" -monitor unix:"$W/monitor.sock",server,nowait)

wait_ssh() {  # <timeout-s>
  local t=0; until "${SSH[@]}" true 2>/dev/null; do sleep 5; t=$((t+5)); [ $t -lt "$1" ] || return 1; done
}
screenshot() {  # <out.png>
  python3 - "$W/monitor.sock" "$W/shot.ppm" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.3); s.recv(65536)
s.sendall(f"screendump {sys.argv[2]}\n".encode()); time.sleep(2); s.close()
PY
  uv run -q --with pillow python -c "from PIL import Image; import sys; Image.open('$W/shot.ppm').save('$1')" 2>/dev/null \
    || cp "$W/shot.ppm" "${1%.png}.ppm"
}
# type_passphrase: --luks only. Types the disk passphrase on the VM's keyboard (QEMU monitor).
# boot_disk repeats it until ssh answers: the prompt shows up some seconds after power-on.
type_passphrase() {
  python3 - "$W/monitor.sock" "$PW$PW" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.3); s.recv(65536)
for ch in sys.argv[2]:
    s.sendall(f"sendkey {ch}\n".encode()); time.sleep(0.15)
s.sendall(b"sendkey ret\n"); time.sleep(0.5); s.close()
PY
}
stop_vm() { [ -f "$W/qemu.pid" ] && kill "$(cat "$W/qemu.pid")" 2>/dev/null || true; rm -f "$W/qemu.pid"; }
# shutdown_vm: clean poweroff so the guest flushes its disk (a plain kill loses the last writes),
# falling back to stop_vm after 90 s.
shutdown_vm() {
  local pid t=0; pid="$(cat "$W/qemu.pid" 2>/dev/null)" || return 0
  "${SSH[@]}" 'sync; sudo systemctl poweroff' 2>/dev/null || true
  while kill -0 "$pid" 2>/dev/null && [ $t -lt 90 ]; do sleep 2; t=$((t+2)); done
  stop_vm
}
trap 'rc=$?; stop_vm; [ -n "${HTTP_PID:-}" ] && kill "$HTTP_PID" 2>/dev/null || true; [ "$CLEAN" = 1 ] && clean "$rc"' EXIT

boot_disk() {
  local bg=(-daemonize); [ "$WINDOW" = 1 ] && bg=()   # a window needs QEMU attached to this X session
  qemu-system-x86_64 "${QEMU_COMMON[@]}" -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22 \
    -device vhost-vsock-pci,guest-cid=$VSOCK_CID \
    -serial file:"$W/serial-disk.log" "${bg[@]}" -pidfile "$W/qemu.pid" &
  [ "$WINDOW" = 1 ] || wait $!
  local t=0 luks=0
  if [ "$LUKS" = 1 ] || [ -f "$W/luks" ]; then luks=1; fi
  until "${SSH[@]}" true 2>/dev/null; do
    # Where the host has no working vsock (a container, a CI runner), the forwarded port does the job.
    if "${SSH_TCP[@]}" true 2>/dev/null; then
      SSH=("${SSH_TCP[@]}"); log "ssh: vsock not reachable, using the forwarded port $SSH_PORT"; break
    fi
    [ "$luks" = 1 ] && [ $(( t % 15 )) -eq 10 ] && { type_passphrase || true; }
    sleep 5; t=$((t+5))
    if [ $t -ge 300 ]; then
      screenshot "$W/boot-fail.png" || true
      die "installed system did not come up on ssh (screen: $W/boot-fail.png or .ppm, serial: $W/serial-disk.log)"
    fi
  done
}

phase_install() {
  log "ISO: the Arch release pinned in install/versions.env (checksum-verified, cached in cache/)"
  local iso
  # shellcheck disable=SC1091
  . "$ROOT/install/iso.sh"
  iso="$(arch_iso "$CACHE")"
  # bsdtar keeps the ISO's read-only directory modes; make them writable so a rerun can delete them
  [ -d "$W/iso" ] && chmod -R u+w "$W/iso"
  rm -rf "$W/iso" && mkdir -p "$W/iso"
  bsdtar -xf "$CACHE/$iso" -C "$W/iso" arch/boot/x86_64/vmlinuz-linux arch/boot/x86_64/initramfs-linux.img 'loader/entries/*'
  # The plain Linux entry; its filename changes between ISO releases (…x86_64-linux.conf, 01-archiso-linux.conf).
  local entry opts
  entry="$(grep -l 'vmlinuz-linux' "$W"/iso/loader/entries/*.conf | grep -v -e speech -e memtest | head -1)" || true
  [ -n "$entry" ] || { echo "vm-test: no Linux boot entry in the ISO's loader/entries"; exit 1; }
  opts="$(grep -h '^options' "$entry" | sed 's/^options *//')"

  log "bundle: repo (git-tracked files) + synthetic personal overlay + dummy secrets"
  rm -rf "$W/http" && mkdir -p "$W/http/arch-station"
  (cd "$ROOT" && git ls-files -co --exclude-standard -z | xargs -0 -I{} cp --parents {} "$W/http/arch-station/")
  cp -a "$ROOT/.git" "$W/http/arch-station/.git"
  local P="$W/http/arch-station/personal"; mkdir -p "$P/home/.config/i3/config.d" "$P/stage/home/dev/.ssh"
  printf '.bashrc.local\n.config/i3/config.d/personal.conf\n' > "$P/home.list"
  echo "alias vmtest-overlay='echo overlay ok'" > "$P/home/.bashrc.local"
  echo "# vm-test personal bindings" > "$P/home/.config/i3/config.d/personal.conf"
  echo "# TAILNET_LOGIN_SERVER unset: tailnet step must skip" > "$P/config.env"
  echo "dummy-key-material" > "$P/stage/home/dev/.ssh/id_vmtest"
  mkdir -p "$P/stage/etc/openvpn/client"
  printf 'client\ndev tun\nremote vpn.invalid 1194\nredirect-gateway def1\n' > "$P/stage/etc/openvpn/client/vmtest.conf"
  echo 'VPN_SPLIT_ROUTES="vmtest=10.99.0.0/16"   # check-clean:ok' >> "$P/config.env"
  # an extension (docs/extensions.md): the fixture, fetched and locked as a real one is
  printf 'hello path:%s\n' "$ROOT/examples/extensions/hello" > "$P/extensions.txt"
  echo 'HELLO_GREETING="hello from vm-test"' >> "$P/config.env"
  STATION_PERSONAL="$P" bash "$ROOT/tools/ext.sh" fetch --yes >/dev/null || die "station ext fetch of the fixture failed"
  echo "$PW" > "$W/passfile"
  tar -C "$P/stage" -cf - home etc | gpg --batch --yes --pinentry-mode loopback --passphrase-file "$W/passfile" \
      --symmetric --cipher-algo AES256 -o "$P/secrets.tar.gpg"
  rm -rf "$P/stage"
  [ -f "$W/id_test" ] || ssh-keygen -q -t ed25519 -N '' -f "$W/id_test"
  cp "$W/id_test.pub" "$W/http/id_test.pub"
  tar -C "$W/http" -czf "$W/http/bundle.tgz" arch-station

  cat > "$W/http/run.sh" <<RUN
#!/bin/bash
# Runs inside the Arch live ISO via the script= boot parameter.
exec > >(tee /dev/ttyS0) 2>&1
set -x
H=http://10.0.2.2:$HTTP_PORT
mkdir -p /root/usb && curl -fsS \$H/bundle.tgz | tar -xzf - -C /root/usb
# archinstall's own layout suggestion for the VM disk (= "best-effort default layout"), unencrypted
if [ "$LUKS" = 1 ]; then
  # The guided installer's path: answers pre-filled (as install/wizard.sh passes them), LUKS disk.
  ARCH_STATION_HOST=arch-station ARCH_STATION_PW_HASH="\$(openssl passwd -6 '$PW')" ARCH_STATION_DISK=/dev/vda \\
    ARCH_STATION_LUKS_PW='$PW$PW' ARCH_STATION_USER=dev bash /root/usb/arch-station/install/live-install.sh
  rc=\$?
  rm -f /mnt/home/dev/.xprofile /mnt/archinstall/home/dev/.xprofile   # no setup window: the test runs bootstrap over ssh
else
  python3 /root/usb/arch-station/install/disk-layout.py /dev/vda plain > /root/disk.json || { echo "VMTEST-INSTALL-RC=disk-layout"; poweroff; }
  cat /root/disk.json
  printf 'arch-station\n$PW\n$PW\n\n' | ARCH_STATION_DISK_JSON=/root/disk.json bash /root/usb/arch-station/install/live-install.sh
  rc=\$?
fi
# test-only access: ssh key + passwordless sudo for dev, sshd on
T=/mnt; [ -f \$T/etc/arch-release ] || T=/mnt/archinstall
install -d -m 700 -o 1000 -g 1000 \$T/home/dev/.ssh
curl -fsS \$H/id_test.pub > \$T/home/dev/.ssh/authorized_keys
chown 1000:1000 \$T/home/dev/.ssh/authorized_keys; chmod 600 \$T/home/dev/.ssh/authorized_keys
echo 'dev ALL=(ALL) NOPASSWD: ALL' > \$T/etc/sudoers.d/99-vmtest; chmod 440 \$T/etc/sudoers.d/99-vmtest
arch-chroot \$T pacman -S --noconfirm --needed openssh && arch-chroot \$T systemctl enable sshd
echo "VMTEST-INSTALL-RC=\$rc"
sync; poweroff
RUN
  chmod +x "$W/http/run.sh"

  log "phase 1: live ISO -> install/live-install.sh -> archinstall (unattended), ~10-20 min"
  (cd "$W/http" && exec python3 -m http.server -b 127.0.0.1 "$HTTP_PORT" >/dev/null 2>&1) & HTTP_PID=$!
  rm -f "$W/disk.qcow2"; qemu-img create -q -f qcow2 "$W/disk.qcow2" 32G
  cp "$OVMF_VARS" "$W/vars.fd"
  timeout 3600 qemu-system-x86_64 "${QEMU_COMMON[@]}" -nic user,model=virtio-net-pci \
    -cdrom "$CACHE/$iso" -kernel "$W/iso/arch/boot/x86_64/vmlinuz-linux" -initrd "$W/iso/arch/boot/x86_64/initramfs-linux.img" \
    -append "$opts script=http://10.0.2.2:$HTTP_PORT/run.sh console=tty0 console=ttyS0,115200" \
    -serial file:"$W/serial-install.log" || die "phase 1 VM failed/timed out (see $W/serial-install.log)"
  kill "$HTTP_PID" 2>/dev/null || true; HTTP_PID=""
  grep -a 'VMTEST-INSTALL-RC=0' "$W/serial-install.log" >/dev/null || die "live-install.sh failed (see $W/serial-install.log)"
  rm -f "$W/luks"; [ "$LUKS" = 1 ] && touch "$W/luks"   # later runs (verify, open) know to type the passphrase
  log "phase 1 ok: installed"
}

# --window: progress screen (tools/vm-progress.sh) fullscreen in the VM while bootstrap runs;
# its header is personal/brand.txt when present
show_progress() {
  "${SSH[@]}" 'cat > /tmp/vm-progress.sh' < "$ROOT/tools/vm-progress.sh"
  [ -s "$ROOT/personal/brand.txt" ] && "${SSH[@]}" 'cat > /tmp/brand.txt' < "$ROOT/personal/brand.txt"
  local sess='export DISPLAY=:0; export $(tr "\0" "\n" < /proc/$(pgrep -u dev -x i3 | head -1)/environ | grep -E "^(LANG|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS)=" | xargs)'
  "${SSH[@]}" "for i in \$(seq 30); do pgrep -u dev -x i3 >/dev/null && break; sleep 2; done; $sess
    i3-msg -q 'exec --no-startup-id xterm -class vmprogress -T setup -fa \"DejaVu Sans Mono\" -fs 12 -bg \"#0b0f14\" -fg \"#c8d3e0\" -b 0 -u8 -e bash /tmp/vm-progress.sh /tmp/bootstrap.log'
    sleep 2; i3-msg -q '[class=\"vmprogress\"] fullscreen enable'" || log "progress screen not shown (no i3 session yet)"
}

phase_bootstrap() {
  log "phase 2: boot installed system, run bootstrap.sh (full), ~20-60 min"
  boot_disk
  "${SSH[@]}" 'cat > /tmp/pass' < "$W/passfile"
  [ "$WINDOW" = 1 ] && show_progress
  # pipefail: the pipeline fails when bootstrap.sh (ssh) fails; grep finding nothing is fine.
  # The guest keeps its own copy of the log in /tmp/bootstrap.log for the progress screen.
  if ! "${SSH[@]}" 'set -o pipefail; cd ~/arch-station && SECRETS_PASSFILE=/tmp/pass ./bootstrap.sh 2>&1 | tee /tmp/bootstrap.log' 2>&1 | tee "$W/bootstrap.log" \
       | { grep -E '^\S*==>|!!|error|Error' || true; }; then
    die "bootstrap.sh failed (see $W/bootstrap.log)"
  fi
  shutdown_vm
  log "phase 2 ok: bootstrap finished"
}

phase_verify() {
  log "phase 3: verify"
  [ -f "$W/qemu.pid" ] || boot_disk
  "${SSH[@]}" 'bash -s' < "$ROOT/tools/vm-verify.sh" | tee "$W/verify.log" || true   # exits with the failure count; counted below
  local fails; fails=$(grep -c '^FAIL' "$W/verify.log" || true)

  log "phase 3b: the extension fixture removed, then applied again"
  if "${SSH[@]}" 'bash ~/arch-station/tools/ext.sh remove hello && ! test -e ~/.config/hello-station/hello.conf && ! test -e /etc/hello-station.conf && ! systemctl --user is-enabled -q hello-station.service'
  then echo "PASS extension hello removed (files, unit)"; else echo "FAIL extension hello removed (files, unit)"; fi | tee -a "$W/verify.log"
  if "${SSH[@]}" 'cd ~/arch-station && ./bootstrap.sh extensions >/dev/null && bash tools/ext.sh verify'
  then echo "PASS extension hello applied again"; else echo "FAIL extension hello applied again"; fi | tee -a "$W/verify.log"
  fails=$(( fails + $(grep -c '^FAIL extension hello \(removed\|applied again\)' "$W/verify.log" || true) ))

  log "phase 4: graphical login screenshot (lightdm autologin, test only)"
  "${SSH[@]}" "sudo sed -i 's/^#\?autologin-user=.*/autologin-user=dev/; s/^#\?autologin-session=.*/autologin-session=i3/' /etc/lightdm/lightdm.conf; sudo groupadd -f autologin; sudo gpasswd -a dev autologin >/dev/null; sudo systemctl restart lightdm"
  sleep 25; screenshot "$W/desktop.png"
  # What the logged-in session really looks like (checks run inside the i3 session's environment)
  local sess='export DISPLAY=:0; export $(tr "\0" "\n" < /proc/$(pgrep -u dev -x i3 | head -1)/environ | grep -E "^(LANG|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS)=" | xargs)'
  if "${SSH[@]}" "$sess; xprop -root _XROOTPMAP_ID 2>/dev/null | grep -q 'pixmap id'"; then echo "PASS wallpaper set"; else echo "FAIL wallpaper set"; fi | tee -a "$W/verify.log"
  if "${SSH[@]}" "$sess; case \$LANG in *UTF-8*|*utf8*) true ;; *) false ;; esac"; then echo "PASS session locale is UTF-8"; else echo "FAIL session locale is UTF-8"; fi | tee -a "$W/verify.log"
  "${SSH[@]}" "$sess; i3-msg -q exec xfce4-terminal; sleep 6; i3-msg -q exec 'rofi -show drun'; sleep 3" || true
  screenshot "$W/desktop-apps.png"
  fails=$(( fails + $(grep -c '^FAIL \(wallpaper\|session\)' "$W/verify.log" || true) ))
  if [ "$WINDOW" = 1 ]; then
    log "the installed station is open in the QEMU window (user dev, password $PW). Close the window when done."
    while [ -f "$W/qemu.pid" ] && kill -0 "$(cat "$W/qemu.pid")" 2>/dev/null; do sleep 2; done
  fi
  stop_vm
  echo
  echo "screenshots: $W/desktop.png  $W/desktop-apps.png"
  if [ "$fails" -gt 0 ]; then die "$fails check(s) FAILED (see $W/verify.log)"; fi
  log "ALL CHECKS PASSED"
}

# open: boot the VM left by the last run (without --clean) to try the station by hand.
phase_open() {
  [ -f "$W/disk.qcow2" ] || die "no VM disk: run tools/vm-test.sh --window (without --clean) first"
  log "opening the installed station (user dev, password $PW). Close the window when done; tools/vm-test.sh clean deletes it."
  boot_disk
  while [ -f "$W/qemu.pid" ] && kill -0 "$(cat "$W/qemu.pid")" 2>/dev/null; do sleep 2; done
  rm -f "$W/qemu.pid"
}

case "${1:-all}" in
  all)       phase_install; phase_bootstrap; phase_verify ;;
  open)      phase_open ;;
  bootstrap) phase_bootstrap; phase_verify ;;
  verify)    phase_verify ;;
  *) die "usage: $0 [all|bootstrap|verify|open|clean] [--window] [--clean]" ;;
esac
