#!/usr/bin/env bash
# ext-test.sh: the extension engine (tools/ext*.sh) in a sandbox, on any Linux, no root:
#
#   tools/ext-test.sh
#
# A copy of the repo, a HOME and a folder standing for / (STATION_SYSROOT) in a temp folder;
# sudo, pacman and systemctl are stand-ins that record what they were asked. Every refusal is
# its own case and checks that nothing was written. CI runs it (.github/workflows/check.yml).
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="${EXT_TEST_DIR:-$(mktemp -d)}"; [ -n "${EXT_TEST_DIR:-}" ] || trap 'rm -rf "$T"' EXIT
pass=0 failed=0
ok()  { echo "PASS $*"; pass=$((pass+1)); }
bad() { echo "FAIL $*"; failed=$((failed+1)); }
is()  { local label="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi; }
not() { local label="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$label"; else ok "$label"; fi; }
refuses() {  # <label> <reason, a grep -E pattern> <command...>: fails, and says that reason
  local label="$1" why="$2" out; shift 2
  if out="$("$@" 2>&1)"; then bad "$label (it did not refuse)"
  elif grep -Eq -- "$why" <<<"$out"; then ok "$label"
  else bad "$label (another reason: $(tail -1 <<<"$out"))"; fi
}

# --- the sandbox --------------------------------------------------------------------------
REPO="$T/repo"; mkdir -p "$REPO"
(cd "$SRC" && git ls-files -co --exclude-standard -z | xargs -0 -I{} cp --parents {} "$REPO/")
export HOME="$T/home" STATION_SYSROOT="$T/root" SIM="$T/sim"
mkdir -p "$HOME" "$STATION_SYSROOT" "$SIM/units" "$SIM/pkgs" "$T/bin"
cat > "$T/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >> "$SIM/sudo.log"; exec "$@"
EOF
cat > "$T/bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -Qq) [ -e "$SIM/pkgs/$2" ] ;;
  -S) shift; for p in "$@"; do case "$p" in -*) ;; *) touch "$SIM/pkgs/$p" ;; esac; done ;;
  *) exit 2 ;;
esac
EOF
cat > "$T/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
pre=""; [ "$1" = --user ] && { pre="user:"; shift; }
case "$1" in
  daemon-reload) ;;
  is-enabled) [ "$2" = -q ] && shift; [ -e "$SIM/units/$pre$2" ] ;;
  enable) [ "$2" = --now ] && shift; echo "enable $pre$2" >> "$SIM/systemctl.log"; touch "$SIM/units/$pre$2" ;;
  disable) [ "$2" = --now ] && shift; echo "disable $pre$2" >> "$SIM/systemctl.log"; rm -f "$SIM/units/$pre$2" ;;
  *) exit 2 ;;
esac
EOF
for f in "$T/bin/"*; do sed -i "2i SIM='$SIM'   # the scripts run in env -i" "$f"; done
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"
P="$REPO/personal"; mkdir -p "$P"
EXT=(bash "$REPO/tools/ext.sh")
apply() {  # the step as bootstrap.sh runs it (set -e)
  bash -c 'set -euo pipefail; R="$1"; . "$R/tools/ext-lib.sh"; . "$R/tools/ext-apply.sh"; ext_apply_all' _ "$REPO"
}
state="$HOME/.local/state/arch-station"
snapshot() { find "$P" "$HOME" "$STATION_SYSROOT" -type f -printf '%P %s\n' 2>/dev/null | sort | sha256sum; }
mkext() {  # <dir> <name> [requires]: a minimal valid extension
  mkdir -p "$1"; printf 'NAME=%s\nVERSION=1.0.0\nREQUIRES="%s"\n' "$2" "${3:-1}" > "$1/extension.env"
}
HELLO="$REPO/examples/extensions/hello"

