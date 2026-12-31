#!/usr/bin/env bash
# tests/test_user_monitoring_schema.sh
# Regression test for the user-monitoring.arthurvardevanyan.com/v1beta1 User
# JSON schema (custom-standalone-strict/user-monitoring...-v1beta1.json).
#
# The schema is generated from the CRD source of truth in the
# openshift-monitoring-cr-controller repo. When the controller API gains a
# field — e.g. `namespacesWithoutLabelEnforcement`, added so user-defined
# monitoring can exempt PrometheusRule objects from namespace-label
# enforcement — the schema must be regenerated, otherwise kubeconform rejects
# User CRs that legitimately use the new field. This test guards against a
# stale schema silently dropping a field that downstream manifests rely on,
# and against a regenerated schema becoming overly permissive.
#
# Usage:
#   ./tests/test_user_monitoring_schema.sh
#
# Requirements:
#   - kubeconform in PATH
#   - python3 (the jsonschema package is optional; the Draft 4 compile check
#     is skipped when it is not installed)
#   - Run from the repo root

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEMA_DIR="${REPO_ROOT}/custom-standalone-strict"
FIXTURES_DIR="${REPO_ROOT}/tests/fixtures/user-monitoring"

SCHEMA_LOCATION="${SCHEMA_DIR}/{{.ResourceKind}}-{{.Group}}-{{.ResourceAPIVersion}}.json"

SCHEMA_FILE="user-monitoring.arthurvardevanyan.com-v1beta1.json"

PASS=0
FAIL=0
SKIP=0

# Path (from the schema root) to the spec properties map where the new field
# must appear.
SPEC_PROPERTIES='.properties.spec.properties'

_check_field_present() {
    local field="$1"
    if python3 - "${SCHEMA_DIR}/${SCHEMA_FILE}" "${SPEC_PROPERTIES}" "${field}" <<'PY'
import json
import sys

schema = json.load(open(sys.argv[1]))
node = schema
for key in sys.argv[2].lstrip(".").split("."):
    node = node[key]
sys.exit(0 if sys.argv[3] in node else 1)
PY
    then
        echo "  PASS  ${field} present in spec properties"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  ${field} missing from spec properties (stale schema?)"
        FAIL=$((FAIL + 1))
    fi
}

_check_draft4() {
    if ! python3 -c 'import jsonschema' 2>/dev/null; then
        echo "  SKIP  Draft 4 compile check (python3 jsonschema not installed)"
        SKIP=$((SKIP + 1))
        return
    fi
    if python3 - "${SCHEMA_DIR}/${SCHEMA_FILE}" <<'PY'
import json
import sys

from jsonschema import Draft4Validator

Draft4Validator.check_schema(json.load(open(sys.argv[1])))
PY
    then
        echo "  PASS  ${SCHEMA_FILE} compiles as JSON Schema Draft 4"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  ${SCHEMA_FILE} does not compile as JSON Schema Draft 4"
        FAIL=$((FAIL + 1))
    fi
}

_run() {
    local desc="$1"
    local file="$2"
    local expect="$3" # "pass" or "fail"
    local output
    local exit_code=0

    output=$(kubeconform \
        -schema-location "${SCHEMA_LOCATION}" \
        "${file}" 2>&1) || exit_code=$?

    if [[ ${expect} == "pass" && ${exit_code} -eq 0 ]] || \
       [[ ${expect} == "fail" && ${exit_code} -ne 0 ]]; then
        echo "  PASS  ${desc}"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  ${desc} (expected ${expect}, kubeconform exit=${exit_code})"
        echo "        got: ${output}"
        FAIL=$((FAIL + 1))
    fi
}

echo ""
echo "user-monitoring.arthurvardevanyan.com User schema tests"
echo "Schema dir: ${SCHEMA_DIR}"
echo "============================================================"

echo ""
echo "--- Schema structure checks (regression) ---"
_check_field_present "namespacesWithoutLabelEnforcement"

echo ""
echo "--- Draft 4 schema compile check ---"
_check_draft4

echo ""
echo "--- kubeconform manifest validation ---"
_run "User CR with namespacesWithoutLabelEnforcement" "${FIXTURES_DIR}/user-workload-valid.yaml" "pass"
_run "User CR with unknown field is rejected" "${FIXTURES_DIR}/user-workload-invalid-unknown-field.yaml" "fail"

echo ""
echo "============================================================"
echo "Results: ${PASS} passed, ${FAIL} failed, ${SKIP} skipped"
echo ""

if [[ ${FAIL} -gt 0 ]]; then
    exit 1
fi
