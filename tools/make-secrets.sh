#!/usr/bin/env bash
# Run on the source machine in a real terminal (gpg asks for a passphrase; sudo is needed to
# read /etc/openvpn/client). Produces personal/secrets.tar.gpg — AES256,
# symmetric, passphrase only. bootstrap.sh on the laptop decrypts and installs it.
#
# Edit SECRET_PATHS to drop anything you don't want on the laptop.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$HERE/../personal/secrets.tar.gpg"; mkdir -p "$(dirname "$OUT")"

SECRET_PATHS=(
  "home/$USER/.ssh"                    # all keys + known_hosts + authorized_keys
  "home/$USER/.config/ssh-tunnels"     # tunnel-1.pass
  "home/$USER/.var/app/com.moonlight_stream.Moonlight/config/Moonlight Game Streaming Project/Moonlight.conf"   # Moonlight pairing (client cert/key, paired hosts)
  "etc/openvpn/client"               # OpenVPN client configs (openvpn-client@<name>)
)

echo "Will encrypt into $OUT:"
printf '  /%s\n' "${SECRET_PATHS[@]}"
sudo -v

# tar runs as root (to read /etc/openvpn/client), gpg runs as you (your pinentry).
sudo tar -C / --exclude="home/$USER/.ssh/known_hosts.old" -cpf - "${SECRET_PATHS[@]}" \
  | gpg --symmetric --cipher-algo AES256 --pinentry-mode loopback --output "$OUT.tmp"
mv -f "$OUT.tmp" "$OUT"
chmod 600 "$OUT"

echo "Wrote $OUT ($(du -h "$OUT" | cut -f1)). Contents:"
gpg --quiet --pinentry-mode loopback --decrypt "$OUT" | tar -tvf - | awk '{print "  "$6}'

# Anything a client config points at OUTSIDE /etc/openvpn/client
# was NOT archived — if this prints such paths, add them to SECRET_PATHS and re-run.
echo "OpenVPN file references:"
sudo grep -hE '^\s*(ca|cert|key|tls-auth|tls-crypt|auth-user-pass|pkcs12|secret)\s' /etc/openvpn/client/*.conf 2>/dev/null \
  | sed 's/^/  /' || echo "  (none — everything is inline)"
