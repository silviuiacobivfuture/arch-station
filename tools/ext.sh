#!/usr/bin/env bash
# ext.sh: the station's extensions (docs/extensions.md). `station ext <command>` runs this.
#
#   station ext fetch [--file <list>] [--yes]   the declared extensions -> personal/extensions/ + lock (online, as you)
#   station ext check [--file <list>]           the lock, the folders, the API, the paths, the conflicts (offline)
#   station ext list                            what is locked and what is installed
#   station ext verify                          PASS/FAIL lines (station verify runs it)
#   station ext remove <name> [--force]         undo an installed extension (its journal)
#   station ext apply                           = bootstrap.sh extensions
#
# The list: personal/extensions.txt, one "<name> path:<folder>" or "<name> <git url> <commit>"
# per line; a consumer repo keeps its own and passes --file.
set -uo pipefail
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
. "$R/tools/ext-lib.sh"
# shellcheck disable=SC1091
. "$R/tools/ext-apply.sh"
die() { printf '\033[1;31mxx  %s\033[0m\n' "$*" >&2; exit 1; }
say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
[ -n "$EXT_API" ] || die "no STATION_API in $R"

# fetch_one <name> <source> <commit> <list dir> <stage>: the extension's files into <stage>/<name>
fetch_one() {
  local name="$1" src="$2" commit="$3" base="$4" out="$5/$1" p g
  mkdir -p "$out"
  case "$src" in
    path:*)
      [ "$commit" = - ] || { echo "a path: entry takes no commit"; return 1; }
      p="${src#path:}"; [ "${p#/}" != "$p" ] || p="$base/$p"
      [ -d "$p" ] || { echo "no folder $p"; return 1; }
      p="$(cd "$p" && pwd)"
      tar -C "$p" --exclude=./.git -cf - . | tar -C "$out" -xf - || { echo "could not copy $p"; return 1; } ;;
    https://*|ssh://*|git@*:*|file://*)
      [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || { echo "a git entry needs its full 40-hex commit, not '$commit'"; return 1; }
      g="$5/.git-$name"
      git init -q "$g" || return 1
      git -C "$g" fetch -q --depth 1 "$src" "$commit" 2>/dev/null \
        || git -C "$g" fetch -q "$src" '+refs/heads/*:refs/remotes/src/*' '+refs/tags/*:refs/tags/*' \
        || { echo "cannot fetch $src"; return 1; }
      git -C "$g" cat-file -e "$commit^{commit}" 2>/dev/null || { echo "$src has no commit $commit"; return 1; }
      git -C "$g" archive --format=tar "$commit" | tar -C "$out" -xf - || { echo "git archive of $commit failed"; return 1; }
      rm -rf "$g" ;;
    *) echo "source is neither path:<folder> nor a git URL (https, ssh, file): $src"; return 1 ;;
  esac
  ext_validate "$out" "$name"
}

