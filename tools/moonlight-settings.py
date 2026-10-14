#!/usr/bin/env python3
"""Moonlight (Flatpak) stream settings <-> repo, without pairing credentials.

  moonlight-settings.py export <Moonlight.conf> <repo-ini>   # capture: [General] minus identity keys
  moonlight-settings.py apply  <repo-ini> <Moonlight.conf>   # bootstrap: set those keys, keep everything else

Moonlight.conf also holds the client certificate/key and every paired host (address, MAC,
server cert). Those never leave the machine except inside personal/secrets.tar.gpg.
"""
import sys
from pathlib import Path

PRIVATE = {"certificate", "key", "uniqueid", "latestsupportedversion-v1"}


def general_items(text):
    out, inside = {}, False
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("["):
            inside = s == "[General]"
        elif inside and "=" in s:
            k, v = s.split("=", 1)
            if k not in PRIVATE:
                out[k] = v
    return out


def export(conf, ini):
    items = general_items(Path(conf).read_text())
    Path(ini).write_text("# Moonlight stream settings ([General] of Moonlight.conf, pairing data excluded).\n"
                         "# Captured by tools/capture.sh, applied by bootstrap.sh.\n[General]\n"
                         + "".join(f"{k}={v}\n" for k, v in sorted(items.items())))


def apply(ini, conf):
    want = general_items(Path(ini).read_text())
    p = Path(conf)
    lines = p.read_text().splitlines() if p.exists() else []
    if "[General]" not in (l.strip() for l in lines):
        lines = ["[General]"] + lines
    out, inside, seen = [], False, set()
    for line in lines:
        s = line.strip()
        if s.startswith("["):
            if inside:  # leaving [General]: append keys it didn't have
                out += [f"{k}={v}" for k, v in want.items() if k not in seen]
            inside = s == "[General]"
            out.append(line)
            continue
        if inside and "=" in s:
            k = s.split("=", 1)[0]
            if k in want:
                if k in seen:
                    continue  # drop duplicate keys
                seen.add(k)
                out.append(f"{k}={want[k]}")
                continue
        out.append(line)
    if inside:
        out += [f"{k}={v}" for k, v in want.items() if k not in seen]
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text("\n".join(out) + "\n")


if __name__ == "__main__":
    {"export": export, "apply": apply}[sys.argv[1]](sys.argv[2], sys.argv[3])
