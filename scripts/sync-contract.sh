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
# With GH_TOKEN or GITHUB_TOKEN (the workflow's token) the API call is not subject to the shared anonymous rate limit
token=${GH_TOKEN:-${GITHUB_TOKEN:-}}
auth=()
if [ -n "$token" ]; then auth=(-H "Authorization: Bearer $token"); fi
# fetch URL OUT [curl options]: up to 5 tries, waiting 2, 4, 8 and 16 s between them, on a network error, 429 or 5xx
# (the transient failures of GitHub); any other status is final. Names the URL and the last status when it gives up.
fetch() {
  local url=$1 out=$2 try=1 delay=2 code
  shift 2
  while :; do
    code=$(curl -sSL -w '%{http_code}' -o "$out.part" "$@" "$url") || code=000
    case "$code" in 2??) mv "$out.part" "$out"; return 0 ;; 000|429|5??) ;; *) break ;; esac
    [ "$try" -ge 5 ] && break
    echo "retry $try/4 in ${delay} s: $url (HTTP $code)" >&2
    sleep "$delay"; try=$((try + 1)); delay=$((delay * 2))
  done
  rm -f "$out.part"
  echo "FAIL $url: HTTP $code after $try tries" >&2
  return 1
}
api="https://api.github.com/repos/se7enxweb/exponential/commits/$ref"
commit=$(mktemp)
trap 'rm -f "$commit"' EXIT
fetch "$api" "$commit" "${auth[@]}" -H 'Accept: application/vnd.github+json'
sha=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sha") or "")' "$commit")
if [ -z "$sha" ]; then echo "FAIL $api: no commit for $ref" >&2; exit 1; fi
fetch "https://raw.githubusercontent.com/se7enxweb/exponential/$sha/share/api/$file" "schema/$file"
hash=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["info"]["x-exponential-schema-hash"])' "schema/$file")
printf '{\n    "repository": "se7enxweb/exponential",\n    "commit": "%s",\n    "path": "share/api/%s",\n    "schemaHash": "%s"\n}\n' "$sha" "$file" "$hash" > schema/SOURCE.json
echo "PASS schema/$file from se7enxweb/exponential@${sha:0:10}, schema $hash"
