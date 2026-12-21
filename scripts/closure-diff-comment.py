#!/usr/bin/env python3
"""Post the per-host package diff (scripts/flake-diff.sh) as a comment on the pull request, or update the comment an
earlier run of the same pull request posted (found by the marker on its first line), so a lock PR carries one comment
that always describes its latest push.

Usage: closure-diff-comment.py <markdown-file>
Environment: FORGEJO_API (e.g. https://git.greyrock.io/api/v1), FORGEJO_REPOSITORY (owner/name), PR_NUMBER and
FORGEJO_TOKEN (the job's automatic token).
"""

import json
import os
import sys
import urllib.request

MARKER = "<!-- closure-diff -->"
# Forgejo stores comment bodies as LONGTEXT, but a lock PR's diff is read by people: past this it is cut.
LIMIT = 60000


def call(method, url, token, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"token {token}")
    req.add_header("Accept", "application/json")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def main():
    with open(sys.argv[1], encoding="utf-8") as f:
        text = f.read()
    if not text.startswith(MARKER):
        sys.exit(f"{sys.argv[1]} does not start with {MARKER}")
    if len(text) > LIMIT:
        cut = text[:LIMIT]
        # Close an open code block, so the note below renders as text.
        if cut.count("```") % 2:
            cut += "\n```"
        text = cut + "\n\nCut here: the diff is longer than the comment limit. Run `scripts/flake-diff.sh` for all of it.\n"

    api = os.environ["FORGEJO_API"].rstrip("/")
    repo = os.environ["FORGEJO_REPOSITORY"]
    pr = os.environ["PR_NUMBER"]
    token = os.environ["FORGEJO_TOKEN"]

    # This endpoint is not paginated: it returns every comment of the pull request.
    comments = call("GET", f"{api}/repos/{repo}/issues/{pr}/comments", token)
    existing = next((c for c in comments if c.get("body", "").startswith(MARKER)), None)

    if existing:
        call("PATCH", f"{api}/repos/{repo}/issues/comments/{existing['id']}", token, {"body": text})
        print(f"updated comment {existing['id']} on #{pr}")
    else:
        created = call("POST", f"{api}/repos/{repo}/issues/{pr}/comments", token, {"body": text})
        print(f"posted comment {created['id']} on #{pr}")


if __name__ == "__main__":
    main()