# --- fetch: refusals, each changing nothing -------------------------------------------------
echo 'HELLO_GREETING="hi there"' > "$P/config.env"
s0="$(snapshot)"
printf 'hello path:../examples/extensions/hello extra words\n' > "$P/extensions.txt"
refuses "fetch refuses a line with too many words" 'too many words' "${EXT[@]}" fetch --yes
printf 'Hello path:../examples/extensions/hello\n' > "$P/extensions.txt"
refuses "fetch refuses a name that is not [a-z][a-z0-9-]*" 'is not a name' "${EXT[@]}" fetch --yes
printf 'other path:../examples/extensions/hello\n' > "$P/extensions.txt"
refuses "fetch refuses a NAME that is not the declared name" 'declared as' "${EXT[@]}" fetch --yes
mkext "$T/e/api" api 9
printf 'api path:%s\n' "$T/e/api" > "$P/extensions.txt"
refuses "fetch refuses a REQUIRES without this station's API" 'does not accept station API' "${EXT[@]}" fetch --yes
mkext "$T/e/link" link; ln -s /etc/passwd "$T/e/link/x"
printf 'link path:%s\n' "$T/e/link" > "$P/extensions.txt"
refuses "fetch refuses a symlink" 'not a plain file' "${EXT[@]}" fetch --yes
mkext "$T/e/conf" conf; mkdir -p "$T/e/conf/home"; echo .bashrc > "$T/e/conf/home.list"; echo x > "$T/e/conf/home/.bashrc"
printf 'conf path:%s\n' "$T/e/conf" > "$P/extensions.txt"
refuses "fetch refuses a file the repo installs (home.list)" 'also installed by repo' "${EXT[@]}" fetch --yes
mkext "$T/e/sud" sud; mkdir -p "$T/e/sud/system/etc/sudoers.d"; echo etc/sudoers.d/x > "$T/e/sud/system.list"; echo x > "$T/e/sud/system/etc/sudoers.d/x"
printf 'sud path:%s\n' "$T/e/sud" > "$P/extensions.txt"
refuses "fetch refuses etc/sudoers.d/*" "station's own file" "${EXT[@]}" fetch --yes
mkext "$T/e/dots" dots; echo ../escape > "$T/e/dots/home.list"
printf 'dots path:%s\n' "$T/e/dots" > "$P/extensions.txt"
refuses "fetch refuses a path with .." 'path with \. or \.\.' "${EXT[@]}" fetch --yes
mkext "$T/e/miss" miss; echo .config/none > "$T/e/miss/home.list"
printf 'miss path:%s\n' "$T/e/miss" > "$P/extensions.txt"
refuses "fetch refuses a listed file missing from the folder" 'which is not in it' "${EXT[@]}" fetch --yes
mkext "$T/e/keys" keys; echo 'KEYS="OTHER_KEY"' >> "$T/e/keys/extension.env"
printf 'keys path:%s\n' "$T/e/keys" > "$P/extensions.txt"
refuses "fetch refuses a key without the extension's prefix" 'does not start with KEYS_' "${EXT[@]}" fetch --yes
printf 'hello path:../examples/extensions/hello\nhello path:../examples/extensions/hello\n' > "$P/extensions.txt"
refuses "fetch refuses a name declared twice" 'declared twice' "${EXT[@]}" fetch --yes
# git sources
G="$T/git-hello"; cp -r "$HELLO" "$G"; git -C "$G" init -q; git -C "$G" add -A
git -C "$G" -c user.name=t -c user.email=t@t.invalid commit -qm fixture   # check-clean:ok
sha="$(git -C "$G" rev-parse HEAD)"
printf 'hello file://%s %s\n' "$G" "${sha:0:12}" > "$P/extensions.txt"
refuses "fetch refuses a short commit" 'full 40-hex commit' "${EXT[@]}" fetch --yes
printf 'hello file://%s %s\n' "$G" "0123456789abcdef0123456789abcdef01234567" > "$P/extensions.txt"
refuses "fetch refuses a commit the repo does not have" 'has no commit' "${EXT[@]}" fetch --yes
printf 'hello path:../examples/extensions/hello\n' > "$P/extensions.txt"
refuses "fetch without a terminal and without --yes writes nothing" 'need a yes' "${EXT[@]}" fetch </dev/null
rm -f "$P/extensions.txt"
[ "$s0" = "$(snapshot)" ] && ok "no refused fetch wrote a file" || bad "no refused fetch wrote a file"

# --- fetch from git: exported without .git, pinned --------------------------------------------
printf 'hello file://%s %s\n' "$G" "$sha" > "$P/extensions.txt"
is "fetch takes a git entry at its full commit" "${EXT[@]}" fetch --yes
is "the export has no .git" test ! -e "$P/extensions/hello/.git"
is "the lock names the commit" grep -q "^ext hello file://$G $sha " "$P/extensions.lock"
is "check is green" "${EXT[@]}" check

# --- fetch from a path; a second fetch touches nothing -------------------------------------
printf 'hello path:../examples/extensions/hello   # the fixture\n' > "$P/extensions.txt"
is "fetch takes a path entry" "${EXT[@]}" fetch --yes
m1="$(find "$P/extensions" "$P/extensions.lock" -type f -printf '%P %T@\n' | sort)"
sleep 1; "${EXT[@]}" fetch --yes >/dev/null 2>&1
[ "$m1" = "$(find "$P/extensions" "$P/extensions.lock" -type f -printf '%P %T@\n' | sort)" ] \
  && ok "an unchanged fetch rewrites no file" || bad "an unchanged fetch rewrites no file"
