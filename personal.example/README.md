# personal/ overlay (template)

Copy this folder to `personal/` (gitignored) and fill it in. Everything here is about *you*:
identity, private hosts, VPNs, keys. The repo itself stays generic and shareable.

```
personal/
├── config.env            # sourced by bootstrap.sh, e.g. TAILNET_LOGIN_SERVER="https://headscale.example.com"
├── denylist.txt          # words tools/check-clean.sh must never find in committed files (your name, hosts, IPs)
├── home.list             # personal files under ~ (same format as ../home.list)
├── home/                 # their contents, filled by tools/capture.sh
├── system.list           # personal files under / (e.g. a sudoers rule, a VPN toggle script)
├── system/
├── services.txt          # units to enable from those files, same format as ../services.txt
├── extensions.txt        # extensions (../docs/extensions.md): "<name> path:<folder>" or "<name> <git url> <commit>"
├── extensions.lock       # written by `station ext fetch`, with extensions/<name>/ (never edit by hand)
└── secrets.tar.gpg       # SSH keys, VPN configs AND this overlay: built by tools/make-secrets.sh (gpg, passphrase)
```

Hooks the generic config leaves open for this layer:

| Generic file | Loads |
|---|---|
| `~/.config/i3/config` | `~/.config/i3/config.d/*.conf` (private key bindings) |
| `~/.bashrc` | `~/.bashrc.local` (private aliases, env) |
| `~/.config/git/config` | identity comes from `~/.gitconfig` (personal) |

`tools/make-secrets.sh` seals this overlay inside `secrets.tar.gpg`. `install/prepare-stick.sh`
then copies only that encrypted archive onto the stick, and bootstrap restores the overlay from
it. A stick-built machine ends up identical to the original, while git only ever sees the
generic part and the stick holds nothing personal in clear.
