---
description: Build or refresh the arch-station USB install stick, guided
---

Build (or refresh) the bootable arch-station USB stick for the user. The scripted path is
`install/prepare-stick.sh`; the interactive wizard `install/make-stick.sh` does the same for a
human at a terminal. You cannot answer interactive prompts or type passwords, so: do the
read-only checks yourself, ask the user each decision, and hand them the exact privileged
commands to run with the `!` prefix.

1. **Tools.** Check `sgdisk`, `mkfs.vfat`, `partprobe`, `curl` exist. If any are missing, give
   the user `! sudo pacman -S --needed gptfdisk dosfstools parted curl`.

2. **Repo.** `git fetch` and `git status -sb`. If behind, offer `git pull --ff-only`. Run
   `tools/capture.sh` and show `git status --short`. If there are changes, show a short
   summary and ask whether to commit and push them. Everything in the working tree goes onto
   the stick either way.

3. **Secrets.** If `personal/` exists, check `personal/secrets.tar.gpg`:
   - It is stale when any of these is newer than it: `~/.ssh/*`,
     `~/.var/app/com.moonlight_stream.Moonlight/config/Moonlight Game Streaming Project/Moonlight.conf`,
     or files under `/etc/openvpn/client`.
   - If it is stale or missing, tell the user and give them `! station secrets`. It asks for
     sudo and a passphrase they must remember for the install.
   - Never read, decrypt or print the secrets yourself.

4. **Stick.** List candidates with `lsblk -dpno NAME,TRAN,SIZE,MODEL`, keeping only
   `TRAN=usb`. Never offer an internal disk.
   - Show each stick with its size and model.
   - Mark sticks that already have an `ARCHSTATION` partition (`lsblk -lnpo NAME,LABEL <dev>`).
   - With several sticks, ask which one. With none, stop and ask the user to plug one in.

5. **Mode.** Ask the user, with AskUserQuestion:
   - *Refresh*: only for sticks that already have ARCHSTATION. Re-copies the repo; no wipe,
     takes seconds.
   - *Full build*: wipes the stick and installs Ventoy, the latest Arch ISO and the repo.
   - For a full build, also ask about the Ubuntu ISO (default no, +6 GB).

6. **Confirm.** Before a full build, restate plainly that the whole stick is erased: device
   path, size and model. Proceed only on an explicit yes.

7. **Run.** Give the user the one command to run, since sudo needs their password:
   - refresh: `! sudo env REFRESH=1 ~/Documents/system/install/prepare-stick.sh /dev/sdX`
   - full: `! sudo env SKIP_UBUNTU=1 CONFIRMED_DEV=sdX ~/Documents/system/install/prepare-stick.sh /dev/sdX`

   Use the repo's real path (`station path`). Use `SKIP_UBUNTU=0` if they wanted Ubuntu.

8. **Check.** After they report it finished:
   - `lsblk -o NAME,SIZE,FSTYPE,LABEL <dev>` should show the Ventoy partitions and ARCHSTATION.
   - Ask them to run `! sudo mount -o ro /dev/disk/by-label/ARCHSTATION /mnt && ls /mnt/arch-station && sudo umount /mnt`.
   - Confirm `bootstrap.sh`, `install/live-install.sh` and, if they have one, `personal/` are
     on the stick.

9. **Finish.**
   - Point them to `docs/usb-install.md` for the target-machine steps.
   - Offer an optional VM boot test: `! sudo install/test-stick-in-vm.sh /dev/sdX`.
