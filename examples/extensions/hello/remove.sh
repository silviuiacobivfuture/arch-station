#!/usr/bin/env bash
# Undoes the step (the station removes the files and the unit itself).
set -euo pipefail
rm -f "$STATION_STATE/greeting"
