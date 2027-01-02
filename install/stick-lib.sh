#!/usr/bin/env bash
# stick-lib.sh: what the stick builder (install/prepare-stick.sh) and the stick updater
# (install/update-stick.sh) share: downloads with checksums, the Ventoy boot menu, the bundle copy.
# Sourced; the caller sets HERE (repo root) and runs with `set -euo pipefail`.
#
# Every download function takes the directory to download into and prints the file name on
# stdout (progress on stderr). The directory may be a cache or the stick's own ISO partition.

# fetch <url> <file>: skip when the file is there (the checksum after it catches a bad one)
# A download that stops keeps its .part file and resumes at the next call. The final name
# appears only after a complete download.
fetch() {
  local rc=0
  [ -s "$2" ] && return 0
  curl -fL --retry 3 -C - -o "$2.part" "$1" >&2 || rc=$?
  if [ "$rc" -ne 0 ]; then
    # 22 = HTTP error, 33 = the server refuses the resume point: the partial file is of no use
    case "$rc" in 22|33) rm -f "$2.part" ;; esac
    echo "stick-lib: download failed (curl code $rc): $1" >&2
    return 1
  fi
  mv "$2.part" "$2"
}

# remote_size <url>: the size in bytes the server reports, 0 when it reports none
remote_size() {
  local n; n="$(curl -fsSIL -m 20 "$1" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-length:"{v=$2} END{print v+0}')"
  echo "${n:-0}"
}

# part_by_label <disk> <label>: the partition of that disk with that label (blkid reads the
# disk itself, so it also works where udev gives lsblk no labels)
part_by_label() {
  local p
  for p in $(lsblk -lnpo NAME "$1" | tail -n +2); do
    [ "$(blkid -s LABEL -o value "$p" 2>/dev/null)" = "$2" ] && { echo "$p"; return 0; }
  done
  return 0
}

