#!/usr/bin/env bash
# update-stick.sh: update an existing install stick from the internet, without a rebuild.
# Nothing is wiped. Started from the stick itself:
#
#   sudo bash <where the stick is mounted>/update          # from any running Linux
#   bash /s/update                                         # from the Arch live ISO of the stick
#   ... update check                                       # only show what would change
#   ... update latest                                      # newest releases, not the pinned ones
#   ... update --yes                                       # no "Proceed?" question
#
# Components: the repo (installer), the launchers, Ventoy, the Arch ISO, the Pop!_OS and
# Ubuntu ISOs that are on the stick, the boot menu. It ends with a report: one line for
# each component (updated / current / skipped / failed / removed / absent / not here /
# REBUILD), the reason, and whether the stick must be built again from scratch.
# Exit code: 0 all good, 1 something was not updated, 2 a rebuild is necessary.
#
# It cannot update personal/ and the secrets archive: they come from your own machine
# (station secrets, then station stick -> refresh).
# A system that was booted from this stick holds the ISO partition: then only the repo and
# the launchers are updated, and the report says so.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root
say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mxx  %s\033[0m\n' "$*"; exit 1; }
MODE=pinned; STAGE=1; CHECK=0; YES=0
for a in "$@"; do
  case "$a" in
    latest) MODE=latest ;; check) CHECK=1 ;; --yes|-y) YES=1 ;; --stage2) STAGE=2 ;;
    *) die "usage: update [check] [latest] [--yes]" ;;
  esac
done
[ "$(id -u)" -eq 0 ] || die "run as root: sudo bash $0 $*"
for t in curl sha256sum lsblk findmnt tar blkid; do command -v "$t" >/dev/null || die "missing tool: $t"; done

# --- the report ---------------------------------------------------------------------------
REPORT="${STICK_REPORT:-$(mktemp /tmp/stick-report.XXXXXX)}"; export STICK_REPORT="$REPORT"
CLEAN=()   # folders in RAM, removed at the end
rep() {    # rep <component> <state> <detail>
  printf '%s|%s|%s\n' "$1" "$2" "$3" >> "$REPORT"
  case "$2" in updated|current) say "$1: $2. $3" ;; *) warn "$1: $2. $3" ;; esac
}
finish() {
  local rc=$? code=0 c s d
  trap - EXIT
  [ "$(type -t cleanup_mounts)" = function ] && cleanup_mounts
  if [ -n "${P3_MP:-}" ] && [ "${P3_WAS_RO:-0}" = 1 ]; then mount -o remount,ro "$P3_MP" 2>/dev/null || true; fi
  [ "$rc" -eq 0 ] || rep "updater" failed "it stopped early (code $rc). The lines above give the cause."
  if [ "$CHECK" = 1 ]; then printf '\n\033[1mCheck only: nothing was changed.\033[0m\n'; fi
  printf '\n\033[1m%-18s %-9s %s\033[0m\n' "Component" "State" "Detail"
  while IFS='|' read -r c s d; do
    printf '%-18s %-9s %s\n' "$c" "$s" "$d"
    case "$s" in REBUILD) code=2 ;; failed|skipped|removed) [ "$code" -lt 1 ] && code=1 ;; esac
  done < "$REPORT"
  echo
  case "$code" in
    0) say "Rebuild from scratch: not necessary. The stick is up to date." ;;
    1) warn "Rebuild from scratch: not necessary. Some components were not updated: see 'Detail'."
       warn "Correct the cause, then run the update again." ;;
    2) warn "Rebuild from scratch: NECESSARY. See the REBUILD lines for the reason."
       warn "On your own machine:  station stick   (or: bash tools/stick-now.sh)" ;;
  esac
  rm -f "$REPORT"; [ "${#CLEAN[@]}" -eq 0 ] || rm -rf "${CLEAN[@]}"
  exit "$code"
}
trap finish EXIT
trap 'echo; warn "interrupted"; exit 130' INT TERM

