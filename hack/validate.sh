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

# name:values-file, relative to the repository root. The ci/ files are also linted by ct; the
# examples/ files are the per-cloud production examples the README links to.
combos=(
  "defaults:$chart/ci/defaults-values.yaml"
  "real-host:$chart/ci/real-host-values.yaml"
  "external-db:$chart/ci/external-db-values.yaml"
  "external-db-url:$chart/ci/external-db-url-values.yaml"
  "passwordless-db:$chart/ci/passwordless-db-values.yaml"
  "external-db-password:$chart/ci/external-db-password-values.yaml"
  "external-db-tls:$chart/ci/external-db-tls-values.yaml"
  "external-oidc:$chart/ci/external-oidc-values.yaml"
  "entra:$chart/ci/entra-values.yaml"
  "no-idp:$chart/ci/no-idp-values.yaml"
  "mongodb:$chart/ci/mongodb-values.yaml"
  "no-initial-user:$chart/ci/no-initial-user-values.yaml"
  "existing-secrets:$chart/ci/existing-secrets-values.yaml"
  "redis-hpa-pdb-networkpolicy:$chart/ci/redis-values.yaml"
  "ingress:$chart/ci/ingress-values.yaml"
  "httproute:$chart/ci/httproute-values.yaml"
  "production:$chart/ci/production-values.yaml"
  "demo-users:$chart/ci/demo-users-values.yaml"
)
for example in examples/*-values.yaml; do
  combos+=("example-$(basename "$example" -values.yaml):$example")
done

helm lint "$chart" -f "$chart/ci/real-host-values.yaml"

failed=0
for combo in "${combos[@]}"; do
  name="${combo%%:*}"
  file="${combo#*:}"
  args=(-f "$file")
  refs=("$chart/values.yaml" "$file")
  expect=()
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

# Guards that must refuse a render. Most cases start from real-host-values.yaml (a real host with a
# pull secret), the local-mode cases from defaults-values.yaml (the one command), so no other guard
# can mask or stand in for the guard under test.
real="$chart/ci/real-host-values.yaml"
local="$chart/ci/defaults-values.yaml"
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
# expect_render DESCRIPTION "ASSERTIONS" ARGS...: the render must succeed and satisfy every
# hack/check-render.py assertion (space separated).
expect_render() {
  local description="$1" assertions="$2"
  shift 2
  echo "== must render with: $description"
  local out
  if ! out="$(helm template "$release" "$chart" --namespace cenodia "$@")"; then
    failed=1
    return
  fi
  # shellcheck disable=SC2086 # one word per assertion
  python3 hack/check-render.py $assertions <<<"$out" || failed=1
}
# render_notes ARGS...: the install notes, rendered offline. helm template leaves NOTES.txt out and
# helm 3 needs a cluster for any install dry run, so a scratch copy of the chart renders NOTES.txt
# into a ConfigMap. It never reads a kubeconfig.
render_notes() {
  local tmp
  tmp="$(mktemp -d)"
  cp -R "$chart" "$tmp/cenodia"
  { echo '{{- define "cenodia.notesForTest" -}}'; cat "$chart/templates/NOTES.txt"; echo '{{- end -}}'; } \
    > "$tmp/cenodia/templates/_notes_for_test.tpl"
  rm "$tmp/cenodia/templates/NOTES.txt"
  printf '%s\n' 'apiVersion: v1' 'kind: ConfigMap' 'metadata: {name: notes-for-test}' 'data:' '  notes: |' \
    '    {{- include "cenodia.notesForTest" . | nindent 4 }}' > "$tmp/cenodia/templates/notes-for-test.yaml"
  helm template "$release" "$tmp/cenodia" --namespace cenodia "$@" --show-only templates/notes-for-test.yaml
  rm -rf "$tmp"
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
expect_failure "generated secrets under Argo CD" "looks like an Argo CD render" -f "$real" --api-versions argoproj.io/v1alpha1
expect_success "generated secrets under Argo CD with secrets.allowGenerated" \
  -f "$real" --api-versions argoproj.io/v1alpha1 --set secrets.allowGenerated=true
expect_success "existing secrets under Argo CD" \
  --api-versions argoproj.io/v1alpha1 -f "$chart/ci/existing-secrets-values.yaml"
# An upgrade that cannot find the generated Secret must not draw new keys.
expect_failure "an upgrade that cannot find the generated secrets" "on an upgrade" -f "$real" --is-upgrade
expect_success "an upgrade with existing secrets" --is-upgrade -f "$chart/ci/existing-secrets-values.yaml"
# No database configured: the gateway would fall back to Cosmos DB and exit.
expect_failure "no database" "No database is configured" -f "$real" --set postgresql.enabled=false --set keycloak.enabled=false
expect_failure "external Keycloak database without a password" "keycloak.database.password" \
  -f "$real" --set postgresql.enabled=false --set externalDatabase.host=db --set keycloak.database.host=db
expect_failure "HTTPRoute without parentRefs" "httpRoute.parentRefs is required" -f "$real" --set httpRoute.enabled=true
expect_failure "unknown top-level value (schema)" "gatewway" -f "$real" --set gatewway.replicaCount=2
expect_failure "unknown value in a strict section (schema)" "allowGenerate" -f "$real" --set secrets.allowGenerate=true
expect_failure "lower-case role group (schema)" "DEVELOPER" -f "$real" --set roleGroups.admin=/admins

# Guards that fail early. real-host-values.yaml sets a real host, keycloak.host and a pull secret,
# so each case below isolates one guard.
# A real host is https and production: http and a development ENVIRONMENT are local-mode only.
expect_failure "http publicUrl on a real host" "uses http on a host that is not localhost" \
  -f "$real" --set publicUrl=http://cenodia.test
expect_failure "http keycloak.publicUrl on a real host" "uses http on a host that is not localhost" \
  -f "$real" --set keycloak.publicUrl=http://auth.cenodia.test
expect_failure "dev on a real host" "is a development environment" -f "$real" --set gateway.environment=dev
expect_failure "Development (any spelling) on a real host" "is a development environment" \
  -f "$real" --set gateway.environment=Development
expect_failure "a real host without keycloak.host" "keycloak.host is required for a real host" \
  -f "$real" --set keycloak.host=
expect_success "http and dev on a localhost name" -f "$real" --set publicUrl=http://cenodia.localhost:8080 \
  --set keycloak.publicUrl=http://auth.localhost:8080 --set gateway.environment=dev
# The images are private: a pull secret must be named, or the chart creates one from the credential file.
expect_failure "no pull secret" "No image pull secret is configured" -f "$real" --set 'imagePullSecrets=null'
expect_success "pull secret from imageCredentials.dockerconfigjson (--set-file)" -f "$real" \
  --set 'imagePullSecrets=null' --set-file imageCredentials.dockerconfigjson=hack/testdata/cenodia-pull.json
expect_success "pull secret from base64 Docker config JSON" -f "$real" --set 'imagePullSecrets=null' \
  --set "imageCredentials.dockerconfigjson=$(base64 < hack/testdata/cenodia-pull.json | tr -d '\n')"
expect_failure "the portal's Secret manifest instead of Docker config JSON" "holds a Kubernetes manifest" \
  -f "$real" --set-file imageCredentials.dockerconfigjson=hack/testdata/cenodia-pull-secret.yaml
expect_failure "key.json instead of Docker config JSON" "holds a service-account key" \
  -f "$real" --set-file imageCredentials.dockerconfigjson=hack/testdata/key.json
expect_failure "something else instead of Docker config JSON" "must be Docker config JSON" \
  -f "$real" --set imageCredentials.dockerconfigjson=not-a-credential
expect_success "mirror registry without pull secret" \
  -f "$real" --set 'imagePullSecrets=null' --set image.registry=mirror.test/cenodia

# Local mode: a localhost or *.localhost host (the default cenodia.localhost) runs on one http
# origin behind the bundled edge proxy, with ENVIRONMENT=dev and Keycloak on the same origin.
origin=http://cenodia.localhost:8080
caddy=docker.io/library/caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0
expect_render "local mode defaults (the one command)" "env:gateway:ENVIRONMENT=dev env:gateway:CORS_ORIGIN=$origin \
  env:gateway:GATEWAY_BASE_URL=$origin/v1 env:gateway:OIDC_ISSUER=$origin/realms/cenodia \
  env:dashboard:NEXT_PUBLIC_API_URL=$origin env:dashboard:NEXT_PUBLIC_OIDC_ISSUER=$origin/realms/cenodia \
  env:keycloak:KC_HOSTNAME=$origin env:keycloak:KC_CACHE=local image:edge=$caddy has:Service:edge \
  has:ConfigMap:edge npfrom:gateway=edge npfrom:dashboard=edge npfrom:keycloak=edge,gateway npfrom:edge=* \
  requests<=1024" -f "$local"
expect_render "local mode on port 80" "env:gateway:CORS_ORIGIN=http://cenodia.localhost" -f "$local" --set local.port=80
expect_render "a separate local Keycloak host exposes only /realms and /resources" \
  "config:edge~@keycloak_public%20path%20/realms%20/realms/*%20/resources%20/resources/* config:edge~respond%20404" \
  -f "$local" --set keycloak.host=auth.localhost
# The port-forward also answers on localhost and 127.0.0.1, where sign-in cannot work: dashboard
# pages opened there are redirected to the public address (the API keeps answering on every name).
expect_render "pages opened on localhost or 127.0.0.1 are redirected to the public address" \
  "config:edge~@other_local_name%20host%20localhost%20127.0.0.1 config:edge~redir%20$origin{uri}" -f "$local"
expect_render "with host=localhost only 127.0.0.1 is another name" \
  "config:edge~@other_local_name%20host%20127.0.0.1 config:edge~redir%20http://localhost:8080{uri}" \
  -f "$local" --set host=localhost
# Entra: the dashboard signs in with the client id the gateway expects as the token audience.
expect_render "Entra uses one client id for the gateway and the dashboard" \
  "env:gateway:ENTRA_CLIENT_ID=11111111-1111-1111-1111-111111111111 env:dashboard:NEXT_PUBLIC_ENTRA_CLIENT_ID=11111111-1111-1111-1111-111111111111" \
  -f "$chart/ci/entra-values.yaml"
# Entra group overage (cenodia 1.21): off unless set, and `obo` needs the app's client secret.
expect_render "no group overage lookup by default" "noenv:gateway:ENTRA_GROUP_OVERAGE_LOOKUP" \
  -f "$chart/ci/entra-values.yaml"
expect_render "the group overage lookup through Graph" "env:gateway:ENTRA_GROUP_OVERAGE_LOOKUP=obo" \
  -f "$chart/ci/entra-values.yaml" --set entra.groupOverageLookup=obo
expect_failure "the group overage lookup without a client secret" "needs the app's client secret" \
  -f "$chart/ci/entra-values.yaml" --set entra.groupOverageLookup=obo --set entra.clientSecret=
expect_failure "an unknown group overage mode" "groupOverageLookup" \
  -f "$chart/ci/entra-values.yaml" --set entra.groupOverageLookup=graph
# The demo accounts carry public passwords: off by default, local mode only.
echo "== the demo accounts file matches its passwords"
python3 hack/demo-users.py || failed=1
expect_render "no demo account by default" \
  "noconfig:keycloak~admin@cenodia.local noconfig:keycloak~user@cenodia.local" -f "$local"
expect_render "the demo accounts in local mode" \
  "config:keycloak~admin@cenodia.local config:keycloak~user@cenodia.local config:keycloak~pbkdf2-sha512" \
  -f "$local" --set local.demoUsers.enabled=true
expect_failure "the demo accounts on a real host" "whose passwords are public" \
  -f "$real" --set local.demoUsers.enabled=true
expect_failure "an initial user named like a demo account" "is also the name of a demo account" \
  -f "$local" --set local.demoUsers.enabled=true --set keycloak.initialUser.username=Admin
expect_render "an upper-case public host is not redirected to itself" "config:edge~@other_local_name%20host%20127.0.0.1" \
  -f "$local" --set publicUrl=http://LOCALHOST:8080
# A group mapped to the Developer role is dropped by the gateway unless the role is switched on.
expect_render "a Developer group switches the role on" \
  "env:gateway:OIDC_ROLE_GROUP_DEVELOPER=/devs env:gateway:DEVELOPER_ROLE_ENABLED=true" \
  -f "$local" --set roleGroups.DEVELOPER=/devs
expect_render "no Developer group, no switch" "noenv:gateway:DEVELOPER_ROLE_ENABLED" -f "$local"
expect_render "an explicit DEVELOPER_ROLE_ENABLED wins" "env:gateway:DEVELOPER_ROLE_ENABLED=false" \
  -f "$local" --set roleGroups.DEVELOPER=/devs --set-string gateway.env.DEVELOPER_ROLE_ENABLED=false
echo "== the notes name the demo accounts"
if ! render_notes -f "$local" --set local.demoUsers.enabled=true | grep -qF "admin / adminpass"; then
  echo "   NOTES do not name the demo accounts" >&2
  failed=1
fi
echo "== the notes print the port of publicUrl"
if ! render_notes -f "$local" --set publicUrl=http://cenodia.localhost:9090 \
    | grep -qF "port-forward svc/release-cenodia-edge 9090:8080"; then
  echo "   NOTES do not print the port-forward for port 9090" >&2
  failed=1
fi
expect_render "explicit resources win over the preset" "mem:gateway=300Mi mem:dashboard=96Mi" \
  -f "$local" --set gateway.resources.requests.memory=300Mi
# Local mode stays on the workstation: no other Service type, no Ingress, no HTTPRoute.
expect_failure "a LoadBalancer gateway Service in local mode" "is for this workstation" \
  -f "$local" --set gateway.service.type=LoadBalancer
expect_failure "a NodePort dashboard Service in local mode" "is for this workstation" \
  -f "$local" --set dashboard.service.type=NodePort
expect_failure "an Ingress in local mode" "is for this workstation" \
  -f "$local" --set ingress.enabled=true --set ingress.tls.enabled=false
expect_failure "an HTTPRoute in local mode" "is for this workstation" \
  -f "$local" --set httpRoute.enabled=true --set 'httpRoute.parentRefs[0].name=gw'
expect_render "a real host: production, no edge, today's resources" "env:gateway:ENVIRONMENT=prod \
  env:gateway:CORS_ORIGIN=https://cenodia.test env:keycloak:KC_HOSTNAME=https://auth.cenodia.test \
  env:keycloak:KC_CACHE=local no:Deployment:edge mem:gateway=1Gi mem:keycloak=1536Mi npfrom:gateway=*" -f "$real"
expect_failure "production on an http local origin" "is a production environment" \
  -f "$local" --set gateway.environment=prod
expect_failure "Keycloak on the dashboard's origin on a real host" "must not share the dashboard's origin" \
  -f "$real" --set keycloak.publicUrl=https://cenodia.test
expect_failure "the admin console on the shared local origin" "keycloak.exposeAdminConsole" \
  -f "$local" --set keycloak.exposeAdminConsole=true

# Host look-alikes: only localhost and *.localhost (any case) are local, and the effective host is the one
# of publicUrl when it is set.
expect_render "a look-alike host is a real host" \
  "env:gateway:ENVIRONMENT=prod env:gateway:CORS_ORIGIN=https://cenodia.localhost.evil.com" \
  -f "$real" --set host=cenodia.localhost.evil.com
expect_render "an upper-case localhost name is local" \
  "env:gateway:ENVIRONMENT=dev env:gateway:CORS_ORIGIN=$origin env:keycloak:KC_HOSTNAME=$origin" \
  -f "$local" --set host=CENODIA.LOCALHOST
expect_failure "a trailing dot makes a real host" "keycloak.host is required for a real host" \
  -f "$local" --set host=cenodia.localhost.
expect_render "publicUrl wins over a local host" \
  "env:gateway:ENVIRONMENT=prod env:gateway:CORS_ORIGIN=https://ai.example.org env:keycloak:KC_HOSTNAME=https://login.example.org" \
  -f "$local" --set publicUrl=https://ai.example.org --set keycloak.host=login.example.org
expect_render "publicUrl wins over a real host" \
  "env:gateway:ENVIRONMENT=dev env:gateway:CORS_ORIGIN=http://cenodia.localhost:9090" \
  -f "$real" --set publicUrl=http://cenodia.localhost:9090
# The shared origin is compared on scheme, host and port (default ports normalized, any case).
expect_failure "Keycloak on the dashboard origin with an explicit :443" "must not share the dashboard's origin" \
  -f "$real" --set keycloak.publicUrl=https://cenodia.test:443
expect_failure "Keycloak on the dashboard origin in another case" "must not share the dashboard's origin" \
  -f "$real" --set keycloak.publicUrl=https://CENODIA.test
expect_failure "Keycloak on the dashboard host with another port" "must not share the dashboard's origin" \
  -f "$real" --set keycloak.publicUrl=https://cenodia.test:8443
expect_failure "a local Keycloak host on a real host" "is a local name" -f "$real" --set keycloak.host=auth.localhost
# ENVIRONMENT through gateway.env or gateway.extraEnv cannot turn a real host into a development gateway.
expect_failure "ENVIRONMENT=dev in gateway.env on a real host" "is a development environment" \
  -f "$real" --set gateway.env.ENVIRONMENT=dev
expect_failure "ENVIRONMENT=Local in gateway.extraEnv on a real host" "is a development environment" \
  -f "$real" --set-json 'gateway.extraEnv=[{"name":"ENVIRONMENT","value":"Local"}]'
expect_success "ENVIRONMENT=dev in gateway.env in local mode" -f "$local" --set gateway.env.ENVIRONMENT=dev

# External PostgreSQL over TLS (gateway 1.18: sslmode in DATABASE_URL, DATABASE_SSL_ROOT_CERT), the
# same for Keycloak (pgjdbc parameters in KC_DB_URL), and the break-glass admin key from a Secret.
tls="$chart/ci/external-db-tls-values.yaml"
# shellcheck disable=SC2016 # the literal Kubernetes $(VAR) reference, not a command
pw='$(CENODIA_DB_PASSWORD)'
expect_render "external database over verified TLS and the admin key" \
  "env:gateway:DATABASE_URL=postgres://cenodia:${pw}@db.test:5432/cenodia?sslmode=verify-full \
  env:gateway:DATABASE_SSL_ROOT_CERT=/etc/cenodia/db-ca/ca.crt mount:gateway=/etc/cenodia/db-ca \
  env:keycloak:KC_DB_URL=jdbc:postgresql://db.test:5432/keycloak?sslmode=verify-full&sslrootcert=/etc/cenodia/db-ca/ca.crt \
  mount:keycloak=/etc/cenodia/db-ca secretenv:gateway:GATEWAY_ADMIN_API_KEY=cenodia-breakglass/GATEWAY_ADMIN_API_KEY" -f "$tls"
expect_render "require without a CA uses the system roots" \
  "env:gateway:DATABASE_URL=postgres://cenodia:${pw}@db.test:5432/cenodia?sslmode=require noenv:gateway:DATABASE_SSL_ROOT_CERT" \
  -f "$tls" --set externalDatabase.sslMode=require --set externalDatabase.sslRootCert.existingSecret=
expect_render "the bundled PostgreSQL ignores the TLS values" \
  "env:gateway:DATABASE_URL=postgres://cenodia:${pw}@release-cenodia-postgresql:5432/cenodia noenv:gateway:DATABASE_SSL_ROOT_CERT \
  noenv:gateway:GATEWAY_ADMIN_API_KEY" -f "$local" --set externalDatabase.sslMode=verify-full
sidecar='[{"name":"db-proxy","image":"proxy.test/proxy:1","restartPolicy":"Always"}]'
expect_render "extra (init) containers and a ServiceAccount for a database proxy" \
  "initcontainers:gateway=db-proxy containers:gateway=gateway,metrics containers:keycloak=keycloak,kc-sidecar \
  initcontainers:keycloak=db-proxy,seed-quarkus sa:gateway=cenodia-gateway sa:keycloak=cenodia-keycloak" -f "$tls" \
  --set-json "gateway.extraInitContainers=$sidecar" --set-json 'gateway.extraContainers=[{"name":"metrics","image":"m.test/m:1"}]' \
  --set-json "keycloak.extraInitContainers=$sidecar" --set-json 'keycloak.extraContainers=[{"name":"kc-sidecar","image":"k.test/k:1"}]' \
  --set gateway.serviceAccountName=cenodia-gateway --set keycloak.serviceAccountName=cenodia-keycloak
# Production examples connect to managed databases over TLS by default (fail closed).
expect_render "the STACKIT example uses TLS for both databases" \
  "env:gateway:DATABASE_URL=postgres://cenodia:${pw}@cenodia-db.example.internal:5432/cenodia?sslmode=require \
  env:keycloak:KC_DB_URL=jdbc:postgresql://cenodia-db.example.internal:5432/keycloak?sslmode=require" \
  -f examples/stackit-values.yaml
expect_failure "verify-full without a CA reference" "externalDatabase.sslRootCert.existingSecret is required" \
  -f "$tls" --set externalDatabase.sslRootCert.existingSecret=
expect_failure "Keycloak verify-ca without a CA reference" "keycloak.database.sslRootCert.existingSecret is required" \
  -f "$tls" --set keycloak.database.sslMode=verify-ca --set keycloak.database.sslRootCert.existingSecret=
expect_failure "sslMode with a DATABASE_URL from a Secret" "put sslmode into that URL" \
  -f "$chart/ci/external-db-url-values.yaml" --set externalDatabase.sslMode=require
expect_failure "unknown sslMode (schema)" "sslMode" -f "$real" --set externalDatabase.sslMode=bogus

# A managed Redis with a private CA (GCP Memorystore): the CA Secret is mounted read-only and named
# in REDIS_SSL_ROOT_CERT (gateway 1.18); without the value neither appears.
redis_ca='[{"name":"REDIS_URL","value":"rediss://10.0.0.3:6378"}]'
expect_render "externalRedis.sslRootCert mounts the CA and sets the env" \
  "env:gateway:REDIS_SSL_ROOT_CERT=/etc/cenodia/redis-ca/server-ca.pem mount:gateway=/etc/cenodia/redis-ca \
  env:gateway:REDIS_URL=rediss://10.0.0.3:6378" -f "$real" \
  --set externalRedis.sslRootCert.existingSecret=memorystore-ca --set externalRedis.sslRootCert.key=server-ca.pem \
  --set-json "gateway.extraEnv=$redis_ca"
expect_render "externalRedis.sslRootCert defaults to the key ca.crt, with a URL from a Secret" \
  "env:gateway:REDIS_SSL_ROOT_CERT=/etc/cenodia/redis-ca/ca.crt mount:gateway=/etc/cenodia/redis-ca" -f "$real" \
  --set externalRedis.sslRootCert.existingSecret=memorystore-ca \
  --set-json 'gateway.extraEnv=[{"name":"REDIS_URL","valueFrom":{"secretKeyRef":{"name":"r","key":"url"}}}]'
expect_render "without externalRedis.sslRootCert there is no Redis CA" \
  "noenv:gateway:REDIS_SSL_ROOT_CERT nomount:gateway=/etc/cenodia/redis-ca" -f "$real" --set-json "gateway.extraEnv=$redis_ca"
expect_failure "a Redis CA with a redis:// URL" "externalRedis.sslRootCert.existingSecret needs a rediss://" -f "$real" \
  --set externalRedis.sslRootCert.existingSecret=memorystore-ca \
  --set-json 'gateway.extraEnv=[{"name":"REDIS_URL","value":"redis://10.0.0.3:6379"}]'
expect_failure "a Redis CA with the bundled Redis" "externalRedis.sslRootCert.existingSecret needs a rediss://" -f "$real" \
  --set externalRedis.sslRootCert.existingSecret=memorystore-ca --set redis.enabled=true
expect_render "the GKE example verifies Memorystore against its server CA" \
  "env:gateway:REDIS_SSL_ROOT_CERT=/etc/cenodia/redis-ca/ca.crt mount:gateway=/etc/cenodia/redis-ca" -f examples/gke-values.yaml

# The README cannot drift: its one command is exactly this and renders (local mode, the chart
# creates the pull Secret), and its production values block equals ci/production-values.yaml
# (rendered above as the "production" combination).
readme="$(cat README.md)"
one_command='helm install cenodia oci://ghcr.io/cenodia/charts/cenodia \
  --set-file imageCredentials.dockerconfigjson=cenodia-pull.json'
echo "== README: the one command"
if [[ "$readme" != *"$one_command"* ]]; then
  echo "   README.md does not contain the one command of hack/validate.sh" >&2
  failed=1
fi
expect_render "the README's one command" "env:gateway:ENVIRONMENT=dev has:Secret:registry has:Deployment:edge \
  noenv:gateway:LICENSE_KEY" --set-file imageCredentials.dockerconfigjson=hack/testdata/cenodia-pull.json
expect_render "the README's one command with a license key" \
  "secretenv:gateway:LICENSE_KEY=release-cenodia-license/LICENSE_KEY" \
  --set-file imageCredentials.dockerconfigjson=hack/testdata/cenodia-pull.json --set license.key=lk_test
echo "== README: the production values block"
block="$(awk '/<!-- rendered in CI: charts\/cenodia\/ci\/production-values.yaml -->/ {f=1; next}
  f && /^```yaml/ {g=1; next} g && /^```/ {exit} g' README.md)"
if [[ -z "$block" || "$block" != "$(grep -v '^#' "$chart/ci/production-values.yaml")" ]]; then
  echo "   the README's production values block differs from ci/production-values.yaml" >&2
  failed=1
fi

# Namespace-scoped installers (a RoleBinding to admin or edit) cannot read cluster-scoped objects, and Helm
# aborts on a forbidden lookup: every lookup must name the release namespace.
echo "== no cluster-scoped lookup"
if grep -nE 'lookup "[^"]*" "[^"]*" ""' "$chart"/templates/*; then
  echo "   a lookup with an empty namespace breaks namespace-scoped installs" >&2
  failed=1
fi

# Workflows: actions/checkout must not leave the job's token in .git/config.
echo "== workflows: checkout keeps no token"
python3 - .github/workflows/*.yml <<'PY' || failed=1
import sys
import yaml
bad = [f"{f}: job {job}" for f in sys.argv[1:] for job, spec in yaml.safe_load(open(f))["jobs"].items()
       for step in spec.get("steps", []) if str(step.get("uses", "")).startswith("actions/checkout@")
       and (step.get("with") or {}).get("persist-credentials") is not False]
for b in bad:
    print("   checkout without persist-credentials: false:", b, file=sys.stderr)
sys.exit(1 if bad else 0)
PY

# The Claude skill: a real Agent Skill (frontmatter name and description), reachable for Claude Code
# through .claude/skills, and every README section or file it (or a README) links to exists.
echo "== the Claude skill and the Markdown links"
skill=skills/cenodia-helm/SKILL.md
if [[ "$(readlink .claude/skills/cenodia-helm)" != ../../skills/cenodia-helm ]] || [[ ! -f .claude/skills/cenodia-helm/SKILL.md ]]; then
  echo "   .claude/skills/cenodia-helm must be a symlink to ../../skills/cenodia-helm" >&2
  failed=1
fi
if [[ "$(sed -n 1p "$skill")" != "---" ]] || ! grep -q '^name: cenodia-helm$' "$skill" || ! grep -q '^description: .*Use when' "$skill" \
  || ! grep -q 'Never handle secrets in the conversation' "$skill"; then
  echo "   $skill needs frontmatter (name: cenodia-helm, a description that says when to use it) and the secrets rule" >&2
  failed=1
fi
python3 hack/check-links.py README.md charts/cenodia/README.md "$skill" .claude/skills/cenodia-helm/SKILL.md || failed=1
if grep -n '](\.\./\|](\./' "$skill" charts/cenodia/README.md; then
  echo "   the skill and the packaged chart README link with https://github.com/cenodia/helm-charts/blob/main/... (they are read from other places)" >&2
  failed=1
fi

exit "$failed"
