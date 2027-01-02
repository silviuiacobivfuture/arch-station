# office-box: an example extension

Installs an office box agent whose installer lives at a URL of yours. The box brings its own
runtime under `/usr/lib/office-box` and runs in its own network namespace: it adds no firewall
rule, package source or file of the station's. It needs systemd, x86_64 or aarch64, and the
tools in `packages/pacman.txt`.

In `personal/extensions.txt`:

```
office-box  path:../examples/extensions/office-box
```

In `personal/config.env` (your values; the URL is personal, so it is not in this folder):

```
OFFICE_BOX_INSTALL_URL="https://box.example.com/install-box"
OFFICE_BOX_INSTALL_SHA256="<sha256sum of that file>"
OFFICE_BOX_INSTALL_ARGS="--simulated"    # options for the installer; never a key or a token
```

Then `station ext fetch` (and `station stick`, or `station bootstrap extensions` on a running
station). The installer is verified before it runs, every time: by `OFFICE_BOX_INSTALL_SHA256`,
or, in a copy of this folder in your own repo, by `installer.pub.pem` and the signature at
`<url>.sig` (a fixed sha256 must change at every installer release; a key does not). Without
either, nothing is run.

On a terminal the installer enrols the box by a code that an admin approves; without one it
installs the software only, and the next `station bootstrap extensions` runs it again.
`station ext remove office-box` runs the kept installer (`/usr/local/lib/station-office-box`)
with `--uninstall`.
