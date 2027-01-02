#!/usr/bin/env bash
# Installs the office box: its installer, from OFFICE_BOX_INSTALL_URL, verified before it runs.
# Root downloads it into a root-owned 700 folder, verifies THAT copy, runs THAT copy, and keeps it
# for remove.sh. Verified by OFFICE_BOX_INSTALL_SHA256, or by <url>.sig against installer.pub.pem
# in this folder; neither is refused. Exit 75 (not now) without a network.
set -euo pipefail
S="${STATION_SYSROOT:-}"   # test only (tools/ext-test.sh); empty on a station
KEEP="$S/usr/local/lib/station-office-box"
refuse() { echo "office-box: $*" >&2; exit 1; }
url="${OFFICE_BOX_INSTALL_URL:?}" sha="${OFFICE_BOX_INSTALL_SHA256:-}" args="${OFFICE_BOX_INSTALL_ARGS:-}"
pub="$STATION_EXT_DIR/installer.pub.pem"
case "$url" in https://*) ;; *) refuse "OFFICE_BOX_INSTALL_URL must be an https:// URL" ;; esac
[ -z "$sha" ] || [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || refuse "OFFICE_BOX_INSTALL_SHA256 is not a sha256 (64 hex)"
[ -n "$sha" ] || [ -f "$pub" ] || refuse "nothing to verify the installer with: set OFFICE_BOX_INSTALL_SHA256, or put installer.pub.pem in the extension"
# A secret on the command line is visible to every process and lands in the setup log.
if grep -Eiq '(hskey|tskey)-|token|secret|passw' <<<"$args"; then
  refuse "OFFICE_BOX_INSTALL_ARGS looks like it holds a secret; give the installer a key file (mode 600) instead"
fi
# Enrolled and kept: nothing to do (run the kept installer by hand to change the box).
if [ -f "$S/etc/office-box/slot.json" ] && sudo test -f "$KEEP/install-box"; then
  echo "office-box: installed and enrolled; nothing to do"; exit 0
fi
sudo install -d -m 700 "$KEEP"
get() {  # <url> <file in KEEP>
  local rc=0
  sudo curl -fsSL --proto '=https' --tlsv1.2 --retry 3 -m 120 -o "$KEEP/$2" "$1" || rc=$?
  case "$rc" in
    0) ;;
    6|7|28) echo "office-box: $1 cannot be reached (no network?): not now"; exit 75 ;;
    *) refuse "download of $1 failed (curl code $rc)" ;;
  esac
}
get "$url" install-box.new
if [ -n "$sha" ]; then
  echo "$sha  $KEEP/install-box.new" | sudo sha256sum -c --quiet - >/dev/null 2>&1 \
    || { sudo rm -f "$KEEP/install-box.new"; refuse "the installer's sha256 is not OFFICE_BOX_INSTALL_SHA256: nothing run"; }
else
  get "$url.sig" install-box.sig
  sudo openssl pkeyutl -verify -pubin -inkey "$pub" -rawin -in "$KEEP/install-box.new" -sigfile "$KEEP/install-box.sig" >/dev/null 2>&1 \
    || { sudo rm -f "$KEEP/install-box.new" "$KEEP/install-box.sig"; refuse "the installer's signature is not by installer.pub.pem: nothing run"; }
fi
# shellcheck disable=SC2086  # the installer's options, one per word
sudo sh "$KEEP/install-box.new" $args
sudo mv -f "$KEEP/install-box.new" "$KEEP/install-box"
