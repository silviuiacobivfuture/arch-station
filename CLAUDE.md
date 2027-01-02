# arch-station

This repo rebuilds an Arch Linux + i3 workstation: packages, dotfiles, system tuning and services,
installed from a USB stick. The user's own machine is the source of truth. The repo mirrors it.

## Layout
- `home.list` + `home/`: files under `~`. `system.list` + `system/`: files under `/`.
- `packages/{pacman,aur,flatpak}.txt`: **one package per line**; bootstrap reads the first word of each line.
- `services.txt`: units to enable; a `user:` prefix means a `--user` unit.
- `bootstrap.sh`: re-runnable steps. `install/`: USB stick and archinstall; `install/versions.env`
  pins the Arch ISO and Ventoy (one download path: `install/iso.sh`); `install/stick-lib.sh` is shared by the
  stick builder and the stick updater (`install/update-stick.sh`). `tools/`: capture, check-clean, secrets, VM test.
- Before a push run `tools/lint.sh` (CI runs the same: `.github/workflows/check.yml`).
- Extensions (`docs/extensions.md`): `tools/ext.sh` (+ `ext-lib.sh`, `ext-apply.sh`), step `extensions`,
  `examples/extensions/`. `STATION_API` is their contract: a change that breaks it raises it and
  gets a migration note in `CHANGELOG.md`. No extension for a person or a company is ever tracked.
- `config/moonlight.ini`: Moonlight stream settings only. `docs/`: user-facing guides.
- `docs/cheatsheet.md` is generated from `home/.config/toolbox-cheatsheet/sheet.txt` by
  `tools/render-cheatsheet.py`. Edit the sheet, not the generated file.

## Rules
- **Nothing personal is ever committed.**
  - What counts as personal: names, emails, hosts, IPs, VPN names, keys, tokens, Moonlight pairing.
  - Where it goes: `personal/` (gitignored) and `personal/secrets.tar.gpg` (encrypted).
  - How generic config pulls it in: `~/.config/i3/config.d/*.conf`, `~/.bashrc.local`, `~/.gitconfig`.
- The pre-commit hook (`tools/check-clean.sh`) blocks keys, tokens, IPs, emails and the words in
  `personal/denylist.txt`. Fix the content; don't bypass the hook. Mark a genuinely harmless line
  with `check-clean:ok` (that marker does not apply to denylist words).
- **Workflow:**
  1. Change the live machine first.
  2. Run `tools/capture.sh`.
  3. Review `git diff`, then commit.

  New config files go into `home.list` / `system.list`, or into `personal/home.list` if they are about the user.
- Don't put a stray `nftables.service.d` drop-in back. The stock unit is oneshot without
  RemainAfterExit, so an ExecStop there runs right after start and wipes the rules.
- Commands needing sudo or a passphrase (`make-secrets.sh`, `prepare-stick.sh`, `bootstrap.sh`):
  hand them to the user to run with `!`.

## Testing
- `tools/vm-verify.sh` (`station verify`): checks a machine against the repo.
- `tools/vm-test.sh`: full install, bootstrap and verify in a VM, using a synthetic personal overlay.
- `tools/ext-test.sh`: the extension engine in a sandbox (no root, any Linux); CI runs it.
- `bash -n` every script you touch.