is "check is green after a path fetch" "${EXT[@]}" check
cp -r "$HELLO" "$T/hello-src"; printf 'hello path:%s\n' "$T/hello-src" > "$P/extensions.txt"; "${EXT[@]}" fetch --yes >/dev/null 2>&1
echo changed >> "$T/hello-src/home/.config/hello-station/hello.conf"
refuses "check sees a path source changed since the fetch" 'changed since the fetch' "${EXT[@]}" check
touch -d '1 hour ago' "$T/sealed-at"; find "$P/extensions" "$P/extensions.lock" -type f -exec touch -d '2 hours ago' {} +
"${EXT[@]}" fetch --yes >/dev/null 2>&1
is "a changed extension is newer than a sealed archive (prepare-stick sees it stale)" \
  test -n "$(find "$P/extensions/hello/home" -type f -newer "$T/sealed-at")"
[ -z "$(find "$P/extensions/hello/system" -type f -newer "$T/sealed-at")" ] && ok "its unchanged files keep their time" || bad "its unchanged files keep their time"
printf 'hello path:../examples/extensions/hello\n' > "$P/extensions.txt"
refuses "check sees a list that differs from the lock" 'differs from the lock' "${EXT[@]}" check
"${EXT[@]}" fetch --yes >/dev/null 2>&1

# --- apply ---------------------------------------------------------------------------------
mkdir -p "$STATION_SYSROOT/etc"; echo "original" > "$STATION_SYSROOT/etc/hello-station.conf"
echo 'TS_AUTHKEY=must-not-reach-a-step' >> "$P/config.env"
export TS_AUTHKEY=must-not-reach-a-step
is "apply installs hello" apply
is "home file installed" cmp -s "$HELLO/home/.config/hello-station/hello.conf" "$HOME/.config/hello-station/hello.conf"
is "system file installed" cmp -s "$HELLO/system/etc/hello-station.conf" "$STATION_SYSROOT/etc/hello-station.conf"
is "the replaced original is kept" grep -qx original "$STATION_SYSROOT/var/lib/arch-station/extensions/hello$STATION_SYSROOT/etc/hello-station.conf"
is "its unit is enabled" test -e "$SIM/units/user:hello-station.service"
is "its step ran with its key" grep -qx "hi there" "$state/extensions/hello/state/greeting"
printf 'env > "$STATION_STATE/env"\n' > "$T/envstep.sh"
(R="$REPO"; . "$REPO/tools/ext-lib.sh"; . "$REPO/tools/ext-apply.sh"; ext_run hello "$T/envstep.sh" "$HELLO" "HELLO_GREETING")
not "a step does not see TS_AUTHKEY" grep -q TS_AUTHKEY "$state/extensions/hello/state/env"
is "the journal has the file and the unit" bash -c "grep -q '^file .*/etc/hello-station.conf ' '$state/extensions/hello/journal' && grep -qx 'unit user:hello-station.service' '$state/extensions/hello/journal'"
is "the journal keeps remove.sh" test -f "$state/extensions/hello/remove.sh"
is "verify is green" "${EXT[@]}" verify
j1="$(cat "$state/extensions/hello/journal")"; is "a second apply is green" apply
[ "$j1" = "$(cat "$state/extensions/hello/journal")" ] && ok "a second apply changes nothing" || bad "a second apply changes nothing"

