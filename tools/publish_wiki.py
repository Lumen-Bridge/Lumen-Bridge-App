#!/usr/bin/env python3
"""Publish the `wiki/` pages to this repository's GitHub wiki.

GitHub wiki pages are addressed without the `.md` extension, while the same
files are opened with `.md` in the repository view. Local page links are
therefore rewritten during publishing; the sources stay untouched.

Usage:

    python tools/publish_wiki.py
    python tools/publish_wiki.py --dry-run
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WIKI_DIR = ROOT / "wiki"
PAGE_LINK = re.compile(r"\]\(([A-Za-z0-9_-]+)\.md(#[^)]*)?\)")


def git(*args: str, cwd: Path) -> str:
    return subprocess.run(
        ["git", *args], cwd=cwd, check=True, capture_output=True, text=True
    ).stdout


def wiki_remote() -> str:
    url = git("remote", "get-url", "origin", cwd=ROOT).strip()
    if url.endswith(".git"):
        url = url[:-4]
    return f"{url}.wiki.git"


def render(text: str) -> str:
    def replace(match: re.Match[str]) -> str:
        page, anchor = match.group(1), match.group(2) or ""
        if not (WIKI_DIR / f"{page}.md").exists():
            return match.group(0)
        return f"]({page}{anchor})"

    return PAGE_LINK.sub(replace, text)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="clone and rewrite, but do not commit or push",
    )
    args = parser.parse_args()

    pages = sorted(WIKI_DIR.glob("*.md"))
    if not pages:
        print(f"no pages found in {WIKI_DIR}", file=sys.stderr)
        return 1

    identity: list[str] = []
    for field in ("name", "email"):
        value = git("config", f"user.{field}", cwd=ROOT).strip()
        if not value:
            print(f"git user.{field} is not set; see AGENTS.md", file=sys.stderr)
            return 1
        identity += ["-c", f"user.{field}={value}"]

    with tempfile.TemporaryDirectory(prefix="lb-wiki-") as tmp:
        checkout = Path(tmp) / "wiki"
        subprocess.run(
            ["git", "clone", "--quiet", wiki_remote(), str(checkout)], check=True
        )
        for page in pages:
            target = checkout / page.name
            text = page.read_text(encoding="utf-8")
            target.write_text(render(text), encoding="utf-8", newline="\n")

        changed = git("status", "--porcelain", cwd=checkout).strip()
        if not changed:
            print("wiki is already up to date")
            return 0
        if args.dry_run:
            print(changed)
            return 0

        git("add", "-A", cwd=checkout)
        sha = git("rev-parse", "--short", "HEAD", cwd=ROOT).strip()
        subprocess.run(
            ["git", *identity, "commit", "-m", f"Publish wiki from {sha}"],
            cwd=checkout,
            check=True,
        )
        subprocess.run(["git", "push", "origin", "HEAD"], cwd=checkout, check=True)

    print(f"published {len(pages)} pages")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
