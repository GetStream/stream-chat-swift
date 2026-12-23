#!/usr/bin/env bash
# Usage: Scripts/verify.sh [fast|plans|interface|full] [base-ref]
#   fast:      lint, format, generated-code guards and a hygiene scan on changes since base-ref.
#   plans:     print the unit-test plans CI runs for these changes, one per line, and exit.
#   interface: compare the public interface of the working tree with base-ref. Never switches branches.
#   full:      fast, then run those plans with xcodebuild. A plan that runs no tests fails.
# E2E, integration, app builds and the tvOS build stay CI-only.
# Exit codes: 0 passed, 1 a check failed, 64 usage, 65 invalid inventory, 69 tool not installed, 70 cannot read CI config.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

tier="${1:-fast}"
case "$tier" in
  fast|plans|interface|full) ;;
  *) echo "usage: Scripts/verify.sh [fast|plans|interface|full] [base-ref]" >&2; exit 64 ;;
esac
base="${2:-origin/develop}"
merge_base="$(git merge-base HEAD "$base")"
inventory=Scripts/generated-paths.tsv
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0
warnings=0
fail() { echo "FAIL: $*"; failed=1; }
warn() { echo "WARN: $*"; warnings=$((warnings + 1)); }

git diff --name-only --no-renames -z "$merge_base" > "$tmp/tracked"
git ls-files -z --others --exclude-standard > "$tmp/untracked"
cat "$tmp/tracked" "$tmp/untracked" | tr '\0' '\n' | sort -u > "$tmp/changed"
changed() { grep -E "$1" "$tmp/changed" || true; }

# Mirrors the llc, ui and common_ui groups of lane :impact_analysis in fastlane/Fastfile.
select_plans() {
  local shared='^(Tests/Shared/|Package\.swift$|StreamChat\.xcodeproj/project\.xcworkspace/xcshareddata/swiftpm/Package\.resolved$)'
  [[ -z "$(changed "$shared|^(Sources/StreamChat/|Tests/StreamChatTests/|TestTools/StreamChatTestTools/)")" ]] || echo StreamChat
  [[ -z "$(changed "$shared|^(Sources/|Tests/StreamChatUITests/)")" ]] || echo StreamChatUI
  [[ -z "$(changed "$shared|^(Sources/|Tests/StreamChatCommonUITests/)")" ]] || echo StreamChatCommonUI
}
if [[ $tier == plans ]]; then
  select_plans
  exit 0
fi

if [[ $tier == interface ]]; then
  command -v interface-analyser > /dev/null || { echo "interface: NOT RUN (interface-analyser is not installed)"; exit 69; }
  mkdir "$tmp/base"
  git archive "$merge_base" Sources | tar -x -C "$tmp/base" || { echo "interface: FAILED (could not extract the base sources)"; exit 1; }
  # The analyser exits 0 on some failures, so the output files decide.
  interface-analyser analysis Sources/ "$tmp/current.json" > /dev/null 2>&1 || true
  interface-analyser analysis "$tmp/base/Sources/" "$tmp/previous.json" > /dev/null 2>&1 || true
  [[ -s "$tmp/current.json" && -s "$tmp/previous.json" ]] || { echo "interface: FAILED (analysis produced no output)"; exit 1; }
  interface-analyser diff "$tmp/current.json" "$tmp/previous.json" "$tmp/report.md" > "$tmp/diff.log" 2>&1 || { cat "$tmp/diff.log"; echo "interface: FAILED (diff)"; exit 1; }
  if [[ -s "$tmp/report.md" ]]; then
    cat "$tmp/report.md"
    printf '\ninterface: CHANGED\n'
  else
    echo "interface: no changes"
  fi
  exit 0
fi

# The whole inventory must be valid before any path is matched.
[[ -r $inventory ]] || { echo "$inventory: missing or unreadable" >&2; exit 65; }
rows=0
: > "$tmp/paths"
while IFS=$'\t' read -r path kind how extra; do
  [[ -z $path || $path == \#* ]] && continue
  rows=$((rows + 1))
  case "$kind" in openapi|sourcery|swiftgen|release|vendored) ;; *) kind="" ;; esac
  [[ $path != /* && $path != *..* && -n $kind && -n $how && -z ${extra:-} ]] || { echo "$inventory: invalid row for '$path'" >&2; exit 65; }
  echo "$path" >> "$tmp/paths"
done < "$inventory"
(( rows > 0 )) || { echo "$inventory: no rows" >&2; exit 65; }
[[ -z "$(sort "$tmp/paths" | uniq -d)" ]] || { echo "$inventory: duplicate path" >&2; exit 65; }

# Generated and vendored paths: one rule per kind in the inventory.
: > "$tmp/protected"
while IFS=$'\t' read -r path kind how; do
  [[ -z $path || $path == \#* ]] && continue
  if [[ $path == */ ]]; then
    hits="$(awk -v p="$path" 'index($0, p) == 1' "$tmp/changed")"
  else
    hits="$(awk -v p="$path" '$0 == p' "$tmp/changed")"
  fi
  [[ -z $hits ]] && continue
  printf '%s\n' "$hits" >> "$tmp/protected"
  case "$kind" in
    openapi)  [[ -n "$(changed '^Scripts/openapi')" ]] || warn "$path changed without generator changes. Fine after a regeneration from a newer spec, never by hand. $how" ;;
    sourcery) [[ -n "$(changed '(\.sourcery\.yml|PredefinedFilter\.stencil|ChannelListQuery\.swift|ChannelListSortingKey\.swift)$')" ]] || fail "$path changed without its inputs. $how" ;;
    swiftgen) [[ -n "$(changed '(\.strings|\.stringsdict|\.swiftgen\.yml|L10n_template\.stencil)$')" ]] || fail "$path changed without its inputs. $how" ;;
    vendored) [[ -n "$(changed '^Scripts/vendored-dependencies\.json$')" ]] || fail "$path changed by hand. $how" ;;
    release)  fail "$path changed. $how" ;;
  esac
