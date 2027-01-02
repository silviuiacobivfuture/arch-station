#!/usr/bin/env bash
# vm-verify.sh: checks that a machine matches the repo. Runs ON the target as the user
# (tools/vm-test.sh pipes it over SSH; also usable by hand: bash ~/arch-station/tools/vm-verify.sh).
# Prints PASS/FAIL lines; exit code = number of failures.
# VERIFY_NOSUDO=1 (the weekly drift check, `station drift`): skip the checks that need root.
R="${R:-$HOME/arch-station}"
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails+1)); }
check() { local label="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$label"; else fail "$label"; fi; }
SUDO=sudo; [ -n "${VERIFY_NOSUDO:-}" ] && SUDO=""
root_check() { if [ -n "$SUDO" ]; then check "$@"; else echo "SKIP $1 (needs root)"; fi; }
list() { grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'; }

# packages
missing=$(for p in $(list "$R/packages/pacman.txt") $(list "$R/packages/aur.txt"); do pacman -Qq "$p" >/dev/null 2>&1 || pacman -Qqg "$p" >/dev/null 2>&1 || echo "$p"; done)
[ -z "$missing" ] && pass "all pacman+AUR packages installed" || fail "packages missing: $(echo $missing)"
for a in $(list "$R/packages/flatpak.txt"); do check "flatpak $a" flatpak info "$a"; done
check "moonlight (native) installed" command -v moonlight
check "kernel linux-lts installed" pacman -Q linux-lts
root_check "boot menu has linux-lts entry" bash -c "sudo bootctl list 2>/dev/null | grep -q 'vmlinuz-linux-lts'"

# files
bad=""; while IFS= read -r f; do cmp -s "$R/home/$f" "$HOME/$f" || bad="$bad $f"; done < <(list "$R/home.list")
[ -z "$bad" ] && pass "dotfiles match repo ($(list "$R/home.list" | wc -l) files)" || fail "dotfiles differ:$bad"
bad=""; while IFS= read -r f; do $SUDO cmp -s "$R/system/$f" "/$f" || bad="$bad /$f"; done < <(list "$R/system.list")
[ -z "$bad" ] && pass "system files match repo" || fail "system files differ:$bad"
check "scripts in ~/.local/bin executable" bash -c 'for f in ~/.local/bin/*; do [ -x "$f" ] || exit 1; done'

# services
while IFS= read -r u; do
  case "$u" in
    user:*) check "user unit ${u#user:} enabled" systemctl --user is-enabled "${u#user:}" ;;
    *.timer) check "timer $u active" systemctl is-active "$u" ;;
    *) check "unit $u enabled" systemctl is-enabled "$u" ;;
  esac
done < <(list "$R/services.txt")
check "user in libvirt group" bash -c "id -nG | grep -qw libvirt"
check "docker installed but NOT enabled" bash -c '! systemctl is-enabled docker.service'
root_check "firewall: input policy drop" bash -c "sudo nft list chain inet filter input | grep -q 'policy drop'"
root_check "firewall survives restart" bash -c "sudo systemctl restart nftables && sleep 1 && sudo nft list chain inet filter input | grep -q 'policy drop'"
check "power profile rule loaded" test -f /etc/udev/rules.d/99-power-profile.rules
check "zram swap active" bash -c "swapon --show | grep -q zram"

# desktop config sanity
check "i3 config valid (with include)" i3 -C -c "$HOME/.config/i3/config"
check "font: SpaceMono Nerd Font" bash -c "fc-list | grep -q 'SpaceMono Nerd Font'"
check "bashrc loads cleanly" bash -c 'bash -ic "type z && type ll" 2>&1 | grep -q "is aliased\|function"'
check "git uses delta" bash -c '[ "$(git config core.pager)" = delta ]'
check "moonlight stream settings applied" bash -c 'grep -q "^fps=" "$HOME/.config/Moonlight Game Streaming Project/Moonlight.conf"'
check "ssh AddKeysToAgent" grep -q AddKeysToAgent "$HOME/.ssh/config"
check "pre-commit hook path set in repo" bash -c "[ \"\$(git -C $R config core.hooksPath)\" = tools/hooks ]"

# personal overlay + secrets (vm-test uses a synthetic overlay)
if [ -d "$R/personal" ]; then
  check "overlay: ~/.bashrc.local installed" test -f "$HOME/.bashrc.local"
  check "overlay: i3 personal include installed" test -f "$HOME/.config/i3/config.d/personal.conf"
  [ -f "$R/personal/secrets.tar.gpg" ] && check "secrets: ssh key restored with mode 600" bash -c '[ -n "$(find ~/.ssh -maxdepth 1 -name "id_*" ! -name "*.pub" -perm 600)" ]'
fi

# VPN split tunnel (when the overlay configures one)
if [ -f "$R/personal/config.env" ] && grep -q '^VPN_SPLIT_ROUTES=' "$R/personal/config.env"; then
  for spec in $(. "$R/personal/config.env"; echo "$VPN_SPLIT_ROUTES"); do
    root_check "vpn ${spec%%=*}: split tunnel (no redirect-gateway)" bash -c "sudo grep -q '^pull-filter ignore \"redirect-gateway\"' /etc/openvpn/client/${spec%%=*}.conf && ! sudo grep -qE '^\s*redirect-(gateway|private)' /etc/openvpn/client/${spec%%=*}.conf"
  done
fi

# extensions (docs/extensions.md): the locked ones, their files, units and own checks
if [ -f "$R/tools/ext.sh" ]; then
  out="$(bash "$R/tools/ext.sh" verify 2>&1)"
  [ -z "$out" ] || echo "$out"
  fails=$((fails + $(grep -c '^FAIL' <<<"$out")))
fi

# repo hygiene
check "repo check-clean passes" bash -c "cd $R && tools/check-clean.sh"

echo "---- $fails failure(s)"
exit "$fails"
