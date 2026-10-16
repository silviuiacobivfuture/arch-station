# Good to know

The things about this station that are not obvious from the configs.
Commands: [cheatsheet.md](cheatsheet.md) (on screen: **Ctrl+Shift+Alt+L**, in a terminal: `tb`).
New machine: [usb-install.md](usb-install.md).

## Everyday

| | |
|---|---|
| **Update** | `update` (= `station update`): shows Arch news since the last upgrade, then upgrades repo + AUR + Flatpak and says if a reboot or a `.pacnew` merge is needed. Read the news; occasionally an update needs a manual step. |
| **After updates** | `sudo pacdiff` merges `.pacnew` config files, `checkrebuild` lists AUR packages to rebuild, `cves` lists packages with known vulnerabilities. |
| **Bad update** | `downgrade <pkg>` rolls back. If the new kernel won't boot, choose **linux-lts** in the boot menu. |
| **Unknown command** | type it anyway: bash says which package provides it (pkgfile). |
| **Deleting** | `del <file>` goes to the trash (`trash-restore` to undo). Plain `rm` asks first (`rm -i` alias). |
| **Find things** | `Ctrl+R` history, `Ctrl+T` files, `z <dir>` jump, `rg` contents, `fd` names, `locate` whole disk. |
| **Docs offline** | `tldr <cmd>` examples, `wiki-search <topic>` offline Arch Wiki, `man -k <word>`. |

## Keys worth remembering

| Keys | |
|---|---|
| `Ctrl+Shift+L` / `Ctrl+Shift+Alt+L` | i3 key cheat sheet / toolbox cheat sheet |
| `Super+d` / `Super+c` / `Super+.` | app launcher / calculator / emoji |
| `` Super+` `` | drop-down terminal |
| `Ctrl+Super+v` | clipboard history |
| `Super+,` | show the last notification again |
| `Super+n` | night light on/off (turn off for colour-accurate work or gaming) |
| `Super+Shift+Escape` / `Super+Escape` | power menu / lock |
| `Super+Shift+s` / `Print` | region screenshot to clipboard / flameshot |
| `Ctrl+Shift+x` | i3 passthrough: every key goes to the Moonlight stream |

## Power and battery

- **Profiles switch automatically**: unplugged = `power-saver`, plugged in = `balanced`
  (udev rule). `powerprofilesctl set performance` for a temporary boost.
- **Biggest savings**: screen brightness (keys, min 5%), Moonlight decoding in hardware
  (stats overlay `Ctrl+Alt+Shift+S` must say **VAAPI**), closing the browser while streaming.
- Screen blanks after 5 min idle, turns off after 10, and **locks** (xss-lock). Moonlight keeps
  it awake while streaming.
- **Lid closed = lock + suspend.** This hardware only has s2idle sleep: expect a few % battery
  per hour. Shut down for multi-day storage.
- `sudo powertop` shows what draws power right now.
- **Battery charges to 80%, resumes below 75%** (`/etc/tmpfiles.d/battery-charge-limit.conf`, also stored in the Dell BIOS). Need 100% for a trip: `echo Standard | sudo tee /sys/class/power_supply/BAT0/charge_types`; the next boot restores the limit.

## Security

- **Firewall** (nftables): everything inbound is dropped except replies, the tailnet, mDNS
  (Moonlight discovery) and DHCP. `sudo nft list chain inet filter input` shows it.
  `systemctl status nftables` says *inactive* even when working: it loads rules and exits.
  To run an SSH server, uncomment the port 22 line in `/etc/nftables.conf`
  (and in the repo: `system/etc/nftables.conf`).
- **VPNs are split-tunnelled**: only the networks listed in `VPN_SPLIT_ROUTES`
  (`personal/config.env`, e.g. `work=10.20.0.0/16`) go through the VPN; the browser and <!-- check-clean:ok -->
  everything else use the normal connection. Applied on install (bootstrap step `vpn`);
  re-apply after changing the list: `station bootstrap vpn`. Check:
  `ip route get <internal-ip>` should say `tun0`, `ip route get archlinux.org`'s address should not.
- **SSH keys** load into the agent on first use; passphrase asked once per session.
- **Docker is off** by default (no daemon, no open bridge): `sudo systemctl start docker`.
  Rootless alternative that needs nothing running: `podman`.
- **Secrets never go to git.** `personal/` is gitignored; the pre-commit hook blocks keys,
  tokens, IPs, emails and the words in `personal/denylist.txt`.

## The repo and this machine

| Command | |
|---|---|
| `station` | list everything below |
| `station capture` | copy this machine's config into the repo; then `git diff`, commit, push |
| `station verify` | check this machine matches the repo |
| `station bootstrap <step>` | re-apply part of the setup |
| `station secrets` | rebuild the encrypted SSH/VPN/Moonlight-pairing archive |
| `station stick` | build or refresh the USB install stick |

**Where things live:**
- Generic config is in the repo: `home/` (dotfiles), `system/` (files under `/`), `packages/`, `services.txt`.
- Personal config is in `personal/` (never committed). It hooks in through:
  - `~/.config/i3/config.d/*.conf` for private key bindings,
  - `~/.bashrc.local` for private aliases,
  - `~/.gitconfig` for your git identity.
- To add a new config file: put its path in `home.list` (or `personal/home.list`), then `station capture`.
- Bootstrap backs up files it replaces to `~/.local/state/arch-station/backup-*`.

## Moonlight

- Stream settings are in the repo (`config/moonlight.ini`), the pairing (client certificate,
  paired hosts) only in the encrypted secrets: a rebuilt machine needs no re-pairing.
- In-stream: `Ctrl+Alt+Shift+` **S** stats, **Q** quit, **Z** release mouse/keyboard, **X**
  fullscreen, **V** paste clipboard as typing.
- **Shared VPN across streams**: launch streams through `moonlight-stream <host>` (your
  personal launch scripts do). The VPN set in `~/.config/moonlight-stream.env` comes up with
  the first stream and goes down only when the **last** Moonlight window closes; a VPN you
  switched on yourself is never dropped.
- **Streams start in desktop mode**: absolute mouse, system keys not captured, windowed, so
  i3 shortcuts keep working on the laptop. Per host, a launcher can pass its own:
  `exec env MOONLIGHT_FLAGS="--display-mode windowed" moonlight-stream <host>` (game mouse,
  keys to the host) or `--capture-system-keys fullscreen` (keys go remote only in fullscreen).
  A value in `~/.config/moonlight-stream.env` would override every launcher.
- Wi-Fi power saving is off on purpose (it causes stutter). `mtr <host>` shows where lag comes from.
- Lag or stutter: [moonlight-tuning.md](moonlight-tuning.md) has the diagnosis steps and the settings that help.

## When something breaks

| Symptom | Try |
|---|---|
| Desktop frozen | `Ctrl+Alt+F2` text console, log in, `journalctl -b -p err`; `Super+Ctrl+x` then click kills one window |
| i3 acting up | `Super+Shift+c` reload, `Super+Shift+r` restart (windows stay) |
| Something failed at boot | `systemctl --failed`, `journalctl -b -u <unit>` |
| After a crash | `journalctl -b -1 -p err` (previous boot) |
| No network | `nmtui`; `ip -br a`; `dig archlinux.org`; `mtr archlinux.org` |
| Disk full | `ncdu /`, `paccache -rk1`, `docker system prune` (if used) |
| Monitor layout wrong | `autorandr --change`, or `arandr` then `autorandr --save <name>` |
| Need a snapshot before a risky change | `sudo timeshift --create` |