done < "$inventory"

swift_files=()
while IFS= read -r f; do
  [[ -f $f ]] && swift_files+=("$f")
done < <(changed '\.swift$' | grep -vxFf "$tmp/protected" || true)
if (( ${#swift_files[@]} > 0 )); then
  pinned() { sed -n "s/^export $1='\\(.*\\)'.*/\\1/p" Githubfile; }
  [[ "$(swiftlint version)" == "$(pinned SWIFT_LINT_VERSION)" ]] || warn "swiftlint $(swiftlint version) is not the pinned $(pinned SWIFT_LINT_VERSION), so results can differ from CI; run Scripts/bootstrap.sh"
  [[ "$(swiftformat --version)" == "$(pinned SWIFT_FORMAT_VERSION)" ]] || warn "swiftformat $(swiftformat --version) is not the pinned $(pinned SWIFT_FORMAT_VERSION), so results can differ from CI; run Scripts/bootstrap.sh"
  lint_output="$(swiftlint lint --config .swiftlint.yml --strict --quiet --force-exclude "${swift_files[@]}" 2>&1)" && lint_status=0 || lint_status=$?
  # SwiftLint exits non-zero when .swiftlint.yml excludes every changed file, such as a tests-only change.
  if (( lint_status )) && [[ $lint_output != *"No lintable files found"* ]]; then
    printf '%s\n' "$lint_output"
    fail "swiftlint"
  fi
  swiftformat --lint --quiet --config .swiftformat "${swift_files[@]}" || fail "swiftformat (fix: swiftformat --config .swiftformat <files>)"
fi

# Hygiene: report file, line and category. Never print the matched text.
scan='
function report(what) { printf "%s:%d: %s\n", file, line, what; found = 1 }
function check(text) {
  if (text ~ "/Users/[A-Za-z0-9._-]+/") report("absolute home path")
  if (text ~ "-----BEGIN [A-Z ]*PRIVATE KEY-----") report("private key")
  if (match(text, "AKIA[0-9A-Z]+") && RLENGTH >= 20) report("AWS access key id")
}
END { exit found }'
git diff -U0 --no-color --no-renames "$merge_base" | awk "$scan"'
  /^\+\+\+ / { file = substr($0, 7); next }
  /^@@ /     { split($3, a, /[+,]/); line = a[2]; next }
  /^\+/      { check(substr($0, 2)); line++ }' || fail "hygiene: see the lines above (values not shown)"
while IFS= read -r -d '' f; do
  [[ -f $f && ! -L $f ]] || continue
  grep -Iq '' "$f" || continue
  awk -v file="$f" "$scan"'{ line = NR; check($0) }' "$f" || fail "hygiene: see the lines above (values not shown)"
done < "$tmp/untracked"

if [[ $tier == full ]]; then
  if (( failed )); then
    echo "Skipping tests: fast checks failed"
  else
    destination="$(sed -n 's/.*IOS_SIMULATOR_DEVICE: "\(.*\) (\(.*\))".*/platform=iOS Simulator,name=\1,OS=\2/p' .github/workflows/smoke-checks.yml)"
    [[ -n $destination ]] || { echo "cannot read IOS_SIMULATOR_DEVICE from .github/workflows/smoke-checks.yml" >&2; exit 70; }
    plans="$(select_plans)"
    [[ -n $plans ]] || echo "full: no unit-test plan covers these changes"
    for plan in $plans; do
      bundle="$tmp/$plan.xcresult"
      if xcodebuild test -project StreamChat.xcodeproj -scheme "$plan" -testPlan "$plan" \
        -destination "$destination" -resultBundlePath "$bundle" -quiet > "$tmp/$plan.log" 2>&1; then
        count="$(xcrun xcresulttool get test-results summary --path "$bundle" --compact | jq -r '.totalTestCount')" || count=0
        if [[ $count =~ ^[1-9][0-9]*$ ]]; then echo "tests: $plan ran $count tests"; else fail "tests: $plan ran no tests"; fi
      else
        fail "tests: $plan"
        if [[ -d $bundle ]]; then
          xcrun xcresulttool get test-results summary --path "$bundle" --compact 2> /dev/null \
            | jq -r '.testFailures[]? | "  \(.testIdentifierString): \(.failureText)"' | head -40 || true
        fi
        grep -E ': error:|\*\* (BUILD|TEST) ' "$tmp/$plan.log" | head -20 || true
      fi
    done
    echo "Not run locally (CI only): E2E, integration, demo and example app builds, tvOS build"
  fi
fi

if (( failed )); then
  echo "verify $tier: FAILED"
elif (( warnings )); then
  echo "verify $tier: OK with $warnings warning(s), repeat them in the report"
else
  echo "verify $tier: OK"
fi
exit "$failed"
