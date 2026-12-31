# Kubernetes JSON Schemas

```bash
wget https://raw.githubusercontent.com/sabre1041/k8s-manifest-validation/main/scripts/build_schema.py -O ./build_schema.py

python3 -m venv .venv
source .venv/bin/activate

pip3 install setuptools==69.2.0 && pip3 install "cython<3.0.0" wheel && pip3 install pyyaml==5.4.1 --no-build-isolation
pip3 install -r https://raw.githubusercontent.com/sabre1041/k8s-manifest-validation/main/scripts/requirements.txt

# python3 build_schema.py \
#     --destination "./" \
#     --url $(oc whoami --show-server) --token $(oc whoami -t) --strict STRICT

# Temporary workaround, need to figure out how to use openapi spec to generate.
#### Vendor Latest K8s CRDs
bash ./k8s.sh

#### Custom CRDS
wget https://raw.githubusercontent.com/yannh/kubeconform/refs/heads/master/scripts/openapi2jsonschema.py
chmod +x openapi2jsonschema.py

# Custom Files
cp custom_crds/oauthclient-oauth.openshift.io-v1.json custom-standalone-strict

# AgentConfig (OpenShift Agent-Based Installer)
# AgentConfig is NOT a real Kubernetes CRD — it is a standalone installer config file
# validated by the openshift-installer binary (apiVersion: v1beta1, kind: AgentConfig).
# The schema is hand-crafted from upstream Go type definitions and stored in custom_crds/.
# The pre-built schema is already committed at custom-standalone-strict/agentconfig-v1beta1-v1beta1.json.
#
# To regenerate after editing custom_crds/agent-config.yaml (e.g. when upstream types change):
export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
./openapi2jsonschema.py custom_crds/agent-config.yaml
mv agentconfig-v1beta1-v1beta1.json custom-standalone-strict/
export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
./openapi2jsonschema.py custom_crds/groups.yaml
mv group-user.openshift.io-v1.json custom-standalone-strict
export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
./openapi2jsonschema.py custom_crds/users.yaml
mv user-user.openshift.io-v1.json custom-standalone-strict
./openapi2jsonschema.py https://raw.githubusercontent.com/openshift/router/refs/heads/main/deploy/route_crd.yaml
mv route-route.openshift.io-v1.json custom-standalone-strict

# user-monitoring.arthurvardevanyan.com (User/Cluster CRs for user-defined monitoring)
# Source of truth: the generated CRDs in the openshift-monitoring-cr-controller repo
# (config/crd/bases/monitoring.arthurvardevanyan.com_{users,clusters}.yaml).
# Regenerate after the controller API changes (e.g. a new field such as
# namespacesWithoutLabelEnforcement), otherwise kubeconform rejects User/Cluster
# CRs that legitimately use the new field. Regenerate only what changed to keep
# diffs focused; the regression test lives at tests/test_user_monitoring_schema.sh.
git clone --depth 1 https://github.com/ArthurVardevanyan/openshift-monitoring-cr-controller /tmp/omcc
export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
./openapi2jsonschema.py /tmp/omcc/config/crd/bases/monitoring.arthurvardevanyan.com_users.yaml
mv user-monitoring.arthurvardevanyan.com-v1beta1.json custom-standalone-strict
rm -rf /tmp/omcc

# Dumping From a Cluster (Do not dump from a cluster that doesn't have the latest versions of the stuff installed OCP + Addons, generally sb0100 is the newest)
cd custom-standalone-strict
kubectl get crd -A -o yaml > dump.yaml
export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
../openapi2jsonschema.py dump.yaml
rm dump.yaml
cd ../

# Fixing Bad CRD
yq eval '.properties.metadata.additionalProperties = true' -i ./custom-standalone-strict/hyperconverged-hco.kubevirt.io-v1beta1.json
yq eval '.properties.metadata.additionalProperties = true' -i ./custom-standalone-strict/hyperconverged-hco.kubevirt.io-v1.json
yq eval '.properties.metadata.additionalProperties = true' -i ./custom-standalone-strict/egressfirewall-k8s.ovn.org-v1.json
yq eval '.properties.metadata.additionalProperties = true' -i ./custom-standalone-strict/logfilemetricexporter-logging.openshift.io-v1alpha1.json
# Fix FlowCollector metadata to allow annotations and labels (cluster-scoped singleton with strict name pattern)
yq eval '.properties.metadata.properties.annotations = {"additionalProperties": {"type": "string"}, "type": "object"} | .properties.metadata.properties.labels = {"additionalProperties": {"type": "string"}, "type": "object"}' -i ./custom-standalone-strict/flowcollector-flows.netobserv.io-v1beta2.json

# Fix ESO v1 SecretStore/ClusterSecretStore schemas: a whitelist rule CRD field is literally
# named "properties", so openapi2jsonschema.py's additional_properties() treats the enclosing
# property-name map as a schema and injects "additionalProperties": false into it. A boolean
# is not a valid JSON Schema Draft 4 schema, so kubeconform fails to compile the file and
# masks the error as "could not find schema for SecretStore". Delete the misplaced boolean
# (idempotent: del is a no-op when the key is absent).
yq eval 'del(.properties.spec.properties.provider.properties.crd.properties.whitelist.properties.rules.items.properties.additionalProperties)' -i ./custom-standalone-strict/secretstore-external-secrets.io-v1.json
yq eval 'del(.properties.spec.properties.provider.properties.crd.properties.whitelist.properties.rules.items.properties.additionalProperties)' -i ./custom-standalone-strict/clustersecretstore-external-secrets.io-v1.json

# Fix Tekton Task schema by adding required JSON Schema properties (only if not already present)
if ! grep -q '"$schema"' ./custom-standalone-strict/task-tekton.dev-v1.json; then
  sed -i '1s/^{$/{\n  "$schema": "http:\/\/json-schema.org\/draft-07\/schema#",/' ./custom-standalone-strict/task-tekton.dev-v1.json
fi
if ! grep -q '"$schema"' ./custom-standalone-strict/pipeline-tekton.dev-v1.json; then
  sed -i '1s/^{$/{\n  "$schema": "http:\/\/json-schema.org\/draft-07\/schema#",/' ./custom-standalone-strict/pipeline-tekton.dev-v1.json
fi

# Importing Some Other CRD Manually
kubectl get crd myCRD.yaml > myCRD.yaml # If needing to pull from a cluster
# Grab CRD from where it needs to be grabbed from.

export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
./openapi2jsonschema.py myCRD.yaml
mv myCRD.json custom-standalone-strict
rm myCRD.yaml
```

