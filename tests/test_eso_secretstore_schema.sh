#!/usr/bin/env bash
# tests/test_eso_secretstore_schema.sh
# Regression test for the External Secrets Operator v1 SecretStore and
# ClusterSecretStore JSON schemas.
#
# openapi2jsonschema.py's additional_properties() treats the whitelist rule
# property-name map as a schema (a rule field is literally named "properties")
# and injects "additionalProperties": false into it. Under JSON Schema Draft 4
# (kubeconform's default) a boolean is not a valid schema, so kubeconform
# failed to compile the schema and masked the error as:
#   could not find schema for SecretStore
# See the README "Fixing Bad CRD" section for the documented yq cleanup.
#
# Usage:
#   ./tests/test_eso_secretstore_schema.sh
#
# Requirements:
#   - kubeconform in PATH
#   - python3 (the jsonschema package is optional; the Draft 4 compile check
#     is skipped when it is not installed)
#   - Run from the repo root

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEMA_DIR="${REPO_ROOT}/custom-standalone-strict"
FIXTURES_DIR="${REPO_ROOT}/tests/fixtures/eso"

SCHEMA_LOCATION="${SCHEMA_DIR}/{{.ResourceKind}}-{{.Group}}-{{.ResourceAPIVersion}}.json"

PASS=0
FAIL=0
SKIP=0

# Path (from the schema root) to the whitelist rule property-name map where
# the invalid additionalProperties boolean was injected.
RULES_ITEMS_PROPERTIES='.properties.spec.properties.provider.properties.crd.properties.whitelist.properties.rules.items.properties'

_check_misplaced_node() {
    local schema_file="$1"
    if python3 - "${SCHEMA_DIR}/${schema_file}" "${RULES_ITEMS_PROPERTIES}" <<'PY'
import json
import sys

schema = json.load(open(sys.argv[1]))
node = schema
for key in sys.argv[2].lstrip(".").split("."):
    node = node[key]
sys.exit(1 if "additionalProperties" in node else 0)
PY
    then
        echo "  PASS  no misplaced additionalProperties in ${schema_file}"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  ${schema_file}: misplaced additionalProperties present under ${RULES_ITEMS_PROPERTIES}"
        FAIL=$((FAIL + 1))
    fi
}

_check_draft4() {
    local schema_file="$1"
    if ! python3 -c 'import jsonschema' 2>/dev/null; then
        echo "  SKIP  Draft 4 compile check for ${schema_file} (python3 jsonschema not installed)"
        SKIP=$((SKIP + 1))
        return
    fi
    if python3 - "${SCHEMA_DIR}/${schema_file}" <<'PY'
import json
import sys

from jsonschema import Draft4Validator

Draft4Validator.check_schema(json.load(open(sys.argv[1])))
PY
    then
        echo "  PASS  ${schema_file} compiles as JSON Schema Draft 4"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  ${schema_file} does not compile as JSON Schema Draft 4"
        FAIL=$((FAIL + 1))
    fi
}

_run() {
    local desc="$1"
    local file="$2"
    local output
    local exit_code=0

    output=$(kubeconform -strict \
        -schema-location "${SCHEMA_LOCATION}" \
        "${file}" 2>&1) || exit_code=$?

    if [[ ${exit_code} -eq 0 ]]; then
        echo "  PASS  ${desc}"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  ${desc}"
        echo "        got: ${output}"
        FAIL=$((FAIL + 1))
    fi
}

echo ""
echo "External Secrets Operator v1 schema tests (SecretStore / ClusterSecretStore)"
echo "Schema dir: ${SCHEMA_DIR}"
echo "============================================================"

echo ""
echo "--- Malformed node checks (regression) ---"
_check_misplaced_node "secretstore-external-secrets.io-v1.json"
_check_misplaced_node "clustersecretstore-external-secrets.io-v1.json"

echo ""
echo "--- Draft 4 schema compile checks ---"
_check_draft4 "secretstore-external-secrets.io-v1.json"
_check_draft4 "clustersecretstore-external-secrets.io-v1.json"

echo ""
echo "--- kubeconform manifest validation (exercises whitelist rules) ---"
_run "SecretStore with whitelist rules" "${FIXTURES_DIR}/secretstore-valid.yaml"
_run "ClusterSecretStore with whitelist rules" "${FIXTURES_DIR}/clustersecretstore-valid.yaml"

echo ""
echo "============================================================"
echo "Results: ${PASS} passed, ${FAIL} failed, ${SKIP} skipped"
echo ""

if [[ ${FAIL} -gt 0 ]]; then
    exit 1
fi
