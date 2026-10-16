# Install a new machine from USB

From a blank laptop to this exact station in about 45 minutes: 10 to build the stick,
10 for the base install, 20 to 30 for `bootstrap.sh`.

## What ends up on the stick

| Partition | Contents |
|---|---|
| Ventoy (exFAT, most of the stick) | latest Arch ISO (sha256-verified), optional Ubuntu 24.04 ISO for rescue |
| `ARCHSTATION` (FAT32, 256 MB) | this repo, **including** your gitignored `personal/` overlay and `secrets.tar.gpg` |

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
2. **Ventoy menu**: pick `archlinux-*.iso`, then the default boot entry.
3. **Wi-Fi** (skip on Ethernet):
   ```
   iwctl
   station wlan0 connect <SSID>
   exit
   ```
4. **Run the installer**:
   ```
   mkdir -p /root/usb && mount -o ro /dev/disk/by-label/ARCHSTATION /root/usb
   bash /root/usb/arch-station/install/live-install.sh
   ```
   It asks for:
   - a **hostname** (default `arch-station`),
   - a **password** (user `dev`, sudo; root gets the same),
   - the **disk** (internal drives only; type its name to confirm the wipe),
   - a **disk encryption passphrase** (at least 8 characters). You type it at every boot,
     before login. **If you lose it, the data is gone**: keep it in your password manager.

   archinstall then opens with everything pre-filled: i3, lightdm, NetworkManager, PipeWire,
   Bluetooth, power-profiles-daemon, systemd-boot, `linux` + `linux-lts`, zram,
   Europe/Bucharest, US keyboard, and the disk: EFI `/boot` + ext4 `/` inside LUKS2.
5. **In archinstall** just choose *Install*. **The whole drive is wiped.** No dual boot.
   Afterwards the script checks the root partition really is LUKS-encrypted and warns if not.
6. When it finishes: `reboot`, remove the stick. Each boot now stops at
   `Enter passphrase for /dev/...` before the login screen.

## 3. First login

Log in as `dev` (session: i3), `Super+Enter` for a terminal:

```bash
nmtui                          # Wi-Fi, if needed
~/arch-station/bootstrap.sh    # 20-30 min
```

Bootstrap asks for your sudo password and the **secrets passphrase**, and, if your
`personal/config.env` sets a tailnet server, prints a URL to approve the node
(or pass `TS_AUTHKEY=...`). Then log out and back in once. Check the result:

```bash
station verify       # every package, file, service and the firewall, PASS/FAIL
```

Any step can be re-run alone: `station bootstrap dotfiles`, `station bootstrap services`, ...
Steps: `packages aur flatpak vscode dotfiles system services desktop personal secrets vpn tailnet finish`.

## Troubleshooting

| Problem | Fix |
|---|---|
| Stick not in the boot menu | Secure Boot off, UEFI mode (not Legacy/CSM); try another USB port |
| `Not booted in UEFI mode` from live-install | reboot, pick the stick's **UEFI** entry in F12 |
| `No internet` | `iwctl` as above; `ping archlinux.org`; on captive Wi-Fi use a phone hotspot |
| `/dev/disk/by-label/ARCHSTATION` missing | `lsblk -f` and mount the small FAT32 partition by name, e.g. `/dev/sdb3` |
| Wrong passphrase at boot | it re-asks; Caps Lock and the keyboard layout are US at that point |
| archinstall fails on the disk | re-run `live-install.sh`; pick the internal drive (`nvme0n1`), never the stick |
| bootstrap fails mid-way | fix the cause (often network), re-run the same command: every step is safe to repeat |
| wrong secrets passphrase | `station bootstrap secrets` to retry just that step |
| new kernel won't boot | at the boot menu pick **Arch Linux (linux-lts)**, then `downgrade linux` |

## Test the whole path without a spare laptop

```bash
station vm-test      # boots the Arch ISO in a VM, runs live-install unattended, full bootstrap, verify, screenshots
```

Needs `qemu-base` + `edk2-ovmf` (in the package list), about 40-90 minutes and 4 GB of downloads.
Uses a synthetic personal overlay, so no real keys go into the VM.