```bash
    ./kubeconform -n 1 -verbose --summary -strict -debug \
      -schema-location="../kubernetes-json-schema/master-standalone-strict/{{.ResourceKind}}-{{.Group}}-{{.ResourceAPIVersion}}.json" \
      -schema-location 'https://raw.githubusercontent.com/yannh/kubernetes-json-schema/master/master-standalone-strict/{{.ResourceKind}}{{.KindSuffix}}.json' \
      -schema-location "https://raw.githubusercontent.com/yannh/kubernetes-json-schema/master/{{.NormalizedKubernetesVersion}}/{{.ResourceKind}}.json" \
      -output text "${DIR}" | grep -v "is valid"
```

## AgentConfig Schema

`AgentConfig` (`apiVersion: v1beta1`, `kind: AgentConfig`) is used by the OpenShift
**agent-based installer**. It is **not** a live Kubernetes CRD — it is a standalone config
file consumed by the `openshift-install` binary alongside `install-config.yaml`.

Because there is no upstream CRD to fetch, the schema is maintained by hand in this repo.

### Files

| File | Purpose |
|------|---------|
| `custom_crds/agent-config.yaml` | Pseudo-CRD YAML used as the source of truth for the schema structure |
| `custom-standalone-strict/agentconfig-v1beta1-v1beta1.json` | Generated JSON Schema consumed by kubeconform |

