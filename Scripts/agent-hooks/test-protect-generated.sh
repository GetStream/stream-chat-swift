#!/usr/bin/env bash
# Tests for protect-generated.sh. Exits non-zero when a case has an unexpected status.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
hook=Scripts/agent-hooks/protect-generated.sh
failures=0
check() {
  if [[ $2 == "$1" ]]; then echo "ok   $3"; else echo "FAIL $3: exit $2, want $1"; failures=1; fi
}
expect() {
  printf '%s' "$3" | "$hook" > /dev/null 2>&1
  check "$1" $? "$2"
}
# Runs the hook in a throwaway repository whose inventory is the given text ("-" for none).
with_inventory() {
  local dir status
  dir="$(mktemp -d)"
  git -C "$dir" init -q
  mkdir -p "$dir/Scripts/agent-hooks"
  cp "$hook" "$dir/Scripts/agent-hooks/"
  [[ $3 == - ]] || printf '%b' "$3" > "$dir/Scripts/generated-paths.tsv"
  (cd "$dir" && edit Sources/A.swift | Scripts/agent-hooks/protect-generated.sh > /dev/null 2>&1)
  status=$?
  rm -rf "$dir"
  check "$1" "$status" "$2"
}
# Runs the hook from a throwaway repository on a path in a second worktree of it, and on a path in another repository.
with_worktree() {
  local dir status
  dir="$(cd "$(mktemp -d)" && pwd -P)"
  git -C "$dir" init -q main
  mkdir -p "$dir/main/Scripts/agent-hooks"
  cp "$hook" "$dir/main/Scripts/agent-hooks/"
  printf 'Sources/Gen/\topenapi\tRegenerate.\n' > "$dir/main/Scripts/generated-paths.tsv"
  git -C "$dir/main" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m initial
  git -C "$dir/main" worktree add -q "$dir/second" > /dev/null 2>&1
  git -C "$dir" init -q other
  (cd "$dir/main" && edit "$dir/second/Sources/Gen/A.swift" | Scripts/agent-hooks/protect-generated.sh > /dev/null 2>&1)
  check 2 $? "generated path in another worktree"
  (cd "$dir/main" && edit "$dir/second/Sources/A.swift" | Scripts/agent-hooks/protect-generated.sh > /dev/null 2>&1)
  check 0 $? "regular path in another worktree"
  (cd "$dir/main" && edit "$dir/other/Sources/Gen/A.swift" | Scripts/agent-hooks/protect-generated.sh > /dev/null 2>&1)
  check 0 $? "same path in another repository"
  (cd "$dir/second" && edit Sources/Gen/A.swift | "$dir/main/Scripts/agent-hooks/protect-generated.sh" > /dev/null 2>&1)
  check 2 $? "relative generated path, session in another worktree"
  (cd "$dir/other" && edit CHANGELOG.md | "$dir/main/Scripts/agent-hooks/protect-generated.sh" > /dev/null 2>&1)
  check 0 $? "session in a checkout without an inventory"
  rm -rf "$dir"
}
edit() { jq -nc --arg p "$1" '{tool_name:"Edit",tool_input:{file_path:$p}}'; }
patch() { jq -nc --arg p "$1" --arg cwd "$2" '{tool_name:"apply_patch",cwd:$cwd,tool_input:{command:$p}}'; }

expect 2 "generated output" "$(edit Sources/StreamChat/Generated/OpenAPI/Foo.swift)"
expect 2 "leading ./" "$(edit ./Sources/StreamChat/Generated/OpenAPI/Foo.swift)"
expect 2 "dot segments" "$(edit Sources/StreamChat/Models/../Generated/OpenAPI/Foo.swift)"
expect 2 "dot segments through a missing folder" "$(edit Sources/Missing/../StreamChat/Generated/OpenAPI/Foo.swift)"
expect 2 "exact file" "$(edit Sources/StreamChat/Generated/PredefinedFilter+Generated.swift)"
expect 0 "sibling of an exact file" "$(edit Sources/StreamChat/Generated/PredefinedFilter+Generated.swift.orig)"
expect 0 "Sourcery template" "$(edit Sources/StreamChat/Generated/PredefinedFilter.stencil)"
expect 2 "locked SwiftGen template" "$(edit Sources/StreamChatCommonUI/Generated/L10n_template.stencil)"
expect 0 "absolute path with a space" "$(edit "$PWD/Sources/StreamChat/Models/My File.swift")"
expect 2 "patch moving a file into vendored code" "$(patch $'*** Begin Patch\n*** Update File: Sources/StreamChat/Models/A.swift\n*** Move to: Sources/StreamChatUI/StreamDifferenceKit/A.swift\n*** End Patch\n' "$PWD")"
expect 2 "patch mixing allowed and protected files" "$(patch $'*** Begin Patch\n*** Update File: Sources/StreamChat/Models/A.swift\n*** Add File: Sources/StreamChatUI/StreamDifferenceKit/B.swift\n*** End Patch\n' "$PWD")"
expect 2 "patch from a nested cwd" "$(patch $'*** Begin Patch\n*** Update File: Generated/L10n.swift\n*** End Patch\n' "$PWD/Sources/StreamChatCommonUI")"
expect 0 "patch to regular code" "$(patch $'*** Begin Patch\n*** Update File: Sources/StreamChat/Models/A.swift\n*** End Patch\n' "$PWD")"
expect 2 "malformed input" 'not json'
with_inventory 2 "missing inventory" -
with_inventory 2 "inventory without rows" '# path\tkind\thow\n'
with_inventory 2 "inventory row without instructions" 'Sources/Gen/\topenapi\n'
with_inventory 0 "valid inventory, unrelated path" 'Sources/Gen/\topenapi\tRegenerate.\n'
with_worktree
exit "$failures"
