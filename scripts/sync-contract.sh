#!/usr/bin/env bash
# Takes the kernel's core contract at a ref (default main) into schema/: scripts/sync-contract.sh [ref]
# GITHUB_TOKEN, when set, authenticates the GitHub API call (the anonymous rate limit is low).
set -euo pipefail
cd "$(dirname "$0")/.."
ref=${1:-main}
auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then auth=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
sha=$(curl -fsSL "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/se7enxweb/exponential/commits/$ref" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sha"])')
curl -fsSL "https://raw.githubusercontent.com/se7enxweb/exponential/$sha/share/api/exponential-core.openapi.json" -o schema/exponential-core.openapi.json
hash=$(python3 -c 'import json; print(json.load(open("schema/exponential-core.openapi.json"))["info"]["x-exponential-schema-hash"])')
printf '{\n    "repository": "se7enxweb/exponential",\n    "commit": "%s",\n    "path": "share/api/exponential-core.openapi.json",\n    "schemaHash": "%s"\n}\n' "$sha" "$hash" > schema/SOURCE.json
echo "PASS schema from se7enxweb/exponential@${sha:0:10}, schema $hash"