# changes <name> <new dir>: what fetch shows before it writes (system files, units, steps, remove.sh)
changes() {
  local old="$EXT_DIR/$1" new="$2" f shown=0
  if [ ! -d "$old" ]; then
    echo "  $1: NEW. It will install:"
    { ext_list "$new/system.list" | sed 's|^|    /|'; ext_list "$new/services.txt" | sed 's|^|    unit |'
      (cd "$new" && find steps -name '*.sh' 2>/dev/null; [ -f remove.sh ] && echo remove.sh) | sed 's|^|    runs |'; } | head -40
    return 0
  fi
  while IFS= read -r f; do
    case "$f" in system/*|system.list|services.txt|steps/*|remove.sh|packages/*) ;; *) continue ;; esac
    cmp -s "$old/$f" "$new/$f" 2>/dev/null && continue
    [ "$shown" = 1 ] || echo "  $1: changed:"; shown=1
    echo "    $f$([ -f "$new/$f" ] || echo ' (removed)')"
  done < <( { (cd "$new" && find . -type f -printf '%P\n'); (cd "$old" && find . -type f -printf '%P\n'); } | LC_ALL=C sort -u)
  return 0
}

# sync_dir <from> <to>: <to> becomes equal to <from>; a file that did not change is not touched
sync_dir() {
  local f
  mkdir -p "$2"
  while IFS= read -r f; do
    cmp -s "$1/$f" "$2/$f" && continue
    mkdir -p "$(dirname "$2/$f")"; cp --preserve=mode "$1/$f" "$2/$f"   # a new time: a sealed archive sees the change
  done < <(cd "$1" && find . -type f -printf '%P\n')
  while IFS= read -r f; do [ -f "$1/$f" ] || rm -f "$2/$f"; done < <(cd "$2" && find . -type f -printf '%P\n')
  find "$2" -mindepth 1 -type d -empty -delete
}

cmd_fetch() {
  local list="$EXT_LIST_DEFAULT" yes=0 stage base name src commit nf why lock owners n=0
  while [ $# -gt 0 ]; do
    case "$1" in --file) list="${2:-}"; shift 2 ;; --yes|-y) yes=1; shift ;; *) die "usage: station ext fetch [--file <list>] [--yes]" ;; esac
  done
  [ -f "$list" ] || die "no extension list at $list"
  list="$(cd "$(dirname "$list")" && pwd)/$(basename "$list")"; base="$(dirname "$list")"
  stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
  owners="$stage/.owners"; ext_base_targets > "$owners"
  lock="$stage/.lock"; printf '# written by station ext fetch: do not edit\nformat %s\nlist %s\n' "$EXT_FORMAT" "$list" > "$lock"
  while read -r name src commit nf; do
    [ "$nf" -le 3 ] || die "$list: too many words on the line of '$name'"
    [[ "$name" =~ ^[a-z][a-z0-9-]*$ ]] || die "$list: '$name' is not a name ([a-z][a-z0-9-]*)"
    [ ! -d "$stage/$name" ] || die "$list: '$name' is declared twice"
    say "fetch $name ($src$([ "$commit" = - ] || echo " @ ${commit:0:12}"))"
    why="$(fetch_one "$name" "$src" "$commit" "$base" "$stage")" || die "$name: $why. Nothing was changed."
    why="$(ext_conflict "$stage/$name" "$owners")" || die "$name: $why. Nothing was changed."
    ext_targets "$stage/$name" | sed "s|^|extension:$name |" >> "$owners"
    echo "ext $name $src $commit $(ext_hash "$stage/$name")" >> "$lock"
    n=$((n+1))
  done < <(ext_decl "$list")
  local shown; shown="$(for name in $(ext_lock_entries "$lock" | awk '{print $1}'); do changes "$name" "$stage/$name"; done)"
  if [ -n "$shown" ]; then
    echo "$shown"
    if [ "$yes" = 0 ]; then
      [ -t 0 ] || die "these changes need a yes: run on a terminal, or with --yes. Nothing was changed."
      read -r -p "  These run as root on every station built from this overlay. Write them? [y/N] " a || a=""
      [[ "$a" =~ ^[Yy] ]] || die "not written. Nothing was changed."
    fi
  fi
  mkdir -p "$EXT_DIR"
  for name in $(ext_lock_entries "$lock" | awk '{print $1}'); do sync_dir "$stage/$name" "$EXT_DIR/$name"; done
  for d in "$EXT_DIR"/*/; do
    [ -d "$d" ] || continue; name="$(basename "$d")"
    [ -d "$stage/$name" ] || { rm -rf "$d"; echo "  $name: no longer declared, its copy removed (an installed one stays until: station ext remove $name)"; }
  done
  cmp -s "$lock" "$EXT_LOCK" || cp "$lock" "$EXT_LOCK"
  say "$n extension(s) locked in ${EXT_LOCK/#$HOME/\~}"
}

