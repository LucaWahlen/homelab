#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
manifests="$workdir/manifests.yaml"
rendered="$workdir/rendered.yaml"

k8s_version=$(yq '.k3s_version' ansible/inventory/group_vars/all.yml)
k8s_version=${k8s_version#v}
k8s_version=${k8s_version%%+*}

build() {
    echo "---"
    kustomize build "$1"
}

render_release() {
    local release=$1 name namespace chart version repo url
    local -a chart_args
    name=$(yq '.metadata.name' "$release")
    namespace=$(yq '.metadata.namespace' "$release")
    chart=$(yq '.spec.chart.spec.chart' "$release")
    version=$(yq '.spec.chart.spec.version' "$release")
    repo=$(yq '.spec.chart.spec.sourceRef.name' "$release")
    url=$(repo=$repo yq -N 'select(.kind == "HelmRepository" and .metadata.name == strenv(repo)) | .spec.url' "$manifests")

    if [[ "$url" == oci://* ]]; then
        chart_args=("${url%/}/${chart}")
    else
        chart_args=("$chart" --repo "$url")
    fi

    echo "---"
    yq '.spec.values // {}' "$release" |
        helm template "$name" "${chart_args[@]}" --version "$version" --namespace "$namespace" \
            --kube-version "$k8s_version" --skip-tests --values -
}

# Build the same local paths that Flux applies (skipping external tenant repos).
build kubernetes/flux-system >"$manifests"
build kubernetes/root >"$workdir/root.yaml"
cat "$workdir/root.yaml" >>"$manifests"
yq -N 'select(.kind == "Kustomization" and .spec.sourceRef.name == "flux-system") | .spec.path' "$workdir/root.yaml" >"$workdir/paths"
while IFS= read -r path; do
    build "$path" >>"$manifests"
done <"$workdir/paths"

mkdir "$workdir/releases"
(cd "$workdir/releases" && yq -s '.metadata.name' 'select(.kind == "HelmRelease")' "$manifests")

cp "$manifests" "$rendered"
for release in "$workdir"/releases/*; do
    render_release "$release" >>"$rendered"
done

# Skip CustomResourceDefinition (no upstream schema), VLAgent (CRD catalog lags k8sCollector),
# Klio CRDs (not yet in datreeio/CRDs-catalog), and Secret (the sops field is not part of the schema).
kubeconform -strict -summary \
    -kubernetes-version "$k8s_version" \
    -skip CustomResourceDefinition,VLAgent,Server,PluginConfiguration,Secret \
    -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
    "$rendered"

echo "--- kube-linter ---"
kube-linter lint "$rendered" || true
echo "--- trivy config ---"
trivy config --quiet --severity HIGH,CRITICAL "$rendered" || true