# api_refused <new repo>: the extensions carried on the stick (unsealed overlay) whose REQUIRES
# does not accept the new repo's STATION_API (docs/extensions.md). A sealed overlay is checked at bootstrap.
api_refused() {
  local api e req bad=""
  api="$(tr -dc 0-9 < "$1/STATION_API" 2>/dev/null || true)"
  for e in "$MP/arch-station/personal/extensions"/*/extension.env; do
    [ -f "$e" ] || continue
    req="$(sed -n 's/^REQUIRES=//p' "$e" | tr -d "\"'")"
    case " $req " in *" ${api:-none} "*) ;; *) bad="$bad $(basename "$(dirname "$e")")" ;; esac
  done
  echo "${bad# }"
}

reach() { ERR="$(curl -fsSI -m 10 -o /dev/null "$1" 2>&1)" || { ERR="${ERR##*curl: }"; return 1; }; }

if [ "$STAGE" = 1 ]; then
  # Which stick: the one this script was started from.
  PART="$(findmnt -no SOURCE -T "${BASH_SOURCE[0]}" 2>/dev/null || true)"
  [ -b "$PART" ] && [ "$(blkid -s LABEL -o value "$PART" 2>/dev/null)" = ARCHSTATION ] \
    || die "start this from the stick:  sudo bash <stick>/update   (on the live ISO: bash /s/update)"
  DEV="/dev/$(lsblk -no PKNAME "$PART" | head -1)"
  MP="$(findmnt -no TARGET "$PART" | head -1)"
  export P3_MP="$MP" P3_WAS_RO=0
  findmnt -no OPTIONS "$PART" | head -1 | grep -qE '(^|,)ro(,|$)' && export P3_WAS_RO=1
  say "stick: $DEV  ($(lsblk -dno SIZE,MODEL "$DEV" | xargs))"
  # Work from RAM (the files on the stick are replaced below). The overlay stays on the stick.
  WORK="$(mktemp -d /tmp/stick-update.XXXXXX)"; CLEAN+=("$WORK"); mkdir "$WORK/old"
  tar -C "$HERE" --exclude=./personal -cf - . | tar -C "$WORK/old" -xf -
  NEW="$WORK/old"
  G=(git -c safe.directory='*' -C "$HERE")

  # --- the repo --------------------------------------------------------------------------
  url="$("${G[@]}" config --get remote.origin.url 2>/dev/null || true)"
  br="$("${G[@]}" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  was="$("${G[@]}" rev-parse HEAD 2>/dev/null || true)"
  if ! command -v git >/dev/null; then
    rep "repo (installer)" skipped "git is not installed on this system. Install git, or run the update from the Arch live ISO."
  elif [ -z "$url" ]; then
    rep "repo (installer)" REBUILD "the copy on the stick has no git origin recorded (built from a folder without git). Only a rebuild replaces it."
  elif [[ ! "$url" =~ ^https:// ]]; then
    rep "repo (installer)" skipped "its origin is '$url'. Only an https origin can be fetched here. Refresh from your machine: station stick -> refresh."
  elif [ -z "$br" ] || [ "$br" = HEAD ]; then
    rep "repo (installer)" skipped "the copy on the stick is not on a branch (detached). Refresh from your machine: station stick -> refresh."
  elif ! reach "$url"; then
    rep "repo (installer)" skipped "cannot reach $url ($ERR). Examine the network and the clock (date)."
  elif ! now="$(git ls-remote "$url" "refs/heads/$br" 2>/dev/null | cut -f1)" || [ -z "$now" ]; then
    rep "repo (installer)" failed "branch '$br' was not found at $url."
  elif [ "$now" = "$was" ]; then
    rep "repo (installer)" current "${was:0:7} ($br)"
  elif [ "$CHECK" = 1 ]; then
    rep "repo (installer)" skipped "would change ${was:0:7} -> ${now:0:7} ($br)"
    # The plan below must use the pins of the new repo: fetch it into RAM, not onto the stick.
    if git clone -q --depth 1 -b "$br" "$url" "$WORK/new" 2>/dev/null; then NEW="$WORK/new"
      bad="$(api_refused "$WORK/new")"
      [ -z "$bad" ] || warn "the new repo does not accept the extensions on the stick ($bad): the update would keep the old copy"
    else warn "the new repo did not download: the plan below uses the versions pinned on the stick"; fi
  elif ! git clone -q --depth 1 -b "$br" "$url" "$WORK/new"; then
    rep "repo (installer)" failed "git clone of $url ($br) failed. The old copy stays."
  elif bad="$(api_refused "$WORK/new")" && [ -n "$bad" ]; then
    rep "repo (installer)" failed "the new repo's station API does not accept the extensions on the stick ($bad). The old copy stays. Update the extensions first (station ext fetch, then station stick -> refresh)."
  else
    need="$(du -sb "$WORK/new" | cut -f1)"; pers=0
    [ -d "$MP/arch-station/personal" ] && pers="$(du -sb "$MP/arch-station/personal" | cut -f1)"
    mount -o remount,rw "$PART" "$MP" 2>/dev/null || true
    avail="$(df -B1 --output=avail "$MP" | tail -1)"
    if ! touch "$MP/.rw-test" 2>/dev/null; then
      rep "repo (installer)" failed "the ARCHSTATION partition is read-only (file system errors?). Repair: fsck.vfat -a $PART. If that fails, rebuild the stick."
    elif [ "$avail" -lt $(( need + pers + 8 * 1024 * 1024 )) ]; then
      rm -f "$MP/.rw-test"
      rep "repo (installer)" REBUILD "the ARCHSTATION partition has $(( avail / 1048576 )) MiB free; the new copy needs $(( (need + pers) / 1048576 + 8 )) MiB beside the old one. A rebuild makes a fresh partition."
    else
      rm -f "$MP/.rw-test"
      # New copy first, swap second. The launchers fall back to arch-station.old, so an
      # interrupt between the two moves leaves a stick that still starts.
      if rm -rf "$MP/arch-station.new" && cp -r "$WORK/new" "$MP/arch-station.new" \
         && { [ ! -d "$MP/arch-station/personal" ] || cp -r "$MP/arch-station/personal" "$MP/arch-station.new/personal"; }; then
        rm -rf "$MP/arch-station.old"; mv "$MP/arch-station" "$MP/arch-station.old"
        mv "$MP/arch-station.new" "$MP/arch-station"; rm -rf "$MP/arch-station.old"; sync
        rep "repo (installer)" updated "${was:0:7} -> ${now:0:7} ($br). personal/ was kept."
        NEW="$WORK/new"
      else
        rm -rf "$MP/arch-station.new"
        rep "repo (installer)" failed "the copy to the stick failed (see above). The old copy stays."
      fi
    fi
  fi

  # --- the launchers (go, update, gaming) ------------------------------------------------
  if [ "$CHECK" = 0 ]; then
    # shellcheck disable=SC1091
    HERE="$NEW" . "$NEW/install/stick-lib.sh"
    if mount -o remount,rw "$PART" "$MP" 2>/dev/null && write_launchers "$MP" 2>/dev/null; then
      sync; rep "launchers" updated "go, update, gaming"
    else
      rep "launchers" failed "the ARCHSTATION partition is not writable. Repair: fsck.vfat -a $PART."
    fi
  fi
  if [ -f "$MP/arch-station/personal/secrets.tar.gpg" ] || [ -d "$MP/arch-station/personal" ]; then
    rep "personal overlay" "not here" "kept as it is. It comes from your own machine: station secrets, then station stick -> refresh."
  else
    rep "personal overlay" absent "none on this stick. To add it: station stick -> refresh, on your own machine."
  fi
  # The rest runs from the updated repo, so its own pins and logic apply.
  S2=(--stage2); [ "$MODE" = latest ] && S2+=(latest); [ "$CHECK" = 1 ] && S2+=(check); [ "$YES" = 1 ] && S2+=(--yes)
  trap - EXIT
  STICK_DEV="$DEV" STICK_CLEAN="$WORK" exec bash "$NEW/install/update-stick.sh" "${S2[@]}"
fi

# --- stage 2: Ventoy, ISOs, boot menu ------------------------------------------------------
DEV="${STICK_DEV:?}"; [ -n "${STICK_CLEAN:-}" ] && CLEAN+=("$STICK_CLEAN")
# shellcheck disable=SC1091
. "$HERE/install/stick-lib.sh"
# shellcheck disable=SC1091
. "$HERE/install/iso.sh"
REST=("Ventoy" "Arch ISO" "other ISOs" "boot menu")
rest() { local c; for c in "${REST[@]}"; do rep "$c" "$1" "$2"; done; }

P1="$(part_by_label "$DEV" Ventoy)"; P2="$(part_by_label "$DEV" VTOYEFI)"
if [ -z "$P1" ] || [ -z "$P2" ]; then
  rest REBUILD "this stick has not the layout the updater knows (partitions 'Ventoy' and 'VTOYEFI' not found on $DEV)."
  exit 0
fi
# Ventoy maps the ISO partition for the system it started: then nothing can write to it.
if [ -n "$(ls "/sys/class/block/${P1##*/}/holders" 2>/dev/null)" ]; then
  rest skipped "the running system was started from this stick, and that locks the ISO partition. Run the update from an installed Linux: sudo bash <stick>/update"
  exit 0
