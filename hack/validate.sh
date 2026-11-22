#!/usr/bin/env bash
# Lint and render the chart for every supported combination, then validate the
# manifests with kubeconform (strict). Used by CI and runnable locally:
#   hack/validate.sh            # needs helm and kubeconform on PATH
set -euo pipefail

cd "$(dirname "$0")/.."
chart=charts/cenodia
k8s_version="${K8S_VERSION:-1.31.0}"

# Gateway API kinds are not in the built-in schemas; take them from the CRDs catalog.
schemas=(
  -schema-location default
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
)

# name:values-file ("-" renders the defaults)
combos=(
  "defaults:-"
  "external-db:ci/external-db-values.yaml"
  "external-oidc:ci/external-oidc-values.yaml"
  "entra:ci/entra-values.yaml"
  "existing-secrets:ci/existing-secrets-values.yaml"
  "redis-hpa-pdb-networkpolicy:ci/redis-values.yaml"
  "ingress:ci/ingress-values.yaml"
  "httproute:ci/httproute-values.yaml"
  "smoke:ci/smoke-values.yaml"
)

helm lint "$chart"

failed=0
for combo in "${combos[@]}"; do
  name="${combo%%:*}"
  file="${combo#*:}"
  args=()
  [[ "$file" != "-" ]] && args=(-f "$chart/$file")
  echo "== helm lint + template + kubeconform: $name"
  helm lint "$chart" "${args[@]}" >/dev/null
  if ! helm template release "$chart" --namespace cenodia "${args[@]}" \
      | kubeconform -strict -summary -kubernetes-version "$k8s_version" "${schemas[@]}"; then
    failed=1
  fi
done
exit "$failed"
