#!/usr/bin/env bash
#
# Usage: ./Scripts/setVendoredVersion.sh DifferenceKit 1.3.0
#
# Records the version of a vendored library in Scripts/vendored-dependencies.json. The update scripts call it after
# copying the sources, so the file always matches the code in Sources/.

set -euo pipefail

name=${1:?"→ Missing name, such as DifferenceKit"}
version=${2:?"→ Missing version, such as 1.3.0"}
file=Scripts/vendored-dependencies.json

if ! jq -e --arg name "$name" 'has($name)' "$file" > /dev/null; then
	echo "→ $name is not listed in $file"
	exit 1
fi

updated=$(jq --arg name "$name" --arg version "$version" '.[$name].version = $version' "$file")
echo "$updated" > "$file"
