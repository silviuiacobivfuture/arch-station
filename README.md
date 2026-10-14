# arch-station

Arch Linux + i3 workstation, as code. One repo rebuilds the whole station (packages,
dotfiles, system tuning, services) on a fresh machine, from a bootable USB stick.

The repo is **generic**: it holds no names, hosts, IPs, keys or VPN configs. Those live in a
gitignored `personal/` overlay that travels on the USB stick next to the repo. See
[personal.example/README.md](personal.example/README.md).

**Docs:** [good to know](docs/good-to-know.md) · [toolbox cheat sheet](docs/cheatsheet.md) ·
[install from USB](docs/usb-install.md). On the machine: `station` lists the repo commands.

## What you get

- **i3** with a quiet night theme (Space Mono Nerd Font, muted greys + one teal accent),
  py3status bar, picom, rofi launcher, dunst notifications, aurora contour wallpaper.
- **Laptop power tuning**: power-saver profile on battery / balanced on AC (udev),
  PCIe ASPM `powersupersave`, screen blank after 5 min / off after 10, brightness gauge.
- **Security & maintenance**: nftables firewall (inbound closed except replies, tailnet,
  mDNS, DHCP), `linux-lts` fallback kernel, weekly pacman cache cleanup, `arch-audit`.
- **Tools**: paru, fzf (Ctrl+R / Ctrl+T), zoxide (`z`), eza, bat, ripgrep, fd, git-delta,
  tmux, btop, tldr, plocate, restic, starship prompt, ssh-agent (keys added on first use).
- **Desktop helpers**: gammastep night light, udiskie USB auto-mount, autotiling,
  drop-down terminal, CopyQ clipboard history, flameshot + region screenshot to clipboard.
- **Toolbox** (`packages/pacman.txt`, grouped): network diagnostics (dig, mtr, nmap, tcpdump,
  iperf3), hardware info, firmware updates (fwupd), dev toolchains (go, rustup, clang, pnpm),
  linters, Kubernetes/cloud/IaC CLIs, podman + virt-manager, media and office apps, printing,
  password managers, Arch helpers (pkgfile command-not-found, rebuild-detector, downgrade,
  offline wiki `wiki-search`, timeshift).
- **Streaming client**: native Moonlight (`moonlight-qt`: keyboard grab works) with Intel VAAPI hardware decoding, Wi-Fi
  power-save off to avoid stutter.

