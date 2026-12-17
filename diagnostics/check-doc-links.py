#!/usr/bin/env python3
"""Check inline repository-local Markdown links and pinned evidence references."""
from pathlib import Path
import re
import subprocess
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
LINK = re.compile(r"\]\(([^\s)]+)\)")
PIN = re.compile(r"https://github\.com/tmasabari/citron-rdna4/(blob|tree)/([0-9a-f]{40})/([^#]+)(?:#(.+))?$")


def prose(text):
    inside = False
    for line in text.splitlines():
        if line.lstrip().startswith("```"):
            inside = not inside
        elif not inside:
            yield line


def anchors(text):
    seen = {}
    for line in prose(text):
        heading = re.match(r"^#{1,6}\s+(.+?)\s*#*$", line)
        if heading:
            slug = re.sub(r"[^\w -]", "", heading[1].lower()).replace(" ", "-")
            count = seen.get(slug, 0)
            seen[slug] = count + 1
            yield slug if not count else f"{slug}-{count}"


def check():
    files = subprocess.check_output(["git", "ls-files", "-z", "*.md"], cwd=ROOT).decode().split("\0")
    errors = []
    count = 0
    for filename in filter(None, files):
        source = ROOT / filename
        for line in prose(source.read_text()):
            for target in LINK.findall(line):
                pinned = PIN.fullmatch(target)
                if pinned:
                    kind, revision, path, _ = pinned.groups()
                    result = subprocess.run(["git", "cat-file", "-t", f"{revision}:{unquote(path)}"],
                                            cwd=ROOT, capture_output=True, text=True)
                    if result.returncode or result.stdout.strip() != kind:
                        errors.append(f"{filename}: invalid pinned evidence target {target}")
                    count += 1
                    continue
                if re.match(r"^[a-zA-Z][\w+.-]*:", target):
                    continue
                path, _, fragment = target.partition("#")
                destination = (source.parent / unquote(path)).resolve() if path else source
                count += 1
                if not destination.is_relative_to(ROOT) or not destination.exists():
                    errors.append(f"{filename}: missing local target {target}")
                elif fragment and destination.suffix == ".md" and unquote(fragment) not in anchors(destination.read_text()):
                    errors.append(f"{filename}: missing heading {target}")
    for error in errors:
        print(error)
    print(f"Documentation links: {count} checked, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    raise SystemExit(check())
