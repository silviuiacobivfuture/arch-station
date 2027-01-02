# Extensions, and the station as a dependency

An **extension** adds one use case to the station (a device agent, a work toolchain) without a
fork. It lives in its own folder or repo, is declared in the personal overlay, pinned by a hash,
carried by the stick, and applied, checked and removed by the station. The repo itself stays
generic: it ships only `examples/extensions/`.

## 1. An extension

```
<ext>/
├── extension.env       NAME=office-box  VERSION=1.0.0  REQUIRES="1"
│                       KEYS="OFFICE_BOX_INSTALL_URL OFFICE_BOX_INSTALL_SHA256"
│                       REQUIRED_KEYS="OFFICE_BOX_INSTALL_URL"
├── packages/pacman.txt repo packages it needs (the station's lists are not part of the API)
├── home.list  home/    files under ~   (the repo's format)
├── system.list system/ files under /
├── steps/*.sh          its own steps, in name order (10-install.sh, 20-…); idempotent
├── services.txt        units to enable AFTER its steps ("user:" prefix as in the repo)
├── remove.sh           undoes what its steps did
└── verify.sh           PASS/FAIL/SKIP lines, exit = failures (the tools/vm-verify.sh contract)
```

Every part is optional. `extension.env` is read as `KEY=value` lines, never sourced; another key
is refused. `NAME` is `[a-z][a-z0-9-]*` and is its folder name. `REQUIRES` lists the station API
numbers it works with (`"1 2"` spans a break). `KEYS` are the personal settings it reads; each
starts with its name in capitals (`OFFICE_BOX_`), so two extensions never read one key.

Scripts run with `bash` (the stick keeps no file modes), as the user, in `env -i` with `PATH HOME
USER LOGNAME LANG TERM DISPLAY XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS`, the keys in `KEYS`, and
`STATION_API`, `STATION_REPO`, `STATION_EXT_NAME`, `STATION_EXT_DIR`, `STATION_STATE` (its own
state folder). A step exits 0 (done), 75 (not now, e.g. no network: recorded, the rest goes on)
or anything else (failed). `verify.sh` also gets `VERIFY_NOSUDO`, writes nothing and uses no
`sudo` when it is set (the weekly `station drift` has no terminal).

**Trust.** An extension is root on the machine: its steps run with the bootstrap's sudo ticket,
after `secrets` restored your keys. The clean environment keeps bootstrap's own secrets
(`TS_AUTHKEY`, `SECRETS_PASSFILE`) away from it, nothing more. The controls are: you read its
code, `station ext fetch` shows what changed and asks, and the lock pins exactly that code.

## 2. Declaring, fetching, the lock

`personal/extensions.txt`, one per line, applied in line order:

```
office-box  path:../examples/extensions/office-box   # a folder, relative to this file, or absolute
work-tools  https://git.example.com/me/work-tools.git 3f9c…   # full 40-hex commit
```

A consumer repo keeps its own list: `station ext fetch --file <its list>` (same format, `path:`
relative to that file). `station ext fetch` runs as the user, online, on the machine that builds
the stick. It exports each extension without `.git` (`git archive <commit>`; a folder is copied)
into `personal/extensions/<name>/`, and writes `personal/extensions.lock`: format number, the
list it read, and per extension its name, source, commit (or `-`), and the sha256 over the sorted
`sha256sum` of all its files. It refuses, changing nothing: a commit that is not 40 hex, a
symlink or a name FAT32 cannot hold, a bad `extension.env`, a `REQUIRES` without this station's
API, a conflict (section 3). Before it writes, it shows per extension the files under `system/`,
`services.txt`, `steps/` and `remove.sh` that changed, and asks (`--yes` for a script). It
rewrites no file that did not change, so a sealed overlay goes stale only when an extension did.

Under `personal/`, extensions are sealed in `secrets.tar.gpg` by `station secrets`, carried and
kept by every stick path, and restored by step `secrets`. The lock is then inside the encrypted
archive: tamper evidence. On an unsealed stick it catches accidents only.

`station ext check` (offline, any Linux, no root) checks the list against the lock, each folder
against its hash, `REQUIRES`, every list path and the conflicts. `station stick`
(`install/make-stick.sh`) runs `fetch` before the secrets step; `install/prepare-stick.sh` (so
also `tools/stick-now.sh` and `REFRESH=1`) runs `check` and refuses before anything is written;
`install/update-stick.sh` refuses a new repo whose `STATION_API` a carried extension does not
accept (the old copy stays; sealed overlays are checked at bootstrap).

## 3. Applying: the step `extensions`