### Upstream sources (check these when updating)

- **Config struct** — `apiVersion`, `kind`, `rendezvousIP`, `bootArtifactsBaseURL`, `minimalISO`, `additionalNTPSources`, `hosts`:
  <https://github.com/openshift/installer/blob/main/pkg/types/agent/agent_config_type.go>
- **RootDeviceHints** — `deviceName`, `hctl`, `model`, `vendor`, `serialNumber`, `minSizeGigabytes`, `wwn*`, `rotational`:
  <https://github.com/openshift/installer/blob/main/pkg/types/baremetal/rootdevice.go>
- **Interface / NetConfig** — `interfaces[].name`, `interfaces[].macAddress`, `networkConfig`:
  <https://github.com/openshift/assisted-service/blob/master/api/v1beta1/nmstate_config_types.go>

### Keeping it up to date

1. Review the upstream Go type files above for any new or changed fields.
2. Edit `custom_crds/agent-config.yaml` to reflect the changes (update the `openAPIV3Schema` section).
3. Regenerate the JSON schema:

   ```bash
   export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
   ./openapi2jsonschema.py custom_crds/agent-config.yaml
   mv agentconfig-v1beta1-v1beta1.json custom-standalone-strict/
   ```

4. Commit both the updated `custom_crds/agent-config.yaml` and `custom-standalone-strict/agentconfig-v1beta1-v1beta1.json`.

> **Schema filename note:** `AgentConfig` uses `apiVersion: v1beta1` with no API
> group. kubeconform splits `apiVersion` on `/` to get `{{.Group}}` and
> `{{.ResourceAPIVersion}}`; with no `/`, both equal `v1beta1`. The
> `{{.ResourceKind}}-{{.Group}}-{{.ResourceAPIVersion}}` schema-location template
> (matching the `FILENAME_FORMAT='{kind}-{fullgroup}-{version}'` convention used
> by `openapi2jsonschema.py`) therefore resolves to `agentconfig-v1beta1-v1beta1.json`.
> The CRD YAML uses `spec.group: "v1beta1"` to make `openapi2jsonschema.py`
> produce the same filename.

---

## Kyverno CLI Test CRDs

The `Test` and `Value` CRDs (`apiVersion: cli.kyverno.io/v1alpha1`) are used by the Kyverno CLI for running policy tests (`kyverno test`). These are **not** installed by the Kyverno Helm chart — they must be downloaded and converted separately.

### Download and Convert

> **Note:** Update `KYVERNO_VERSION` below when upgrading Kyverno.

```bash
KYVERNO_VERSION=v1.18.1

wget https://raw.githubusercontent.com/kyverno/kyverno/$KYVERNO_VERSION/cmd/cli/kubectl-kyverno/data/crds/cli.kyverno.io_tests.yaml
wget https://raw.githubusercontent.com/kyverno/kyverno/$KYVERNO_VERSION/cmd/cli/kubectl-kyverno/data/crds/cli.kyverno.io_values.yaml

export FILENAME_FORMAT='{kind}-{fullgroup}-{version}'
./openapi2jsonschema.py cli.kyverno.io_tests.yaml
./openapi2jsonschema.py cli.kyverno.io_values.yaml
mv test-cli.kyverno.io-v1alpha1.json values-cli.kyverno.io-v1alpha1.json custom-standalone-strict/
rm cli.kyverno.io_tests.yaml cli.kyverno.io_values.yaml
```

| File | Purpose |
|------|---------|
| `custom-standalone-strict/test-cli.kyverno.io-v1alpha1.json` | Schema for `kind: Test` — defines test manifests used by `kyverno test` |
| `custom-standalone-strict/values-cli.kyverno.io-v1alpha1.json` | Schema for `kind: Value` — defines external data sources in Kyverno policies |

### Upstream sources

