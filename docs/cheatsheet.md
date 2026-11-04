# Toolbox cheat sheet

Same content as the on-screen sheet (**Ctrl+Shift+Alt+L**) and `tb` in a terminal.
Generated from [`home/.config/toolbox-cheatsheet/sheet.txt`](../home/.config/toolbox-cheatsheet/sheet.txt); edit that file, not this one.
`<angle>` parts are placeholders.

[This station](#this-station) · [Shell: bash, fzf, zoxide](#shell-bash-fzf-zoxide) · [Files and search](#files-and-search) · [Packages (Arch)](#packages-arch) · [System and services](#system-and-services) · [Power and laptop](#power-and-laptop) · [Network](#network) · [Git and dev](#git-and-dev) · [Containers, Kubernetes, cloud](#containers-kubernetes-cloud) · [Secrets and security](#secrets-and-security) · [Media and documents](#media-and-documents) · [Moonlight](#moonlight) · [tmux (prefix = Ctrl+b)](#tmux-prefix--ctrlb) · [When something breaks](#when-something-breaks)

## This station

| Command / keys | What it does |
|---|---|
| `update` | = station update: Arch news since the last upgrade, then paru -Syu + flatpak; flags reboot / .pacnew |
| `cves` | installed packages with known security issues |
| `station capture` | copy this machine's config into the repo (then git diff / commit) |
| `station bootstrap <step>` | re-apply one step: packages aur flatpak vscode dotfiles system services desktop personal secrets vpn |
| `station stick` | wizard: build or refresh the USB install stick |
| `station vm-test` | full install + bootstrap + checks in a throwaway VM |
| `station secrets` | re-encrypt SSH keys, VPN configs, Moonlight pairing for the stick |
| `station verify` | check this machine matches the repo (packages, files, services, firewall) |
| `station docs` | read the good-to-know guide in the terminal |
| `station` | list all station commands |
| `del <file>` | move to trash instead of deleting (trash-list, trash-restore, trash-empty) |
| `<cmd> \| cpb / cpb` | copy output to the clipboard / print the clipboard |
| `backup-home status / now` | daily snapshots of ~ (7 daily, 5 weekly, 12 monthly) to the backup host |
| `Super+n` | night light on/off (gammastep) |
| `Super+`` | drop-down terminal |
| `Super+Shift+Escape` | power menu: lock, suspend, log out, reboot, shut down |
| `Ctrl+Shift+L` | i3 keybinding cheat sheet |
| `Ctrl+Shift+Alt+L` | this cheat sheet |

## Shell: bash, fzf, zoxide

| Command / keys | What it does |
|---|---|
| `Ctrl+R` | fuzzy-search command history (fzf) |
| `Ctrl+T` | fuzzy-pick a file, pastes its path |
| `Alt+C` | fuzzy-pick a directory and cd into it |
| `z <part-of-dir>` | jump to a directory you've visited before (zoxide) |
| `zi` | pick a visited directory interactively |
| `cd -` | back to the previous directory |
| `sudo !!` | re-run the last command with sudo |
| `Alt+.` | insert the last argument of the previous command |
| `Ctrl+A / Ctrl+E` | start / end of line |
| `Ctrl+W / Ctrl+U / Ctrl+K` | delete word back / to line start / to line end |
| `Ctrl+L` | clear screen (keeps the current line) |
| `<cmd> \| xclip -sel clip` | send output to the clipboard (alias: cb) |
| `tldr <cmd>` | short practical examples for a command |
| `man -k <word>` | find man pages about a topic |
| `type <cmd>` | is it an alias, function, builtin or file? |
| `<unknown-cmd>` | pkgfile tells you which package provides it |

## Files and search

| Command / keys | What it does |
|---|---|
| `rg <pattern>` | search file contents recursively, respects .gitignore |
| `rg -l <pattern>` | only list matching files |
| `fd <name>` | find files by name (fast find) |
| `fd -e py -x wc -l` | run a command on every match |
| `bat <file>` | cat with syntax highlighting and line numbers |
| `ll / lt` | detailed listing with git status / tree two levels deep (eza) |
| `locate <name>` | instant filename search over the whole disk (plocate, daily index) |
| `ncdu /` | interactive disk usage, find what fills the disk |
| `duf` | disk usage overview of all mounts |
| `yazi` | fast terminal file manager with previews |
| `rsync -avhP <src>/ <dst>/` | copy with progress, resumable; trailing / = contents |
| `7z x <archive>` | extract almost anything (zip, 7z, rar, tar.*) |
| `zip -r out.zip <dir>` | make a zip |
| `sshfs <host>:/path ~/mnt` | mount a remote folder over SSH (fusermount -u ~/mnt) |

## Packages (Arch)

| Command / keys | What it does |
|---|---|
| `sudo pacman -Syu` | upgrade the system (prefer `update`) |
| `sudo pacman -S <pkg>` | install |
| `sudo pacman -Rns <pkg>` | remove with unused deps and configs |
| `pacman -Qe` | explicitly installed packages |
| `pacman -Qdtq` | orphans (unneeded deps); remove: sudo pacman -Rns $(pacman -Qdtq) |
| `pacman -Qi <pkg> / -Ql <pkg>` | package info / files it installed |
| `pacman -Qo <file>` | which package owns this file |
| `pkgfile <file>` | which package (installed or not) contains a file |
| `paru <word>` | search repos + AUR interactively and install |
| `paru -Pw` | Arch news you haven't read |
| `downgrade <pkg>` | roll back to an older version from cache/archive |
| `checkupdates` | pending updates without touching the system db |
| `checkrebuild` | AUR packages that need a rebuild after updates |
| `sudo pacdiff` | merge .pacnew config files left by updates |
| `paccache -rk2` | keep only 2 versions in the package cache (timer keeps 3) |
| `wiki-search <topic>` | search the offline Arch Wiki (wiki-search-html to open) |

## System and services

| Command / keys | What it does |
|---|---|
| `systemctl --failed` | anything broken? |
| `systemctl status <unit>` | state + last log lines |
| `journalctl -b -p err` | errors since boot |
| `journalctl -fu <unit>` | follow one service's log |
| `journalctl -b -1` | previous boot's log (after a crash) |
| `systemctl --user status` | your user services (ssh-agent, ...) |
| `systemctl list-timers` | scheduled jobs (paccache, pkgfile, fstrim, ...) |
| `btop` | CPU, memory, disks, network, processes |
| `sensors` | temperatures and fans |
| `inxi -Fz` | full hardware summary (safe to share) |
| `lsusb / lspci -k` | USB devices / PCI devices with their drivers |
| `sudo dmidecode -t bios` | BIOS version and date |
| `fwupdmgr get-updates` | firmware updates (BIOS, SSD); fwupdmgr update to apply |
| `sudo smartctl -a /dev/nvme0n1` | SSD health |
| `sudo timeshift --create` | system snapshot before something risky |
| `sudo bootctl list` | boot entries; pick "linux-lts" at boot if a kernel update breaks things |
| `sudo nft list ruleset` | firewall rules |
| `hostnamectl / timedatectl` | hostname / time and NTP status |

## Power and laptop

| Command / keys | What it does |
|---|---|
| `powerprofilesctl get` | current profile (power-saver on battery, balanced on AC) |
| `powerprofilesctl set performance` | temporary boost |
| `sudo powertop` | what draws power, per device and process |
| `cat /sys/class/power_supply/BAT0/capacity` | battery percent |
| `brightness-osd up / down` | brightness with gauge (also the brightness keys) |
| `Super+p / Fn+F8` | display menu: extend, mirror, external only, laptop only, arandr |
| `xset dpms force off` | turn the screen off now |
| `systemctl suspend` | sleep (lid close does this too) |

## Network

| Command / keys | What it does |
|---|---|
| `nmtui` | Wi-Fi and connections in a text UI |
| `nmcli dev wifi list` | nearby networks |
| `nmcli dev wifi connect <ssid> --ask` | connect |
| `ip -br a` | interfaces and addresses, one line each |
| `ss -tulpn` | listening ports and their processes |
| `dig <domain> / dig +short <domain>` | DNS lookup |
| `mtr <host>` | live traceroute with loss per hop (best for lag) |
| `curl -I <url>` | HTTP headers only |
| `iperf3 -s / iperf3 -c <host>` | measure bandwidth between two machines |
| `nmap -sn <subnet>/24` | who is on the network |
| `sudo tcpdump -i any port 53` | watch packets (here: DNS) |
| `sudo bandwhich` | bandwidth per process, live |
| `tailscale status` | tailnet peers |
| `wg show` | WireGuard tunnels |
| `whois <domain>` | domain registration info |
| `gh browse` | open the current repo in the browser |

## Git and dev

| Command / keys | What it does |
|---|---|
| `lazygit` | full git UI in the terminal |
| `glog` | compact graph log (alias) |
| `git switch -c <branch>` | new branch |
| `git stash / git stash pop` | park and restore changes |
| `git add -p` | stage hunk by hunk |
| `git commit --amend --no-edit` | add staged changes to the last commit |
| `git restore <file>` | discard changes in a file |
| `gh pr create / gh pr view --web` | pull requests |
| `pre-commit install` | enable a repo's pre-commit hooks |
| `shellcheck <script>` | find bugs in shell scripts |
| `shfmt -w -i 2 <script>` | format a shell script |
| `hyperfine '<cmd1>' '<cmd2>'` | benchmark commands against each other |
| `tokei` | lines of code per language |
| `jq '.key' file.json / yq '.key' file.yaml` | query JSON / YAML |
| `uv run <script.py>` | run Python with inline deps, no venv fuss |
| `uv tool install <pkg>` | install a Python CLI in isolation |
| `pnpm dlx <pkg>` | run a Node CLI without installing |
| `cargo new <name> / go mod init <name>` | start a Rust / Go project |
| `mise use node@22` | pin a tool version for this project (python@3.12, go@latest ...) |
| `direnv allow` | load this project's .envrc whenever you cd in |
| `just <task>` | run a task from the project's justfile |
| `xh get <url> / xh post <url> a=1` | friendly curl for APIs |
| `gdb ./prog / valgrind ./prog` | debugger / memory errors |
| `pgcli <db-url>` | Postgres with completion; sqlite3 <file> for SQLite |
| `ruff check . / ruff format .` | Python lint / format |
| `meld <a> <b>` | visual diff of files or folders |

## Containers, Kubernetes, cloud

| Command / keys | What it does |
|---|---|
| `sudo systemctl start docker` | Docker is installed but off by default |
| `docker ps -a / dps` | containers (dps = compact table) |
| `docker compose up -d` | start a compose stack |
| `podman run --rm -it alpine sh` | rootless container, no daemon needed |
| `virt-manager` | GUI for VMs (libvirt); log out/in once for the group |
| `k9s` | Kubernetes terminal UI |
| `kubectx / kubens` | switch cluster / namespace |
| `helm list -A` | releases in all namespaces |
| `tofu init / tofu plan / tofu apply` | OpenTofu (Terraform-compatible) |
| `ansible-playbook -i <inv> <play.yml>` | run a playbook |
| `aws configure / gcloud init / az login` | cloud CLI logins |
| `lazydocker` | docker TUI (containers, logs, images) |
| `kind create cluster / kind delete cluster` | throwaway local Kubernetes |

## Secrets and security

| Command / keys | What it does |
|---|---|
| `ssh-add -l` | keys loaded in the agent (added on first use) |
| `ssh-copy-id <host>` | install your public key on a server |
| `age -p -o out.age <file> / age -d out.age` | encrypt / decrypt a file with a passphrase |
| `sops <file.yaml>` | edit an encrypted secrets file |
| `pass / keepassxc` | password managers (CLI / GUI) |
| `gpg -c <file>` | quick symmetric encryption |
| `genpass` | random 32-char password (alias) |

## Media and documents

| Command / keys | What it does |
|---|---|
| `pulsemixer` | volume per app, output and mic in the terminal (pavucontrol = the window version) |
| `mpv <file-or-url>` | play anything; space pause, arrows seek, q quit |
| `ffmpeg -i in.mkv -c copy out.mp4` | change container without re-encoding |
| `ffmpeg -ss 00:01:00 -to 00:02:00 -i in.mp4 -c copy clip.mp4` | cut a clip |
| `magick in.png -resize 50% out.png` | resize an image |
| `zathura <file.pdf>` | keyboard PDF viewer (j/k scroll, / search, d two-page) |
| `pdftotext <file.pdf> -` | PDF to plain text |
| `qpdf --empty --pages a.pdf b.pdf -- out.pdf` | merge PDFs |
| `pandoc in.md -o out.docx` | convert documents (md, docx, html, pdf...) |
| `glow README.md` | render Markdown in the terminal |
| `peek / obs` | record a GIF / record or stream the screen |
| `Print / Super+Shift+s` | flameshot / region screenshot to clipboard |

## Moonlight

| Command / keys | What it does |
|---|---|
| `Ctrl+Alt+Shift+S` | show stream stats (decoder should say VAAPI) |
| `Ctrl+Alt+Shift+Q` | quit the stream |
| `Ctrl+Alt+Shift+Z` | release / capture mouse and keyboard |
| `Ctrl+Alt+Shift+X` | toggle fullscreen |
| `Ctrl+Alt+Shift+M` | toggle mouse mode (remote desktop vs gaming) |
| `Ctrl+Alt+Shift+V` | type the clipboard text into the remote |
| `Ctrl+Shift+x` | i3 passthrough mode: all keys go to the stream |
| `moonlight-stream <host> [app]` | stream; shared VPN stays up until the last Moonlight window closes |
| `mic` | = netmic: microphone-to-host status here and on every host (sending / receiving / idle) |
| `netmic start <host> / netmic stop` | send this mic to a streamed host now / stop (normally automatic) |
| `netmic logs <host>` | why the mic isn't arriving (sender log) |
| `netmic deploy <host>` | set a host up for the mic (installs netmic, a restricted key, the Network Mic) |

## tmux (prefix = Ctrl+b)

| Command / keys | What it does |
|---|---|
| `tmux new -s <name> / tmux a -t <name>` | new / attach session (survives closing the terminal) |
| `prefix d` | detach |
| `prefix c / n / p` | new window / next / previous |
| `prefix % / prefix "` | split vertical / horizontal |
| `prefix arrows` | move between panes |
| `prefix [` | scroll / copy mode (q to leave) |

## When something breaks

| Command / keys | What it does |
|---|---|
| `Super+Shift+c / Super+Shift+r` | reload / restart i3 (keeps windows) |
| `Super+Ctrl+x` | click a frozen window to kill it |
| `xprop \| grep CLASS` | window class for i3 rules (then click the window) |
| `xev -event keyboard` | find a key's name for bindings |
| `autorandr --change` | re-apply the saved monitor layout |
| `dunstctl history-pop / Super+,` | show the last notification again |
| `Ctrl+Alt+F2` | text console if the desktop hangs (Ctrl+Alt+F1 or F7 back) |
| `downgrade <pkg>` | undo a bad package update |