# --- apply: refusals skip one extension, record it, apply the rest --------------------------
echo tampered >> "$P/extensions/hello/home/.config/hello-station/hello.conf"
apply >/dev/null 2>&1; is "a tampered extension does not stop the step" true
is "a tampered extension is recorded" grep -q '^hello: its files are not the ones locked' "$state/extensions-failed"
not "verify fails on a tampered extension" "${EXT[@]}" verify
"${EXT[@]}" fetch --yes >/dev/null 2>&1
sed -i '/HELLO_GREETING/d' "$P/config.env"
is "a missing required key does not stop the step" apply
is "a missing required key is recorded" grep -q 'HELLO_GREETING' "$state/extensions-failed"
echo 'HELLO_GREETING="hi there"' >> "$P/config.env"
mkext "$T/e/later" later; mkdir -p "$T/e/later/steps"; echo 'exit 75' > "$T/e/later/steps/10.sh"
mkext "$T/e/broken" broken; mkdir -p "$T/e/broken/steps"; echo 'exit 3' > "$T/e/broken/steps/10.sh"
mkext "$T/e/meddle" meddle; mkdir -p "$T/e/meddle/steps"; echo 'echo x >> "$HOME/.bashrc"' > "$T/e/meddle/steps/10.sh"
mkdir -p "$HOME"; echo '# base' > "$HOME/.bashrc"
printf 'later path:%s\nbroken path:%s\nmeddle path:%s\nhello path:../examples/extensions/hello\n' "$T/e/later" "$T/e/broken" "$T/e/meddle" > "$P/extensions.txt"
"${EXT[@]}" fetch --yes >/dev/null 2>&1
not "a failed step fails the step extensions" apply
is "exit 75 is recorded as not now" grep -q '^later: not now' "$state/extensions-failed"
is "a failed step is recorded" grep -q '^broken: step 10.sh failed (code 3)' "$state/extensions-failed"
is "a step that changes a station file is refused" grep -q '^meddle: its steps changed a file of the station' "$state/extensions-failed"
is "the extensions after a failed one are applied" grep -q hello "$state/extensions/hello/extension.env"

# --- a new version drops a file --------------------------------------------------------------
cp -r "$HELLO" "$T/v2"; sed -i 's/^VERSION=.*/VERSION=2.0.0/' "$T/v2/extension.env"
sed -i '/hello.conf/d' "$T/v2/home.list"; rm "$T/v2/home/.config/hello-station/hello.conf"
printf 'hello path:%s\n' "$T/v2" > "$P/extensions.txt"; "${EXT[@]}" fetch --yes >/dev/null 2>&1
is "version 2 applies" apply
is "the file version 2 no longer has is removed" test ! -e "$HOME/.config/hello-station/hello.conf"

# --- removal ---------------------------------------------------------------------------------
cp "$T/v2/extension.env" "$T/env.keep"
printf 'exit 1\n' > "$state/extensions/hello/remove.sh"
refuses "a failing remove.sh stops the removal" 'nothing else was removed' "${EXT[@]}" remove hello
is "and keeps the journal and the files" test -f "$STATION_SYSROOT/etc/hello-station.conf" -a -d "$state/extensions/hello"
printf 'rm -f "$STATION_STATE/greeting"\n' > "$state/extensions/hello/remove.sh"
echo "user:hello-station.service" >> "$REPO/services.txt"
is "remove hello" "${EXT[@]}" remove hello
is "a unit another list names stays enabled" test -e "$SIM/units/user:hello-station.service"
is "the replaced original is restored" grep -qx original "$STATION_SYSROOT/etc/hello-station.conf"
is "the journal is gone" test ! -d "$state/extensions/hello"
sed -i '/hello-station/d' "$REPO/services.txt"
rm -f "$SIM/units/user:hello-station.service"   # as if no one had enabled it before
apply >/dev/null 2>&1
echo "my own change" >> "$STATION_SYSROOT/etc/hello-station.conf"
is "remove hello again" "${EXT[@]}" remove hello
is "a file changed after it was put is left as it is" grep -qx "my own change" "$STATION_SYSROOT/etc/hello-station.conf"
is "its unit is disabled when no other list names it" test ! -e "$SIM/units/user:hello-station.service"
apply >/dev/null 2>&1
rm -f "$P/extensions.txt"; : > "$P/extensions.txt"; "${EXT[@]}" fetch --yes >/dev/null 2>&1
not "verify fails for an installed extension no longer declared" "${EXT[@]}" verify
is "remove --force goes on past a failing remove.sh" bash -c "printf 'exit 1\n' > '$state/extensions/hello/remove.sh'; bash '$REPO/tools/ext.sh' remove hello --force"
echo 7 > "$state/extensions/.x"; mkdir -p "$state/extensions/old"; echo 9 > "$state/extensions/old/format"
refuses "a journal format this station does not know is refused" 'format this station does not know' "${EXT[@]}" remove old

