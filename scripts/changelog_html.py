#!/usr/bin/env python3
"""Print one CHANGELOG.md version section as small, self-contained HTML for Sparkle's update dialog.

Usage: changelog_html.py CHANGELOG.md VERSION
"""
import html
import re
import sys
from pathlib import Path

STYLE = ("<style>body{font:13px -apple-system,sans-serif;margin:8px 12px;color:#222}"
         "@media(prefers-color-scheme:dark){body{color:#ddd}code{background:#333!important}}"
         "h3{font-size:13px;margin:10px 0 4px}ul{margin:0;padding-left:18px}li{margin:3px 0}"
         "code{font:12px ui-monospace,monospace;background:#eee;padding:0 3px;border-radius:3px}</style>")


def inline(text: str) -> str:
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<b>\1</b>", text)
    return re.sub(r"\[([^\]]+)\]\((https?://[^)]+)\)", r'<a href="\2">\1</a>', text)


def section(changelog: str, version: str) -> list[str]:
    lines, inside = [], False
    for line in changelog.splitlines():
        if line.startswith("## ["):
            if inside:
                break
            inside = line.startswith(f"## [{version}]")
            continue
        if inside:
            lines.append(line)
    return lines


def render(lines: list[str]) -> str:
    out, open_list = [STYLE], False
    for line in lines:
        if line.startswith("### "):
            if open_list:
                out.append("</ul>")
                open_list = False
            out.append(f"<h3>{html.escape(line[4:].strip())}</h3>")
        elif line.startswith("- "):
            if not open_list:
                out.append("<ul>")
                open_list = True
            out.append(f"<li>{inline(line[2:].strip())}</li>")
        elif line.strip() and open_list and out[-1].endswith("</li>"):
            # Continuation of the previous bullet.
            out[-1] = out[-1][:-5] + " " + inline(line.strip()) + "</li>"
    if open_list:
        out.append("</ul>")
    return "".join(out)


if __name__ == "__main__":
    path, version = sys.argv[1:3]
    body = section(Path(path).read_text(), version)
    if not any(line.strip() for line in body):
        sys.exit(f"No CHANGELOG section for {version}")
    print(render(body))
