#!/usr/bin/env bash
# Generates src/ExponentialCMS/Models.hs and src/ExponentialCMS/API.hs from schema/exponential-$CONTRACT.openapi.json
# (scripts/generate.py). Never edit the generated files: change the generator and run this again.
set -euo pipefail
cd "$(dirname "$0")/.."
# CONTRACT=core|extended picks the kernel document (scripts/sync-contract.sh); default core
CONTRACT=${CONTRACT:-core}
case "$CONTRACT" in core|extended) ;; *) echo "FAIL CONTRACT=$CONTRACT: use core or extended" >&2; exit 1 ;; esac
python3 scripts/generate.py
