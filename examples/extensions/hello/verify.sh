#!/usr/bin/env bash
# The fixture's own check (the tools/vm-verify.sh contract: PASS/FAIL lines, exit = failures).
if [ -s "$STATION_STATE/greeting" ]; then echo "PASS greeting written"; exit 0; fi
echo "FAIL greeting written"; exit 1
