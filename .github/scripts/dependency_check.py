#!/usr/bin/env python3
"""Checks this repo's dependencies against .github/approved-dependencies.txt and flags low-reputation packages.

Usage:
  dependency_check.py pr       Reads the dependency-review-action `dependency-changes` output from $DEPENDENCY_CHANGES
                               and fails if a PR adds a package that is not approved.
  dependency_check.py weekly   Reads the repo's dependency graph and fails on packages that are not approved, and on
                               approved ones whose source repo or registry entry disappeared, was renamed or was
                               transferred. Archived repos are listed as notes.
  dependency_check.py list     Prints the dependency graph as approved-dependencies.txt lines.

A new dependency is approved by adding its package URL, without a version, to .github/approved-dependencies.txt.
"""

import concurrent.futures
import datetime
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

APPROVED_FILE = ".github/approved-dependencies.txt"
NEW_PACKAGE_DAYS = 90
MIN_DOWNLOADS = 10_000
MIN_SCORECARD = 3.0
REPO = os.environ.get("GITHUB_REPOSITORY", "")
API = os.environ.get("GITHUB_API_URL", "https://api.github.com")
TOKEN = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")


def normalize(purl):
    """pkg:swift/github.com%2FOwner%2FRepo@1.2.3 -> pkg:swift/github.com/owner/repo"""
    purl = urllib.parse.unquote(purl.split("#")[0].split("?")[0])
    head, at, tail = purl.rpartition("@")
    purl = head if at and "/" not in tail else purl
    # GitHub names are case-insensitive, registry names such as gems are not.
    return purl.lower() if purl.startswith(("pkg:swift/", "pkg:github/", "pkg:githubactions/")) else purl


def read_approved():
    with open(APPROVED_FILE) as file:
        return {line.strip() for line in file if line.strip() and not line.startswith("#")}


def fetch(url, github=False):
    headers = {"User-Agent": "dependency-check", "Accept": "application/json"}
    if github and TOKEN:
        headers["Authorization"] = f"Bearer {TOKEN}"
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise


def days_since(timestamp):
    created = datetime.datetime.fromisoformat(timestamp.replace("Z", "+00:00"))
    return (datetime.datetime.now(datetime.timezone.utc) - created).days


def github_repo(purl):
    """owner/repo for packages whose source is a GitHub repo, else None."""
    kind, _, path = purl[len("pkg:"):].partition("/")
    parts = path.split("/")
    if kind == "swift" and parts[0] == "github.com" and len(parts) >= 3:
        return f"{parts[1]}/{parts[2].removesuffix('.git')}"
    if kind in ("githubactions", "github") and len(parts) >= 2:
        return f"{parts[0]}/{parts[1]}"
    return None


def name_of(purl):
    return purl.rstrip("/").rsplit("/", 1)[-1]


def distance(a, b):
    previous = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        current = [i]
        for j, y in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x != y)))
        previous = current
    return previous[-1]


def look_alikes(purl, approved):
    name = name_of(purl)
    return sorted(a for a in approved if a != purl and len(name) > 3 and 0 < distance(name, name_of(a)) <= 2)