fi
TMP="$(mktemp -d /tmp/stick-update.XXXXXX)"; CLEAN+=("$TMP"); M1="$TMP/iso"; mkdir -p "$M1"
MOUNTED=0
cleanup_mounts() { sync; [ "$MOUNTED" = 1 ] && umount "$M1" 2>/dev/null; MOUNTED=0; true; }
# A desktop mounts the stick by itself. Ventoy's updater needs the partition free.
while m="$(findmnt -nro TARGET -S "$P1" | head -1)" && [ -n "$m" ]; do
  umount "$m" 2>/dev/null || { rest skipped "the ISO partition is in use at $m. Close the file manager and the terminals there, then run the update again."; exit 0; }
done
if ! merr="$(mount "$P1" "$M1" 2>&1)"; then
  rest failed "the ISO partition ($P1) does not mount: ${merr##*: }. Repair: fsck.exfat $P1 (package exfatprogs). If that fails: rebuild."
  exit 0
fi
MOUNTED=1
find "$M1" -maxdepth 1 -name '*.part' -mtime +7 -delete 2>/dev/null || true
free() { df -B1 --output=avail "$M1" | tail -1; }
mib()  { echo "$(( $1 / 1048576 )) MiB"; }

# --- the plan: what is on the stick, what is the target -----------------------------------
on_stick() { find "$M1" -maxdepth 1 -name "$1" -printf '%f\n' | sort | tail -1; }
# shellcheck disable=SC1091
. "$HERE/install/versions.env"
vnow="$(ventoy_on_disk "$P2")"
vnew="${VENTOY_VERSION:-latest}"
if [ "$MODE" = latest ] || [ "$vnew" = latest ]; then vnew="$(ventoy_latest || true)"; fi
[ "$MODE" = latest ] && export ARCH_ISO=latest
a_had="$(on_stick 'archlinux-*.iso')"; a_new="$(arch_iso_name "$TMP" 2>/dev/null || true)"
declare -A HAD NEWN SIZE WHY
for k in intel nvidia; do
  HAD[$k]="$(on_stick "pop-os_*_${k}_*.iso")"; [ -n "${HAD[$k]}" ] || continue
  if read -r n _ _ s < <(popos_latest "$k" 2>/dev/null); then NEWN[$k]="$n"; SIZE[$k]="$s"
  else reach https://api.pop-os.org || true; WHY[$k]="no answer from api.pop-os.org (${ERR:-no build listed})"; fi
