#!/usr/bin/env bash
# stick-lib.sh: what the stick builder (install/prepare-stick.sh) and the stick updater
# (install/update-stick.sh) share: downloads with checksums, the Ventoy boot menu, the bundle copy.
# Sourced; the caller sets HERE (repo root) and runs with `set -euo pipefail`.
#
# Every download function takes the directory to download into and prints the file name on
# stdout (progress on stderr). The directory may be a cache or the stick's own ISO partition.

# fetch <url> <file>: skip when the file is there (the checksum after it catches a bad one)
fetch() {
  [ -s "$2" ] && return 0
  curl -fL --retry 3 -o "$2.part" "$1" >&2
  mv "$2.part" "$2"
}

# ventoy_get <dir> [latest]: download, verify and unpack Ventoy; prints "<version> <unpacked dir>"
ventoy_get() {
  local dir="$1" tag sha tgz
  # shellcheck disable=SC1091
  . "$HERE/install/versions.env"
  tag="${VENTOY_VERSION:-latest}"; sha="${VENTOY_SHA256:-}"
  if [ "$tag" = latest ] || [ "${2:-}" = latest ]; then
    tag="$(curl -fsSL https://api.github.com/repos/ventoy/Ventoy/releases/latest | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p')"
    sha=""
    [ -n "$tag" ] || { echo "stick-lib: could not read the newest Ventoy release" >&2; return 1; }
  fi
  tgz="ventoy-$tag-linux.tar.gz"
  fetch "https://github.com/ventoy/Ventoy/releases/download/v$tag/$tgz" "$dir/$tgz"
  if [ -n "$sha" ]; then
    (cd "$dir" && echo "$sha  $tgz" | sha256sum -c - >&2)
  else
    curl -fsSL "https://github.com/ventoy/Ventoy/releases/download/v$tag/sha256.txt" -o "$dir/ventoy-sha256.txt"
    (cd "$dir" && grep " $tgz\$" ventoy-sha256.txt | sha256sum -c - >&2)
  fi
  rm -rf "$dir/ventoy-$tag"; tar -C "$dir" -xzf "$dir/$tgz"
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
  fetch "$url" "$2/$name"
  if ! (cd "$2" && echo "$sha  $name" | sha256sum -c --quiet - >&2); then
    echo "stick-lib: $name does not match its checksum. Delete $2/$name and run again." >&2
    return 1
  fi
  printf '%s\n' "$name"
}

# ubuntu_iso <dir>: newest Ubuntu 24.04.x desktop ISO; prints its name
ubuntu_iso() {
  local mir=https://releases.ubuntu.com/24.04 name
  curl -fsSL "$mir/SHA256SUMS" -o "$1/ubuntu-SHA256SUMS"
  name="$(grep -oE 'ubuntu-24\.04[0-9.]*-desktop-amd64\.iso' "$1/ubuntu-SHA256SUMS" | sort -V | tail -1)"
  [ -n "$name" ] || return 1
  fetch "$mir/$name" "$1/$name"
  (cd "$1" && grep "[ *]$name\$" ubuntu-SHA256SUMS | sed 's/ \*/  /' | sha256sum -c --quiet - >&2) || return 1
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
  printf '%s\n' '# arch-station: start the guided installer from the Arch live ISO:  bash /s/go' \
    'exec bash "$(dirname "$0")/arch-station/install/wizard.sh" "$@"' > "$1/go"
  printf '%s\n' '# arch-station: update this stick (repo, ISOs, Ventoy) from the internet:  bash /s/update' \
    'exec bash "$(dirname "$0")/arch-station/install/update-stick.sh" "$@"' > "$1/update"
  printf '%s\n' '# arch-station: after a Pop!_OS install, set up the gaming tools:  bash <stick>/gaming' \
    'exec bash "$(dirname "$0")/arch-station/install/popos-setup.sh" "$@"' > "$1/gaming"
}

# copy_bundle <partition> <repo root> <none|sealed|clear>: replace arch-station/ on the partition
# with the repo. "sealed": only the encrypted archive of personal/ goes on the stick.
copy_bundle() {
  local part="$1" src="$2" mode="$3" mnt overlay=()
  mnt="$(mktemp -d)"
  mount "$part" "$mnt"
  rm -rf "$mnt/arch-station"; mkdir -p "$mnt/arch-station"
  [ "$mode" = sealed ] && overlay=(--exclude='./personal/*')
  tar -C "$src" --exclude=./cache --exclude='__pycache__' "${overlay[@]}" -cf - . \
    | tar -C "$mnt/arch-station" --no-same-owner --no-same-permissions -xf -
  if [ "$mode" = sealed ]; then
    mkdir -p "$mnt/arch-station/personal"
    cp "$src/personal/secrets.tar.gpg" "$src/personal/.overlay-sealed" "$mnt/arch-station/personal/"
  fi
  write_launchers "$mnt"
  sync
  echo "    $(find "$mnt/arch-station" -type f | wc -l) files, $(du -sh "$mnt/arch-station" | cut -f1)" \
       "$( case "$mode" in sealed) echo '(personal overlay: encrypted archive only)' ;; clear) echo '(personal overlay included, NOT encrypted)' ;; *) echo '(no personal overlay)' ;; esac )"
  umount "$mnt"; rmdir "$mnt"
}
