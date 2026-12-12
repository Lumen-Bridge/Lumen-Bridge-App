#!/usr/bin/env python3
"""Reject commits that impersonate the repository owner.

Git author/committer fields are free-form text. A push by another account can
still say `Meis100n <Meis100n@users.noreply.github.com>`, which makes the
commit look like the owner's work. This check compares the authenticated push
actor with the commits in the push.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys

OWNER = "Meis100n"
OWNER_EMAIL = "meis100n@users.noreply.github.com"
SKIP_ACTORS = {"dependabot[bot]", "github-actions[bot]"}


def git(*args: str) -> str:
    return subprocess.run(
        ["git", *args],
        check=True,
        capture_output=True,
        text=True,
    ).stdout


def event_commits() -> list[str]:
    """Commit ids reported by the push event, newest last."""
    raw = os.environ.get("GITHUB_COMMITS", "").strip()
    if not raw:
        return []
    try:
        items = json.loads(raw)
    except json.JSONDecodeError:
        return []
    if not isinstance(items, list):
        return []
    return [
        str(item.get("id", "")).strip()
        for item in items
        if isinstance(item, dict) and item.get("id")
    ]


def main() -> int:
    actor = os.environ.get("GITHUB_ACTOR", "").strip()
    if not actor or actor.lower() == OWNER.lower() or actor in SKIP_ACTORS:
        return 0

    after = os.environ.get("GITHUB_SHA", "").strip()
    before = os.environ.get("GITHUB_BEFORE", "").strip()
    if not after or set(after) == {"0"}:
        return 0

    if before and set(before) != {"0"}:
        try:
            revisions = git("rev-list", f"{before}..{after}").splitlines()
        except subprocess.CalledProcessError:
            # A force-push removes the old tip from the server, so the runner
            # cannot resolve `before`. Use the commit list from the push
            # event instead of scanning unrelated history.
            revisions = event_commits()
            if revisions:
                print(
                    f"::warning::Base commit {before[:12]} is unavailable "
                    f"(force-push); checking {len(revisions)} commit(s) from "
                    "the push event."
                )
            else:
                print(
                    f"::warning::Base commit {before[:12]} is unavailable "
                    "(force-push); checking only the new tip."
                )
                revisions = [after]
    else:
        revisions = [after]

    bad: list[tuple[str, str, str]] = []
    for revision in revisions:
        fields = git(
            "show", "-s", "--format=%an%x00%ae%x00%cn%x00%ce", revision
        ).split("\x00")
        if len(fields) < 4:
            continue
        author_name, author_email, committer_name, committer_email = fields
        owner_authored = (
            author_email.strip().lower() == OWNER_EMAIL
            or author_name.strip().lower() == OWNER.lower()
        )
        owner_committed = (
            committer_email.strip().lower() == OWNER_EMAIL
            or committer_name.strip().lower() == OWNER.lower()
        )
        if owner_authored or owner_committed:
            bad.append((revision[:12], author_name, author_email))

    if bad:
        print(
            f"::error::Push actor {actor!r} is not {OWNER!r}, but these "
            "commits use the owner's git identity."
        )
        for revision, name, email in bad:
            print(f"  {revision}  {name} <{email}>")
        print(
            "Run tools/setup_git_identity.sh on the machine that pushes, or "
            "add Co-authored-by instead of changing the author."
        )
        return 1

    print(f"Attribution OK: {len(revisions)} commit(s) pushed by {actor}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