| Key | Action |
|---|---|
| `Super+Enter` / `Super+d` | terminal / app launcher |
| `` Super+` `` | drop-down terminal |
| `Super+n` | night light on/off |
| `Super+Escape` | lock screen |
| `Super+Tab` | window switcher |
| `Super+Shift+s` / `Print` | region screenshot to clipboard / flameshot |
| `Ctrl+Shift+x` | pass all keys through to a Moonlight stream |
| `Ctrl+Shift+L` | i3 keybinding cheat sheet |
| `Ctrl+Shift+Alt+L` | toolbox cheat sheet: 160+ commands for the shell, Arch, system, network, dev, cloud, media, Moonlight (Enter copies; `tb` in a terminal) |
| brightness keys | brightness with on-screen gauge (never below 5%) |
| `Super+c` / `Super+.` | calculator / emoji picker (rofi) |
| `Ctrl+Super+v` | clipboard history (CopyQ) |
| `Super+,` / `Super+Shift+,` | show last notification again / dismiss all |
| `Super+Shift+Escape` | power menu (lock, suspend, log out, reboot, shut down) |
| `Super+Ctrl+x` | click a window to kill it |
| media keys | play/pause, next, previous (playerctl) |

## Layout

```
bootstrap.sh          # fresh archinstall i3 system -> the station (steps, re-runnable)
packages/             # pacman.txt, aur.txt, flatpak.txt
home.list  home/      # dotfiles under ~ (list + contents)
system.list  system/  # files under / (power, firewall, Wi-Fi)
services.txt          # systemd units to enable ("user:" = --user)
install/              # USB stick: make-stick.sh (wizard), prepare-stick.sh, live-install.sh, archinstall.json, test-stick-in-vm.sh
tools/                # capture.sh, check-clean.sh, make-secrets.sh, vm-test.sh, hooks/pre-commit
docs/                 # good-to-know.md, cheatsheet.md (generated), usb-install.md
.claude/commands/     # /make-stick for Claude Code; CLAUDE.md = rules for agents in this repo
personal.example/     # template for the gitignored personal/ overlay
```

## Build a new machine from USB

Plug in a stick and run the wizard (as your user):

```bash
install/make-stick.sh
```

It checks the tools, offers to capture this machine's config and pull/commit the repo, warns
when your encrypted secrets are older than your keys / VPN / Moonlight pairing (and rebuilds
them), lists USB sticks, then either **refreshes** an existing arch-station stick in seconds or
does a **full build** (wipe, Ventoy, sha256-verified latest Arch ISO, optional Ubuntu ISO, repo +
personal overlay), checks what landed on the stick and can boot it in a VM.

Or let Claude Code drive it: run `claude` in the repo and type `/make-stick`. It does the
checks, asks the decisions, and hands you the sudo commands to run.

Full walkthrough including the target machine and troubleshooting: [docs/usb-install.md](docs/usb-install.md).

Manual equivalent: `tools/make-secrets.sh`, then `sudo install/prepare-stick.sh /dev/sdX`
(`REFRESH=1` to only update the repo on it), optionally `sudo install/test-stick-in-vm.sh /dev/sdX`.

On the target machine (Secure Boot off, boot the stick in UEFI mode, pick the Arch ISO):

```bash
iwctl                                     # Wi-Fi: station wlan0 connect <SSID>
mkdir -p /root/usb && mount -o ro /dev/disk/by-label/ARCHSTATION /root/usb
bash /root/usb/arch-station/install/live-install.sh
```

It asks for a hostname and password, then opens archinstall pre-filled. Pick the disk
(best-effort layout, ext4) and Install. Reboot into i3, then:

```bash
nmtui                          # Wi-Fi
~/arch-station/bootstrap.sh    # ~10-20 min; asks for the secrets passphrase if present
```

Log out and back in once. Single steps can be re-run:
`./bootstrap.sh dotfiles`, `./bootstrap.sh services`, ... Steps:
`packages aur flatpak dotfiles system services desktop personal secrets vpn tailnet finish`.

## On an existing Arch install

```bash
gh repo clone ivfuture/arch-station ~/arch-station
~/arch-station/bootstrap.sh
```

Files that would be overwritten and differ are saved to
`~/.local/state/arch-station/backup-<time>/` first.

## Keeping the repo in sync with the machine

```bash
tools/capture.sh        # copy current config (home.list, system.list, personal lists) into the repo
git diff                # review
git commit -am "..."    # pre-commit hook runs tools/check-clean.sh
```

New config file? Add its path to `home.list` / `system.list` (or `personal/home.list` if it
is about you), then capture.

`tools/check-clean.sh` blocks commits containing private keys, tokens, password
assignments, IP addresses, email addresses, or any word in `personal/denylist.txt`.
Enable the hook once per clone: `git config core.hooksPath tools/hooks` (bootstrap does it).

## Notes

- Tuned on a Dell Latitude 5421 (i5-11500H, Intel graphics). The power rules are generic;
  `pcie_aspm powersupersave` is safe on most laptops but is the first thing to revert if a
  device misbehaves (`system/etc/tmpfiles.d/pcie-aspm.conf`).
- Docker is installed but not enabled: `sudo systemctl start docker` when needed.
- The firewall uses its own `inet filter` table and never flushes the whole ruleset, so
  Tailscale's rules are left alone. To accept SSH, uncomment the line in `system/etc/nftables.conf`.
- Suspend is s2idle on this hardware (no S3): expect a few % battery per hour with the lid closed.
