#!/usr/bin/env bash
# iso.sh: the one place that downloads and verifies the Arch ISO. Sourced by
# install/prepare-stick.sh and tools/vm-test.sh, so the stick carries the ISO the VM test ran.
#
#   arch_iso <cache-dir>      prints the ISO's file name inside <cache-dir>; progress on stderr
#
# Version and checksum: install/versions.env. ARCH_ISO=latest in the environment takes the
# newest release for one run.

# arch_iso_name <cache-dir>: only the name of that ISO, no download of the ISO itself
arch_iso_name() { ARCH_ISO_NAME_ONLY=1 arch_iso "$1"; }

arch_iso() {
  local cache="$1" here ver sha iso base url got="" rc
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck disable=SC1091
  . "$here/versions.env"
  ver="${ARCH_ISO:-${ARCH_ISO_VERSION:-latest}}"
  mkdir -p "$cache"

  if [ "$ver" = latest ]; then
    base=https://geo.mirror.pkgbuild.com/iso/latest
    curl -fsSL "$base/sha256sums.txt" -o "$cache/arch-sha256sums.txt" || return 1
    iso="$(awk '/archlinux-[0-9.]+-x86_64\.iso$/{print $2; exit}' "$cache/arch-sha256sums.txt")"
    sha="$(awk -v f="$iso" '$2==f{print $1; exit}' "$cache/arch-sha256sums.txt")"
    set -- "$base"
  else
    iso="archlinux-$ver-x86_64.iso"; sha="${ARCH_ISO_SHA256:-}"
    [ -n "$sha" ] || { echo "iso.sh: ARCH_ISO_SHA256 is empty in install/versions.env" >&2; return 1; }
    # Mirrors keep a release for about 3 months; the archive keeps every release.
    set -- "https://geo.mirror.pkgbuild.com/iso/$ver" "https://archive.archlinux.org/iso/$ver"
  fi
  [ -n "$iso" ] && [ -n "$sha" ] || { echo "iso.sh: could not read the ISO name and checksum" >&2; return 1; }

  if [ -n "${ARCH_ISO_NAME_ONLY:-}" ]; then printf '%s\n' "$iso"; return 0; fi

  if [ ! -s "$cache/$iso" ]; then
    for url in "$@"; do
      echo "iso.sh: downloading $url/$iso" >&2
      rc=0; curl -fL --retry 3 -C - -o "$cache/$iso.part" "$url/$iso" >&2 || rc=$?
      if [ "$rc" -eq 0 ]; then mv "$cache/$iso.part" "$cache/$iso"; got="$url"; break; fi
      case "$rc" in 22|33) rm -f "$cache/$iso.part" ;; esac   # a partial file stays and resumes
    done
    [ -n "$got" ] || { echo "iso.sh: download failed for $iso (curl code $rc)" >&2; return 1; }
  fi
  if ! (cd "$cache" && echo "$sha  $iso" | sha256sum -c --quiet - >&2); then
    echo "iso.sh: $iso does not match its checksum: deleted. Run again to download it again." >&2
    rm -f "$cache/$iso"; return 1
  fi

  # A floating release has no checksum in the repo: also check the Arch release signature.
  if [ "$ver" = latest ]; then
    if command -v pacman-key >/dev/null && curl -fsSL -o "$cache/$iso.sig" "$1/$iso.sig"; then
      pacman-key -v "$cache/$iso.sig" >&2 || { echo "iso.sh: the signature of $iso is NOT valid" >&2; return 1; }
    else
      echo "iso.sh: no signature check for $iso (pacman-key missing, or no .sig); pin a version in install/versions.env" >&2
    fi
  fi
  printf '%s\n' "$iso"
}