# ventoy_on_disk <VTOYEFI partition>: the Ventoy version installed on the stick, "?" if unknown.
# Ventoy records it in its own boot configuration (grub/grub.cfg: set VENTOY_VERSION="...").
ventoy_on_disk() {
  local m v=""
  m="$(mktemp -d)"
  if mount -o ro "$1" "$m" 2>/dev/null; then
    v="$(sed -n 's/^ *set VENTOY_VERSION="\([^"]*\)".*/\1/p' "$m/grub/grub.cfg" 2>/dev/null | head -1)"
    [ -n "$v" ] || v="$(tr -d '\r\n ' < "$m/ventoy/version" 2>/dev/null || true)"
    umount "$m"
  fi
  rmdir "$m" 2>/dev/null || true
  echo "${v:-?}"
}

# ventoy_latest: the newest Ventoy release number
# (from the redirect of the "latest" page: GitHub's API refuses anonymous callers when busy)
ventoy_latest() {
  curl -fsSLI -m 20 -o /dev/null -w '%{url_effective}\n' https://github.com/ventoy/Ventoy/releases/latest \
    | sed -n 's|.*/releases/tag/v\([0-9][0-9.]*\)$|\1|p'
}

# ventoy_get <dir> [latest]: download, verify and unpack Ventoy; prints "<version> <unpacked dir>"
ventoy_get() {
  local dir="$1" tag sha tgz
  # shellcheck disable=SC1091
  . "$HERE/install/versions.env"
  tag="${VENTOY_VERSION:-latest}"; sha="${VENTOY_SHA256:-}"
  if [ "$tag" = latest ] || [ "${2:-}" = latest ]; then
    tag="$(ventoy_latest || true)"
    sha=""
    [ -n "$tag" ] || { echo "stick-lib: could not read the newest Ventoy release" >&2; return 1; }
  fi
  tgz="ventoy-$tag-linux.tar.gz"
  fetch "https://github.com/ventoy/Ventoy/releases/download/v$tag/$tgz" "$dir/$tgz" || return 1
  if [ -z "$sha" ]; then
    curl -fsSL "https://github.com/ventoy/Ventoy/releases/download/v$tag/sha256.txt" -o "$dir/ventoy-sha256.txt" || return 1
    sha="$(awk -v f="$tgz" '$2==f{print $1; exit}' "$dir/ventoy-sha256.txt")"
  fi
  if [ -z "$sha" ] || ! (cd "$dir" && echo "$sha  $tgz" | sha256sum -c --quiet - >&2); then
    echo "stick-lib: $tgz does not match its checksum: deleted. Run again to download it again." >&2
    rm -f "$dir/$tgz"; return 1
  fi
  rm -rf "$dir/ventoy-$tag"; tar -C "$dir" -xzf "$dir/$tgz" || return 1
  printf '%s %s\n' "$tag" "$dir/ventoy-$tag"
}

# popos_latest <intel|nvidia>: prints "<iso name> <sha256> <url> <size>" of the newest build.
# The checksum comes from Pop!_OS's own build API at run time (it has no pinned release).
popos_latest() {
  local j url sha size
  j="$(curl -fsSL -m 20 "https://api.pop-os.org/builds/${POPOS_VERSION:-24.04}/$1")" || return 1
  url="$(sed -n 's/.*"url":"\([^"]*\)".*/\1/p' <<<"$j")"
  sha="$(sed -n 's/.*"sha_sum":"\([0-9a-f]*\)".*/\1/p' <<<"$j")"
  size="$(sed -n 's/.*"size":\([0-9]*\).*/\1/p' <<<"$j")"
  [ -n "$url" ] && [ -n "$sha" ] || { echo "stick-lib: no Pop!_OS build for '$1'" >&2; return 1; }
  printf '%s %s %s %s\n' "${url##*/}" "$sha" "$url" "${size:-0}"
}

# popos_iso <intel|nvidia> <dir>: download + verify the newest Pop!_OS ISO; prints its name
popos_iso() {
  local name sha url _size
  read -r name sha url _size < <(popos_latest "$1") || return 1
  [ -n "${name:-}" ] || return 1
  fetch "$url" "$2/$name" || return 1
  if ! (cd "$2" && echo "$sha  $name" | sha256sum -c --quiet - >&2); then
    echo "stick-lib: $name does not match its checksum: deleted. Run again to download it again." >&2
    rm -f "$2/$name"; return 1
  fi
  printf '%s\n' "$name"
}

# ubuntu_iso <dir>: newest Ubuntu 24.04.x desktop ISO; prints its name
# ubuntu_name <dir>: the name of that ISO (its checksum list lands in <dir>)
ubuntu_name() {
  local mir=https://releases.ubuntu.com/24.04 name
  curl -fsSL -m 30 "$mir/SHA256SUMS" -o "$1/ubuntu-SHA256SUMS" || return 1
  name="$(grep -oE 'ubuntu-24\.04[0-9.]*-desktop-amd64\.iso' "$1/ubuntu-SHA256SUMS" | sort -V | tail -1)"
  [ -n "$name" ] || return 1
  printf '%s\n' "$name"
}
ubuntu_iso() {
  local mir=https://releases.ubuntu.com/24.04 name
  name="$(ubuntu_name "$1")" || return 1
  fetch "$mir/$name" "$1/$name" || return 1
  if ! (cd "$1" && grep "[ *]$name\$" ubuntu-SHA256SUMS | sed 's/ \*/  /' | sha256sum -c --quiet - >&2); then
    echo "stick-lib: $name does not match its checksum: deleted. Run again to download it again." >&2
    rm -f "$1/$name"; return 1
  fi
  printf '%s\n' "$name"
}

# write_ventoy_json <ventoy partition mount>: the boot menu. This is where the machine's purpose
# is chosen, at boot: the entries are named by purpose, and the ISOs on the stick decide
# which entries exist.
write_ventoy_json() {
  local mnt="$1" f n alias aliases="" arch=""
  for f in "$mnt"/*.iso; do
    [ -e "$f" ] || continue
    n="${f##*/}"
    case "$n" in
      archlinux-*)       alias="Dev machine     Arch Linux + i3 (arch-station)"; arch="$n" ;;
      pop-os_*_nvidia_*) alias="Gaming machine  Pop!_OS (NVIDIA graphics)" ;;
      pop-os_*)          alias="Gaming machine  Pop!_OS (Intel or AMD graphics)" ;;
      ubuntu-*)          alias="Rescue          Ubuntu 24.04 live" ;;
      *) continue ;;
    esac
    aliases="$aliases${aliases:+,
    }{ \"image\": \"/$n\", \"alias\": \"$alias\" }"
  done
  mkdir -p "$mnt/ventoy"
  cat > "$mnt/ventoy/ventoy.json" <<JSON
{
  "menu_alias": [
    $aliases
  ],
  "menu_tip": {
    "left": "5%", "top": "78%", "color": "green",
    "tips": [
      { "image": "/$arch",
        "tip1": "Dev machine: boot this, wait for the root prompt, then type:",
        "tip2": "mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go      (update the stick: bash /s/update)" }
    ]
  }
}
JSON
}

