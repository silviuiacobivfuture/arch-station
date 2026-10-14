#!/usr/bin/env python3
"""Render home/.config/toolbox-cheatsheet/sheet.txt as docs/cheatsheet.md (run by tools/capture.sh)."""
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
src = root / "home/.config/toolbox-cheatsheet/sheet.txt"
out = [
    "# Toolbox cheat sheet",
    "",
    "Same content as the on-screen sheet (**Ctrl+Shift+Alt+L**) and `tb` in a terminal.",
    f"Generated from [`{src.relative_to(root)}`](../{src.relative_to(root)}); edit that file, not this one.",
    "`<angle>` parts are placeholders.",
    "",
]
sections = []
for line in src.read_text().splitlines():
    s = line.strip()
    if s.startswith("## "):
        sections.append(s[3:])
out.append(" · ".join(f"[{t}](#{t.lower().replace(' ', '-').replace(',', '').replace(':', '').replace('(', '').replace(')', '').replace('=', '').replace('+', '')})" for t in sections))
for line in src.read_text().splitlines():
    s = line.strip()
    if s.startswith("## "):
        out += ["", f"## {s[3:]}", "", "| Command / keys | What it does |", "|---|---|"]
    elif s and not s.startswith("#") and " :: " in s:
        cmd, desc = s.split(" :: ", 1)
        cmd = cmd.replace("|", "\\|")
        out.append(f"| `{cmd}` | {desc.replace('|', chr(92) + '|')} |")
(root / "docs/cheatsheet.md").write_text("\n".join(out) + "\n")
print("  docs/cheatsheet.md regenerated")
