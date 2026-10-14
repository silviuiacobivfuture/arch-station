#!/usr/bin/env bash
# vpn-split-tunnel.sh <openvpn-client.conf> <cidr> [cidr...]
# Make an OpenVPN client config route ONLY the given networks through the tunnel:
# everything else (browser included) keeps using the normal connection.
#
#  - ignores the server's pushed "redirect-gateway" (pull-filter), keeps its other pushes
#  - comments out local redirect-gateway / redirect-private lines
#  - adds one "route" per network inside a marked block (re-runs replace the block)
# A config that is already split some other way (route-nopull, or a pull-filter for
# redirect-gateway outside our block) is left untouched. Needs root for /etc/openvpn/client.
# Used by bootstrap.sh (step "secrets") with VPN_SPLIT_ROUTES from personal/config.env.
set -euo pipefail
CONF="${1:?usage: vpn-split-tunnel.sh <client.conf> <cidr> [cidr...]}"; shift
[ $# -gt 0 ] || { echo "no networks given for $CONF"; exit 1; }
[ -f "$CONF" ] || { echo "no such config: $CONF"; exit 1; }

mask() {  # /prefix -> dotted netmask
  local p=$1 m="" i
  for i in 1 2 3 4; do
    if [ "$p" -ge 8 ]; then m+="255"; p=$((p-8)); else m+="$((256 - 2**(8-p)))"; p=0; fi
    [ $i -lt 4 ] && m+="."
  done
  echo "${m//256/0}"
}

body=$(sed '/^# --- split tunnel (begin)/,/^# --- split tunnel (end)/d' "$CONF")
if grep -qE '^\s*route-nopull' <<<"$body" || grep -qE '^\s*pull-filter\s+ignore\s+"?redirect-gateway' <<<"$body"; then
  echo "$CONF: already split-tunnelled outside our block, leaving it alone"; exit 0
fi

for c in "$@"; do   # validate everything before touching the file
  [[ "$c" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([0-9]|[12][0-9]|3[0-2])$ ]] || { echo "bad network '$c' (want a.b.c.d/nn)"; exit 1; }
done
cp -a "$CONF" "$CONF.bak-$(date +%Y%m%d-%H%M%S)"
sed -i '/^# --- split tunnel (begin)/,/^# --- split tunnel (end)/d' "$CONF"
sed -i -E 's/^(\s*redirect-(gateway|private).*)$/# \1   # disabled: split tunnel/' "$CONF"
{
  echo "# --- split tunnel (begin): only these networks via the VPN (tools/vpn-split-tunnel.sh)"
  echo 'pull-filter ignore "redirect-gateway"'
  for c in "$@"; do
    echo "route ${c%/*} $(mask "${c#*/}")"
  done
  echo "# --- split tunnel (end)"
} >> "$CONF"
echo "$CONF: split tunnel -> $*"