def risks(purl, approved):
    """(problems, notes) for a package. `approved` is the approved list if the package is on it, else None.

    An approved package is only checked for what can change after approval. A move to another GitHub owner counts as
    approved once the new location is on the list too.
    """
    problems, notes = [], []
    repo = github_repo(purl)
    if repo:
        info = fetch(f"{API}/repos/{repo}", github=True)
        if info is None:
            return [f"GitHub repo `{repo}` not found"], notes
        moved_to = purl.replace(repo.lower(), info["full_name"].lower())
        if info["full_name"].lower() != repo.lower() and moved_to not in (approved or ()):
            problems.append(f"`{repo}` was renamed or transferred to `{info['full_name']}`")
        if info.get("archived"):
            notes.append("repo is archived")
        if approved is None:
            if days_since(info["created_at"]) < NEW_PACKAGE_DAYS:
                problems.append(f"repo created {days_since(info['created_at'])} days ago")
            score = fetch(f"https://api.securityscorecards.dev/projects/github.com/{repo}")
            if score and score.get("score") is not None and score["score"] < MIN_SCORECARD:
                problems.append(f"OpenSSF Scorecard {score['score']}")
    elif purl.startswith("pkg:gem/"):
        versions = fetch(f"https://rubygems.org/api/v1/versions/{name_of(purl)}.json")
        if not versions:
            return [f"gem `{name_of(purl)}` not found on rubygems.org"], notes
        if approved is None:
            if days_since(versions[-1]["created_at"]) < NEW_PACKAGE_DAYS:
                problems.append(f"first published {days_since(versions[-1]['created_at'])} days ago")
            downloads = sum(v.get("downloads_count", 0) for v in versions)
            if downloads < MIN_DOWNLOADS:
                problems.append(f"{downloads} downloads")
    elif purl.startswith("pkg:npm/"):
        name = purl[len("pkg:npm/"):]
        package = fetch(f"https://registry.npmjs.org/{urllib.parse.quote(name, safe='@')}")
        if not package:
            return [f"npm package `{name}` not found"], notes
        if approved is None:
            if days_since(package["time"]["created"]) < NEW_PACKAGE_DAYS:
                problems.append(f"first published {days_since(package['time']['created'])} days ago")
            weekly = fetch(f"https://api.npmjs.org/downloads/point/last-week/{name}") or {}
            if weekly.get("downloads", 0) < MIN_DOWNLOADS // 10:
                problems.append(f"{weekly.get('downloads', 0)} downloads last week")
    return problems, notes


def unapproved_reasons(purl, approved):
    reasons = ["not in the approved list"] + [f"named like approved `{a}`" for a in look_alikes(purl, approved)]
    problems, notes = risks(purl, None)
    return reasons + problems + notes


def graph_packages():
    sbom = fetch(f"{API}/repos/{REPO}/dependency-graph/sbom", github=True)["sbom"]
    own = f"pkg:github/{REPO.lower()}"
    purls = {
        normalize(ref["referenceLocator"])
        for package in sbom["packages"]
        for ref in package.get("externalRefs", [])
        if ref.get("referenceType") == "purl"
    }
    return sorted(p for p in purls if p != own)


def report(title, rows, notes, summary_ok):
    lines = [f"## {title}", ""]
    if rows:
        lines += ["| Package | Problem |", "| --- | --- |"] + [f"| `{p}` | {'; '.join(r)} |" for p, r in rows]
        lines += ["", f"Check each package, then add approved ones to `{APPROVED_FILE}`. Changes to that file need an SDK manager's approval."]
    else:
        lines.append(summary_ok)
    if notes:
        lines += ["", "| Package | Note |", "| --- | --- |"] + [f"| `{p}` | {'; '.join(n)} |" for p, n in notes]
    text = "\n".join(lines) + "\n"
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
            file.write(text)
    return 1 if rows else 0


def check_pr():
    approved = read_approved()
    changes = json.loads(os.environ.get("DEPENDENCY_CHANGES") or "[]")
    added = sorted({normalize(c["package_url"]) for c in changes if c["change_type"] == "added" and c.get("package_url")})
    new = [purl for purl in added if purl not in approved]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = list(zip(new, pool.map(lambda purl: unapproved_reasons(purl, approved), new)))
    return report("New dependencies", rows, [], f"Every added package is approved ({len(added)} checked).")


def check_weekly():
    approved = read_approved()
    packages = graph_packages()

    def check(purl):
        if purl not in approved:
            return unapproved_reasons(purl, approved), []
        return risks(purl, approved)

    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        results = list(pool.map(check, packages))
    rows = [(purl, problems) for purl, (problems, _) in zip(packages, results) if problems]
    notes = [(purl, package_notes) for purl, (_, package_notes) in zip(packages, results) if package_notes]
    return report("Dependency check", rows, notes, "Every dependency is approved and none changed owner or disappeared.")


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "pr":
        sys.exit(check_pr())
    if mode == "weekly":
        sys.exit(check_weekly())
    if mode == "list":
        print("\n".join(graph_packages()))
        sys.exit(0)
    sys.exit(__doc__)
