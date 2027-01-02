#!/usr/bin/env bash
# update-stick.sh: update an existing install stick from the internet, without a rebuild.
# Nothing is wiped. Started from the stick itself:
#
#   sudo bash <where the stick is mounted>/update          # from any running Linux
#   bash /s/update                                         # from the Arch live ISO of the stick
#   ... update latest                                      # newest releases, not the pinned ones
#
# What it updates:
#   1. the repo on the ARCHSTATION partition (a fresh clone of its own origin and branch);
#      personal/ (your sealed overlay) is kept as it is
#   2. Ventoy itself (in place, the ISOs stay)
#   3. the Arch ISO (the version pinned in the updated repo, or the newest with "latest")
#   4. the Pop!_OS and Ubuntu ISOs that are on the stick (always the newest build)
#   5. the boot menu
# What it cannot update: personal/ and the secrets archive. They come from your own machine
# (station secrets, then station stick -> refresh).
# From the live ISO that was booted from this same stick, Ventoy holds the ISO partition:
# steps 2-5 are then skipped with a message, and step 1 still runs.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root
say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mxx  %s\033[0m\n' "$*"; exit 1; }
MODE=pinned; STAGE=1
for a in "$@"; do
  case "$a" in latest) MODE=latest ;; --stage2) STAGE=2 ;; *) die "usage: update [latest]" ;; esac
done
[ "$(id -u)" -eq 0 ] || die "run as root: sudo bash $0 $*"
for t in curl sha256sum lsblk findmnt tar; do command -v "$t" >/dev/null || die "missing tool: $t"; done

