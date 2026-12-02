#!/usr/bin/env python3
"""Checks a repo's dependencies against its .github/approved-dependencies.txt and flags risky packages.

Usage:
  dependency_check.py pr                  Compares the dependency graphs of $BASE_SHA and $HEAD_SHA in
                                          $GITHUB_REPOSITORY and fails if the PR adds a package that is not approved,
                                          or if the checkout's workflows or vendored libraries use one.
  dependency_check.py weekly [REPO ...]   Reads the dependency graph of each REPO (owner/name; default:
                                          $GITHUB_REPOSITORY with the local approved list) and fails on packages that
                                          are not approved, and on approved ones whose source repo or registry entry
                                          disappeared, moved or was recreated. Archived repos are listed as notes.
                                          Approved packages are checked even if the graph does not list them, as
                                          with actions that only composite actions use.
  dependency_check.py list                Prints the dependency graph of $GITHUB_REPOSITORY as approved list lines.

A new dependency is approved by adding its package URL, without a version, to .github/approved-dependencies.txt.
"""

import concurrent.futures
import datetime
import json
import os
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

APPROVED_FILE = ".github/approved-dependencies.txt"
VENDORED_FILE = "Scripts/vendored-dependencies.json"
WORKFLOW_DIRS = (".github/workflows", ".github/actions")
USES = re.compile(r"""^\s*(?:-\s+)?["']?uses["']?\s*:\s*["']?([^"'\s#]+)""")
NEW_PACKAGE_DAYS = 90
MIN_DOWNLOADS = 10_000
MIN_SCORECARD = 3.0
TRUSTED_OWNERS = {"getstream"}
API = os.environ.get("GITHUB_API_URL", "https://api.github.com")
TOKEN = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
RETRIES = 3


class CheckError(Exception):
    pass


def normalize(purl):
    """pkg:swift/github.com%2FOwner%2FRepo@1.2.3 -> pkg:swift/github.com/owner/repo"""
    purl = purl.split("#")[0].split("?")[0]
    if purl.startswith("pkg:githubactions/"):
        # An action's ref can hold a slash, such as @release/v1.
        purl = purl.split("@")[0]
    head, at, tail = purl.rpartition("@")
    if at and "/" not in tail and "/" in head:
        purl = head
    purl = urllib.parse.unquote(purl)
    # GitHub names are case-insensitive, registry names such as gems are not.
    return purl.lower() if purl.startswith(("pkg:swift/", "pkg:github/", "pkg:githubactions/")) else purl


def parse_approved(text):
    approved = set()
    for line in text.splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            approved.add(normalize(line))
    return approved


def fetch(url, github=False, raw=False):
    """JSON (or text if raw) at url, None on 404. Retries rate limits, server errors and timeouts."""
    headers = {"User-Agent": "dependency-check", "Accept": "application/vnd.github.raw" if raw else "application/json"}
    if github and TOKEN:
        headers["Authorization"] = f"Bearer {TOKEN}"
    for attempt in range(RETRIES + 1):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as response:
                body = response.read().decode()
                return body if raw else json.loads(body)
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return None
            rate_limited = error.code == 403 and (
                error.headers.get("Retry-After") or error.headers.get("X-RateLimit-Remaining") == "0"
            )
            if not (error.code in (429, 500, 502, 503, 504) or rate_limited) or attempt == RETRIES:
                raise CheckError(f"HTTP {error.code} from {url}") from error
            delay = float(error.headers.get("Retry-After") or 5 * 2 ** attempt)
        except (urllib.error.URLError, socket.timeout, TimeoutError, json.JSONDecodeError) as error:
            if attempt == RETRIES:
                raise CheckError(f"{error} from {url}") from error
            delay = 5 * 2 ** attempt
        time.sleep(min(delay, 60))
    raise CheckError(f"no response from {url}")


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


def split_purl(purl):
    """(type, owner, name). The owner is empty for registries without one, such as gems."""
    kind, _, path = purl[len("pkg:"):].partition("/")
    repo = github_repo(purl)
    if repo:
        owner, _, name = repo.partition("/")
        return kind, owner, name
    if kind == "npm" and path.startswith("@") and "/" in path:
        owner, _, name = path.partition("/")
        return kind, owner, name
    return kind, "", path


def distance(a, b):
    previous = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        current = [i]
        for j, y in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x != y)))
        previous = current
    return previous[-1]


def look_alikes(purl, approved):
    """Hints for an unapproved package that resembles an approved one of the same type."""
    kind, owner, name = split_purl(purl)
    full = f"{owner}/{name}" if owner else name
    hints = []
    for other in sorted(approved):
        other_kind, other_owner, other_name = split_purl(other)
        if other_kind != kind or other == purl:
            continue
        other_full = f"{other_owner}/{other_name}" if other_owner else other_name
        if owner and name == other_name and owner != other_owner:
            hints.append(f"same name as approved `{other}` under another owner")
        elif len(full) > 3 and distance(full, other_full) <= 2:
            hints.append(f"named like approved `{other}`")
    return hints