done
HAD[ubuntu]="$(on_stick 'ubuntu-*.iso')"
if [ -n "${HAD[ubuntu]}" ]; then
  if n="$(ubuntu_name "$TMP" 2>/dev/null)"; then NEWN[ubuntu]="$n"; SIZE[ubuntu]="$(remote_size "https://releases.ubuntu.com/24.04/$n")"
  else reach https://releases.ubuntu.com || true; WHY[ubuntu]="no answer from releases.ubuntu.com (${ERR:-no ISO listed})"; fi
fi
label() { case "$1" in intel) echo "Pop!_OS intel" ;; nvidia) echo "Pop!_OS nvidia" ;; ubuntu) echo "Ubuntu rescue" ;; esac; }

echo; say "Plan"
printf '  %-16s %-44s %s\n' "Component" "On the stick" "Target"
printf '  %-16s %-44s %s\n' "Ventoy" "$vnow" "${vnew:-unknown (no answer from github.com)}"
printf '  %-16s %-44s %s\n' "Arch ISO" "${a_had:-none}" "${a_new:-unknown (no answer from the Arch mirror)}"
for k in intel nvidia ubuntu; do
  printf '  %-16s %-44s %s\n' "$(label "$k")" "${HAD[$k]:-not on the stick}" "${NEWN[$k]:-${WHY[$k]:--}}"
