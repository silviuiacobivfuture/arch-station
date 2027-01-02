#!/usr/bin/env bash
# The fixture's step: writes the greeting from the personal overlay into its state folder.
set -euo pipefail
printf '%s\n' "$HELLO_GREETING" > "$STATION_STATE/greeting"