`bootstrap.sh`'s steps become `… vpn tailnet extensions finish`: the base station is complete
first. The step reads only the lock and `personal/extensions/` (no git, no network of its own).
Per extension, in order:

1. **Check**: hash, `REQUIRES`, `REQUIRED_KEYS` set, list paths. A failure skips that extension,
   is recorded in `~/.local/state/arch-station/extensions-failed` (like `aur-failed`), shown by
   `finish`, a FAIL in `station verify`, retried by the next run. The others are applied.
2. **Conflicts**, refused the same way: a file another extension, `home.list`, `system.list`,
   `personal/home.list` or `personal/system.list` installs; a path with `..` or a leading `/`;
   `etc/nftables.conf`, `etc/sudoers`, `etc/sudoers.d/*`; a listed file missing from its folder.
3. **Packages** (`pacman -S --needed`), **files** (journalled, see 4), **steps**, **units**.
   The files the repo and the overlay install are hashed before and after its steps: a change
   fails the extension, naming it. A failed step fails that extension; the step `extensions` ends
   with an error after the others were applied. Exit 75 is recorded and is not an error.
4. A new version removes the files the old one put and the new one does not.

## 4. The journal, and removal

Before each change the station writes `~/.local/state/arch-station/extensions/<name>/`:
`format` (1), copies of `extension.env` and `remove.sh`, and one journal line per file it puts
(path and sha256) and per unit it enabled that was not enabled before. The first time a file that
existed is replaced, its original is kept in `/var/lib/arch-station/extensions/<name>/` (root,
700), once. `station ext remove <name> [--force]`:

- runs the journal's `remove.sh`; if it fails, stops with everything kept (`--force` goes on);
- disables each unit it enabled, unless `services.txt`, `personal/services.txt` or another
  extension lists it;
- for each file it put: still that hash, restores the original (or deletes it); else leaves it
  and says so;
- lists the packages it installed that no other list names, with the `pacman -Rns` line; removes
  nothing of them. Then the journal goes. Its line in the list and `station ext fetch` end it.

A journal without a lock entry is a FAIL in `station verify` ("station ext remove <name>"),
never removed by itself. A station refuses a journal format it does not know. Extension files are
never captured by `station capture`: change them in the extension.

## 5. Verify

`station verify` / `station drift` add, per extension: its hash, its files match, its units
enabled, then its `verify.sh` (lines prefixed `[<name>]`; an exit above 125 counts as one FAIL).

## 6. The station as a dependency

- **API.** `STATION_API` at the root: one integer, now `1`. It covers the extension format, the
  scripts' environment and exit codes, the list and lock formats, the journal format and the
  `station ext` commands. It goes up only when one of those breaks, with a migration note in
  `CHANGELOG.md`; station API N still removes what API N-1 installed.
- **Pinning.** A consumer repo adds this repo as a git submodule and commits the submodule's
  commit (a tag `vX.Y.Z` names one; tags are never moved). It keeps its list and its extensions
  in its own repo and runs `bash <submodule>/tools/ext.sh fetch --file <its list>` (the same as
  `station ext fetch`). The submodule's folder holds `personal/` and `cache/`
  (gitignored there): a `git clean -ffdx` or a fresh clone of the submodule deletes the overlay;
  keep `secrets.tar.gpg` elsewhere too. The stick carries the station folder only, so the
  consumer's extensions reach it through `fetch`. A stick built from a pinned (detached)
  checkout never updates itself (`update-stick.sh`): the pin holds.
- **CHANGELOG.md**: every change that touches the API, under "Unreleased", moved under the tag.

## 7. First uses

`examples/extensions/hello`: a fixture (one file under ~, one under /, a user unit, a step,
`verify.sh`, `remove.sh`) that `tools/ext-test.sh` and `tools/vm-test.sh` apply and remove.

`examples/extensions/office-box`: a box agent whose installer is at `OFFICE_BOX_INSTALL_URL`
(https only). The installer is verified before it runs, always: `OFFICE_BOX_INSTALL_SHA256`, or a
signature `<url>.sig` checked against `installer.pub.pem` in the extension folder (for a copy in
your own repo); neither is refused. Root downloads it into a root-owned 700 folder, verifies that
copy, runs that copy with `OFFICE_BOX_INSTALL_ARGS` (e.g. `--simulated`; never a secret: argv is
visible) and keeps it in `/usr/local/lib/station-office-box` for `remove.sh`, which runs it with `--uninstall` and needs no network. The
step skips when the box is installed and enrolled, and exits 75 without a network.

Not in 1.0: firewall snippets, AUR and Flatpak lists, extension commands (later as
`station ext <name> <cmd>`), dependencies between extensions.