- **Test CRD** — `cmd/cli/kubectl-kyverno/data/crds/cli.kyverno.io_tests.yaml` in [kyverno/kyverno](https://github.com/kyverno/kyverno)
- **Value CRD** — `cmd/cli/kubectl-kyverno/data/crds/cli.kyverno.io_values.yaml` in [kyverno/kyverno](https://github.com/kyverno/kyverno)

### Keeping up to date

1. Check the [Kyverno releases](https://github.com/kyverno/kyverno/releases) for the latest version.
2. Update `KYVERNO_VERSION` in the commands above.
3. Re-download the CRD YAMLs, regenerate schemas, and commit the updated `.json` files.

---

## Kustomization Schemas

The `kustomization` schemas are sourced from [SchemaStore](https://www.schemastore.org).
These schemas are used to validate Kustomize configuration files (`kustomization.yaml`).

### Download

```bash
wget https://www.schemastore.org/kustomization.json -O kustomization-kustomize.config.k8s.io-v1beta1.json
wget https://www.schemastore.org/component.json -O component-kustomize.config.k8s.io-v1alpha1.json
mv *.json custom-standalone-strict/
```

| File | Purpose |
|------|---------|
| `custom-standalone-strict/kustomization-kustomize.config.k8s.io-v1beta1.json` | Schema for `kind: Kustomization` v1beta1 |
| `custom-standalone-strict/component-kustomize.config.k8s.io-v1alpha1.json` | Schema for `kind: Component` v1alpha1 |

### Upstream sources

- **SchemaStore** — [schemas-json](https://github.com/SchemaStore/schemas-store) repository
- **kustomization.json** — `https://www.schemastore.org/api/json/catalog.json` (search for "kustomization")

---

The following API resources do not have valid OpenAPI specifications:

- dev.tekton.dashboard.v1alpha1.Extension
- dev.tekton.operator.v1alpha1.OpenShiftPipelinesAsCode
- dev.tekton.operator.v1alpha1.TektonAddon
- dev.tekton.operator.v1alpha1.TektonChain
- dev.tekton.operator.v1alpha1.TektonConfig
- dev.tekton.operator.v1alpha1.TektonDashboard
- dev.tekton.operator.v1alpha1.TektonHub
- dev.tekton.operator.v1alpha1.TektonInstallerSet
- dev.tekton.operator.v1alpha1.TektonPipeline
- dev.tekton.operator.v1alpha1.TektonResult
- dev.tekton.operator.v1alpha1.TektonTrigger
- dev.tekton.pipelinesascode.v1alpha1.Repository
- dev.tekton.resolution.v1alpha1.ResolutionRequest
- dev.tekton.resolution.v1beta1.ResolutionRequest
- dev.tekton.triggers.v1alpha1.ClusterInterceptor
- dev.tekton.triggers.v1alpha1.ClusterTriggerBinding
- dev.tekton.triggers.v1alpha1.EventListener
- dev.tekton.triggers.v1alpha1.Interceptor
- dev.tekton.triggers.v1alpha1.Trigger
- dev.tekton.triggers.v1alpha1.TriggerBinding
- dev.tekton.triggers.v1alpha1.TriggerTemplate
- dev.tekton.triggers.v1beta1.ClusterTriggerBinding
- dev.tekton.triggers.v1beta1.EventListener
- dev.tekton.triggers.v1beta1.Trigger
- dev.tekton.triggers.v1beta1.TriggerBinding
- dev.tekton.triggers.v1beta1.TriggerTemplate
- dev.tekton.v1.Pipeline
- dev.tekton.v1.PipelineRun
- dev.tekton.v1.Task
- dev.tekton.v1.TaskRun
- dev.tekton.v1alpha1.PipelineResource
- dev.tekton.v1alpha1.Run
- dev.tekton.v1alpha1.VerificationPolicy
- dev.tekton.v1beta1.ClusterTask
- dev.tekton.v1beta1.CustomRun
- dev.tekton.v1beta1.Pipeline
- dev.tekton.v1beta1.PipelineRun
- dev.tekton.v1beta1.Task
- dev.tekton.v1beta1.TaskRun

## REF

- <https://github.com/sabre1041/k8s-manifest-validation>

```

```
