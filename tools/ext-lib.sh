#!/usr/bin/env bash
# ext-lib.sh: what every extension command shares (docs/extensions.md): the manifest, the
# tree hash, the lock, the path rules and the conflict check. Sourced by tools/ext.sh and
# tools/ext-apply.sh; the caller sets R (repo root). Reads, never writes.
#
# STATION_PERSONAL   the personal overlay folder [$R/personal]
# STATION_SYSROOT    test only (tools/ext-test.sh): a folder standing in for / [empty]

# shellcheck disable=SC2034  # the EXT_* settings are read by the scripts that source this file
EXT_PERSONAL="${STATION_PERSONAL:-$R/personal}"
EXT_DIR="$EXT_PERSONAL/extensions"
EXT_LOCK="$EXT_PERSONAL/extensions.lock"
EXT_LIST_DEFAULT="$EXT_PERSONAL/extensions.txt"
EXT_SYSROOT="${STATION_SYSROOT:-}"
EXT_STATE="$HOME/.local/state/arch-station"
EXT_JOURNALS="$EXT_STATE/extensions"
EXT_FAILED="$EXT_STATE/extensions-failed"
EXT_ORIG="$EXT_SYSROOT/var/lib/arch-station/extensions"
EXT_FORMAT=1          # the lock and the journal
EXT_API="$(tr -dc '0-9' < "$R/STATION_API" 2>/dev/null)"
EXT_MANIFEST_KEYS="NAME VERSION REQUIRES KEYS REQUIRED_KEYS"

ext_list() { grep -vE '^\s*(#|$)' "$1" 2>/dev/null | awk '{print $1}'; }

# ext_manifest <dir>: sets M_NAME M_VERSION M_REQUIRES M_KEYS M_REQUIRED_KEYS from
# <dir>/extension.env (KEY=value lines, never sourced). Prints the reason and returns 1 when bad.
ext_manifest() {
  local f="$1/extension.env" line k v
  M_NAME="" M_VERSION="" M_REQUIRES="" M_KEYS="" M_REQUIRED_KEYS=""
  [ -f "$f" ] || { echo "no extension.env"; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]] || { echo "extension.env: not KEY=value: $line"; return 1; }
    k="${BASH_REMATCH[1]}" v="${BASH_REMATCH[2]}"
    v="${v%%[[:space:]]#*}"
    if [[ "$v" =~ ^\"(.*)\"$ ]] || [[ "$v" =~ ^\'(.*)\'$ ]]; then v="${BASH_REMATCH[1]}"; fi
    case " $EXT_MANIFEST_KEYS " in *" $k "*) ;; *) echo "extension.env: unknown key $k"; return 1 ;; esac
    printf -v "M_$k" '%s' "$v"
  done < "$f"
  [[ "$M_NAME" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "NAME '$M_NAME' is not [a-z][a-z0-9-]*"; return 1; }
  [[ "$M_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION '$M_VERSION' is not X.Y.Z"; return 1; }
  [[ "$M_REQUIRES" =~ ^[0-9]+( [0-9]+)*$ ]] || { echo "REQUIRES '$M_REQUIRES' is not a list of API numbers"; return 1; }
  local prefix k2
  prefix="$(tr 'a-z-' 'A-Z_' <<<"$M_NAME")_"
  for k2 in $M_KEYS; do
    [[ "$k2" =~ ^${prefix}[A-Z0-9_]+$ ]] || { echo "key $k2 does not start with $prefix"; return 1; }
  done
  for k2 in $M_REQUIRED_KEYS; do
    case " $M_KEYS " in *" $k2 "*) ;; *) echo "REQUIRED_KEYS has $k2, which KEYS does not list"; return 1 ;; esac
  done
  return 0
}

# ext_api_ok: 0 when M_REQUIRES accepts this station's API
ext_api_ok() { case " $M_REQUIRES " in *" $EXT_API "*) return 0 ;; esac; return 1; }