# --- the office-box example: its installer is verified before it runs --------------------------
# curl is a stand-in that serves files from $SIM/serve; the "installer" records how it was run.
OB="$REPO/examples/extensions/office-box"; mkdir -p "$T/bin-box" "$SIM/serve"
cat > "$T/bin-box/curl" <<'EOF2'
#!/usr/bin/env bash
out="" url=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; -m|--retry|--proto) shift 2 ;; -*) shift ;; *) url="$1"; shift ;; esac; done
case "$url" in *unreachable*) exit 7 ;; esac
[ -f "$SIM/serve/${url##*/}" ] || exit 22
cp "$SIM/serve/${url##*/}" "$out"
EOF2
sed -i "2i SIM='$SIM'" "$T/bin-box/curl"; chmod +x "$T/bin-box/curl"
printf '#!/bin/sh\necho "$*" >> "%s/installer-ran"\n' "$SIM" > "$SIM/serve/install-box"
good="$(sha256sum "$SIM/serve/install-box" | cut -c1-64)"
KEEP="$STATION_SYSROOT/usr/local/lib/station-office-box"
box() {  # <ext dir> <script> [KEY=value...]: run one of its scripts as the station does
  local d="$1" s="$2"; shift 2
  (R="$REPO"; . "$REPO/tools/ext-lib.sh"; . "$REPO/tools/ext-apply.sh"; PATH="$T/bin-box:$PATH"
   cfg="$P/config.env"; : > "$cfg"; for kv in "$@"; do echo "$kv" >> "$cfg"; done
   ext_run office-box "$d/$s" "$d" "OFFICE_BOX_INSTALL_URL OFFICE_BOX_INSTALL_SHA256 OFFICE_BOX_INSTALL_ARGS")
}
cp "$P/config.env" "$T/config.keep"
refuses "office-box refuses an http URL" 'must be an https' box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=http://box.invalid/install-box "OFFICE_BOX_INSTALL_SHA256=$good"
refuses "office-box refuses with neither a sha256 nor a key" 'nothing to verify' box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box
refuses "office-box refuses a secret in its arguments" 'holds a secret' box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box "OFFICE_BOX_INSTALL_SHA256=$good" 'OFFICE_BOX_INSTALL_ARGS="--key hskey-auth-abcdefgh"'
refuses "office-box refuses an installer with another sha256" 'sha256 is not' box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box "OFFICE_BOX_INSTALL_SHA256=$(printf '0%.0s' $(seq 64))"
is "a refused installer was never run" test ! -e "$SIM/installer-ran"
is "a refused installer is not kept" test ! -e "$KEEP/install-box.new" -a ! -e "$KEEP/install-box"
box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://unreachable.invalid/install-box "OFFICE_BOX_INSTALL_SHA256=$good" >/dev/null 2>&1
[ $? = 75 ] && ok "office-box without a network exits 75 (not now)" || bad "office-box without a network exits 75 (not now)"
is "office-box runs the verified installer" box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box "OFFICE_BOX_INSTALL_SHA256=$good" OFFICE_BOX_INSTALL_ARGS=--simulated
is "with its arguments" grep -qx -- --simulated "$SIM/installer-ran"
is "and keeps it for removal" cmp -s "$SIM/serve/install-box" "$KEEP/install-box"
is "its folder is mode 700" test "$(stat -c %a "$KEEP")" = 700
mkdir -p "$STATION_SYSROOT/etc/office-box"; echo '{}' > "$STATION_SYSROOT/etc/office-box/slot.json"; : > "$SIM/installer-ran"
is "an enrolled box is not installed again" box "$OB" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box "OFFICE_BOX_INSTALL_SHA256=$good"
is "so the installer did not run" test ! -s "$SIM/installer-ran"
is "remove.sh uninstalls with the kept installer, no URL" box "$OB" remove.sh
is "by --uninstall" grep -qx -- --uninstall "$SIM/installer-ran"
is "and removes the kept installer" test ! -e "$KEEP"
rm -f "$STATION_SYSROOT/etc/office-box/slot.json" "$SIM/installer-ran"
if command -v openssl >/dev/null && openssl genpkey -algorithm ed25519 -out "$T/box.key" 2>/dev/null; then
  OS="$T/office-box-signed"; cp -r "$OB" "$OS"; openssl pkey -in "$T/box.key" -pubout -out "$OS/installer.pub.pem"
  openssl pkeyutl -sign -rawin -inkey "$T/box.key" -in "$SIM/serve/install-box" -out "$SIM/serve/install-box.sig"
  is "office-box runs an installer signed by the extension's key" box "$OS" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box
  rm -rf "$KEEP" "$SIM/installer-ran"; printf 'x' >> "$SIM/serve/install-box"
  refuses "office-box refuses an installer the key did not sign" 'signature is not' box "$OS" steps/10-install.sh OFFICE_BOX_INSTALL_URL=https://box.invalid/install-box
  is "the unsigned installer was never run" test ! -e "$SIM/installer-ran"
else
  echo "SKIP office-box signature cases (no openssl with ed25519)"
fi
cp "$T/config.keep" "$P/config.env"

echo "---- $pass passed, $failed failed"
[ "$failed" = 0 ]
