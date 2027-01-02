# Install a new machine from USB

From a blank machine (64 GB+ drive) to this exact station in about 45 minutes: 10 to build the stick,
10 for the base install, 20 to 30 for `bootstrap.sh`.

## What ends up on the stick

| Partition | Contents |
|---|---|
| Ventoy (exFAT, most of the stick) | the Arch ISO pinned in `install/versions.env` (checksum in the repo), the newest Pop!_OS ISOs (NVIDIA and Intel/AMD; checksum from Pop!_OS's build service), optional Ubuntu 24.04 ISO for rescue. The boot menu names them by purpose: **Dev machine** (Arch), **Gaming machine** (Pop!_OS) |
| `ARCHSTATION` (FAT32, 256 MB) | `go`, `update`, `gaming` (the three launchers), `install-logs/` (written by the installer), this repo and `personal/secrets.tar.gpg`. The archive is encrypted and holds your keys **and** your `personal/` overlay, so nothing personal is on the stick in clear |

The Arch ISO boots through Ventoy; the live system then mounts `ARCHSTATION` to get the repo
(Ventoy locks its own partition while an ISO from it is running, hence the separate one).

## 1. Build the stick (on any machine that has the repo)

```bash
station stick          # same as: install/make-stick.sh
```

The wizard, step by step:

1. **Tools**: installs `gptfdisk`, `dosfstools`, `parted` if missing.
2. **Repo**: pulls if GitHub is ahead, offers `station capture` so the stick gets this
   machine's latest config, offers to commit and push.
3. **Secrets**: checks `personal/secrets.tar.gpg` exists and is newer than your SSH keys,
   VPN configs and Moonlight pairing; offers to rebuild it (sudo + a passphrase you choose:
   **remember it**, the install asks for it).
4. **Stick**: lists USB devices only (internal disks are never offered), marks sticks that
   are already arch-station sticks.
5. **Mode**: *refresh* (existing stick: re-copy the repo, seconds, no wipe) or *full build*
   (wipe, Ventoy, ISO download). Ubuntu ISO is optional.
6. **Confirm**: a wipe needs the device name typed in.
7. **Build + check**: verifies the installer, bootstrap, package lists and personal overlay
   are on the stick; can boot the stick in a VM (`qemu`) as a final test.

Without the wizard: `tools/make-secrets.sh`, then `sudo install/prepare-stick.sh /dev/sdX`
(`REFRESH=1` for a refresh), optionally `sudo install/test-stick-in-vm.sh /dev/sdX`.

## 2. Install on the target machine

1. **Firmware** (F2 on Dell): Secure Boot **off**, boot mode **UEFI**. F12 = one-time boot
   menu, pick the USB stick.
2. **Ventoy menu**: pick `archlinux-*.iso` (the tip under it shows the next command), then
   the default boot entry.
3. **Start the guided installer** at the `root@archiso` prompt:
   ```
   mount -m -o ro LABEL=ARCHSTATION /s && bash /s/go
   ```
   Full-screen dialogs (whiptail) walk through every step; Esc goes back, nothing touches
   a disk before the summary:
   1. **Network**: if offline, scans Wi-Fi and lets you pick a network and type its password
      (hidden networks too), or retry after plugging in a cable, or drop to a shell.
   2. **Machine**: hostname (default `arch-station`), time zone, keyboard layout.
   3. **User**: user name (default `dev`) and password (sudo; root gets the same).
   4. **Disk**: internal drives only, with size, model and what's on them now; erasing needs
      a yes *and* the drive name typed in.
   5. **Encryption passphrase** (8+ characters), with a loud warning: you type it at every boot,
      before login, at the machine's own keyboard. **Lose it and the data is gone.**
   6. **Summary**: everything in one screen. *Install* or *Quit*.
   7. **Install**: archinstall runs unattended with: i3, lightdm, NetworkManager, PipeWire,
      Bluetooth, power-profiles-daemon, systemd-boot, `linux` + `linux-lts`, zram,
      your time zone and keyboard, and the disk: EFI `/boot` + ext4 `/` inside LUKS2.
      **The whole drive is wiped.** No dual boot. Afterwards it checks the root partition
      really is LUKS-encrypted, adds a *safe graphics* boot entry, copies the repo to
      `~/arch-station`, and offers *Reboot now*.
4. Remove the stick when the screen goes dark. Each boot now stops at
   `Enter passphrase for /dev/...` before the login screen.

The plain prompt version is still there: `bash /s/arch-station/install/live-install.sh`.

## 3. First login

Log in as your user (session: i3). A **station setup** window opens by itself
(`install/first-boot.sh`, started once from `~/.xprofile`):

1. If offline, it opens `nmtui` to pick a Wi-Fi network.
2. It runs `~/arch-station/bootstrap.sh` (20-30 min) with a log in `~/arch-station-setup.log`.
3. Done: it removes its auto-start and offers to log out so i3, fonts and groups apply.
   Failed: it says so; it opens again at the next login, or run
   `bash ~/arch-station/install/first-boot.sh`.

Bootstrap asks for your sudo password and the **secrets passphrase**, and, if your
`personal/config.env` sets a tailnet server, prints a URL to approve the node
(or pass `TS_AUTHKEY=...`). Check the result:

```bash
station verify       # every package, file, service and the firewall, PASS/FAIL
```

Any step can be re-run alone: `station bootstrap dotfiles`, `station bootstrap services`, ...
Steps: `packages aur flatpak vscode dotfiles system services desktop secrets personal vpn tailnet finish`.

## Black screen after the install: where it stops tells the cause

| What you see after the restart | Cause | Fix |
|---|---|---|
| No maker logo, nothing at all | the machine, not the install | power off fully (hold the button 10 s), start again |
| Logo, then black or "no boot device", no boot menu | Secure Boot is ON (the firmware refuses the boot loader), or the firmware lost its boot entry | firmware (F2 on Dell): Secure Boot OFF. The installer now stops when it is ON, and it adds the fallback boot loader |
| Boot menu shows, then black before the passphrase question | the graphics driver fails at kernel mode-setting (NVIDIA on the open driver, a very new Intel or AMD chip) | pick **Arch Linux (safe graphics ...)**: it starts a text console. NVIDIA: install with the NVIDIA driver choice. New chip: pick the `linux` entry, not `linux-lts` |
| Passphrase accepted, then black, no login screen | the login screen (LightDM) or Xorg fails | `Ctrl+Alt+F2`, log in, `systemctl status lightdm`; or the safe graphics entry |
| The installer did not list your drive, or listed only a second drive | storage mode RAID (Intel RST/VMD), the Dell factory setting | firmware: Storage -> AHCI/NVMe. The installer now explains it |

In every case the proof is in the logs: boot the stick, `bash /s/go`, choose **copy its boot
logs to the stick**, and read `install-logs/<time>-rescue/summary.txt`.

## Troubleshooting

| Problem | Fix |
|---|---|
| Stick not in the boot menu | Secure Boot off, UEFI mode (not Legacy/CSM); try another USB port |
| `Not booted in UEFI mode` from the installer | reboot, pick the stick's **UEFI** entry in F12 |
| Wi-Fi network not listed / won't connect | *Try again*, or *[hidden]* and type the name; on captive Wi-Fi use a phone hotspot or a cable; *Open a shell* for `iwctl` by hand |
| `LABEL=ARCHSTATION` mount fails | `lsblk -f` and mount the small FAT32 partition by name: `mount -m -o ro /dev/sdb3 /s` |
| Black screen after the reboot, no passphrase prompt | restart; in the boot menu pick **Arch Linux (safe graphics ...)**. If the prompt then shows, the graphics driver is the cause: after login run `lspci -k \| grep -A3 -E 'VGA\|3D'` and install the right driver (NVIDIA cards: `nvidia-open`) |
| Black screen, and "safe graphics" does not help | boot the stick, `bash /s/go`, choose **copy its boot logs to the stick**. It unlocks the installed system, copies the last 3 boots' logs to `install-logs/` on the stick and prints the graphics and login errors |
| The install itself failed | the installer's log and a hardware report are on the stick: `install-logs/<time>-failed-<host>/` |
| Passphrase accepted, then a black screen with no login | `Ctrl+Alt+F2`, log in, `systemctl status lightdm`; `sudo systemctl restart lightdm` |
| Wrong passphrase at boot | it re-asks; check Caps Lock. The layout is the one chosen in the installer |
| archinstall fails on the disk | `bash /s/go` again; pick the internal drive (`nvme0n1`), never the stick |
| Setup window didn't open after login | `bash ~/arch-station/install/first-boot.sh` in a terminal (Super+Enter) |
| bootstrap fails mid-way | fix the cause (often network), re-run the same command: it continues from the step that failed (`bootstrap.sh --fresh` starts over) |
| wrong secrets passphrase | `station bootstrap secrets` to retry just that step |
| new kernel won't boot | at the boot menu pick **Arch Linux (linux-lts)**, then `downgrade linux` |

## Test the whole path without a spare laptop

```bash
station vm-test      # boots the Arch ISO in a VM, runs live-install unattended, full bootstrap, verify, screenshots
```

Needs `qemu-base` + `edk2-ovmf` (in the package list), about 40-90 minutes and 4 GB of downloads.
Uses a synthetic personal overlay, so no real keys go into the VM.
