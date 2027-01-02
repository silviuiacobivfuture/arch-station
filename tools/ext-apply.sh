#!/usr/bin/env bash
# ext-apply.sh: install, verify and remove extensions (docs/extensions.md, sections 3-5).
# Sourced by tools/ext.sh and by bootstrap.sh (step "extensions") after tools/ext-lib.sh.
# Every change is written to the extension's journal BEFORE it is made:
#   ~/.local/state/arch-station/extensions/<name>/
#     format          the journal format (1)
#     extension.env   remove.sh   copies from the installed version (removal runs these)
#     journal         "file <path> <sha256>" | "unit <spec>" | "pkg <name>" lines
#     state/          the extension's own state folder (STATION_STATE)
#   /var/lib/arch-station/extensions/<name>/<path>   the original of a file it replaced (root, 700)

ext_say()  { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
ext_warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
ext_sudo() { if [ -n "$EXT_SYSROOT" ]; then "$@"; else sudo "$@"; fi; }

# ext_sha <path> [sudo]: the file's sha256, "-" when it does not exist
ext_sha() {
  local s
  if [ -n "${2:-}" ]; then s="$(ext_sudo sha256sum "$1" 2>/dev/null || true)"; else s="$(sha256sum "$1" 2>/dev/null || true)"; fi
  s="${s%% *}"; echo "${s:--}"
}

# ext_base_hashes: sha256 of every file the repo and the overlay install (steps must not change them)
ext_base_hashes() {
  local p
  while read -r _ p; do
    case "$p" in "$HOME"/*) echo "$(ext_sha "$p") $p" ;; *) echo "$(ext_sha "$p" sudo) $p" ;; esac
  done < <(ext_base_targets)
}

# ext_run <name> <script> <ext dir> <manifest keys> [VAR=value...]: a script in the documented environment
ext_run() {
  local name="$1" script="$2" dir="$3" keys="$4" kv=()
  shift 4
  mapfile -d '' -t kv < <(ext_keys_env $keys)
  mkdir -p "$EXT_JOURNALS/$name/state"
  env -i PATH="$PATH" HOME="$HOME" USER="${USER:-$(id -un)}" LOGNAME="${LOGNAME:-${USER:-}}" LANG="${LANG:-C.UTF-8}" \
    TERM="${TERM:-dumb}" DISPLAY="${DISPLAY:-}" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" \
    DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-}" \
    STATION_API="$EXT_API" STATION_REPO="$R" STATION_EXT_NAME="$name" STATION_EXT_DIR="$dir" \
    STATION_STATE="$EXT_JOURNALS/$name/state" ${EXT_SYSROOT:+STATION_SYSROOT="$EXT_SYSROOT"} "${kv[@]}" "$@" bash "$script"
}

ext_fail() { echo "$1: $2" >> "$EXT_FAILED"; ext_warn "extension $1: $2"; }

# ext_put <name> <src> <dst> [sudo]: install one file, journal first, the original kept once
ext_put() {
  local name="$1" src="$2" dst="$3" su="${4:-}" J="$EXT_JOURNALS/$1/journal" sha mode o
  sha="$(ext_sha "$src")"
  [ "$(ext_sha "$dst" "$su")" = "$sha" ] && grep -qF "file $dst $sha" "$J" && return 0
  if ! awk -v p="$dst" '$1=="file" && $2==p {f=1} END {exit !f}' "$J" && ext_sudo test -e "$dst"; then
    o="$EXT_ORIG/$name$dst"
    ext_sudo install -d -m 700 "$EXT_ORIG" "$EXT_ORIG/$name"
    ext_sudo mkdir -p "$(dirname "$o")"; ext_sudo cp -a "$dst" "$o"
  fi
  awk -v p="$dst" '!($1=="file" && $2==p)' "$J" > "$J.new"; echo "file $dst $sha" >> "$J.new"; mv "$J.new" "$J"
  mode=644; { [ -x "$src" ] || [ "$(head -c2 "$src")" = '#!' ]; } && mode=755
  if [ -n "$su" ]; then ext_sudo install -D -m "$mode" "$src" "$dst"; else install -D -m "$mode" "$src" "$dst"; fi
}

# ext_unput <name> <path>: delete or restore a file it put, only when it is still the one it put
ext_unput() {
  local name="$1" p="$2" sha="$3" su="" o="$EXT_ORIG/$1$2"
  case "$p" in "$HOME"/*) ;; *) su=sudo ;; esac
  if [ "$(ext_sha "$p" "$su")" != "$sha" ]; then
    [ ! -e "$p" ] || ext_warn "$p changed since $name put it: left as it is"
  elif ext_sudo test -e "$o"; then
    ext_sudo cp -a "$o" "$p" && ext_sudo rm -f "$o" && echo "  restored $p"
  elif [ -n "$su" ]; then ext_sudo rm -f "$p"; echo "  removed $p"
  else rm -f "$p"; echo "  removed $p"
  fi
  awk -v p="$p" '!($1=="file" && $2==p)' "$EXT_JOURNALS/$name/journal" > "$EXT_JOURNALS/$name/journal.new"
  mv "$EXT_JOURNALS/$name/journal.new" "$EXT_JOURNALS/$name/journal"
}

ext_unit_enabled() { case "$1" in user:*) systemctl --user is-enabled -q "${1#user:}" 2>/dev/null ;; *) systemctl is-enabled -q "$1" 2>/dev/null ;; esac; }

# ext_apply_one <name>: packages, files, steps, units; returns 1 when it failed
ext_apply_one() {
  local name="$1" d="$EXT_DIR/$1" J="$EXT_JOURNALS/$1" f p u s rc pre post pkgs=()
  mkdir -p "$J"
  if [ -f "$J/format" ] && [ "$(cat "$J/format")" != "$EXT_FORMAT" ]; then
    ext_fail "$name" "its journal has format $(cat "$J/format"); this station knows $EXT_FORMAT"; return 1
  fi
  echo "$EXT_FORMAT" > "$J/format"; touch "$J/journal"; cp "$d/extension.env" "$J/extension.env"
  if [ -f "$d/remove.sh" ]; then cp "$d/remove.sh" "$J/remove.sh"; else rm -f "$J/remove.sh"
    [ ! -d "$d/steps" ] || ext_warn "$name has steps and no remove.sh: what its steps did cannot be undone"; fi
  ext_say "extension $name $M_VERSION"
  mapfile -t pkgs < <(ext_list "$d/packages/pacman.txt")
  for p in "${pkgs[@]}"; do
    pacman -Qq "$p" >/dev/null 2>&1 || grep -qx "pkg $p" "$J/journal" || echo "pkg $p" >> "$J/journal"
  done
  if [ ${#pkgs[@]} -gt 0 ]; then ext_sudo pacman -S --needed --noconfirm "${pkgs[@]}" || { ext_fail "$name" "pacman failed"; return 1; }; fi
  while IFS= read -r f; do ext_put "$name" "$d/home/$f" "$HOME/$f"; done < <(ext_list "$d/home.list")
  while IFS= read -r f; do ext_put "$name" "$d/system/$f" "$EXT_SYSROOT/$f" sudo; done < <(ext_list "$d/system.list")
  # files the version before put and this one does not
  local targets; targets="$(ext_targets "$d")"
  while read -r _ p s; do
    grep -qxF "$p" <<<"$targets" || ext_unput "$name" "$p" "$s"
  done < <(awk '$1=="file"' "$J/journal")
  pre="$(ext_base_hashes)"
  for s in "$d"/steps/*.sh; do
    [ -f "$s" ] || continue
    rc=0; ext_run "$name" "$s" "$d" "$M_KEYS" || rc=$?
    case "$rc" in
      0) ;;
      75) ext_fail "$name" "not now (step ${s##*/} exit 75): the next run tries again"; return 0 ;;
      *) ext_fail "$name" "step ${s##*/} failed (code $rc)"; return 1 ;;
    esac
  done
  post="$(ext_base_hashes)"
  if [ "$pre" != "$post" ]; then
    ext_fail "$name" "its steps changed a file of the station: $(diff <(echo "$pre") <(echo "$post") | sed -n 's/^> [^ ]* //p' | head -3 | paste -sd' ')"
    return 1
  fi
  if [ -s "$d/services.txt" ]; then
    ext_sudo systemctl daemon-reload; systemctl --user daemon-reload
    while IFS= read -r u; do
      ext_unit_enabled "$u" || grep -qx "unit $u" "$J/journal" || echo "unit $u" >> "$J/journal"
      case "$u" in user:*) systemctl --user enable --now "${u#user:}" ;; *) ext_sudo systemctl enable --now "$u" ;; esac \
        || { ext_fail "$name" "unit $u did not start"; return 1; }
    done < <(ext_list "$d/services.txt")
  fi
  return 0
}

