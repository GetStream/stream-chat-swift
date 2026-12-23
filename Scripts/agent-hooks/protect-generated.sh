#!/usr/bin/env bash
# PreToolUse hook for Claude Code (Edit, MultiEdit, Write) and Codex (apply_patch).
# Blocks edits to the paths in Scripts/generated-paths.tsv. Best effort: shell writes
# bypass it, and Scripts/verify.sh checks the result. Fails closed when it cannot
# read its input or the inventory.
set -uo pipefail
block() { echo "protect-generated: $*" >&2; exit 2; }

# The inventory is the one next to this script, whatever directory the session is in.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)" || block "cannot find the checkout of this hook"
common="$(git -C "$root" rev-parse --git-common-dir 2>/dev/null)" || block "not inside a git checkout"
repository="$(cd "$root" && cd "$common" && pwd -P)"
command -v jq >/dev/null || block "jq is required (brew install jq)"
inventory="$root/Scripts/generated-paths.tsv"
[[ -r $inventory ]] || block "cannot read $inventory"

input="$(cat)"
targets="$(jq -er '
  if .tool_name == "apply_patch" then
    .tool_input.command | strings | split("\n")[]
    | capture("^\\*\\*\\* (?:(?:Add|Update|Delete) File|Move to): (?<p>.+)$")? | .p
  else
    (.tool_input.file_path? // empty), (.tool_input.edits[]?.file_path? // empty)
  end' <<<"$input" 2>/dev/null)" || block "could not read the edited paths"
cwd="$(jq -r '.cwd // empty' <<<"$input")"
cwd="${cwd:-$PWD}"

# Prints the physical absolute path. The file and some parents may not exist yet.
resolve() {
  local path="$1" dir rest
  [[ $path == /* ]] || path="$cwd/$path"
  dir="$(dirname "$path")"
  rest="$(basename "$path")"
  while [[ ! -d $dir ]]; do
    rest="$(basename "$dir")/$rest"
    dir="$(dirname "$dir")"
  done
  printf '%s/%s\n' "$(cd "$dir" && pwd -P)" "$rest"
}

# Prints the checkout root a path belongs to: this checkout, or another worktree of
# the same repository, which a session started here can also edit.
checkout_of() {
  local dir top
  dir="$(dirname "$1")"
  while [[ ! -d $dir ]]; do dir="$(dirname "$dir")"; done
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { printf '%s\n' "$root"; return; }
  if [[ "$(cd "$dir" && cd "$(git rev-parse --git-common-dir)" && pwd -P)" == "$repository" ]]; then
    (cd "$top" && pwd -P)
  else
    printf '%s\n' "$root"
  fi
}

# The whole inventory must be well formed before any path is matched.
rows=0
while IFS=$'\t' read -r prefix kind how; do
  [[ -z $prefix || $prefix == \#* ]] && continue
  [[ -n $kind && -n $how ]] || block "malformed row in $inventory: $prefix"
  rows=$((rows + 1))
done < "$inventory"
(( rows > 0 )) || block "$inventory has no rows"

blocked=""
while IFS= read -r target; do
  [[ -z $target ]] && continue
  path="$(resolve "$target")"
  [[ $path == */../* || $path == */./* ]] && block "cannot resolve $target"
  rel="${path#"$(checkout_of "$path")"/}"
  while IFS=$'\t' read -r prefix kind how; do
    [[ -z $prefix || $prefix == \#* ]] && continue
    if [[ $prefix == */ && $rel == "$prefix"* ]] || [[ $rel == "$prefix" ]]; then
      blocked+="$rel: $how"$'\n'
    fi
  done < "$inventory"
done <<<"$targets"

if [[ -n $blocked ]]; then
  printf 'Blocked edit to generated or vendored code.\n%s' "$blocked" >&2
  exit 2
fi
exit 0