done
echo "  Free on the ISO partition: $(mib "$(free)")"
echo
if [ "$CHECK" = 1 ]; then
  plan() { if [ -z "$3" ]; then rep "$1" skipped "the target is not known: $4"; elif [ "$2" = "$3" ]; then rep "$1" current "$2"; else rep "$1" skipped "would change ${2:-none} -> $3"; fi; }
  plan "Ventoy" "$vnow" "$vnew" "no answer from github.com"
  plan "Arch ISO" "$a_had" "$a_new" "no answer from the Arch mirror"
  for k in intel nvidia ubuntu; do
    if [ -n "${HAD[$k]}" ]; then plan "$(label "$k")" "${HAD[$k]}" "${NEWN[$k]:-}" "${WHY[$k]:-}"; else rep "$(label "$k")" absent "not on the stick"; fi
  done
  exit 0
fi
if [ "$YES" = 0 ] && [ -t 0 ]; then
  read -r -p "Proceed? Downloads can take a long time. [Y/n] " ok || ok=n
  [[ "${ok:-y}" =~ ^[Yy] ]] || { rest skipped "you answered no at 'Proceed?'"; exit 0; }
fi

# --- Ventoy (in place: -u keeps the partitions and the ISOs) -------------------------------
if [ -z "$vnew" ]; then
  reach https://api.github.com || true
  rep "Ventoy" skipped "the target version is not known: no answer from github.com (${ERR:-empty answer})."
elif [ "$vnow" = "$vnew" ]; then
  rep "Ventoy" current "$vnow"
elif [ "$vnow" != "?" ] && [ "$(printf '%s\n' "$vnow" "$vnew" | sort -V | tail -1)" = "$vnow" ]; then
  rep "Ventoy" current "the stick has $vnow, newer than the pinned $vnew: kept."
elif ! read -r _ vdir < <(ventoy_get "$TMP" "$([ "$MODE" = latest ] && echo latest)"); then
  rep "Ventoy" failed "download or checksum of Ventoy $vnew failed (see above). The stick keeps $vnow."
else
  cleanup_mounts
  if (cd "$vdir" && printf 'y\n' | ./Ventoy2Disk.sh -u "$DEV" >"$TMP/ventoy.log" 2>&1); then vrc=0; else vrc=$?; fi
  partprobe "$DEV" 2>/dev/null || true; udevadm settle 2>/dev/null || sleep 2
  vgot="$(ventoy_on_disk "$P2")"
  # Ventoy's updater unmounts every partition of the stick, ARCHSTATION too: mount it again.
  P3="$(part_by_label "$DEV" ARCHSTATION)"
  if [ -n "${P3_MP:-}" ] && [ -n "$P3" ] && ! findmnt -rno TARGET -S "$P3" >/dev/null 2>&1; then
    mount "$P3" "$P3_MP" 2>/dev/null || warn "the ARCHSTATION partition is no longer mounted at $P3_MP: mount it again before the next command."
  fi
  if [ "$vrc" = 0 ] && [ "$vgot" = "$vnew" ]; then
    rep "Ventoy" updated "$vnow -> $vnew"
  else
    tail -5 "$TMP/ventoy.log" | sed 's/^/    ventoy: /'
    rep "Ventoy" failed "its updater did not install $vnew (the stick reports $vgot; last lines above). Run the update again. If it fails again: rebuild."
  fi
  if ! merr="$(mount "$P1" "$M1" 2>&1)"; then
    REST=("Arch ISO" "other ISOs" "boot menu")
    rest REBUILD "after the Ventoy update the ISO partition does not mount (${merr##*: })."
    exit 0
  fi
  MOUNTED=1
fi

