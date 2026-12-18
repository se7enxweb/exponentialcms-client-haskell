#!/usr/bin/env python3
"""Validates the contract in schema/ as OpenAPI 3.1 (openapi-spec-validator). Exit 1 when it is not valid."""
import json
import os
import sys

from openapi_spec_validator import OpenAPIV31SpecValidator

# CONTRACT=core|extended picks the document, as in scripts/sync-contract.sh (default core)
path = sys.argv[1] if len(sys.argv) > 1 else f"schema/exponential-{os.environ.get('CONTRACT', 'core')}.openapi.json"
document = json.load(open(path))
errors = list(OpenAPIV31SpecValidator(document).iter_errors())
for error in errors[:20]:
    print(error.message, file=sys.stderr)
if errors or not str(document.get("openapi", "")).startswith("3.1"):
    print(f"FAIL {path} is not valid OpenAPI 3.1", file=sys.stderr)
    sys.exit(1)
print(f"PASS {path} is valid OpenAPI {document['openapi']}, schema {document['info']['x-exponential-schema-hash']}")