if [ "$STAGE" = 1 ]; then
  # Which stick: the one this script was started from.
  PART="$(findmnt -no SOURCE -T "${BASH_SOURCE[0]}" 2>/dev/null || true)"
  [ -b "$PART" ] && [ "$(blkid -s LABEL -o value "$PART" 2>/dev/null)" = ARCHSTATION ] \
    || die "start this from the stick:  sudo bash <stick>/update   (on the live ISO: bash /s/update)"
  DEV="/dev/$(lsblk -no PKNAME "$PART" | head -1)"
  curl -fsI -m 10 https://github.com >/dev/null 2>&1 || die "no internet (Wi-Fi on the live ISO: iwctl)"
  # Work from RAM: the files on the stick are replaced below.
  WORK="$(mktemp -d /tmp/stick-update.XXXXXX)"
  cp -r "$HERE" "$WORK/old"

  # --- 1. the repo ---------------------------------------------------------------------
  NEW="$WORK/old"
  url="$(git -c safe.directory='*' -C "$HERE" config --get remote.origin.url 2>/dev/null || true)"
  br="$(git -c safe.directory='*' -C "$HERE" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  was="$(git -c safe.directory='*' -C "$HERE" rev-parse --short HEAD 2>/dev/null || echo '?')"
  if ! command -v git >/dev/null || [[ ! "$url" =~ ^https:// ]] || [ -z "$br" ] || [ "$br" = HEAD ]; then
    warn "repo: no https origin and branch recorded on the stick: not updated (origin '${url:-none}')"
  elif ! git clone -q --depth 1 -b "$br" "$url" "$WORK/new"; then
    warn "repo: could not clone $url ($br): not updated"
  else
    now="$(git -C "$WORK/new" rev-parse --short HEAD)"
    if [ "$now" = "$was" ]; then
      say "repo: already at $now ($br)"
    else
      MP="$(findmnt -no TARGET "$PART" | head -1)"
      mount -o remount,rw "$PART" "$MP"
      # New copy first, swap second: a failed copy leaves the old repo in place.
      rm -rf "$MP/arch-station.new"; cp -r "$WORK/new" "$MP/arch-station.new"
      [ -d "$MP/arch-station/personal" ] && cp -r "$MP/arch-station/personal" "$MP/arch-station.new/personal"
      rm -rf "$MP/arch-station.old"; mv "$MP/arch-station" "$MP/arch-station.old"
      mv "$MP/arch-station.new" "$MP/arch-station"; rm -rf "$MP/arch-station.old"
      # shellcheck disable=SC1091
      HERE="$WORK/new" . "$WORK/new/install/stick-lib.sh"
      write_launchers "$MP"; sync
      say "repo: $was -> $now ($br)"
      NEW="$WORK/new"
    fi
  fi
  # The rest runs from the updated repo, so its own pins and logic apply.
  S2=(--stage2); [ "$MODE" = latest ] && S2+=(latest)
  STICK_DEV="$DEV" exec bash "$NEW/install/update-stick.sh" "${S2[@]}"
fi

# --- stage 2: Ventoy, ISOs, boot menu ------------------------------------------------------
DEV="${STICK_DEV:?}"
# shellcheck disable=SC1091
. "$HERE/install/stick-lib.sh"
# shellcheck disable=SC1091
. "$HERE/install/iso.sh"
P1="$(lsblk -lnpo NAME "$DEV" | sed -n 2p)"; P2="$(lsblk -lnpo NAME "$DEV" | sed -n 3p)"
LIVE=0; [ -d /run/archiso ] && LIVE=1   # the Arch live ISO: its own ISO file must stay
TMP="$(mktemp -d /tmp/stick-update.XXXXXX)"
M1="$(findmnt -nro TARGET -S "$P1" | head -1 || true)"; OWN=0
if [ -z "$M1" ]; then
  M1="$TMP/iso"; mkdir -p "$M1"
  if ! mount "$P1" "$M1" 2>/dev/null; then
    warn "the ISO partition ($P1) is in use: this system was booted from the stick."
    warn "Ventoy and the ISOs were NOT updated. Start the update from an installed system:"
    warn "  sudo bash <where the stick is mounted>/update"
    exit 0
  fi
  OWN=1
else
  mount -o remount,rw "$P1" "$M1"
fi
cleanup() { sync; [ "$OWN" = 1 ] && umount "$M1" 2>/dev/null; true; }
trap cleanup EXIT

# --- 2. Ventoy (in place: -u keeps the partitions and the ISOs) ----------------------------
vnow="?"
if mkdir -p "$TMP/efi" && mount -o ro "$P2" "$TMP/efi" 2>/dev/null; then
  vnow="$(tr -d '\r\n ' < "$TMP/efi/ventoy/version" 2>/dev/null || echo '?')"; umount "$TMP/efi"
fi
if read -r vnew vdir < <(ventoy_get "$TMP" "$([ "$MODE" = latest ] && echo latest)"); then
  if [ "$vnow" = "$vnew" ]; then
    say "Ventoy: already $vnow"
  elif [ "$LIVE" = 1 ]; then
    warn "Ventoy: $vnow -> $vnew skipped (not from the live ISO; run the update from an installed system)"
  else
    [ "$OWN" = 1 ] && { umount "$M1"; }
    if [ "$OWN" = 1 ] && (cd "$vdir" && printf 'y\n' | ./Ventoy2Disk.sh -u "$DEV" >"$TMP/ventoy.log" 2>&1); then
      say "Ventoy: $vnow -> $vnew"
    else
      warn "Ventoy: update $vnow -> $vnew not done$([ "$OWN" = 1 ] && echo " (log: $TMP/ventoy.log)" || echo ": unmount the stick's ISO partition first, then run the update again")"
    fi
    [ "$OWN" = 1 ] && { partprobe "$DEV" 2>/dev/null || true; sleep 2; mount "$P1" "$M1"; }
  fi
else
  warn "Ventoy: download failed, not updated"
fi

free() { df -B1 --output=avail "$M1" | tail -1; }
# make_room <glob of the old ISOs> <new name> <bytes needed>: remove the old ones first when space is short
make_room() {
  local f
  [ "$(free)" -gt $(( $3 + 64 * 1024 * 1024 )) ] && return 0
  [ "$LIVE" = 1 ] && case "$1" in archlinux-*) return 1 ;; esac
  for f in "$M1"/$1; do [ -e "$f" ] && [ "${f##*/}" != "$2" ] && { echo "    no room: removing ${f##*/} first"; rm -f "$f"; }; done
  [ "$(free)" -gt $(( $3 + 64 * 1024 * 1024 )) ]
}
drop_old() {  # <glob> <keep>: remove the other ISOs of the same kind
  local f
  for f in "$M1"/$1; do [ -e "$f" ] && [ "${f##*/}" != "$2" ] && { rm -f "$f"; echo "    removed ${f##*/}"; }; done
  return 0
}
rm -f "$M1"/*.iso.part

# --- 3. Arch ISO -------------------------------------------------------------------------
[ "$MODE" = latest ] && export ARCH_ISO=latest
had="$(find "$M1" -maxdepth 1 -name 'archlinux-*.iso' -printf '%f\n' | sort | tail -1)"
make_room 'archlinux-*.iso' "-" $(( 1500 * 1024 * 1024 )) || [ -n "$had" ] || die "no room for the Arch ISO"
if aiso="$(arch_iso "$M1")"; then
  if [ "$aiso" = "$had" ]; then say "Arch ISO: already $aiso"
  else
    say "Arch ISO: ${had:-none} -> $aiso"
    if [ "$LIVE" = 1 ]; then warn "the old Arch ISO stays (this system runs from it); the next update removes it"
    else drop_old 'archlinux-*.iso' "$aiso"; fi
  fi
else
  warn "Arch ISO: not updated (download or checksum failed, or no room); see the lines above"
fi
rm -f "$M1"/arch-sha256sums.txt "$M1"/archlinux-*.iso.sig

# --- 4. Pop!_OS + Ubuntu: only the ones that are on the stick -------------------------------
for flavor in intel nvidia; do
  had="$(find "$M1" -maxdepth 1 -name "pop-os_*_${flavor}_*.iso" -printf '%f\n' | sort | tail -1)"
  [ -n "$had" ] || continue
  if ! read -r name _sha _url size < <(popos_latest "$flavor"); then warn "Pop!_OS $flavor: no answer from its build service"; continue; fi
  if [ "$name" = "$had" ]; then say "Pop!_OS $flavor: already $name"; continue; fi
  make_room "pop-os_*_${flavor}_*.iso" "$name" "$size" || { warn "Pop!_OS $flavor: no room for $name"; continue; }
  if popos_iso "$flavor" "$M1" >/dev/null; then say "Pop!_OS $flavor: $had -> $name"; drop_old "pop-os_*_${flavor}_*.iso" "$name"
  else warn "Pop!_OS $flavor: download or checksum failed"; rm -f "$M1/$name"; fi
done
had="$(find "$M1" -maxdepth 1 -name 'ubuntu-*.iso' -printf '%f\n' | sort | tail -1)"
if [ -n "$had" ]; then
  if uiso="$(ubuntu_iso "$M1")"; then
    if [ "$uiso" = "$had" ]; then say "Ubuntu: already $uiso"; else say "Ubuntu: $had -> $uiso"; drop_old 'ubuntu-*.iso' "$uiso"; fi
  else warn "Ubuntu: not updated"; fi
  rm -f "$M1/ubuntu-SHA256SUMS"
fi

# --- 5. boot menu ------------------------------------------------------------------------
write_ventoy_json "$M1"
say "boot menu rewritten"
echo
say "Stick updated. Not touched: personal/ and the secrets archive (they come from your machine)."
