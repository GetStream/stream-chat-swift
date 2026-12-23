---
name: review-pr
description: >-
  Review a Stream Chat Swift pull request or the current branch, or check PR comments against source.
  Use for PR reviews, local branch reviews, and checks before a code PR handoff.
---

# Review PR

## Intents

Decide which one the request is before doing anything.

| Request | What the skill does | Not authorized |
| --- | --- | --- |
| Review a PR or branch | The workflow below, read-only | Edits, replies |
| Check review comments | Assess each comment against the source and say whether it holds | Edits, replies |
| Address review comments | Fix the comments the user named, then verify with the [test](../test/SKILL.md) skill. When the user asks to commit, commit each fix separately, so a reply can link the whole commit | Replies |
| Reply to review comments | Draft the replies and show them | Posting |

Posting a reply or resolving a thread needs the user's explicit request for that reply. A request to check or address comments does not include it.

## Workflow

### 1. Scope and revision

Record the base, merge-base and reviewed-revision SHAs, and the original task or PR description. The review checks the change against that description.

- With a PR number: `gh pr view <n> --json baseRefName,baseRefOid,headRefOid,title,body`, then `git fetch origin pull/<n>/head`. The reviewed revision is the PR head, or a commit of the PR when the user names one. The merge base is `git merge-base <baseRefOid> <revision>`. Do not use today's `origin/<base>`, which can already contain the PR. Diff the merge base against the revision. Never switch the user's checkout. Read surrounding code and callers at the reviewed revision with `git show <revision>:<path>` and `git grep -n <pattern> <revision> -- Sources Tests TestTools`. In zsh write `${rev}:<path>`, because `$rev:<path>` is parsed as a modifier.
- Stacked PR: when the diff contains the commits of another open PR, review only this PR's part. If the other PR's head is an ancestor of the revision, diff from that head. Otherwise leave out the files in `gh pr diff <other> --name-only` that this PR's own commits do not touch. State which approach was used.
- Without one: the current branch against `git merge-base HEAD origin/develop`, including committed, staged, unstaged and untracked changes. Read surrounding code from the working tree. When the branch is stacked on commits that are not on `develop` yet, diff from the commit it was started from and say so. `git log --oneline origin/develop..HEAD` lists the candidates: take the newest commit that is not part of this change.

### 2. Choose checklists

List every changed file. Choose checklists from `reviewers/` by path:

| Checklist | Runs when the diff touches |
| --- | --- |
| [correctness](reviewers/correctness.md), [public-api](reviewers/public-api.md), [concurrency](reviewers/concurrency.md), [tests](reviewers/tests.md), [hygiene](reviewers/hygiene.md) | always |
| [patterns](reviewers/patterns.md) | `Sources/` |
| [coredata](reviewers/coredata.md) | `Sources/StreamChat/Database/`, `*.xcdatamodeld` |
| [uikit](reviewers/uikit.md) | `Sources/StreamChatUI/`, `Sources/StreamChatCommonUI/` |
| [openapi](reviewers/openapi.md) | `Sources/StreamChat/Generated/OpenAPI/`, `Scripts/openapi*` |

### 3. Run them

- Up to about 200 added and removed lines, not counting generated code, `Tests/` and `TestTools/`: run the checklists yourself, one after another.
- Larger: spawn one read-only subagent per selected checklist, in parallel within the available capacity. Give each one the task description, the SHAs and how to read code at the reviewed revision, the full changed-file list, the diff hunks its checklist covers, and its checklist file. `tests` gets `Tests/` and `TestTools/`. `hygiene` gets everything. The other checklists get `Sources/` and `TestTools/`, narrowed to the paths in the table where it names them. Pass generated OpenAPI files as a file list, not as hunks. Tell each subagent to read only this repository at the reviewed revision. Wait for all results.
- If subagents are unavailable or limited, run the remaining checklists yourself.

The 200-line threshold is a starting value.

### 4. Verify every finding

The main agent owns this step. For each finding, read the cited code at the reviewed revision and confirm it. Drop findings that do not hold. Keep only defects the diff introduces or makes materially worse. Report a repeated pattern once, at its first occurrence. When several checklists report the same defect, merge them into one finding with the highest severity.

### 5. Report

- Confirmed findings by severity, each with `file:line`. High: breaks users, loses data, crashes, or leaks something into this public repository. Medium: wrong behavior in a reachable case, or a `required` rule. Low: conventions, test quality, documentation.
- A behavioral defect gives the trigger, the violated invariant or expected behavior, the impact and the fix. It needs no documented rule.
- A repository-rule violation cites the rule and its label (`required`, `convention`, `pitfall`), plus the trigger, the impact and the fix.
- A test finding names the test and proposes add, delete, merge or parameterize.
- Unresolved questions go in their own list, apart from confirmed findings.
- State the reviewed SHAs, which checklists ran, which were skipped and why. A checklist whose subagent failed or returned nothing is reported as not run. "No findings" is stated only for checklists that completed.
- Only assess. Do not offer to apply fixes.

## Replying to review comments

This applies to the "Reply" intent only.

- Keep replies clear and concise: state the outcome and the fact that decides it in a sentence or two, without restating the comment.
- A reply that says a change was made must let the reviewer see it without searching a larger diff: link the commit when it holds only this fix; otherwise link the exact lines in the commit's diff as a bare URL, `https://github.com/GetStream/<repo>/commit/<full sha>#diff-<sha256 of the file path>R<start>-R<end>` (`L` instead of `R` for removed lines), or quote the changed lines. Don't mention the plain SHA as well, since GitHub turns it into a link to the whole commit.
- A no-action reply explains the reason with the facts found, and links no commit.
- To correct a posted reply, edit it with `gh api -X PATCH repos/GetStream/<repo>/pulls/comments/<id>` instead of adding another.
