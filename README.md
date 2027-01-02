# workstation-wizard

A workstation from one USB stick. The stick's boot menu asks what the machine is for:

| Boot entry | Result |
|---|---|
| **Dev machine** | Arch Linux + i3, as code: this repo rebuilds the whole station (packages, dotfiles, system tuning, services) on a fresh machine |
| **Gaming machine** | Pop!_OS, with a setup script for the game launchers and tools |

The installed dev machine, its folder (`~/arch-station`), its command (`station`) and the
stick's partition label (`ARCHSTATION`) keep the name "station".

The repo is **generic**: it holds no names, hosts, IPs, keys or VPN configs. Those live in a
gitignored `personal/` overlay that travels on the USB stick next to the repo
(see [Personal overlay and secrets](#personal-overlay-and-secrets)).

**Docs:** [good to know](docs/good-to-know.md) · [toolbox cheat sheet](docs/cheatsheet.md) ·
[extensions](docs/extensions.md) ·
[install from USB](docs/usb-install.md) · [Moonlight tuning](docs/moonlight-tuning.md) ·
[microphone in Moonlight](docs/netmic.md).
On the machine, `station` lists the repo commands.

**Contents:** [Quick start](#quick-start) · [What you get](#what-you-get) · [Keys](#keys) ·
[The `station` command](#the-station-command) · [Desktop commands](#desktop-commands) ·
[Shell shortcuts](#shell-shortcuts) · [Repo scripts](#repo-scripts) ·
[Workflows](#workflows) · [Layout](#layout) · [Rules](#rules) · [Notes](#notes)

## Quick start

| I want to… | Do this |
|---|---|
| Rebuild a machine from scratch | `station stick` on this machine, then boot the stick on the new one ([details](#build-a-new-machine-from-usb)) |
| Turn an existing Arch install into the station | clone the repo, run `./bootstrap.sh` ([details](#on-an-existing-arch-install)) |
| Save a config change I made on this machine | `station capture`, `git diff`, commit ([details](#keep-the-repo-in-sync-with-the-machine)) |
| Check this machine matches the repo | `station verify` |
| Update everything (weekly) | `update` (= `station update`): Arch news, then repo + AUR + Flatpak |
| Test the whole install without a spare laptop | `station vm-test` ([details](#test-without-touching-real-hardware)) |
| Add my own use case (an agent, a toolchain) without a fork | an [extension](docs/extensions.md): declare it in `personal/extensions.txt`, `station ext fetch` |
| Find a command I forgot | `Ctrl+Shift+Alt+L`, or `tb <words>` in a terminal |

## What you get

- **i3** with a quiet night theme (Space Mono Nerd Font, muted greys + one teal accent),
  py3status bar, picom, rofi launcher, dunst notifications, aurora contour wallpaper.
- **Laptop power tuning**: power-saver profile on battery / balanced on AC (udev),
  PCIe ASPM `powersupersave`, battery charge limit 75-80% (longevity), screen blank after
  5 min / off after 10, brightness gauge.
- **Input**: touchpad tap-to-click + natural scrolling (libinput), display layout menu for
  external screens.
- **Security & maintenance**: LUKS full-disk encryption on fresh installs, nftables firewall
  (inbound closed except replies, tailnet, mDNS, DHCP; SSH and Sunshine answer private
  networks and the tailnet only), `linux-lts` fallback kernel, weekly
  pacman cache cleanup, `arch-audit`, firmware updates (fwupd).
- **Backups**: daily rsync snapshots of `~` to a machine of your choice, browsable folders,
  7 daily / 5 weekly / 12 monthly kept (`backup-home`).
- **Tools**: paru, fzf (Ctrl+R / Ctrl+T), zoxide (`z`), eza, bat, ripgrep, fd, git-delta,
  tmux, btop, tldr, plocate, restic, starship prompt, ssh-agent (keys added on first use).
- **Desktop helpers**: gammastep night light, udiskie USB auto-mount, drop-down terminal,
  CopyQ clipboard history, flameshot + region screenshot to clipboard.
- **Toolbox** (`packages/pacman.txt`, grouped): network diagnostics (dig, mtr, nmap, tcpdump,
  iperf3), hardware info, dev toolchains (go, rustup, clang, pnpm), linters,
  Kubernetes/cloud/IaC CLIs, podman + virt-manager, media and office apps, printing,
  password managers, Arch helpers (pkgfile command-not-found, rebuild-detector, downgrade,
  offline wiki `wiki-search`, timeshift).
- **Streaming client**: native Moonlight (`moonlight-qt`, keyboard grab works) with Intel
  VAAPI hardware decoding, frame pacing on, Wi-Fi power-save off to avoid stutter.
- **Streaming host**: Sunshine (`sunshine-bin`) runs as a user service, so another machine
  can stream this one with Moonlight. Its ports are open to private networks and the tailnet only.
- **Microphone in streams** (`netmic`): your mic shows up on the streamed host as "Network
  Mic", only while a stream runs; encrypted, ~30-50 ms. See [docs/netmic.md](docs/netmic.md).

## Keys

| Key | Action |
|---|---|
| `Super+Enter` / `Super+d` | terminal / app launcher |
| `` Super+` `` | drop-down terminal |
| `Super+Tab` | window switcher (hold Super, tap Tab, release) |
| `Super+p` / `Fn+F8` | display menu: extend, mirror, external only, laptop only, arandr |
| `Super+n` | night light on/off |
| `Super+Escape` | lock screen |
| `Super+Shift+Escape` | power menu (lock, suspend, log out, reboot, shut down) |
| `Super+Shift+s` / `Print` | region screenshot to clipboard / flameshot |
| `Super+c` / `Super+.` | calculator / emoji picker (rofi) |
| `Ctrl+Super+v` | clipboard history (CopyQ) |
| `Super+,` / `Super+Shift+,` | show last notification again / dismiss all |
| `Super+Ctrl+x` | click a window to kill it |
| `Ctrl+Shift+x` | pass all keys through to a Moonlight stream (same keys to leave) |
| `Ctrl+Shift+L` | i3 keybinding cheat sheet |
| `Ctrl+Shift+Alt+L` | toolbox cheat sheet: 200+ commands (Enter copies; `tb` in a terminal) |
| brightness keys | brightness with on-screen gauge (never below 5%) |
| media keys | play/pause, next, previous (playerctl) |

Private bindings (hosts, VPN toggles) live in `~/.config/i3/config.d/*.conf`, from the
personal overlay.

## The `station` command

`station` is the entry point to the repo from anywhere. It finds the repo through
`$STATION_REPO`, `$ARCH_STATION`, `~/.config/station/repo` (written by bootstrap), `~/arch-station` or
`~/Documents/system`.

| Command | What it does |
|---|---|
| `station` | list the commands and the repo path |
| `station stick` | wizard: build a new USB install stick, or refresh the repo on an existing one |
| `station capture` | copy this machine's config into the repo (then `git diff` and commit) |
| `station bootstrap [step…]` | run bootstrap: everything, or only the named steps (see [steps](#bootstrap-steps)) |
| `station secrets` | re-encrypt SSH keys, VPN configs and Moonlight pairing into `personal/secrets.tar.gpg` |
| `station verify` | check this machine matches the repo: packages, files, services, firewall (PASS/FAIL) |
| `station vm-test [verify\|clean] [--window] [--clean]` | full install + bootstrap + checks in a throwaway VM. `--window` shows it, `--clean` deletes everything afterwards, `clean` deletes now |
| `station ext fetch\|check\|list\|verify\|remove <name>` | [extensions](docs/extensions.md): fetch and lock the declared ones (`--file <list>` for a list in another repo), check the lock offline, list, verify, undo one |
| `station status` | `git status` and the last 5 commits |
| `station path` | print the repo path, e.g. `cd "$(station path)"` |
| `station docs` | read `docs/good-to-know.md` in the terminal |
| `station profiles` | list the machine profiles in `~/.config/station/profiles.conf` (one `name=/path/to/repo` per line) |
| `station -p <profile> <command>` | run a command against another profile's repo, e.g. `station -p desk stick` |
| `station vm-test open` | boot the VM of the last test again, to try it by hand |
| `station vm-test --luks` | the same test through the encrypted path the guided installer uses (types the disk passphrase at each VM boot) |
| `station drift` | `verify` without root and with a desktop notification; `station-verify.timer` runs it weekly |
| `station secure-boot status\|setup` | Secure Boot with your own keys (sbctl) and signed unified kernel images. Not tested on hardware yet |
| `station tpm-unlock enroll\|remove` | the TPM unlocks the disk at boot; the passphrase stays for recovery. Not tested on hardware yet |

## Desktop commands

Installed to `~/.local/bin` by the `dotfiles` step. Most are bound to keys; all can be run
from a terminal.

| Command | Usage |
|---|---|
| `backup-home` | `backup-home status`: last run, snapshot list, size. `backup-home now`: back up now. No argument: the timer's once-a-day run. Setup: [Backups](#backups) |
| `display-menu` | rofi menu for one external screen (`Super+p`). With nothing plugged in it only resets the laptop panel |
| `brightness-osd up\|down` | ±10% screen brightness with an on-screen gauge (the brightness keys) |
| `moonlight-stream <host> [app]` | start a Moonlight stream (app defaults to `Desktop`), bringing a VPN up first if configured. See [Moonlight](#moonlight) |
| `netmic` | microphone in Moonlight streams: `netmic` status, `start`/`stop <host>`, `logs`, `deploy <host>`. See [docs/netmic.md](docs/netmic.md) |
| `rofi-power` | power menu (`Super+Shift+Escape`) |
| `rofi-window-switch <mod>` | Alt-Tab style switcher (`Super+Tab`) |
| `screenshot-region` | freeze the screen, pick a region (mouse, or arrows + Ctrl), PNG to clipboard (`Super+Shift+s`) |
| `i3-cheatsheet` | i3 key reference window (`Ctrl+Shift+L`) |
| `toolbox-cheatsheet` | searchable command reference (`Ctrl+Shift+Alt+L`); `--dump` prints it |
| `getnf` | install more Nerd Fonts interactively |

## Shell shortcuts

From `~/.bashrc` (private ones go in `~/.bashrc.local`).

| Shortcut | What it does |
|---|---|
| `update` | = `station update`: Arch news since the last upgrade (asks before continuing), then repo + AUR (paru -Syu) + Flatpak; flags a needed reboot and `.pacnew` files |
| `cves` | installed packages with known vulnerabilities that have a fix available |
| `mic` | = `netmic`: is the mic being sent / received, here and on every host |
| `tb [words]` | fuzzy-search the toolbox cheat sheet; Enter copies the command |
| `cmd \| cpb` / `cpb` | copy a command's output to the clipboard / print the clipboard |
| `del <file>` | move to the trash instead of deleting (`trash-list`, `trash-restore`) |
| `killp <port>` | kill whatever is listening on a TCP port |
| `rmd <file.md>` | read a Markdown file in the terminal |
| `z <dir>` | jump to a directory you have visited (zoxide) |
| `Ctrl+R` / `Ctrl+T` | fuzzy history search / fuzzy file picker (fzf) |

## Repo scripts

Run from the repo root. Each script also explains itself in its header comment.

| Script | Usage |
|---|---|
| `bootstrap.sh [step…]` | turn a fresh i3 install into the station; re-runnable. Env: `TS_AUTHKEY=…` joins the tailnet without the browser step, `SECRETS_PASSFILE=…` for unattended runs |
| `tools/capture.sh` | copy every file in `home.list`, `system.list` and the personal lists from the machine into the repo; exports Moonlight settings, regenerates the cheat sheet, runs `check-clean.sh` |
| `tools/check-clean.sh [--staged]` | fail if anything git would commit contains keys, tokens, passwords, IPs, emails or words from `personal/denylist.txt` (the pre-commit hook runs `--staged`) |
| `tools/make-secrets.sh` | build `personal/secrets.tar.gpg` (AES256, passphrase only) from SSH keys, VPN configs and Moonlight pairing. Needs a real terminal and sudo |
| `tools/vm-verify.sh` | the checks behind `station verify`; exit code = number of failures |
| `tools/vm-test.sh [all\|bootstrap\|verify]` | the VM test behind `station vm-test` |
| `tools/vpn-split-tunnel.sh <conf> <cidr…>` | make an OpenVPN client config route only those networks through the tunnel (used by bootstrap's `vpn` step) |
| `tools/moonlight-settings.py export\|apply` | copy Moonlight stream settings between `Moonlight.conf` and `config/moonlight.ini`, without pairing data |
| `tools/render-cheatsheet.py` | regenerate `docs/cheatsheet.md` from the toolbox sheet |
| `install/make-stick.sh` | the USB wizard behind `station stick` |
| `sudo bash <stick>/update [latest]` | `install/update-stick.sh`: update an existing stick from the internet without a rebuild (repo, Ventoy, ISOs, boot menu). `latest` takes the newest releases, not the pinned ones |
| `install/diag.sh gpu\|save\|rescue` | on the live ISO: graphics cards and recommended driver; hardware report + installer log to the stick; boot logs of an installed system to the stick |
| `install/popos-setup.sh` | on a fresh Pop!_OS (gaming machine): Steam, Lutris, GameMode, MangoHud, Heroic, ProtonUp-Qt |
| `tools/lint.sh` | what CI runs: bash syntax, shellcheck, Python and JSON syntax, `check-clean.sh` |
| `tools/ext.sh` | the extensions behind `station ext` (with `tools/ext-lib.sh`, `tools/ext-apply.sh`) |
| `tools/ext-test.sh` | the extension engine in a sandbox, any Linux, no root (CI runs it) |
| `sudo install/prepare-stick.sh /dev/sdX` | non-interactive stick build: Ventoy + Arch ISO + Pop!_OS ISOs (`WITH_POPOS=both\|nvidia\|intel\|none`) (+ Ubuntu ISO) + repo. `REFRESH=1` only re-copies the repo |
| `sudo install/test-stick-in-vm.sh /dev/sdX` | boot the real stick in a VM window (read-only) before using it on hardware |
| `install/live-install.sh` | run on the Arch live ISO: pre-filled archinstall with disk choice and LUKS |
| `install/disk-layout.py <disk> luks\|plain` | print archinstall's disk layout for one disk (used by the two above) |

## Workflows

### Build a new machine from USB

1. **Make the stick** on this machine (as your user):
   ```bash
   station stick
   ```
   The wizard checks tools, offers to capture and commit this machine's config, rebuilds the
   encrypted secrets if they are older than your keys / VPN / Moonlight pairing, lists USB
   sticks (internal disks are never offered), then either **refreshes** an existing stick in
   seconds or does a **full build** (wipe, Ventoy, the pinned Arch ISO, optional Ubuntu
   ISO, repo + encrypted personal archive). It can boot the finished stick in a VM.
   Or run `claude` in the repo and type `/make-stick`.
2. **On the target machine** (F2: Secure Boot off, UEFI mode; F12: boot the stick). The stick's
   boot menu asks what the machine is for:

   | Entry | Result |
   |---|---|
   | **Dev machine** | Arch Linux + i3, this station: the steps below |
   | **Gaming machine** (NVIDIA, or Intel/AMD graphics) | Pop!_OS, its own installer. Afterwards, with the stick plugged in: `bash /media/$USER/ARCHSTATION/gaming` |

   Dev machine, at the root prompt:
   ```bash
   mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go
   ```
   The installer first asks what to do: install, copy the boot logs of an install that shows
   a black screen to the stick, or update the stick. For an install it asks for the network,
   hostname, time zone, keyboard, the graphics driver (only when an NVIDIA card is there), user name and
   password, the **disk** (type its name to confirm the wipe) and a **disk encryption
   passphrase** (asked at every boot; lose it and the data is gone). It shows a summary, and
   only then installs. It checks that the disk is encrypted, then offers to reboot. After every
   run, a hardware report and the installer's log are on the stick in `install-logs/`.
3. **First login** (i3 session): the station setup window opens by itself and runs
   `bootstrap.sh` (20-30 min; asks for sudo and the secrets passphrase). If it does not open:
   `bash ~/arch-station/install/first-boot.sh`. Log out and back in once, then `station verify`.

Full walkthrough and troubleshooting: [docs/usb-install.md](docs/usb-install.md).

### Update the stick without a rebuild

Plug the stick into any running Linux machine (or boot its Arch entry) and start the update
from the stick itself:

```bash
sudo bash /run/media/$USER/ARCHSTATION/update     # on the live ISO: bash /s/update
```

| Updated | How |
|---|---|
| the repo on the stick | fresh clone of its own origin and branch; `personal/` is kept |
| Ventoy | in place, the ISOs stay |
| Arch ISO | the version pinned in the updated repo; `update latest` takes the newest release |
| Pop!_OS and Ubuntu ISOs on the stick | the newest build |
| boot menu | rewritten |

`update check` shows the plan and changes nothing. `update --yes` skips the "Proceed?" question.
Every ISO is verified against its checksum, also one that is already there; a damaged one is
downloaded again. A download that stops resumes at the next run.

The update ends with a report, one line for each component, and a verdict on a rebuild:

| State | Meaning |
|---|---|
| `updated` / `current` | done, or already the target version |
| `skipped` | not possible now; the detail gives the reason (no network, no room, ISO partition locked) |
| `failed` | tried and failed; the old copy stays |
| `removed` | an old ISO was removed to make room and the new one did not arrive |
| `absent` | not on this stick (an ISO you did not include) |
| `not here` | `personal/` and the secrets archive: they come from your machine (`station stick` -> refresh) |
| `REBUILD` | only a new stick corrects it: unknown partition layout, a partition that is too small, a repo copy without a git origin |

Exit code: 0 all good, 1 something was not updated, 2 a rebuild is necessary. From the live ISO
booted from the same stick only the repo and the launchers are updated: Ventoy holds the ISO
partition while one of its ISOs runs, and the report says so.

`sudo tools/stick-test.sh` builds a stick on a disk image and runs this update on it (CI: `vm-test`).

### Bootstrap steps

`bootstrap.sh` runs these in order; each can be re-run alone (`station bootstrap dotfiles`).

| Step | What it does |
|---|---|
| `packages` | full upgrade + `packages/pacman.txt` |
| `aur` | `packages/aur.txt` (built with makepkg; installs paru) |
| `flatpak` | `packages/flatpak.txt` |
| `vscode` | `packages/vscode-extensions.txt` (VS Code extensions; `station capture` refreshes the list) |
| `dotfiles` | `home/` → `~` (files in `home.list`) |
| `system` | `system/` → `/` (files in `system.list`: power, firewall, Wi-Fi, touchpad) |
| `services` | enable units in `services.txt` (`user:` prefix = `systemctl --user`) |
| `desktop` | dark mode, fonts, terminal settings, SSH agent |
| `secrets` | decrypt `personal/secrets.tar.gpg` (asks for its passphrase); restores the overlay from it when the stick carried only the archive |
| `personal` | `personal/home` → `~`, `personal/system` → `/` |
| `vpn` | split-tunnel VPN configs (networks from `personal/config.env`) |
| `tailnet` | join the tailnet if `TAILNET_LOGIN_SERVER` is set |
| `extensions` | the locked [extensions](docs/extensions.md) of the overlay, in order; a refused one is skipped and reported |
| `finish` | summary |

Files that would be overwritten and differ are saved to
`~/.local/state/arch-station/backup-<time>/` first.

### On an existing Arch install

```bash
gh repo clone silviuiacobivfuture/workstation-wizard ~/arch-station
~/arch-station/bootstrap.sh
```

### Keep the repo in sync with the machine

The machine is the source of truth; the repo mirrors it.

```bash
station capture         # copy current config into the repo
git -C "$(station path)" diff
git -C "$(station path)" commit -am "…"   # pre-commit hook runs tools/check-clean.sh
git -C "$(station path)" push
```

- **New config file?** Add its path to `home.list` / `system.list`, or to
  `personal/home.list` if it is about you, then capture.
- **New package?** Add it to `packages/pacman.txt` (one per line), `aur.txt` or `flatpak.txt`.
- **New service?** Add it to `services.txt`.
- Enable the commit hook once per clone: `git config core.hooksPath tools/hooks` (bootstrap does it).

### Test without touching real hardware

| Command | What it tests | Time |
|---|---|---|
| `station verify` | this machine against the repo | seconds |
| `station vm-test` | the whole path in a VM: Arch ISO → `live-install.sh` → `bootstrap.sh` → checks → desktop screenshots | 40-90 min, ~4 GB download |
| `station vm-test verify` | re-run only the checks against the last VM | minutes |
| `station vm-test --window --clean` | the same, watched live in a window; you can use the installed desktop at the end, closing the window finishes and deletes everything | as above |
| `sudo install/test-stick-in-vm.sh /dev/sdX` | the real stick, booted in a VM window | as long as you click |

`vm-test` needs `qemu-base`, `edk2-ovmf` and KVM, no root. It uses a synthetic personal
overlay with dummy secrets, so no real keys or hosts enter the VM, and it installs without
disk encryption (nobody is at the console to type a passphrase). Work files live in
`~/.cache/arch-station-vmtest` and the ISO in `cache/` (`station vm-test clean` removes both).
Without `--window` the VM is invisible; once installed,
`ssh -i ~/.cache/arch-station-vmtest/id_test dev@vsock/3` gets a shell in it (over vsock, which the
VM's firewall does not filter).
`--window` needs `qemu-ui-gtk`; inside the VM the user is `dev`, password `vmtest`.

**Why it takes 40-90 minutes:** the VM is a separate computer with nothing installed, so it
downloads and installs everything itself, exactly like a new laptop would: the base system
via archinstall (~10-20 min), then bootstrap installs the full package list (~2-3 GB) and
compiles the AUR packages from source (~20-60 min). Your internet speed decides most of it.

### Personal overlay and secrets

Everything about *you* lives in `personal/` (gitignored), copied from `personal.example/`:

```
personal/
├── config.env       # TAILNET_LOGIN_SERVER=…, VPN_SPLIT_ROUTES="name=10.20.0.0/16,…"   # check-clean:ok
├── denylist.txt     # words check-clean.sh must never find in commits (names, hosts, IPs)
├── home.list home/  # personal files under ~ (private i3 bindings, .bashrc.local, .ssh/config, *.env)
├── system.list system/
├── services.txt     # personal units to enable (same format as services.txt)
├── extensions.txt   # extensions to apply (docs/extensions.md); station ext fetch writes
├── extensions.lock  #   the lock and extensions/<name>/ (their files, pinned by hash)
└── secrets.tar.gpg  # SSH keys, VPN configs, Moonlight pairing (station secrets)
```

`station secrets` seals the overlay inside `secrets.tar.gpg`, next to the keys. The stick then
carries that one encrypted file and nothing personal in clear; bootstrap's `secrets` step
restores the overlay on the new machine. Edit the overlay, then run `station secrets` again
before you build a stick (the stick build refuses a stale archive). A stick-built machine ends
up identical to the original while git only ever sees the generic part. Details: [personal.example/README.md](personal.example/README.md).

### Backups

`backup-home` snapshots `~` over SSH with rsync (caches, the rustup toolchain, `node_modules`
and the like excluded):

```
<BACKUP_DIR>/daily/2026-10-15   last 7 days
            /weekly/2026-W42    last 5 weeks
            /monthly/2026-10    last 12 months
            /latest → daily/…
```

Every snapshot is a plain folder; unchanged files are hard links, so they cost no extra space.
Restore by copying files back with `rsync` or `scp`.

**Setup** (once per machine; the file is personal, so the stick brings it along):

```bash
printf 'BACKUP_HOST=user@host\nBACKUP_DIR=/path/on/host\n' > ~/.config/backup-home.env
backup-home now                 # first run; SSH key login to the host must work unattended
```

`backup-home.timer` (enabled by bootstrap) checks hourly and backs up once a day. While the
host is unreachable (VPN down) it skips quietly; after 3 days without a backup it notifies.
Snapshots are not encrypted: pick a host where only you are root.

### Moonlight

- `moonlight-stream <host> [app]` starts a stream. With `~/.config/moonlight-stream.env`
  (personal) setting `VPN_SERVICE=` (and optionally `VPN_ENSURE=`), it brings the VPN up
  first and drops it again when the last stream closes, unless you had started it yourself.
  `MOONLIGHT_FLAGS=` there overrides the default flags (`--absolute-mouse
  --capture-system-keys never --display-mode windowed`).
- Stream settings (resolution, FPS, bitrate, frame pacing…) are captured into
  `config/moonlight.ini` and applied by bootstrap; pairing data never leaves the machine
  except inside the encrypted secrets.
- Tuning guide: [docs/moonlight-tuning.md](docs/moonlight-tuning.md).
- Microphone: `moonlight-stream` also sends your mic to the host for the length of the
  stream when the host is listed in `~/.config/netmic/hosts` (personal). A station is a
  netmic host out of the box. Setup and internals: [docs/netmic.md](docs/netmic.md).

## Layout

```
bootstrap.sh          # fresh archinstall i3 system -> the station (steps, re-runnable)
packages/             # pacman.txt, aur.txt, flatpak.txt, vscode-extensions.txt (one per line)
home.list  home/      # dotfiles under ~ (list + contents)
system.list  system/  # files under / (power, firewall, Wi-Fi, touchpad)
services.txt          # systemd units to enable ("user:" = --user)
config/               # moonlight.ini (stream settings, no pairing)
install/              # USB stick + installer: make-stick.sh, prepare-stick.sh, live-install.sh,
                      # disk-layout.py, archinstall.json, test-stick-in-vm.sh
tools/                # capture, check-clean, make-secrets, vm-test, vm-verify, vpn-split-tunnel,
                      # moonlight-settings, render-cheatsheet, hooks/pre-commit
docs/                 # good-to-know.md, cheatsheet.md (generated), usb-install.md, moonlight-tuning.md,
                      # extensions.md
examples/extensions/  # example extensions: hello (the test fixture), office-box
STATION_API           # the extension API version (docs/extensions.md); CHANGELOG.md says what changed
.claude/commands/     # /make-stick for Claude Code; CLAUDE.md = rules for agents in this repo
personal.example/     # template for the gitignored personal/ overlay
cache/                # downloaded ISOs (gitignored)
```

## Rules

- **Nothing personal is committed.** `tools/check-clean.sh` (pre-commit hook) blocks private
  keys, tokens, password assignments, IP addresses, email addresses and every word in
  `personal/denylist.txt`. Fix the content rather than bypassing the hook; a genuinely
  harmless line can carry the marker `check-clean:ok` (it does not cover denylist words).
- **Change the machine first, then capture.** Don't hand-edit files under `home/` or `system/`.
- **The toolbox cheat sheet** is edited in `~/.config/toolbox-cheatsheet/sheet.txt`;
  `docs/cheatsheet.md` is generated from it.

## Notes

- The install stick uses the Arch ISO and Ventoy versions pinned in `install/versions.env`
  (checksums in the repo). `station vm-test` runs the same ISO. Bump both there, test, then build.
- Every install adds a boot entry "Arch Linux (safe graphics)" (`nomodeset`): pick it when the
  screen stays black after the boot menu. Secure Boot must stay off (no signed boot chain).
- Tuned on a Dell Latitude 5421 (i5-11500H, Intel graphics). The power rules are generic;
  `pcie_aspm powersupersave` is safe on most laptops but is the first thing to revert if a
  device misbehaves (`system/etc/tmpfiles.d/pcie-aspm.conf`).
- Docker is installed but not enabled: `sudo systemctl start docker` when needed.
- The firewall uses its own `inet filter` table and never flushes the whole ruleset, so
  Tailscale's rules are left alone. SSH (`sshd` is enabled) and Sunshine are accepted from private
  address ranges and the tailnet; to open SSH to every network, move its line from the `trusted`
  chain to `input` in `system/etc/nftables.conf`.
- Battery charge limit (`system/etc/tmpfiles.d/battery-charge-limit.conf`): charges to 80%,
  resumes below 75%. For one full charge before a trip:
  `echo Standard | sudo tee /sys/class/power_supply/BAT0/charge_types` (the next boot restores the limit).
- Suspend is s2idle on this hardware (no S3): expect a few % battery per hour with the lid closed.