def risks(purl, approved):
    """(problems, notes) for a package. `approved` is the approved list if the package is on it, else None.

    An approved package is only checked for what can change after approval: its source disappeared, moved to another
    owner (accepted once the new location is approved too), or was recreated, which is how a repo is hijacked after
    its owner renames their account.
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
        age = days_since(info["created_at"])
        if age < NEW_PACKAGE_DAYS and (approved is None or info["owner"]["login"].lower() not in TRUSTED_OWNERS):
            problems.append(f"repo created {age} days ago")
        if approved is None:
            score = fetch(f"https://api.securityscorecards.dev/projects/github.com/{repo}")
            if score and score.get("score") is not None and score["score"] < MIN_SCORECARD:
                problems.append(f"OpenSSF Scorecard {score['score']}")
    elif purl.startswith("pkg:gem/"):
        name = split_purl(purl)[2]
        versions = fetch(f"https://rubygems.org/api/v1/versions/{urllib.parse.quote(name)}.json")
        if not versions:
            return [f"gem `{name}` not found on rubygems.org"], notes
        if approved is None:
            age = days_since(min(v["created_at"] for v in versions))
            if age < NEW_PACKAGE_DAYS:
                problems.append(f"first published {age} days ago")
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


def safe_risks(purl, approved):
    try:
        return risks(purl, approved)
    except CheckError as error:
        return [f"couldn't check: {error}"], []


def unapproved_reasons(purl, approved):
    problems, notes = safe_risks(purl, None)
    return ["not in the approved list"] + look_alikes(purl, approved) + problems + notes


def graph_packages(repo):
    response = fetch(f"{API}/repos/{repo}/dependency-graph/sbom", github=True)
    if response is None:
        raise CheckError(f"no dependency graph for {repo}")
    own = f"pkg:github/{repo.lower()}"
    purls = {
        normalize(ref["referenceLocator"])
        for package in response["sbom"]["packages"]
        for ref in package.get("externalRefs", [])
        if ref.get("referenceType") == "purl"
    }
    return sorted(p for p in purls if p != own)


def workflow_actions():
    """Actions the checkout's workflows and composite actions use.

    GitHub's comparison can leave out the actions of a workflow file that the PR adds, so they are read from the files.
    """
    actions = set()
    for root in WORKFLOW_DIRS:
        for directory, _, names in os.walk(root):
            for name in names:
                if not name.endswith((".yml", ".yaml")):
                    continue
                with open(os.path.join(directory, name), encoding="utf-8") as file:
                    for line in file:
                        match = USES.match(line)
                        if match and not match[1].startswith((".", "docker://")):
                            actions.add(normalize(f"pkg:githubactions/{match[1]}"))
    return actions


def vendored_packages():
    """Libraries copied into the repo. The dependency graph learns of them only after the PR is merged."""
    if not os.path.exists(VENDORED_FILE):
        return set()
    with open(VENDORED_FILE, encoding="utf-8") as file:
        return {normalize(library["purl"]) for library in json.load(file).values()}


def write(text):
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
            file.write(text + "\n")


def report(title, rows, notes, summary_ok):
    lines = [f"## {title}", ""]
    if rows:
        lines += ["| Package | Problem |", "| --- | --- |"] + [f"| `{p}` | {'; '.join(r)} |" for p, r in rows]
        lines += ["", f"Check each package, then add approved ones to `{APPROVED_FILE}`. Changes to that file need an SDK manager's approval."]
    else:
        lines.append(summary_ok)
    if notes:
        lines += ["", "| Package | Note |", "| --- | --- |"] + [f"| `{p}` | {'; '.join(n)} |" for p, n in notes]
    write("\n".join(lines) + "\n")
    return bool(rows)


def check_pr():
    repo, base, head = os.environ["GITHUB_REPOSITORY"], os.environ["BASE_SHA"], os.environ["HEAD_SHA"]
    with open(APPROVED_FILE) as file:
        approved = parse_approved(file.read())
    changes = fetch(f"{API}/repos/{repo}/dependency-graph/compare/{base}...{head}", github=True)
    if changes is None:
        raise CheckError(f"no dependency graph comparison for {base}...{head}")
    added = {normalize(c["package_url"]) for c in changes if c["change_type"] == "added" and c.get("package_url")}
    checked = sorted(added | workflow_actions() | vendored_packages())
    new = [purl for purl in checked if purl not in approved]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = list(zip(new, pool.map(lambda purl: unapproved_reasons(purl, approved), new)))
    summary = f"Every added package, workflow action and vendored library is approved ({len(checked)} checked)."
    return report("New dependencies", rows, [], summary)


def check_repo(repo, approved):
    packages = sorted(set(graph_packages(repo)) | approved)

    def check(purl):
        if purl not in approved:
            return unapproved_reasons(purl, approved), []
        return safe_risks(purl, approved)

    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        results = list(pool.map(check, packages))
    rows = [(purl, problems) for purl, (problems, _) in zip(packages, results) if problems]
    notes = [(purl, package_notes) for purl, (_, package_notes) in zip(packages, results) if package_notes]
    return report(repo, rows, notes, f"All {len(packages)} dependencies are approved, and none moved, disappeared or was recreated.")


def check_weekly(repos):
    if not repos:
        with open(APPROVED_FILE) as file:
            return check_repo(os.environ["GITHUB_REPOSITORY"], parse_approved(file.read()))
    failed = False
    for repo in repos:
        try:
            text = fetch(f"{API}/repos/{repo}/contents/{APPROVED_FILE}", github=True, raw=True)
            if text is None:
                raise CheckError(f"`{APPROVED_FILE}` not found on the default branch")
            failed |= check_repo(repo, parse_approved(text))
        except CheckError as error:
            write(f"## {repo}\n\nCouldn't check: {error}\n")
            failed = True
    return failed


if __name__ == "__main__":
    mode, args = (sys.argv[1], sys.argv[2:]) if len(sys.argv) > 1 else ("", [])
    try:
        if mode == "pr":
            sys.exit(1 if check_pr() else 0)
        if mode == "weekly":
            sys.exit(1 if check_weekly(args) else 0)
        if mode == "list":
            print("\n".join(graph_packages(os.environ["GITHUB_REPOSITORY"])))
            sys.exit(0)
    except CheckError as error:
        write(f"Couldn't check: {error}")
        sys.exit(1)
    sys.exit(__doc__)
