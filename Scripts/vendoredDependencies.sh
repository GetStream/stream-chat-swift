#!/usr/bin/env bash
#
# Usage: ./Scripts/vendoredDependencies.sh
#
# Prints a dependency submission snapshot (https://docs.github.com/rest/dependency-graph/dependency-submission) of the
# libraries vendored into Sources/, so the dependency graph, Dependabot alerts and dependency review cover them.

set -euo pipefail

file=Scripts/vendored-dependencies.json

jq \
	--arg sha "${GITHUB_SHA:-$(git rev-parse HEAD)}" \
	--arg ref "${GITHUB_REF:-refs/heads/$(git rev-parse --abbrev-ref HEAD)}" \
	--arg run_id "${GITHUB_RUN_ID:-local}" \
	--arg url "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-GetStream/stream-chat-swift}" \
	--arg scanned "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
	--arg file "$file" \
	'{
		version: 0,
		sha: $sha,
		ref: $ref,
		job: {correlator: "vendored-dependencies", id: $run_id},
		detector: {name: "vendored-dependencies", version: "1.0.0", url: $url},
		scanned: $scanned,
		manifests: {($file): {
			name: $file,
			file: {source_location: $file},
			resolved: with_entries(.value = {
				package_url: "\(.value.purl)@\(.value.version)",
				relationship: "direct",
				scope: "runtime"
			})
		}}
	}' "$file"
