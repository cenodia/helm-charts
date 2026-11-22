#!/usr/bin/env bash
# Lint and render the chart for every supported combination, validate the manifests with
# kubeconform (strict), check that every Secret a pod references is rendered or provided,
# and assert the guards that must refuse a render. Used by CI and runnable locally:
#   hack/validate.sh     # needs helm, kubeconform and python3 with PyYAML on PATH
set -euo pipefail

cd "$(dirname "$0")/.."
chart=charts/cenodia
k8s_version="${K8S_VERSION:-1.31.0}"
release=release

python3 -c 'import yaml' 2>/dev/null || { echo "python3 with PyYAML is required (pip install pyyaml)" >&2; exit 2; }

# Gateway API kinds are not in the built-in schemas; take them from the CRDs catalog,
# pinned to a commit so a catalog change cannot break or silently weaken this check.
catalog=04af58d740718c4dc719441bf39fb284c784f4a8
schemas=(
  -schema-location default
  -schema-location "https://raw.githubusercontent.com/datreeio/CRDs-catalog/${catalog}/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json"
)

# name:values-file ("-" renders the defaults)
combos=(
  "defaults:-"
  "external-db:ci/external-db-values.yaml"
  "external-db-url:ci/external-db-url-values.yaml"
  "external-db-password:ci/external-db-password-values.yaml"
  "external-oidc:ci/external-oidc-values.yaml"
  "entra:ci/entra-values.yaml"
  "no-idp:ci/no-idp-values.yaml"
  "mongodb:ci/mongodb-values.yaml"
  "no-initial-user:ci/no-initial-user-values.yaml"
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
  refs=("$chart/values.yaml")
  expect=()
  if [[ "$file" != "-" ]]; then
    args=(-f "$chart/$file")
    refs+=("$chart/$file")
  fi
  # The gateway Secret is generated unless the combination supplies its own.
  [[ "$name" == existing-secrets ]] || expect=(--expect-secret "${release}-cenodia-gateway")

  echo "== $name"
  helm lint "$chart" "${args[@]}" >/dev/null
  rendered="$(helm template "$release" "$chart" --namespace cenodia "${args[@]}")"
  if ! kubeconform -strict -summary -kubernetes-version "$k8s_version" "${schemas[@]}" <<<"$rendered"; then
    failed=1
  fi
  if ! python3 hack/check-refs.py "${expect[@]}" "${refs[@]}" <<<"$rendered"; then
    failed=1
  fi
done

# Guards that must refuse a render.
# expect_failure DESCRIPTION PATTERN ARGS...: the render must fail AND say PATTERN, so a guard
# test cannot pass because of an unrelated error.
expect_failure() {
  local description="$1" pattern="$2"
  shift 2
  echo "== must fail: $description"
  local err
  if err="$(helm template "$release" "$chart" "$@" 2>&1 >/dev/null)"; then
    echo "   rendered without error, but it must be refused" >&2
    failed=1
  elif ! grep -qF -- "$pattern" <<<"$err"; then
    echo "   failed, but not with the expected message (${pattern}):" >&2
    echo "$err" | head -3 >&2
    failed=1
  fi
}
expect_success() {
  local description="$1"
  shift
  echo "== must render: $description"
  if ! helm template "$release" "$chart" "$@" >/dev/null; then
    failed=1
  fi
}

# `lookup` cannot work under Argo CD: generating secrets there would change them on every sync.
expect_failure "generated secrets under Argo CD" "looks like an Argo CD render" --api-versions argoproj.io/v1alpha1
expect_success "generated secrets under Argo CD with secrets.allowGenerated" \
  --api-versions argoproj.io/v1alpha1 --set secrets.allowGenerated=true
expect_success "existing secrets under Argo CD" \
  --api-versions argoproj.io/v1alpha1 -f "$chart/ci/existing-secrets-values.yaml"
# An upgrade that cannot find the generated Secret must not draw new keys.
expect_failure "an upgrade that cannot find the generated secrets" "on an upgrade" --is-upgrade
expect_success "an upgrade with existing secrets" --is-upgrade -f "$chart/ci/existing-secrets-values.yaml"
# No database configured: the gateway would fall back to Cosmos DB and exit.
expect_failure "no database" "No database is configured" --set postgresql.enabled=false --set keycloak.enabled=false
expect_failure "external Keycloak database without a password" "keycloak.database.password" \
  --set postgresql.enabled=false --set externalDatabase.host=db --set keycloak.database.host=db
expect_failure "HTTPRoute without parentRefs" "httpRoute.parentRefs is required" --set httpRoute.enabled=true
expect_failure "unknown top-level value (schema)" "gatewway" --set gatewway.replicaCount=2
expect_failure "unknown value in a strict section (schema)" "allowGenerate" --set secrets.allowGenerate=true
expect_failure "lower-case role group (schema)" "roleGroups" --set roleGroups.admin=/admins

exit "$failed"
