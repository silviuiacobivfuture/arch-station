#!/usr/bin/env bash
# stick-test.sh: build a real install stick on a disk image (a loop device) and run the
# stick updater on it. No USB stick and no machine are touched. Needs root, internet,
# and: gdisk, dosfstools, exfatprogs, parted, git, curl. The CI runs it (vm-test.yml).
#
#   sudo tools/stick-test.sh
#
# The stick is built from the commit BEFORE the newest one, with an older Ventoy, so the
# update has real work: repo swap, Ventoy in place, then the checks of the report.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ "$(id -u)" -eq 0 ] || { echo "run with sudo"; exit 1; }
T="$(mktemp -d /var/tmp/stick-test.XXXXXX)"; LOOP=""; S="$T/s"
fails=0
ok()  { printf '  \033[1;32mok\033[0m    %s\n' "$*"; }
bad() { printf '  \033[1;31mFAIL\033[0m  %s\n' "$*"; fails=$((fails+1)); }
chk() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
done_() {
  umount "$S" 2>/dev/null || true
  [ -z "$LOOP" ] || losetup -d "$LOOP" 2>/dev/null || true
  rm -rf "$T"
}
trap done_ EXIT

URL="$(git -c safe.directory='*' -C "$ROOT" config --get remote.origin.url)"
BR="${STICK_TEST_BRANCH:-main}"
echo "==> stick repo: $URL ($BR), one commit behind"
git clone -q --depth 2 -b "$BR" "$URL" "$T/repo"
NEWEST="$(git -C "$T/repo" rev-parse HEAD)"
git -C "$T/repo" checkout -q -B "$BR" HEAD~1
OLDER="$(git -C "$T/repo" rev-parse HEAD)"
mkdir -p "$T/repo/personal"; echo keep-me > "$T/repo/personal/marker.txt"
# An older Ventoy for the build: the release before the pinned one.
# shellcheck disable=SC1091
. "$ROOT/install/versions.env"
AUTH=(); [ -z "${GH_TOKEN:-}" ] || AUTH=(-H "Authorization: Bearer $GH_TOKEN")
TAGS="$(curl -fsSL "${AUTH[@]}" 'https://api.github.com/repos/ventoy/Ventoy/releases?per_page=15' | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p')"
VOLD="$( { echo "$TAGS"; echo "$VENTOY_VERSION"; } | sort -Vu | grep -B1 -x -- "$VENTOY_VERSION" | head -1)"
[ -n "$VOLD" ] && [ "$VOLD" != "$VENTOY_VERSION" ] || { echo "no Ventoy release older than $VENTOY_VERSION found"; exit 1; }
echo "==> Ventoy for the build: $VOLD (the update must bring it to $VENTOY_VERSION)"
sed -i -E "s/^VENTOY_VERSION=.*/VENTOY_VERSION=$VOLD/; s/^VENTOY_SHA256=.*/VENTOY_SHA256=/" "$T/repo/install/versions.env"
[ -d "$ROOT/cache" ] && { mkdir -p "$T/repo/cache"; cp -n "$ROOT"/cache/archlinux-*.iso "$T/repo/cache/" 2>/dev/null || true; }

truncate -s 5G "$T/stick.img"
LOOP="$(losetup -fP --show "$T/stick.img")"
echo "==> build the stick on $LOOP"
STICK_TEST_LOOP=1 CONFIRMED_DEV="$(basename "$LOOP")" WITH_POPOS=none SKIP_UBUNTU=1 \
  bash "$T/repo/install/prepare-stick.sh" "$LOOP"
partprobe "$LOOP" 2>/dev/null || true; udevadm settle 2>/dev/null || true
part() { local p; for p in $(lsblk -lnpo NAME "$LOOP" | tail -n +2); do if [ "$(blkid -s LABEL -o value "$p" 2>/dev/null)" = "$1" ]; then echo "$p"; fi; done; }
P1="$(part Ventoy)"; P2="$(part VTOYEFI)"; P3="$(part ARCHSTATION)"
chk "build: three partitions (Ventoy, VTOYEFI, ARCHSTATION)" test -n "$P1" -a -n "$P2" -a -n "$P3"
look() {  # look <partition> <command...>: run it with the partition mounted read-only at $T/l
  local p="$1" rc=0; shift; mkdir -p "$T/l"; mount -o ro "$p" "$T/l"; "$@" || rc=$?; umount "$T/l"; return "$rc"
}
vver() { sed -n 's/^ *set VENTOY_VERSION="\([^"]*\)".*/\1/p' "$T/l/grub/grub.cfg" | head -1; }
chk "build: Ventoy $VOLD on the stick" test "$(look "$P2" vver)" = "$VOLD"
chk "build: Arch ISO on the stick" look "$P1" sh -c "ls $T/l/archlinux-*.iso"
chk "build: boot menu is valid JSON" look "$P1" python3 -c "import json; json.load(open('$T/l/ventoy/ventoy.json'))"