# ext_apply_all: the step "extensions". A refused extension is skipped and recorded; the others
# are applied. Returns 1 when an extension failed (not for "not now" or a refusal).
ext_apply_all() {
  local name hash why owners rc=0 missing k
  mkdir -p "$EXT_STATE"; : > "$EXT_FAILED"
  if [ ! -f "$EXT_LOCK" ]; then
    [ ! -f "$EXT_LIST_DEFAULT" ] || ext_fail "extensions" "declared but not locked: run  station ext fetch  on the machine that builds the stick"
    [ -s "$EXT_FAILED" ] || rm -f "$EXT_FAILED"; return 0
  fi
  why="$(ext_lock_ok)" || { ext_fail "extensions" "$why"; return 0; }
  owners="$(mktemp)"; ext_base_targets > "$owners"
  while read -r name _ _ hash; do
    if [ ! -d "$EXT_DIR/$name" ]; then ext_fail "$name" "its folder is not in personal/extensions/"; continue; fi
    if [ "$(ext_hash "$EXT_DIR/$name")" != "$hash" ]; then ext_fail "$name" "its files are not the ones locked: skipped"; continue; fi
    why="$(ext_validate "$EXT_DIR/$name" "$name")" || { ext_fail "$name" "$why: skipped"; continue; }
    why="$(ext_conflict "$EXT_DIR/$name" "$owners")" || { ext_fail "$name" "$why: skipped"; continue; }
    ext_manifest "$EXT_DIR/$name" >/dev/null
    missing=""
    for k in $M_REQUIRED_KEYS; do
      ext_keys_env "$k" | grep -z "^$k=." >/dev/null || missing="$missing $k"
    done
    [ -z "$missing" ] || { ext_fail "$name" "not set in personal/config.env:$missing: skipped"; continue; }
    ext_targets "$EXT_DIR/$name" | sed "s|^|extension:$name |" >> "$owners"
    ext_apply_one "$name" || rc=1
  done < <(ext_lock_entries)
  rm -f "$owners"
  for k in "$EXT_JOURNALS"/*/; do
    [ -d "$k" ] || continue
    awk -v n="$(basename "$k")" '$1=="ext" && $2==n {f=1} END {exit !f}' "$EXT_LOCK" \
      || ext_warn "extension $(basename "$k") is installed but no longer declared: station ext remove $(basename "$k")"
  done
  [ -s "$EXT_FAILED" ] || rm -f "$EXT_FAILED"
  return "$rc"
}

# ext_listed_elsewhere <name> <unit>: the repo, the overlay or another locked extension lists it
ext_listed_elsewhere() {
  local n
  ext_list "$R/services.txt" | grep -xF "$2" >/dev/null && return 0
  ext_list "$EXT_PERSONAL/services.txt" | grep -xF "$2" >/dev/null && return 0
  for n in $(ext_lock_entries 2>/dev/null | awk '{print $1}'); do
    [ "$n" != "$1" ] && ext_list "$EXT_DIR/$n/services.txt" | grep -xF "$2" >/dev/null && return 0
  done
  return 1
}

# ext_remove <name> [--force]
ext_remove() {
  local name="$1" force="${2:-}" J="$EXT_JOURNALS/$1" u p s keep=()
  [ -d "$J" ] || { echo "extension $name is not installed (no $J)"; return 1; }
  [ "$(cat "$J/format" 2>/dev/null)" = "$EXT_FORMAT" ] || { echo "$J has a journal format this station does not know: nothing done"; return 1; }
  ext_manifest "$J" >/dev/null 2>&1 || M_KEYS=""
  if [ -f "$J/remove.sh" ]; then
    ext_say "$name: its remove.sh"
    local dir="$EXT_DIR/$name"; [ -d "$dir" ] || dir="$J"
    if ! ext_run "$name" "$J/remove.sh" "$dir" "$M_KEYS"; then
      if [ "$force" != --force ]; then
        echo "remove.sh of $name failed: nothing else was removed, the journal stays. Correct the cause and run again, or: station ext remove $name --force"
        return 1
      fi
      ext_warn "remove.sh failed; going on (--force)"
    fi
  fi
  while read -r _ u; do
    if ext_listed_elsewhere "$name" "$u"; then echo "  unit $u kept: another list names it"; continue; fi
    case "$u" in user:*) systemctl --user disable --now "${u#user:}" ;; *) ext_sudo systemctl disable --now "$u" ;; esac \
      && echo "  disabled $u"
  done < <(awk '$1=="unit"' "$J/journal")
  while read -r _ p s; do ext_unput "$name" "$p" "$s"; done < <(awk '$1=="file"' "$J/journal")
  while read -r _ p; do
    cat "$R/packages/pacman.txt" "$R/packages/aur.txt" 2>/dev/null | awk '{print $1}' | grep -xF "$p" >/dev/null && continue
    local other=0 n
    for n in $(ext_lock_entries 2>/dev/null | awk '{print $1}'); do
      [ "$n" != "$name" ] && ext_list "$EXT_DIR/$n/packages/pacman.txt" | grep -xF "$p" >/dev/null && other=1
    done
    [ "$other" = 1 ] || keep+=("$p")
  done < <(awk '$1=="pkg"' "$J/journal")
  rm -rf "$J"; ext_sudo rm -rf "$EXT_ORIG/$name"
  [ ! -f "$EXT_FAILED" ] || { grep -v "^$name: " "$EXT_FAILED" > "$EXT_FAILED.new"; mv "$EXT_FAILED.new" "$EXT_FAILED"; [ -s "$EXT_FAILED" ] || rm -f "$EXT_FAILED"; }
  ext_say "$name removed"
  [ ${#keep[@]} -eq 0 ] || echo "  packages it installed are kept; to remove them too:  sudo pacman -Rns ${keep[*]}"
  if awk -v n="$name" '$1=="ext" && $2==n {f=1} END {exit !f}' "$EXT_LOCK" 2>/dev/null; then
    echo "  it is still declared: the next bootstrap installs it again. Delete its line from the list, then: station ext fetch"
  fi
  return 0
}

# ext_verify: PASS/FAIL/SKIP lines; returns the number of FAILs
ext_verify() {
  local fails=0 name src hash l f u out rc SUDO=sudo
  [ -z "${VERIFY_NOSUDO:-}" ] || SUDO=""
  [ -z "$EXT_SYSROOT" ] || SUDO=""
  if [ -s "$EXT_FAILED" ]; then
    while IFS= read -r l; do echo "FAIL extension $l"; fails=$((fails+1)); done < "$EXT_FAILED"
  fi
  [ -f "$EXT_LOCK" ] || { [ ! -f "$EXT_LIST_DEFAULT" ] || { echo "FAIL extensions declared but not locked (station ext fetch)"; fails=$((fails+1)); }; }
  while read -r name src _ hash; do
    if [ "$(ext_hash "$EXT_DIR/$name" 2>/dev/null)" != "$hash" ]; then echo "FAIL extension $name: files are not the ones locked"; fails=$((fails+1)); continue; fi
    grep -q "^$name: " "$EXT_FAILED" 2>/dev/null && continue
    ext_manifest "$EXT_DIR/$name" >/dev/null || continue
    l=""; while IFS= read -r f; do cmp -s "$EXT_DIR/$name/home/$f" "$HOME/$f" || l="$l ~/$f"; done < <(ext_list "$EXT_DIR/$name/home.list")
    if [ -n "$SUDO" ] || [ -n "$EXT_SYSROOT" ]; then
      while IFS= read -r f; do $SUDO cmp -s "$EXT_DIR/$name/system/$f" "$EXT_SYSROOT/$f" || l="$l /$f"; done < <(ext_list "$EXT_DIR/$name/system.list")
    fi
    if [ -z "$l" ]; then echo "PASS extension $name: files match"; else echo "FAIL extension $name: files differ:$l (station bootstrap extensions)"; fails=$((fails+1)); fi
    while IFS= read -r u; do
      if ext_unit_enabled "$u"; then echo "PASS extension $name: unit $u enabled"; else echo "FAIL extension $name: unit $u not enabled"; fails=$((fails+1)); fi
    done < <(ext_list "$EXT_DIR/$name/services.txt")
    if [ -f "$EXT_DIR/$name/verify.sh" ]; then
      rc=0; out="$(ext_run "$name" "$EXT_DIR/$name/verify.sh" "$EXT_DIR/$name" "$M_KEYS" VERIFY_NOSUDO="${VERIFY_NOSUDO:-}" 2>&1)" || rc=$?
      [ -z "$out" ] || sed -E "s/^(PASS|FAIL|SKIP) /\1 [$name] /" <<<"$out"
      if [ "$rc" -gt 125 ]; then echo "FAIL [$name] verify.sh ended with code $rc"; fails=$((fails+1))
      else fails=$((fails + $(grep -c '^FAIL' <<<"$out"))); fi
    fi
  done < <(ext_lock_entries 2>/dev/null)
  for l in "$EXT_JOURNALS"/*/; do
    [ -d "$l" ] || continue; name="$(basename "$l")"
    awk -v n="$name" '$1=="ext" && $2==n {f=1} END {exit !f}' "$EXT_LOCK" 2>/dev/null \
      || { echo "FAIL extension $name is installed but not declared: station ext remove $name"; fails=$((fails+1)); }
  done
  return "$fails"
}
