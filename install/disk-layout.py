#!/usr/bin/env python3
# Print an archinstall disk_config for one whole disk: archinstall's own
# "best-effort default layout" (EFI /boot + ext4 /, no separate /home),
# optionally with LUKS on the root partition. Runs on the Arch live ISO.
#   python3 disk-layout.py /dev/nvme0n1 luks > disk.json
#   python3 disk-layout.py /dev/vda plain    > disk.json
import asyncio
import inspect
import json
import sys
from pathlib import Path

from archinstall.lib.disk.device_handler import device_handler
from archinstall.lib.models.device import DiskLayoutConfiguration, DiskLayoutType, FilesystemType

try:  # archinstall >= 4.x
    from archinstall.lib.disk.default_layouts import suggest_single_disk_layout
except ImportError:  # older releases
    from archinstall.lib.interactions.disk_conf import suggest_single_disk_layout

disk, mode = sys.argv[1], sys.argv[2]
dev = device_handler.get_device(Path(disk))
if dev is None:
    sys.exit(f"disk-layout: no such disk {disk}")

# Enum member renamed Ext4 -> EXT4 in archinstall 4.x
EXT4 = getattr(FilesystemType, "EXT4", None) or getattr(FilesystemType, "Ext4")
mod = suggest_single_disk_layout(dev, filesystem_type=EXT4, separate_home=False)
if inspect.isawaitable(mod):
    mod = asyncio.run(mod)

cfg = DiskLayoutConfiguration(config_type=DiskLayoutType.Default, device_modifications=[mod]).json()

if mode == "luks":
    root = [p for p in mod.partitions if p.mountpoint == Path("/")]
    if len(root) != 1:
        sys.exit("disk-layout: could not find the root partition to encrypt")
    # The passphrase goes in the creds file as "encryption_password".
    cfg["disk_encryption"] = {"encryption_type": "luks", "partitions": [str(root[0].obj_id)], "lvm_volumes": []}
elif mode != "plain":
    sys.exit("disk-layout: mode must be luks or plain")

print(json.dumps(cfg))