mkdir -p "$S"; mount -o ro "$P3" "$S"
head_on_stick() { git -c safe.directory='*' -C "$S/arch-station" rev-parse HEAD; }
run() {  # run <expected code> <args...>: the updater, its output in $T/out
  local want="$1" rc=0; shift
  bash "$S/update" "$@" > "$T/out" 2>&1 < /dev/null || rc=$?
  sed 's/^/    | /' "$T/out"
  if [ "$rc" = "$want" ]; then ok "update $*: exit code $rc"; else bad "update $*: exit code $rc, expected $want"; fi
}
has() { grep -qE -- "$1" "$T/out"; }

echo "==> 1. check: shows the changes, changes nothing"
run 1 check
chk "check: repo would change"        has 'repo \(installer\) +skipped +would change'
chk "check: Ventoy would change"      has "Ventoy +skipped +would change $VOLD -> $VENTOY_VERSION"
chk "check: repo on the stick is the same" test "$(head_on_stick)" = "$OLDER"

echo "==> 2. update: repo swap, Ventoy in place, ISO kept"
run 0 --yes
chk "update: ARCHSTATION is mounted again after the Ventoy update" test -s "$S/update"
chk "update: repo is the newest commit" test "$(head_on_stick)" = "$NEWEST"
chk "update: personal/ was kept"        test "$(cat "$S/arch-station/personal/marker.txt")" = keep-me
chk "update: no leftover .new/.old"     test ! -e "$S/arch-station.new" -a ! -e "$S/arch-station.old"
chk "update: launchers"                 test -s "$S/go" -a -s "$S/update" -a -s "$S/gaming"
chk "update: report says Ventoy updated" has "Ventoy +updated +$VOLD -> $VENTOY_VERSION"
chk "update: Ventoy $VENTOY_VERSION really on the stick" test "$(look "$P2" vver)" = "$VENTOY_VERSION"
chk "update: Arch ISO current, checksum good" has 'Arch ISO +current .*checksum good'
chk "update: Pop!_OS reported absent"   has 'Pop!_OS intel +absent'
chk "update: verdict, no rebuild"       has 'Rebuild from scratch: not necessary. The stick is up to date'
chk "update: the ISO partition still mounts, ISO there" look "$P1" sh -c "ls $T/l/archlinux-*.iso"

echo "==> 3. a second run: everything current"
run 0 --yes
chk "second run: repo current"   has 'repo \(installer\) +current'
chk "second run: Ventoy current" has 'Ventoy +current'

echo "==> 4. a damaged ISO is found and downloaded again"
mkdir -p "$T/l"; mount "$P1" "$T/l"
ISO="$(find "$T/l" -maxdepth 1 -name 'archlinux-*.iso' | head -1)"
printf 'damage' | dd of="$ISO" bs=1 seek=4096 conv=notrunc status=none; sync; umount "$T/l"
run 0 --yes
chk "damaged ISO: reported"             has 'was damaged'
chk "damaged ISO: replaced, checksum good" has 'Arch ISO +updated .*checksum good'

echo "==> 5. an unknown layout gives the rebuild verdict"
fatlabel "$P2" NOTVENTOY >/dev/null 2>&1 || true; udevadm settle 2>/dev/null || true
run 2 --yes
chk "layout: REBUILD lines"        has 'Ventoy +REBUILD'
chk "layout: verdict says NECESSARY" has 'Rebuild from scratch: NECESSARY'

echo
if [ "$fails" -eq 0 ]; then echo "STICK TEST PASSED"; else echo "STICK TEST: $fails failure(s)"; exit 1; fi