# write_launchers <ARCHSTATION mount>: the short commands typed on the live ISO
write_launchers() {
  # arch-station.old exists only when an update was interrupted in the middle of its swap
  # shellcheck disable=SC2016  # text for the launcher file, expanded when the launcher runs
  local _r='r="$(dirname "$0")/arch-station"; [ -d "$r" ] || r="$r.old"'
  printf '%s\n' '# arch-station: start the guided installer from the Arch live ISO:  bash /s/go' \
    "$_r" 'exec bash "$r/install/wizard.sh" "$@"' > "$1/go"
  printf '%s\n' '# arch-station: update this stick (repo, ISOs, Ventoy) from the internet:  bash /s/update' \
    "$_r" 'exec bash "$r/install/update-stick.sh" "$@"' > "$1/update"
  printf '%s\n' '# arch-station: after a Pop!_OS install, set up the gaming tools:  bash <stick>/gaming' \
    "$_r" 'exec bash "$r/install/popos-setup.sh" "$@"' > "$1/gaming"
}

# copy_bundle <partition> <repo root> <none|sealed|clear>: replace arch-station/ on the partition
# with the repo. "sealed": only the encrypted archive of personal/ goes on the stick.
copy_bundle() {
  local part="$1" src="$2" mode="$3" mnt overlay=()
  mnt="$(mktemp -d)"
  mount "$part" "$mnt"
  # New copy first, swap second: a copy that stops leaves the old bundle in place.
  local new="$mnt/arch-station.new"
  rm -rf "$new" "$mnt/arch-station.old"; mkdir -p "$new"
  [ "$mode" = sealed ] && overlay=(--exclude='./personal/*')
  if ! { tar -C "$src" --exclude=./cache --exclude='__pycache__' "${overlay[@]}" -cf - . \
           | tar -C "$new" --no-same-owner --no-same-permissions -xf - \
         && { [ "$mode" != sealed ] || { mkdir -p "$new/personal" \
              && cp "$src/personal/secrets.tar.gpg" "$src/personal/.overlay-sealed" "$new/personal/"; }; }; }; then
    rm -rf "$new"; umount "$mnt"; rmdir "$mnt"
    echo "stick-lib: the copy of the repo to $part failed (partition full?). The old bundle stays." >&2
    return 1
  fi
  rm -rf "$mnt/arch-station"; mv "$new" "$mnt/arch-station"
  write_launchers "$mnt"
  sync
  echo "    $(find "$mnt/arch-station" -type f | wc -l) files, $(du -sh "$mnt/arch-station" | cut -f1)" \
       "$( case "$mode" in sealed) echo '(personal overlay: encrypted archive only)' ;; clear) echo '(personal overlay included, NOT encrypted)' ;; *) echo '(no personal overlay)' ;; esac )"
  umount "$mnt"; rmdir "$mnt"
}