cmd_check() {
  local list="" fails=0 name src commit hash why owners tmp dname dsrc p
  while [ $# -gt 0 ]; do
    case "$1" in --file) list="${2:-}"; shift 2 ;; *) die "usage: station ext check [--file <list>]" ;; esac
  done
  if ! why="$(ext_lock_ok)"; then
    [ -f "${list:-$EXT_LIST_DEFAULT}" ] || { echo "extensions: none declared"; return 0; }
    echo "FAIL $why"; return 1
  fi
  [ -n "$list" ] || list="$(awk '$1=="list" {sub(/^list /, ""); print; exit}' "$EXT_LOCK")"
  tmp="$(mktemp -d)"; owners="$tmp/owners"; ext_base_targets > "$owners"
  if [ -f "$list" ]; then
    ext_decl "$list" | awk '{print $1, $2, $3}' > "$tmp/decl"
    ext_lock_entries | awk '{print $1, $2, $3}' > "$tmp/locked"
    cmp -s "$tmp/decl" "$tmp/locked" || { echo "FAIL $list differs from the lock: run  station ext fetch"; fails=$((fails+1)); }
    while read -r dname dsrc _ _; do
      case "$dsrc" in path:*) ;; *) continue ;; esac
      p="${dsrc#path:}"; [ "${p#/}" != "$p" ] || p="$(dirname "$list")/$p"
      [ -d "$p" ] || continue
      hash="$(awk -v n="$dname" '$1=="ext" && $2==n {print $5}' "$EXT_LOCK")"
      rm -rf "$tmp/src"; mkdir "$tmp/src"; tar -C "$p" --exclude=./.git -cf - . | tar -C "$tmp/src" -xf -
      [ "$(ext_hash "$tmp/src")" = "$hash" ] || { echo "FAIL $dname: its folder changed since the fetch: run  station ext fetch"; fails=$((fails+1)); }
    done < <(ext_decl "$list")
  fi
  while read -r name src commit hash; do
    if [ ! -d "$EXT_DIR/$name" ]; then why="no folder $EXT_DIR/$name"
    elif [ "$(ext_hash "$EXT_DIR/$name")" != "$hash" ]; then why="its files are not the ones locked"
    elif ! why="$(ext_validate "$EXT_DIR/$name" "$name")"; then :
    elif ! why="$(ext_conflict "$EXT_DIR/$name" "$owners")"; then :
    else
      why=""; ext_targets "$EXT_DIR/$name" | sed "s|^|extension:$name |" >> "$owners"
    fi
    if [ -n "$why" ]; then echo "FAIL $name: $why"; fails=$((fails+1)); else echo "ok   $name ($src$([ "$commit" = - ] || echo " @ ${commit:0:12}"))"; fi
  done < <(ext_lock_entries)
  rm -rf "$tmp"
  return "$fails"
}

cmd_list() {
  local name src commit hash v
  if [ -f "$EXT_LOCK" ]; then
    while read -r name src commit hash; do
      v="$(sed -n 's/^VERSION=//p' "$EXT_DIR/$name/extension.env" 2>/dev/null | tr -d "\"'")"
      printf '  %-16s %-8s %s%s%s\n' "$name" "${v:-?}" "$src" "$([ "$commit" = - ] || echo " @ ${commit:0:12}")" \
        "$([ -d "$EXT_JOURNALS/$name" ] && echo '  installed' || echo '  not installed')"
    done < <(ext_lock_entries)
  else
    echo "  no extensions locked (personal/extensions.txt, then: station ext fetch)"
  fi
  for v in "$EXT_JOURNALS"/*/; do
    [ -d "$v" ] || continue; name="$(basename "$v")"
    awk -v n="$name" '$1=="ext" && $2==n {f=1} END {exit !f}' "$EXT_LOCK" 2>/dev/null \
      || printf '  %-16s installed, no longer declared: station ext remove %s\n' "$name" "$name"
  done
}

case "${1:-}" in
  fetch)  shift; cmd_fetch "$@" ;;
  check)  shift; cmd_check "$@" ;;
  list)   cmd_list ;;
  verify) ext_verify ;;
  remove) shift; [ -n "${1:-}" ] || die "usage: station ext remove <name> [--force]"; ext_remove "$@" ;;
  apply)  exec bash "$R/bootstrap.sh" extensions ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
