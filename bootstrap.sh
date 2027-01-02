#!/usr/bin/env bash
# bootstrap.sh: turn a fresh archinstall i3 system into a copy of the station.
# Run as the normal user, with internet, from a terminal inside i3:
#
#   ~/arch-station/bootstrap.sh            # everything, in order
#   ~/arch-station/bootstrap.sh dotfiles   # just one step (see STEPS below)
#   ~/arch-station/bootstrap.sh --fresh    # everything, also after a run that stopped
#
# A full run that stops at a failed step continues from that step the next time: the steps
# that finished are recorded in ~/.local/state/arch-station/bootstrap-progress until a run
# completes. --fresh forgets that record.
#
# Safe to re-run: packages use --needed, files that would be overwritten and differ are
# saved under ~/.local/state/arch-station/backup-<time>/, services are enable --now.
#
# Generic layer: packages/, home/ (home.list), system/ (system.list), services.txt.
# VPNs are split-tunnelled by default (step vpn, networks from personal/config.env).
# Personal layer (optional, never committed): personal/, see personal.example/README.md.
#
# Env knobs:
#   TS_AUTHKEY=...         tailnet pre-auth key -> joins without the browser step
#   SECRETS_PASSFILE=...   file holding the secrets passphrase (unattended runs)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PERSONAL="$HERE/personal"
STEPS=(packages aur flatpak vscode dotfiles system services desktop secrets personal vpn tailnet extensions finish)
BACKUP="$HOME/.local/state/arch-station/backup-$(date +%Y%m%d-%H%M%S)"
MOONLIGHT_CONF="$HOME/.config/Moonlight Game Streaming Project/Moonlight.conf"   # native moonlight-qt

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
list() { grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'; }
SECRETS_STAGE=""
AUR_TMP=""; AUR_CONF=""; CUR_STEP=""
AUR_FAILED="$HOME/.local/state/arch-station/aur-failed"
on_exit() {
  local rc=$?
  if [ -n "$SECRETS_STAGE" ]; then rm -rf "$SECRETS_STAGE"; fi
  if [ -n "$AUR_TMP" ]; then rm -rf "$AUR_TMP"; fi
  if [ -n "$AUR_CONF" ]; then rm -f "$AUR_CONF"; fi
  if [ "$rc" -ne 0 ] && [ -n "$CUR_STEP" ]; then
    printf '\n\033[1;31mxx  FAILED step: %s (code %s)\033[0m\n' "$CUR_STEP" "$rc"
    echo "    The lines above give the cause. Run bootstrap.sh again: it continues at this step."
  fi
}
trap on_exit EXIT

[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root (sudo is used where needed)"; exit 1; }
[ -f /etc/arch-release ] || { echo "this is meant for Arch Linux"; exit 1; }
# shellcheck disable=SC1091
[ -f "$PERSONAL/config.env" ] && . "$PERSONAL/config.env"

# install_tree <src-dir> <list> <dst-root> [sudo]: copy listed files, backing up differing targets
install_tree() {
  local src="$1" lst="$2" dst="$3" su="${4:-}" f mode
  while IFS= read -r f; do
    [ -f "$src/$f" ] || { warn "not in repo: $src/$f"; continue; }
    if [ -e "$dst/$f" ] && ! $su cmp -s "$src/$f" "$dst/$f"; then
      $su install -D -m 600 "$dst/$f" "$BACKUP${dst%/}/$f"
      [ -n "$su" ] && sudo chown "$USER:" "$BACKUP${dst%/}/$f"
    fi
    mode=644; [ -x "$src/$f" ] && mode=755
    $su install -D -m "$mode" "$src/$f" "$dst/$f"
  done < <(list "$lst")
}

step_packages() {
  log "pacman: full upgrade + packages/pacman.txt"
  local pkgs; mapfile -t pkgs < <(list "$HERE/packages/pacman.txt")
  sudo pacman -Syu --needed --noconfirm "${pkgs[@]}"
}

step_aur() {
  # Plain makepkg, no prebuilt helper: paru-bin ships a binary linked against an older
  # libalpm and breaks whenever pacman bumps it (seen 2026-10 with libalpm.so.15).
  # `paru` is in aur.txt itself, so it gets compiled against the current pacman.
  log "AUR: packages/aur.txt (built with makepkg)"
  local pkgs p tmp; mapfile -t pkgs < <(list "$HERE/packages/aur.txt")
  # rustup (pacman.txt) provides cargo but ships no toolchain: paru's build needs one.
  if command -v rustup >/dev/null && ! rustup toolchain list 2>/dev/null | grep -q stable; then
    rustup default stable || warn "rustup default stable failed (offline?)"
  fi
  # Build on disk, not in /tmp: /tmp is RAM-backed with a per-user quota, and large
  # packages (google-cloud-cli) overflow it on machines with less memory.
  mkdir -p "$HOME/.cache"; tmp="$(mktemp -d -p "$HOME/.cache" aur-build.XXXXXX)"; AUR_TMP="$tmp"
  # makepkg calls `sudo -k`, which drops the cached password: every package would ask again,
  # and an unattended prompt times out mid-run. For this step only, plain sudo (user-level
  # makepkg.conf, created here and removed after; an existing one is left alone).
  local mkconf="$HOME/.config/pacman/makepkg.conf" own_conf=""
  if [ ! -e "$mkconf" ]; then
    mkdir -p "$(dirname "$mkconf")"
    printf '%s\n' '# temporary, written by arch-station bootstrap step "aur"' 'PACMAN_AUTH=(sudo)' > "$mkconf"
    own_conf=1; AUR_CONF="$mkconf"
  fi
  # One package that does not build (upstream defect) must not stop the rest of the setup:
  # the failed names are recorded, shown at the end, and tried again by the next run.
  mkdir -p "$(dirname "$AUR_FAILED")"; : > "$AUR_FAILED"
  for p in "${pkgs[@]}"; do
    if pacman -Qq "$p" >/dev/null 2>&1; then echo "  $p already installed"; continue; fi
    git clone --depth 1 "https://aur.archlinux.org/$p.git" "$tmp/$p" \
      && (cd "$tmp/$p" && makepkg -si --noconfirm --needed -r) || { echo "$p" >> "$AUR_FAILED"; warn "AUR: $p failed"; }
  done
  if [ -n "$own_conf" ]; then rm -f "$mkconf"; fi
  rm -rf "$tmp"; AUR_TMP=""; AUR_CONF=""
  [ -s "$AUR_FAILED" ] || rm -f "$AUR_FAILED"
}

step_flatpak() {
  log "flatpak: packages/flatpak.txt"
  sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  local apps; mapfile -t apps < <(list "$HERE/packages/flatpak.txt")
  [ ${#apps[@]} -eq 0 ] || sudo flatpak install -y --noninteractive flathub "${apps[@]}"
  # a Flatpak Moonlight decodes with VAAPI only if its runtime has the Intel driver
  # (the station uses native moonlight-qt now, which uses the system intel-media-driver)
  if grep -q '^com.moonlight_stream.Moonlight' "$HERE/packages/flatpak.txt" && lscpu | grep -q GenuineIntel; then
    sudo flatpak install -y --noninteractive flathub org.freedesktop.Platform.VAAPI.Intel || true
  fi
}

step_vscode() {
  log "vscode: packages/vscode-extensions.txt"
  command -v code >/dev/null || { warn "code not installed (aur.txt: visual-studio-code-bin), skipping"; return 0; }
  local e have; have="$(code --list-extensions 2>/dev/null | tr 'A-Z' 'a-z')"
  for e in $(list "$HERE/packages/vscode-extensions.txt"); do
    grep -qx "${e,,}" <<<"$have" && { echo "  $e already installed"; continue; }
    code --install-extension "$e" --force >/dev/null || warn "extension $e failed"
  done
}

step_dotfiles() {
  log "dotfiles: home/ -> ~ (changed files backed up to ${BACKUP/#$HOME/\~})"
  install_tree "$HERE/home" "$HERE/home.list" "$HOME"
  mkdir -p "$HOME/Pictures/Screenshots" "$HOME/.config/i3/config.d"
  xdg-user-dirs-update || true
}

step_system() {
  log "system files: system/ -> / (power, firewall, Wi-Fi)"
  install_tree "$HERE/system" "$HERE/system.list" "" sudo
  # Legacy override from the first laptop setup: its ExecStop ran right after every start and
  # removed the firewall rules again (stock nftables.service is oneshot without RemainAfterExit).
  if [ -d /etc/systemd/system/nftables.service.d ]; then
    sudo rm -rf /etc/systemd/system/nftables.service.d && sudo systemctl daemon-reload
  fi
  sudo udevadm control --reload-rules
  sudo systemd-tmpfiles --create /etc/tmpfiles.d/pcie-aspm.conf || true
  sudo nmcli general reload conf 2>/dev/null || true
  sudo nft -c -f /etc/nftables.conf
}

# enable_units <services.txt>: one unit per line, "user:" prefix = systemctl --user
enable_units() {
  local u
  sudo systemctl daemon-reload; systemctl --user daemon-reload
  while IFS= read -r u; do
    case "$u" in
      user:*) systemctl --user enable --now "${u#user:}" ;;
      *)      sudo systemctl enable --now "$u" ;;
    esac
  done < <(list "$1")
}

step_services() {
  log "services: services.txt"
  enable_units "$HERE/services.txt"
  sudo systemctl restart nftables.service
  local g; for g in docker libvirt; do getent group "$g" >/dev/null && sudo usermod -aG "$g" "$USER"; done
  # first command-not-found database (afterwards pkgfile-update.timer refreshes it daily)
  [ -d /var/cache/pkgfile ] && [ -n "$(ls -A /var/cache/pkgfile 2>/dev/null)" ] || sudo pkgfile -u || true
}

step_desktop() {
  log "desktop: dark mode, fonts, terminal settings, SSH agent"
  gsettings set org.gnome.desktop.interface color-scheme prefer-dark || true
  gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark || true
  gsettings set org.gnome.desktop.interface icon-theme Papirus-Dark || true
  fc-cache -f >/dev/null
  # xfconfd caches settings; restart it so the terminal picks up the copied xfce4-terminal.xml
  pkill -x xfconfd 2>/dev/null || true
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  if ! grep -qs AddKeysToAgent "$HOME/.ssh/config"; then
    { printf 'Host *\n    AddKeysToAgent yes\n\n'; cat "$HOME/.ssh/config" 2>/dev/null || true; } > "$HOME/.ssh/config.new"
    mv "$HOME/.ssh/config.new" "$HOME/.ssh/config"; chmod 600 "$HOME/.ssh/config"
  fi
  git -C "$HERE" config core.hooksPath tools/hooks 2>/dev/null || true
  mkdir -p "$HOME/.config/station"; echo "$HERE" > "$HOME/.config/station/repo"   # for `station`
  # Moonlight stream settings (resolution, fps, window mode); pairing comes from secrets
  python3 "$HERE/tools/moonlight-settings.py" apply "$HERE/config/moonlight.ini" "$MOONLIGHT_CONF"
}

step_personal() {
  if [ ! -d "$PERSONAL" ] || { [ ! -f "$PERSONAL/home.list" ] && [ ! -f "$PERSONAL/system.list" ] && [ ! -f "$PERSONAL/services.txt" ]; }; then
    warn "no personal/ overlay files: skipping (see personal.example/README.md)"; return 0
  fi
  log "personal overlay: personal/home -> ~, personal/system -> /"
  [ -f "$PERSONAL/home.list" ] && install_tree "$PERSONAL/home" "$PERSONAL/home.list" "$HOME"
  [ -d "$HOME/.ssh" ] && chmod 700 "$HOME/.ssh" && chmod 600 "$HOME/.ssh/config" 2>/dev/null || true
  if [ -f "$PERSONAL/system.list" ]; then
    local f tmp
    while IFS= read -r f; do
      [ -f "$PERSONAL/system/$f" ] || { warn "not in overlay: $f"; continue; }
      case "$f" in
        etc/sudoers.d/*)
          tmp="$(mktemp)"; sed "s/^dev /$USER /" "$PERSONAL/system/$f" > "$tmp"
          if sudo visudo -cf "$tmp" >/dev/null; then sudo install -Dm440 "$tmp" "/$f"; else warn "sudoers rule $f failed validation, skipped"; fi
          rm -f "$tmp" ;;
        *) local mode=644; [ -x "$PERSONAL/system/$f" ] && mode=755
           sudo install -Dm"$mode" "$PERSONAL/system/$f" "/$f" ;;
      esac
    done < <(list "$PERSONAL/system.list")
  fi
  [ -f "$PERSONAL/services.txt" ] && enable_units "$PERSONAL/services.txt"
  # STATION_PROFILE (personal/config.env) names this machine's profile for `station`;
  # without it `station` uses the repo folder's name.
  if [ -n "${STATION_PROFILE:-}" ]; then
    mkdir -p "$HOME/.config/station"; echo "$STATION_PROFILE" > "$HOME/.config/station/profile"
  fi
  return 0
}

step_secrets() {
  local enc="$PERSONAL/secrets.tar.gpg"
  if [ ! -f "$enc" ]; then
    warn "no personal/secrets.tar.gpg: skipping (SSH keys / VPN configs not restored)"; return 0
  fi
  log "secrets: decrypting personal/secrets.tar.gpg (asks for its passphrase)"
  SECRETS_STAGE="$(mktemp -d /dev/shm/secrets.XXXXXX)"
  local stage="$SECRETS_STAGE" h
  if [ -n "${SECRETS_PASSFILE:-}" ]; then   # unattended runs (tools/vm-test.sh)
    gpg --quiet --batch --pinentry-mode loopback --passphrase-file "$SECRETS_PASSFILE" --decrypt "$enc" | tar -xpf - -C "$stage"
  else
    gpg --quiet --decrypt "$enc" | tar -xpf - -C "$stage"
  fi

  # ~/.ssh, ~/.config/ssh-tunnels: archive stores them under home/<user>/ of the source machine
  for h in "$stage"/home/*; do
    [ -d "$h" ] || continue
    if [ -d "$h/.ssh" ]; then
      mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
      cp -a "$h/.ssh/." "$HOME/.ssh/"
      find "$HOME/.ssh" -type f -exec chmod 600 {} +
      find "$HOME/.ssh" -type f \( -name '*.pub' -o -name 'known_hosts*' \) -exec chmod 644 {} +
    fi
    # Moonlight pairing (client cert/key + paired hosts): no re-pairing on a new machine
    # (archives made before 2026-10-14 carry the old Flatpak location)
    local mc
    for mc in "$h/.config/Moonlight Game Streaming Project/Moonlight.conf" "$h/.var/app/com.moonlight_stream.Moonlight/config/Moonlight Game Streaming Project/Moonlight.conf"; do
      if [ -f "$mc" ]; then
        install -D -m 600 "$mc" "$MOONLIGHT_CONF"
        python3 "$HERE/tools/moonlight-settings.py" apply "$HERE/config/moonlight.ini" "$MOONLIGHT_CONF"
        break
      fi
    done
    if [ -d "$h/.config/ssh-tunnels" ]; then
      mkdir -p "$HOME/.config/ssh-tunnels"
      cp -a "$h/.config/ssh-tunnels/." "$HOME/.config/ssh-tunnels/"
      chmod -R go-rwx "$HOME/.config/ssh-tunnels"
    fi
  done
  # /etc/openvpn/client/*  (openvpn-client@<name>.service reads <name>.conf here)
  if [ -d "$stage/etc/openvpn/client" ]; then
    sudo mkdir -p /etc/openvpn/client
    sudo cp -a "$stage/etc/openvpn/client/." /etc/openvpn/client/
    sudo chown -R root:openvpn /etc/openvpn/client 2>/dev/null || sudo chown -R root:root /etc/openvpn/client
    sudo chmod 750 /etc/openvpn/client
    sudo find /etc/openvpn/client -type f -exec chmod 640 {} +
    # Ubuntu's update-resolv-conf hook doesn't exist on Arch; comment it out if referenced.
    sudo find /etc/openvpn/client -maxdepth 1 -name '*.conf' -exec \
      sed -i -E 's@^(\s*(up|down)\s+/etc/openvpn/update-resolv-conf)@# \1  # (disabled: Ubuntu-only)@' {} +
  fi
  # The overlay itself, when the archive holds it (tools/make-secrets.sh): a stick then carries
  # only the encrypted archive. Step "personal" runs next and installs these files.
  if [ -d "$stage/personal" ]; then
    cp -a "$stage/personal/." "$PERSONAL/"
    chmod -R go-rwx "$PERSONAL"
    # shellcheck disable=SC1091
    [ -f "$PERSONAL/config.env" ] && . "$PERSONAL/config.env"
    echo "  personal overlay restored from the archive"
  fi
  rm -rf "$stage"; SECRETS_STAGE=""
}

step_vpn() {
  # Split tunnel by default: only the networks listed per VPN go through it, everything else
  # (browser included) uses the normal connection. personal/config.env:
  #   VPN_SPLIT_ROUTES="<name>=<cidr>[,<cidr>...] [<name2>=...]"   (<name> = /etc/openvpn/client/<name>.conf)
  local spec name nets conf
  if ! sudo test -d /etc/openvpn/client || [ -z "$(sudo find /etc/openvpn/client -maxdepth 1 -name '*.conf' 2>/dev/null)" ]; then
    return 0   # no OpenVPN client configs on this machine
  fi
  if [ -z "${VPN_SPLIT_ROUTES:-}" ]; then
    warn "VPN_SPLIT_ROUTES not set in personal/config.env: OpenVPN configs keep whatever routing they had (often ALL traffic)"
    return 0
  fi
  log "vpn: split tunnel ($VPN_SPLIT_ROUTES)"
  for spec in $VPN_SPLIT_ROUTES; do
    name="${spec%%=*}"; nets="${spec#*=}"; conf="/etc/openvpn/client/$name.conf"
    if ! sudo test -f "$conf"; then warn "no $conf, skipped"; continue; fi
    # shellcheck disable=SC2086
    sudo "$HERE/tools/vpn-split-tunnel.sh" "$conf" ${nets//,/ }
    if systemctl is-active --quiet "openvpn-client@$name.service"; then
      sudo systemctl restart "openvpn-client@$name.service"
    fi
  done
}

step_tailnet() {
  if tailscale status >/dev/null 2>&1; then
    log "tailnet: already connected"; tailscale status | head -5; return 0
  fi
  if [ -z "${TAILNET_LOGIN_SERVER:-}" ]; then
    warn "TAILNET_LOGIN_SERVER not set (personal/config.env): skipping. Plain Tailscale: sudo tailscale up"
    return 0
  fi
  log "tailnet: joining $TAILNET_LOGIN_SERVER"
  local args=(--login-server "$TAILNET_LOGIN_SERVER" --accept-routes --hostname "$(hostnamectl hostname)" --operator "$USER")
  if [ -n "${TS_AUTHKEY:-}" ]; then
    sudo tailscale up "${args[@]}" --authkey "$TS_AUTHKEY"
  else
    echo "No TS_AUTHKEY set: tailscale prints a URL. Approve it on the headscale server with"
    echo "  headscale nodes register --user <your-user> --key <key-from-url>"
    sudo tailscale up "${args[@]}"
  fi
  tailscale status | head -5
}

step_extensions() {
  # docs/extensions.md: the locked extensions of the overlay (personal/extensions.lock), in order.
  # A refused one is skipped and recorded (~/.local/state/arch-station/extensions-failed).
  [ -f "$PERSONAL/extensions.lock" ] || [ -f "$PERSONAL/extensions.txt" ] || return 0
  log "extensions: personal/extensions.lock"
  # shellcheck disable=SC2034  # R: the repo root tools/ext-lib.sh reads
  local R="$HERE"
  # shellcheck disable=SC1091
  . "$HERE/tools/ext-lib.sh"
  # shellcheck disable=SC1091
  . "$HERE/tools/ext-apply.sh"
  ext_apply_all
}

step_finish() {
  log "done"
  [ -d "$BACKUP" ] && echo "  Replaced files were backed up to $BACKUP"
  if [ -s "$AUR_FAILED" ]; then
    warn "AUR packages that did NOT build: $(paste -sd' ' "$AUR_FAILED")"
    echo "    The rest is installed. Try them again later:  ~/arch-station/bootstrap.sh aur"
  fi
  if [ -s "$HOME/.local/state/arch-station/extensions-failed" ]; then
    warn "extensions NOT applied:"; sed 's/^/    /' "$HOME/.local/state/arch-station/extensions-failed"
    echo "    The rest is installed. Again later:  ~/arch-station/bootstrap.sh extensions"
  fi
  cat <<MSG
  - Log out and back in (Super+Shift+e) so i3, the bar, fonts and the docker group apply.
  - Night light: Super+n   Drop-down terminal: Super+\`   Lock: Super+Escape   Power menu: Super+Shift+Escape
  - Calculator: Super+c   Emoji: Super+.   Clipboard: Ctrl+Super+v   Notifications: Super+, (history)
  - Updates: \`update\` (shows Arch news first), \`cves\` for packages with known CVEs.
  - Optional: Claude Code ->  curl -fsSL https://claude.ai/install.sh | bash
  - Monitor layout: arandr, then save; autorandr --save docked / mobile
MSG
}

PROGRESS="$HOME/.local/state/arch-station/bootstrap-progress"
if [ "${1:-}" = --fresh ]; then rm -f "$PROGRESS"; shift; fi
if [ $# -gt 0 ]; then
  for s in "$@"; do
    declare -F "step_$s" >/dev/null || { echo "unknown step '$s'. steps: ${STEPS[*]}"; exit 1; }
    CUR_STEP="$s"; "step_$s"; CUR_STEP=""
  done
else
  mkdir -p "$(dirname "$PROGRESS")"
  [ -s "$PROGRESS" ] && log "continuing the run that stopped (done: $(paste -sd' ' "$PROGRESS")); --fresh starts over"
  for s in "${STEPS[@]}"; do
    if [ "$s" != finish ] && grep -qx "$s" "$PROGRESS" 2>/dev/null; then echo "  step $s: done in the earlier run, skipped"; continue; fi
    CUR_STEP="$s"; "step_$s"; CUR_STEP=""
    echo "$s" >> "$PROGRESS"
  done
  rm -f "$PROGRESS"
fi
