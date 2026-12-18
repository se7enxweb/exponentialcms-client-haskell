#!/usr/bin/env bash
# Takes one of the kernel's contracts at a ref (default main) into schema/: CONTRACT=core|extended scripts/sync-contract.sh [ref]
# CONTRACT picks the document: core (share/api/exponential-core.openapi.json, the read API with the editorial, media and
# access feature sets) or extended (share/api/exponential-extended.openapi.json, every kernel feature set). The kernel's
# default is core; this client is generated from core, the default.
set -euo pipefail
cd "$(dirname "$0")/.."
CONTRACT=${CONTRACT:-core}
case "$CONTRACT" in core|extended) ;; *) echo "FAIL CONTRACT=$CONTRACT: use core or extended" >&2; exit 1 ;; esac
file="exponential-$CONTRACT.openapi.json"
ref=${1:-main}
# With GH_TOKEN (the workflow's token) the API call is not subject to the shared anonymous rate limit of the runners
auth=()
if [ -n "${GH_TOKEN:-}" ]; then auth=(-H "Authorization: Bearer $GH_TOKEN"); fi
sha=$(curl -fsSL "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/se7enxweb/exponential/commits/$ref" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sha"])')
curl -fsSL "https://raw.githubusercontent.com/se7enxweb/exponential/$sha/share/api/$file" -o "schema/$file"
hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["info"]["x-exponential-schema-hash"])' "schema/$file")
printf '{\n    "repository": "se7enxweb/exponential",\n    "commit": "%s",\n    "path": "share/api/%s",\n    "schemaHash": "%s"\n}\n' "$sha" "$file" "$hash" > schema/SOURCE.json
echo "PASS schema/$file from se7enxweb/exponential@${sha:0:10}, schema $hash"
