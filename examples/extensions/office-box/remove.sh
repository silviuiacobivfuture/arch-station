#!/usr/bin/env bash
# Removes the office box with the installer that installed it (kept by its step): no network needed.
set -euo pipefail
S="${STATION_SYSROOT:-}"   # test only (tools/ext-test.sh); empty on a station
KEEP="$S/usr/local/lib/station-office-box"
if sudo test -f "$KEEP/install-box"; then
  sudo sh "$KEEP/install-box" --uninstall
  sudo rm -rf "$KEEP"
elif [ -d "$S/usr/lib/office-box" ]; then
  echo "office-box: the box is installed, but its installer is not kept in $KEEP." >&2
  echo "Run its installer with --uninstall, then remove the extension again." >&2
  exit 1
fi
