#!/usr/bin/env bash
# The office box's own checks (PASS/FAIL/SKIP lines, exit = failures). VERIFY_NOSUDO: no root.
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails+1)); }
for u in office-box-net.service office-box-tailscaled.service; do
  if systemctl is-enabled -q "$u" 2>/dev/null; then pass "unit $u enabled"; else fail "unit $u enabled"; fi
done
if systemctl is-active -q office-box-tailscaled.service; then pass "tunnel running"; else fail "tunnel running"; fi
if [ -f "$S/etc/office-box/slot.json" ]; then pass "enrolled"; else fail "enrolled (station bootstrap extensions)"; fi
if [ -n "${VERIFY_NOSUDO:-}" ]; then echo "SKIP installer kept for removal (needs root)"
elif sudo test -f "$S/usr/local/lib/station-office-box/install-box"; then pass "installer kept for removal"
else fail "installer kept for removal (/usr/local/lib/station-office-box)"; fi
exit "$fails"