# ext_path_ok <home|system> <path>: a list entry the station may install
ext_path_ok() {
  local p="$2"
  [ -n "$p" ] && [ "${p#/}" = "$p" ] || { echo "absolute path: $p"; return 1; }
  case "/$p/" in */../*|*/./*|*//*) echo "path with . or ..: $p"; return 1 ;; esac
  if [ "$1" = system ]; then
    case "$p" in
      etc/nftables.conf|etc/sudoers|etc/sudoers.d|etc/sudoers.d/*) echo "the station's own file: /$p"; return 1 ;;
    esac
  fi
  return 0
}

# ext_tree_safe <dir>: only regular files and folders, with names FAT32 holds, no two that
# differ only in case (the stick's file system would merge them)
ext_tree_safe() {
  local bad
  bad="$(find "$1" -mindepth 1 ! -type f ! -type d -printf '%P\n' | head -3)"
  [ -z "$bad" ] || { echo "not a plain file (a symlink?): ${bad//$'\n'/, }"; return 1; }
  bad="$(find "$1" -mindepth 1 -printf '%f\n' | LC_ALL=C grep -E '[<>:"\\|?*]|[[:cntrl:]]|[. ]$' | head -3)"
  [ -z "$bad" ] || { echo "a name the stick cannot hold: ${bad//$'\n'/, }"; return 1; }
  bad="$(find "$1" -mindepth 1 -printf '%P\n' | tr '[:upper:]' '[:lower:]' | LC_ALL=C sort | uniq -d | head -3)"
  [ -z "$bad" ] || { echo "names that differ only in case: ${bad//$'\n'/, }"; return 1; }
  return 0
}

# ext_hash <dir>: one sha256 over the sorted sha256sum of every file (modes and times ignored)
ext_hash() {
  (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum) | sha256sum | cut -c1-64
}

# ext_validate <dir> <name>: the manifest, the API, the tree and every list entry
ext_validate() {
  local d="$1" why f u
  why="$(ext_manifest "$d")" || { echo "$why"; return 1; }
  ext_manifest "$d" >/dev/null
  [ "$M_NAME" = "$2" ] || { echo "its NAME is '$M_NAME', declared as '$2'"; return 1; }
  ext_api_ok || { echo "REQUIRES \"$M_REQUIRES\" does not accept station API $EXT_API"; return 1; }
  why="$(ext_tree_safe "$d")" || { echo "$why"; return 1; }
  while IFS= read -r f; do
    why="$(ext_path_ok home "$f")" || { echo "home.list: $why"; return 1; }
    [ -f "$d/home/$f" ] || { echo "home.list names home/$f, which is not in it"; return 1; }
  done < <(ext_list "$d/home.list")
  while IFS= read -r f; do
    why="$(ext_path_ok system "$f")" || { echo "system.list: $why"; return 1; }
    [ -f "$d/system/$f" ] || { echo "system.list names system/$f, which is not in it"; return 1; }
  done < <(ext_list "$d/system.list")
  while IFS= read -r u; do
    [[ "$u" =~ ^(user:)?[A-Za-z0-9@._-]+\.(service|timer|socket|path|target)$ ]] || { echo "services.txt: not a unit: $u"; return 1; }
  done < <(ext_list "$d/services.txt")
  while IFS= read -r u; do
    [[ "$u" =~ ^[a-z0-9][a-z0-9+._-]*$ ]] || { echo "packages/pacman.txt: not a package name: $u"; return 1; }
  done < <(ext_list "$d/packages/pacman.txt")
  return 0
}

# ext_targets <dir>: the absolute paths it installs, one per line (home first, then system)
ext_targets() {
  local f
  while IFS= read -r f; do echo "$HOME/$f"; done < <(ext_list "$1/home.list")
  while IFS= read -r f; do echo "$EXT_SYSROOT/$f"; done < <(ext_list "$1/system.list")
}

# ext_base_targets: what the repo and the personal overlay install: "<owner> <path>" lines
ext_base_targets() {
  local f
  while IFS= read -r f; do echo "repo $HOME/$f"; done < <(ext_list "$R/home.list")
  while IFS= read -r f; do echo "repo $EXT_SYSROOT/$f"; done < <(ext_list "$R/system.list")
  while IFS= read -r f; do echo "personal $HOME/$f"; done < <(ext_list "$EXT_PERSONAL/home.list")
  while IFS= read -r f; do echo "personal $EXT_SYSROOT/$f"; done < <(ext_list "$EXT_PERSONAL/system.list")
}

# ext_conflict <dir> <owners file>: the first path of <dir> that an owner in <owners file>
# ("<owner> <path>" lines) already installs; prints "<path> (also <owner>)", returns 1
ext_conflict() {
  local p o
  while IFS= read -r p; do
    o="$(awk -v p="$p" '{o=$1; sub(/^[^ ]* /, "")} $0==p {print o; exit}' "$2")"
    [ -z "$o" ] || { echo "${p#"$EXT_SYSROOT"} is also installed by $o"; return 1; }
  done < <(ext_targets "$1")
  return 0
}

# ext_lock_entries [lock]: "name source commit hash" per extension, in order
ext_lock_entries() { awk '$1=="ext" {print $2, $3, $4, $5}' "${1:-$EXT_LOCK}"; }

# ext_lock_ok [lock]: the lock exists and has a format this station knows
ext_lock_ok() {
  local l="${1:-$EXT_LOCK}" fmt
  [ -f "$l" ] || { echo "no $l: run  station ext fetch"; return 1; }
  fmt="$(awk '$1=="format" {print $2; exit}' "$l")"
  [ "$fmt" = "$EXT_FORMAT" ] || { echo "$l has format '${fmt:-none}'; this station reads format $EXT_FORMAT"; return 1; }
}

# ext_decl <list>: "name source commit" per declared line ("-" = no commit), comments dropped
ext_decl() {
  sed -e 's/[[:space:]]#.*$//' -e 's/^#.*$//' "$1" | awk 'NF {print $1, $2, (NF>2 ? $3 : "-"), NF}'
}

# ext_keys_env <keys...>: the personal settings an extension reads, NUL-separated KEY=value
ext_keys_env() {
  (
    # shellcheck disable=SC1091
    [ -f "$EXT_PERSONAL/config.env" ] && . "$EXT_PERSONAL/config.env"
    local k
    for k in "$@"; do [ -z "${!k+x}" ] || printf '%s=%s\0' "$k" "${!k}"; done
  )
}
