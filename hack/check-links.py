#!/usr/bin/env python3
"""Check that the links of Markdown files resolve: relative links and links into this repository on
GitHub (https://github.com/cenodia/helm-charts/blob/main/<path>) must name an existing file and, for
a Markdown anchor, an existing heading. Keeps the skill, the chart README and the README in step.
A file checked through a symlinked path (the skill under .claude/skills) must still resolve, so
links meant for both places use the GitHub form.

usage: check-links.py FILE.md...
"""
import os
import re
import sys


def anchors(path):
    found = set()
    for line in open(path, encoding="utf-8"):
        m = re.match(r"#{1,6} (.+)", line)
        if m:
            text = re.sub(r"[^\w\- ]", "", m.group(1).strip().lower())
            found.add(text.replace(" ", "-"))
    return found


REPO = "https://github.com/cenodia/helm-charts/blob/main/"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main(files):
    errors = []
    for md in files:
        base = os.path.dirname(md)
        for target in re.findall(r"\]\(([^)\s]+)\)", open(md, encoding="utf-8").read()):
            if target.startswith(REPO):
                path, _, anchor = target[len(REPO):].partition("#")
                dest = os.path.relpath(os.path.join(ROOT, path))
            elif re.match(r"[a-z]+:", target):
                continue  # another absolute URL
            else:
                path, _, anchor = target.partition("#")
                dest = os.path.normpath(os.path.join(base, path)) if path else md
            if not os.path.exists(dest):
                errors.append(f"{md}: {target}: {dest} does not exist")
            elif anchor and dest.endswith(".md") and anchor not in anchors(dest):
                errors.append(f"{md}: {target}: no heading with the anchor #{anchor} in {dest}")
    for e in errors:
        print("check-links:", e, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
