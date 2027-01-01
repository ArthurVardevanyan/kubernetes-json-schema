#!/usr/bin/env bash

set -euo pipefail

# Dump the CRDs from the currently connected cluster and regenerate the JSON
# schemas in custom-standalone-strict/, then apply the known schema fixes.
# This automates the "Dumping From a Cluster" and "Fixing Bad CRD" sections
# of README.md.
#
# NOTE: Do not dump from a cluster that doesn't have the latest versions of
# the stuff installed (OCP + addons); generally sb0100 is the newest.

usage() {
  cat <<EOF
Usage: $(basename "${BASH_SOURCE[0]}") [-y|--yes]

Dump CRDs from the current kubectl context into custom-standalone-strict/
and apply the known schema fixes.

Options:
  -y, --yes   Skip the confirmation prompt.
  -h, --help  Show this help.
EOF
}

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${REPO_ROOT}"

ASSUME_YES=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -y | --yes) ASSUME_YES=true; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

# The dump file lives in custom-standalone-strict/ because openapi2jsonschema.py
# writes schema files to the current working directory. Make sure it does not
# leak when the script fails midway.
DUMP_FILE="${REPO_ROOT}/custom-standalone-strict/dump.yaml"
cleanup() { rm -f "${DUMP_FILE}"; }
trap cleanup EXIT

# --- Pre-flight checks -------------------------------------------------------

command -v kubectl >/dev/null 2>&1 || { echo "error: kubectl not found in PATH" >&2; exit 1; }
command -v yq >/dev/null 2>&1 || { echo "error: yq not found in PATH (need mikefarah/yq v4)" >&2; exit 1; }

# openapi2jsonschema.py needs pyyaml. Prefer the repo's venv when it is usable,
# otherwise fall back to the system python3.
if [[ -x "${REPO_ROOT}/.venv/bin/python" ]] && "${REPO_ROOT}/.venv/bin/python" -c 'import yaml' >/dev/null 2>&1; then
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/.venv/bin/activate"
elif ! python3 -c 'import yaml' >/dev/null 2>&1; then
  echo "error: python3 pyyaml module not found (pip3 install pyyaml)" >&2
  exit 1
fi

if ! kubectl get crd >/dev/null 2>&1; then
  echo "error: cannot reach the cluster (kubectl get crd failed)" >&2
  exit 1
fi

CONTEXT="$(kubectl config current-context)"
CRD_COUNT="$(kubectl get crd --no-headers | wc -l | tr -d '[:space:]')"

echo "Current kubectl context: ${CONTEXT} (${CRD_COUNT} CRDs)"
echo "NOTE: dump from a cluster that has the latest OCP + addons installed (generally sb0100 is the newest)."

if [[ "${ASSUME_YES}" != true ]]; then
  read -rp "Dump CRDs from '${CONTEXT}' into custom-standalone-strict/? [y/N] " reply
  case "${reply}" in
    [yY] | [yY][eE][sS]) ;;
    *) echo "Aborted." >&2; exit 1 ;;
  esac
fi

# --- Dump --------------------------------------------------------------------

cd "${REPO_ROOT}/custom-standalone-strict"
kubectl get crd -o yaml >dump.yaml
export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
"${REPO_ROOT}/openapi2jsonschema.py" dump.yaml
rm -f dump.yaml
cd "${REPO_ROOT}"

# --- Fixing bad CRDs ---------------------------------------------------------
# Some dumped schemas need post-processing (see README.md "Fixing Bad CRD").
# Files are skipped when the corresponding CRD is not installed on the cluster.

run_yq_fix() {
  local file="custom-standalone-strict/$1"
  local expr="$2"
  if [[ -f "${file}" ]]; then
    echo "Fix: ${file}"
    yq eval "${expr}" -i "${file}"
  else
    echo "Skip: ${file} (not present)"
  fi
}

run_yq_fix hyperconverged-hco.kubevirt.io-v1beta1.json '.properties.metadata.additionalProperties = true'
run_yq_fix hyperconverged-hco.kubevirt.io-v1.json '.properties.metadata.additionalProperties = true'
run_yq_fix egressfirewall-k8s.ovn.org-v1.json '.properties.metadata.additionalProperties = true'
run_yq_fix logfilemetricexporter-logging.openshift.io-v1alpha1.json '.properties.metadata.additionalProperties = true'
# Fix FlowCollector metadata to allow annotations and labels (cluster-scoped singleton with strict name pattern)
run_yq_fix flowcollector-flows.netobserv.io-v1beta2.json '.properties.metadata.properties.annotations = {"additionalProperties": {"type": "string"}, "type": "object"} | .properties.metadata.properties.labels = {"additionalProperties": {"type": "string"}, "type": "object"}'
# Fix ESO v1 SecretStore/ClusterSecretStore schemas: a whitelist rule CRD field is literally
# named "properties", so openapi2jsonschema.py's additional_properties() treats the enclosing
# property-name map as a schema and injects "additionalProperties": false into it. A boolean
# is not a valid JSON Schema Draft 4 schema, so kubeconform fails to compile the file and
# masks the error as "could not find schema for SecretStore". Delete the misplaced boolean
# (idempotent: del is a no-op when the key is absent).
run_yq_fix secretstore-external-secrets.io-v1.json 'del(.properties.spec.properties.provider.properties.crd.properties.whitelist.properties.rules.items.properties.additionalProperties)'
run_yq_fix clustersecretstore-external-secrets.io-v1.json 'del(.properties.spec.properties.provider.properties.crd.properties.whitelist.properties.rules.items.properties.additionalProperties)'

# Fix Tekton Task/Pipeline schema by adding required JSON Schema properties
# (only if not already present).
for tekton_file in task-tekton.dev-v1.json pipeline-tekton.dev-v1.json; do
  file="custom-standalone-strict/${tekton_file}"
  # shellcheck disable=SC2016 # $schema must stay literal, not expand
  if [[ -f "${file}" ]] && ! grep -q '"$schema"' "${file}"; then
    echo "Fix: ${file}"
    # shellcheck disable=SC2016 # $schema must stay literal, not expand
    sed -i '1s/^{$/{\n  "$schema": "http:\/\/json-schema.org\/draft-07\/schema#",/' "${file}"
  fi
done

# --- Summary -----------------------------------------------------------------

schema_count="$(find custom-standalone-strict -maxdepth 1 -name '*.json' | wc -l | tr -d '[:space:]')"
echo
echo "Done: ${schema_count} schema files in custom-standalone-strict/."
if git rev-parse --git-dir >/dev/null 2>&1; then
  echo "Changed files:"
  git status --short -- custom-standalone-strict | sed 's/^/  /'
fi