# --- the ISOs -------------------------------------------------------------------------------
# iso_update <component> <glob of this kind> <on the stick> <target> <bytes> <command that
# downloads and verifies into $M1 and prints the name>. The command deletes a file that
# fails its checksum, so a second call downloads it again.
iso_update() {
  local comp="$1" glob="$2" had="$3" new="$4" size="$5" f removed="" got; shift 5
  if [ -z "$new" ]; then rep "$comp" skipped "the target is not known: ${WHY_NOW:-no answer from its download server}."; return 0; fi
  if [ -s "$M1/$new" ]; then
    echo "    verifying $new on the stick (this can take a minute)..."
    if got="$("$@")" && [ "$got" = "$new" ]; then rep "$comp" current "$new (checksum good)"; drop_old "$glob" "$new"; return 0; fi
    warn "$comp: $new on the stick was damaged (checksum): deleted, downloading it again"
  fi
  if [ "$(free)" -lt $(( size + 64 * 1048576 )) ]; then
    for f in "$M1"/$glob; do
      [ -e "$f" ] && [ "${f##*/}" != "$new" ] && { rm -f "$f"; removed="${f##*/}"; echo "    no room for both: removed $removed first"; }
    done
    if [ "$(free)" -lt $(( size + 64 * 1048576 )) ]; then
      if [ -n "$removed" ]; then rep "$comp" removed "no room for $new (needs $(mib "$size"), free $(mib "$(free)")), and $removed was removed in the attempt: its boot entry is gone. Delete other files on the stick, or rebuild with fewer ISOs."
      else rep "$comp" skipped "no room for $new: needs $(mib "$size"), free $(mib "$(free)"). Delete files on the stick, or rebuild on a larger stick."; fi
      return 0
    fi
  fi
  echo "    downloading $new ($(mib "$size"))..."
  if got="$("$@")" && [ "$got" = "$new" ]; then
    drop_old "$glob" "$new"; rep "$comp" updated "${had:-none} -> $new (checksum good)"
  elif [ -n "$removed" ]; then
    rep "$comp" removed "the download of $new failed (see above) after $removed was removed to make room: its boot entry is gone until the next good update. A partial download stays and resumes."
  else
    rep "$comp" failed "download or checksum of $new failed (see above). ${had:+$had stays on the stick. }A partial download stays and resumes at the next run."
  fi
}
drop_old() { local f; for f in "$M1"/$1; do [ -e "$f" ] && [ "${f##*/}" != "$2" ] && { rm -f "$f"; echo "    removed the old ${f##*/}"; }; done; return 0; }

WHY_NOW="no answer from the Arch mirror (geo.mirror.pkgbuild.com)"
iso_update "Arch ISO" 'archlinux-*.iso' "$a_had" "$a_new" $(( 1500 * 1048576 )) arch_iso "$M1"
rm -f "$M1"/arch-sha256sums.txt "$M1"/archlinux-*.iso.sig
for k in intel nvidia ubuntu; do
  c="$(label "$k")"
  if [ -z "${HAD[$k]}" ]; then
    rep "$c" absent "not on this stick. To add it: copy its ISO file to the 'Ventoy' partition and run the update, or rebuild."
    continue
  fi
  WHY_NOW="${WHY[$k]:-}"
  case "$k" in
    ubuntu) iso_update "$c" 'ubuntu-*.iso' "${HAD[$k]}" "${NEWN[$k]:-}" "${SIZE[$k]:-0}" ubuntu_iso "$M1"; rm -f "$M1/ubuntu-SHA256SUMS" ;;
    *)      iso_update "$c" "pop-os_*_${k}_*.iso" "${HAD[$k]}" "${NEWN[$k]:-}" "${SIZE[$k]:-0}" popos_iso "$k" "$M1" ;;
  esac
done

# --- the boot menu --------------------------------------------------------------------------
if write_ventoy_json "$M1" && { ! command -v python3 >/dev/null || python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$M1/ventoy/ventoy.json"; }; then
  rep "boot menu" updated "$(grep -c '"alias"' "$M1/ventoy/ventoy.json") entries, named by purpose"
else
  rep "boot menu" failed "ventoy/ventoy.json was not written correctly (stick full?). Ventoy then shows the plain ISO file names."
fi
