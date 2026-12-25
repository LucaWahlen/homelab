#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

workdir=$(mktemp -d "${TMPDIR:-/tmp}/flate-lint-XXXXXX")
rendered="${workdir}/manifests.yaml"
trap 'rm -rf "$workdir"' EXIT

# Suspend external tenant GitRepositories/Kustomizations during offline lint so
# homelab CI is not coupled to external repositories.
mkdir -p "${workdir}/repo"
cp -a ./kubernetes "${workdir}/repo/kubernetes"
while IFS= read -r -d '' file; do
    if [[ "$(yq 'select(.kind == "GitRepository" and .metadata.name != "flux-system") | .kind' "$file")" == "GitRepository" ]]; then
        yq -i 'select(.kind == "GitRepository" and .metadata.name != "flux-system").spec.suspend = true' "$file"
    fi
    if [[ "$(yq 'select(.kind == "Kustomization" and .apiVersion == "kustomize.toolkit.fluxcd.io/*" and .spec.sourceRef.name != "flux-system") | .kind' "$file")" == "Kustomization" ]]; then
        yq -i 'select(.kind == "Kustomization" and .apiVersion == "kustomize.toolkit.fluxcd.io/*" and .spec.sourceRef.name != "flux-system").spec.suspend = true' "$file"
    fi
done < <(find "${workdir}/repo/kubernetes" -type f -name '*.yaml' ! -name '*.enc.yaml' -print0)

(
    cd "${workdir}/repo"
    git init -q
    flate build all --path ./kubernetes >"$rendered"
)

k8s_version=$(yq '.k3s_version' ansible/inventory/group_vars/all.yml)
k8s_version=${k8s_version#v}
k8s_version=${k8s_version%%+*}

# Skip CustomResourceDefinition (no upstream schema), VLAgent (CRD catalog lags k8sCollector),
# and Klio CRDs (not yet in datreeio/CRDs-catalog).
kubeconform -strict -summary \
    -kubernetes-version "$k8s_version" \
    -skip CustomResourceDefinition,VLAgent,Server,PluginConfiguration \
    -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
    "$rendered"

echo "--- kube-linter ---"
kube-linter lint "$rendered" || true
echo "--- trivy config ---"
trivy config --quiet --severity HIGH,CRITICAL "$rendered" || true
