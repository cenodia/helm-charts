# cenodia Helm charts

Helm charts for cenodia, a self-hostable LLM gateway: an OpenAI, Anthropic and Gemini compatible proxy with tenant-scoped budgets, guardrails, routing, an MCP proxy and a dashboard. The charts in this repository deploy cenodia onto any Kubernetes cluster.

| Chart | What it deploys |
|---|---|
| [`charts/cenodia`](charts/cenodia) | The gateway (port 8080), the dashboard (port 3000) and, optionally, PostgreSQL, Redis (Valkey) and Keycloak, reachable on one host through an Ingress or a Gateway API `HTTPRoute`. |

- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Getting the registry pull secret](#getting-the-registry-pull-secret)
- [License and host](#license-and-host)
- [How the pieces fit together](#how-the-pieces-fit-together)
- [Swap a component](#swap-a-component)
- [Values reference](#values-reference)
- [Database](#database)
- [Sign-in: bundled Keycloak, your own OIDC, Microsoft Entra](#sign-in)
- [The first administrator](#the-first-administrator)
- [Redis](#redis)
- [Exposing cenodia](#exposing-cenodia)
- [Secrets and backups](#secrets-and-backups)
- [Upgrades](#upgrades)
- [Security defaults](#security-defaults)
- [Development and CI](#development-and-ci)

## Prerequisites

- Kubernetes 1.27 or newer, and Helm 3 (tested with 3.18) or Helm 4. Both support installing a chart from an OCI registry.
- A cenodia **license** (the `lk_...` key) and the **registry pull credential** for the private images and the chart. A free license (up to 3 users) gets both. They come from the AI Hub, see [Getting the registry pull secret](#getting-the-registry-pull-secret).
- The **domain your license is bound to**. `host` (or `publicUrl`) must equal it, see [License and host](#license-and-host).
- An ingress controller or a Gateway API implementation, and two DNS names pointing at it: one for cenodia (`host`) and one for Keycloak (`keycloak.host`). cert-manager is optional but recommended for TLS.
- A default StorageClass, or `postgresql.persistence.storageClass`, when you use the bundled PostgreSQL.
- Outbound access from the cluster to the LLM providers you want to use.

## Quick start

The chart is published as an OCI artifact in the same private registry as the images. You pull it with the registry credential from [Getting the registry pull secret](#getting-the-registry-pull-secret) (the `key.json` download; if the portal gave you only the Secret file, request `key.json` as well), so no repository clone is needed.

```bash
# 1. The namespace and the registry pull secret (see the next section).
kubectl create namespace cenodia
kubectl apply -n cenodia -f cenodia-pull-secret.yaml

# 2. Your license key, as a Secret (key LICENSE_KEY).
kubectl create secret generic cenodia-license -n cenodia --from-literal=LICENSE_KEY=lk_...

# 3. Log in to the registry that holds the chart.
helm registry login europe-west3-docker.pkg.dev --username _json_key --password-stdin < key.json
```

Write `values.yaml`. Both host names must resolve to your ingress, and `host` must be the domain of your license.

```yaml
host: cenodia.example.org
keycloak:
  host: login.example.org
license:
  existingSecret: cenodia-license
ingress:
  enabled: true
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
```

```bash
# 4. Install.
helm install cenodia oci://europe-west3-docker.pkg.dev/cenodia/cenodia/charts/cenodia \
  --version 0.2.0 -n cenodia -f values.yaml
```

The chart refuses to render while `host` or `keycloak.host` is still `example.com`, and while no image pull secret is configured. Both are mistakes that would otherwise show up as a locked dashboard or as pods in `ImagePullBackOff`.

`--set license.key=lk_...` also works, but it stores the key in the Helm release history; prefer `license.existingSecret` (a Secret with the key `LICENSE_KEY`) as above. The notes printed by `helm install` show the URLs and the commands that read the generated passwords. In short:

```bash
# Sign in to the dashboard as user "owner" with this password
kubectl -n cenodia get secret cenodia-keycloak -o jsonpath='{.data.initial-user-password}' | base64 -d; echo
# Keycloak admin console (user "admin"); it is not published, see "Bundled Keycloak"
kubectl -n cenodia get secret cenodia-keycloak -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

The initial password is temporary: Keycloak asks you to choose a new one (at least 12 characters) at the first sign-in.

Resource names are `<release>-cenodia-<component>`; when the release name already contains `cenodia`, as here, it is `<release>-<component>`. `helm get notes cenodia -n cenodia` prints the exact commands for your release.

**Then back up the encryption key**, see [Secrets and backups](#secrets-and-backups).

Without a valid license the dashboard and the admin API answer `403 license_locked`; AI traffic is never refused. Set `license.key` (or `license.existingSecret`), or enter the key on the lock screen after signing in.

The dashboard is also locked when the license is bound to another domain, see [License and host](#license-and-host).

## Getting the registry pull secret

The images (`gateway` and `dashboard` in `europe-west3-docker.pkg.dev/cenodia/cenodia`) are private. Every licensed customer gets their own pull credential from the innFactory AI Hub.

**In the portal**

1. Open <https://hub.innfactory.ai/licenses> and open the cenodia / AI Gateway license.
2. Go to the section **Registry access** (German UI: *Registry-Zugang*) and press **Get pull secret** (*Pull-Secret abrufen*).
3. The portal downloads one of two files:
   - `cenodia-pull-secret.yaml`: a Secret named `cenodia-pull` of type `kubernetes.io/dockerconfigjson`. Apply it:

     ```bash
     kubectl apply -n <ns> -f cenodia-pull-secret.yaml
     ```

   - `key.json`: the raw service-account key. Create the Secret yourself:

     ```bash
     kubectl create secret docker-registry cenodia-pull \
       --docker-server=europe-west3-docker.pkg.dev \
       --docker-username=_json_key \
       --docker-password="$(cat key.json)" \
       -n <ns>
     ```

Then name it in the values: `imagePullSecrets: [{name: cenodia-pull}]`.

**Through the API**

```
POST https://hub.innfactory.ai/api/v1/customer/licenses/{license_id}/registry-secret
```

The response is shown **exactly once**:

```json
{
  "data": {
    "key_id": "...",
    "created_at": "...",
    "registry": "europe-west3-docker.pkg.dev",
    "repository": "cenodia/cenodia",
    "username": "_json_key",
    "key_json": "...",
    "docker_config_json": "..."
  }
}
```

**Rotation.** Every fetch rotates the credential: a new key is created and the previous one is deleted immediately, so a license has at most one valid key. Update the Secret in the cluster right after you fetch. A customer can fetch at most 10 times per license per day.

**Eligibility.** Only portal-managed licenses that are not air-gapped get registry access. When a license is suspended or expires, the credential is disabled and pulls fail. Running pods keep running, but a new node cannot pull the images until the license is valid again (or the images are already cached on the node).

**Other ways to hand the secret to the chart**

| Values | Effect |
|---|---|
| `imagePullSecrets=[{name: cenodia-pull}]` | Uses a Secret you applied. Every pod of the release (also PostgreSQL, Redis and Keycloak, in case you mirror them behind the same registry) uses the list. |
| `--set-file imageCredentials.dockerconfigjson=cenodia-pull.json` | The chart creates the Secret `imageCredentials.name` (`cenodia-pull`) from the file and adds it to the list. The value lands in the Helm release history. |

**Air-gapped installs** mirror the images into their own registry and point the chart at it with `image.registry=registry.internal.example/cenodia` (the chart then pulls `<registry>/gateway:<tag>` and `<registry>/dashboard:<tag>`), plus the matching `imagePullSecrets` if that registry needs them. Air-gapped licenses can use `LICENSE_FILE` (mount the file with `gateway.extraVolumes`, `gateway.extraVolumeMounts` and set `LICENSE_FILE` in `gateway.env`).

## License and host

The license is bound to one or more domains, and the gateway checks the host of its public address against them. `host` (or, when set, `publicUrl`) must equal a licensed domain exactly. A wildcard (`*.ai.example.org`) matches only if the license was issued with it, and then only one label in front. On any other host, including an IP address, `localhost` or a name with a port, the dashboard and the admin API stay locked (`403 license_locked`). An install that was never licensed also answers `403 license_required` on the AI routes (gateway 1.18 and later); an install that was licensed before keeps serving AI traffic.

Check the host in effect with `helm get notes cenodia -n cenodia` (the line "Dashboard and API") and compare it with the domain on your license in the portal. After a change, run `helm upgrade` and use the check on the dashboard's license page.

## How the pieces fit together

```
                 https://<host>                          https://<keycloak.host>
                      |                                          |
              Ingress / HTTPRoute --------------------------------+
   /api /v1 /v1beta /mcp /proxy /integrations        everything else        (/)
   /.well-known/{oauth-protected-resource,
     oauth-authorization-server, mcp-client,
     openid-configuration, jwks.json}
          |                                  |                      |
       gateway :8080                    dashboard :3000         keycloak :8080
          |        \                                                |
     PostgreSQL     Valkey/Redis (optional)                   PostgreSQL (own database)
```

- **Dashboard runtime configuration.** The dashboard image is generic. Its entrypoint writes `public/env.js` from the pod environment when the container starts, so the API address and the sign-in settings are runtime values, not build-time values. The chart sets `NEXT_PUBLIC_API_URL` to the public origin and the `NEXT_PUBLIC_OIDC_*` (or `NEXT_PUBLIC_ENTRA_*`) variables from your values. Because the entrypoint writes into `public/`, the chart copies that directory into an `emptyDir` with an init container, which keeps the root filesystem read-only.
- **One host.** The browser calls the API on the same origin as the dashboard, so no CORS is involved in normal use. `CORS_ORIGIN`, `GATEWAY_BASE_URL` and `GATEWAY_DASHBOARD_URL` come from `publicUrl` (default `https://<host>`).
- **Keycloak** has its own host because a Keycloak client puts its public URL into every token and redirect, and path-based hosting needs extra Keycloak configuration. The gateway reads Keycloak's signing keys over the in-cluster service (`OIDC_JWKS_URL`), so it never needs to resolve the public name.

## Swap a component

Every bundled piece can be replaced through values. Start by setting a real `host`, the domain of your license: that switches local mode off, so the install runs with https, `ENVIRONMENT=prod`, Keycloak on its own host and today's production resources. Four complete examples, each rendered and validated in CI:

| Example | Exposure | Database | Redis | Sign-in |
|---|---|---|---|---|
| [GKE](examples/gke-values.yaml) | Gateway API (global external Application Load Balancer) | Cloud SQL through the Cloud SQL Auth Proxy sidecar | Memorystore | bundled Keycloak |
| [EKS](examples/eks-values.yaml) | AWS Load Balancer Controller (ALB, ACM) | RDS for PostgreSQL, verified TLS | ElastiCache, `rediss://` | Amazon Cognito |
| [AKS](examples/aks-values.yaml) | Application Gateway for Containers (Gateway API) | Azure Database for PostgreSQL flexible server, verified TLS | bundled Valkey | Microsoft Entra ID |
| [STACKIT](examples/stackit-values.yaml) | Traefik and cert-manager | PostgreSQL Flex | bundled Valkey | bundled Keycloak |

Each file lists, in its header, what you create outside the chart (Secrets, the load balancer, cloud identities). Install with `-f <file>`; database and Redis TLS need cenodia 1.18 or later.

| Component | Bundled | Replace with | You provide |
|---|---|---|---|
| Host and exposure | `cenodia.localhost` over http through the edge proxy | `host`, plus `ingress.*` or `httpRoute.*` | DNS, an ingress controller or Gateway API implementation, a certificate |
| Database | PostgreSQL StatefulSet | `postgresql.enabled=false`, `externalDatabase.*`, `keycloak.database.*` | the databases `cenodia` and `keycloak` with their users |
| Redis | none (limits per pod); `redis.enabled` adds a small Valkey | `REDIS_URL` from a Secret in `gateway.extraEnv` | a Redis endpoint |
| Sign-in | Keycloak with the `cenodia` realm | `keycloak.enabled=false` plus `oidc.*` or `entra.*`, and `roleGroups.OWNER` | an OIDC client or Entra app registrations |
| License | entered on the lock screen | `license.existingSecret` | the `lk_...` key for your host |
| Images | the private registry with your pull credential | `imagePullSecrets` (an existing Secret), or `image.registry` for a mirror | the credential, or a mirror |
| Generated secrets | created once and kept | `existingSecret` of each component | your own Secrets (GitOps, see [Without `lookup`](#without-lookup-argo-cd-flux-helm-template)) |

**Exposure.** ingress-nginx is retired upstream; use a maintained controller (Traefik, your cloud's load balancer controller) or a Gateway API implementation. Answers stream for minutes and request bodies reach 128 MiB, so give the load balancer an idle or read timeout of about an hour, a body limit of at least 128 MiB, and no response buffering. Health checks that a cloud load balancer sends to the pods: the gateway `/readyz` (or `/healthz`), the dashboard `/`, Keycloak `/realms/cenodia`. A load balancer that is not a pod (ALB in IP mode, Application Gateway for Containers, the GKE load balancer) reaches the pods from its own address range: list it as an `ipBlock` in `networkPolicy.allowFrom`, as the examples do.

**Database.** `externalDatabase.sslMode` (`require`, `verify-ca`, `verify-full`) is appended to `DATABASE_URL`; all three mean verified TLS in the gateway (chain and host name), against `externalDatabase.sslRootCert` (a Secret with your CA bundle, mounted read-only) or else the system roots. `verify-ca` and `verify-full` require `sslRootCert`. Keycloak's database has its own `keycloak.database.sslMode` and `sslRootCert`; for Keycloak `require` encrypts without verifying, so use `verify-full`. With a database proxy such as the Cloud SQL Auth Proxy, run it as a native sidecar in `gateway.extraInitContainers` and `keycloak.extraInitContainers` (`restartPolicy: Always`, Kubernetes 1.29+), give the pods a ServiceAccount bound to the cloud identity (`serviceAccountName`), and point the hosts at `127.0.0.1` without `sslMode`.

**Redis.** Set `REDIS_URL` from a Secret (`redis://` or, from cenodia 1.18, `rediss://` for TLS). A gateway that cannot use the configured Redis only logs a warning and falls back to limits per pod, so check the gateway log after a change.

**Sign-in.** With your own provider, map a group to `OWNER` before the first sign-in, see [The first administrator](#the-first-administrator).

## Values reference

The full list, with comments, is in [`charts/cenodia/values.yaml`](charts/cenodia/values.yaml). The important keys:

| Key | Default | Meaning |
|---|---|---|
| `host` | `cenodia.example.com` | Public host of the dashboard and the API. **Set this.** |
| `publicUrl` | `""` | Full origin override (default `https://<host>`). When set it wins: the Ingress, the HTTPRoute, CORS and the realm all use its host. The same holds for `keycloak.publicUrl`. |
| `image.registry` | `europe-west3-docker.pkg.dev/cenodia/cenodia` | Registry prefix of both images; override for a mirror. |
| `gateway.image.tag`, `dashboard.image.tag` | `""` (`v` + chart `appVersion`, so `v1.17.2`) | Image tags. |
| `imagePullSecrets` | `[]` | Existing pull secrets. The chart refuses to render with neither this nor `imageCredentials`. |
| `imageCredentials.dockerconfigjson` | `""` | Let the chart create the pull secret `cenodia-pull` (`--set-file`). |
| `license.key` / `license.existingSecret` | `""` | The `lk_...` license key (`LICENSE_KEY`). |
| `gateway.environment` | `prod` | `ENVIRONMENT`. Production requires an https `publicUrl`; a development value is refused on a real host. |
| `gateway.replicaCount` | `1` | Above 1, also enable Redis. |
| `gateway.existingSecret` | `""` | Secret with `API_KEY_PEPPER` and `CREDENTIAL_ENCRYPTION_KEY`; empty means the chart generates and keeps them. |
| `gateway.env`, `gateway.extraEnv`, `gateway.extraEnvFrom` | empty | Any other gateway variable (map, EnvVar list, envFrom). |
| `gateway.allowProviderRegistrationInUi` | `true` | Lets admins add providers in the dashboard. |
| `gateway.pdb.enabled`, `gateway.autoscaling.enabled` | `false` | PodDisruptionBudget and HorizontalPodAutoscaler. |
| `dashboard.*` | | The same shape: `replicaCount`, `resources`, `pdb`, `extraEnv`, ... |
| `postgresql.enabled` | `true` | Bundled PostgreSQL 17 (StatefulSet, 8 Gi volume). |
| `postgresql.persistence.size`, `.storageClass` | `8Gi`, `""` | Volume of the bundled PostgreSQL. |
| `externalDatabase.*` | | Your own PostgreSQL when `postgresql.enabled=false`. |
| `redis.enabled` | `false` | Bundled cache-only Valkey (Redis protocol) with a generated password; sets `REDIS_URL`. |
| `keycloak.enabled` | `true` | Bundled Keycloak with the cenodia realm. |
| `keycloak.host` | `keycloak.example.com` | Public host of Keycloak. **Set this** when Keycloak is on. |
| `keycloak.exposeAdminConsole` | `false` | Publish only `/realms` and `/resources`; the admin console stays behind `kubectl port-forward`. |
| `keycloak.initialUser.*` | enabled, user `owner` | First user in the realm, role Owner. |
| `oidc.*`, `entra.*`, `roleGroups` | empty | Your own identity provider when Keycloak is off. |
| `ingress.enabled`, `ingress.className`, `ingress.annotations`, `ingress.tls.*` | `false`, ... | Ingress for both hosts. |
| `httpRoute.enabled`, `httpRoute.parentRefs`, `httpRoute.requestTimeout` | `false`, ... | Gateway API alternative. |
| `exposure.gatewayPaths`, `exposure.extraGatewayPaths` | see below | Paths sent to the gateway. |
| `networkPolicy.enabled`, `networkPolicy.allowFrom` | `true`, `[]` | Ingress NetworkPolicies (needs a CNI that enforces them). |
| `metrics.apiKey` / `metrics.existingSecret` | `""` | Sets `METRICS_API_KEY` so `/metrics` needs the key. |
| `secrets.allowGenerated` | `false` | The chart refuses to generate secrets under Argo CD; see "Without `lookup`". |
| `secrets.keepOnUninstall` | `true` | Keep the generated PostgreSQL and Keycloak secrets when the release is removed. The gateway secret is always kept. |

## Database

**Bundled PostgreSQL (default).** A single-instance StatefulSet with a persistent volume, the official `postgres:17-alpine` image, and a generated password. The gateway gets `DB_BACKEND=postgres` and `DATABASE_URL`. It is meant to get you running; back it up yourself (for example `pg_dump` on a schedule or volume snapshots), or use an external database for production.

**External PostgreSQL.**

```yaml
postgresql:
  enabled: false
externalDatabase:
  host: db.internal.example
  port: 5432
  database: cenodia
  username: cenodia
  existingSecret: cenodia-db        # key "password"
  existingSecretPasswordKey: password
  # or a complete DATABASE_URL in a Secret instead of the parts above:
  # existingSecretUrlKey: DATABASE_URL
keycloak:
  database:                         # Keycloak needs its own database; create it first
    host: db.internal.example
    name: keycloak
    username: keycloak
    existingSecret: cenodia-keycloak-db
```

TLS to the database: see the Postgres TLS values (added with gateway 1.18). Until then the database must accept plain connections from the cluster network. Use a password without URL-special characters, or pass the whole URL with `existingSecretUrlKey`. The gateway runs its schema migrations itself at start-up. If `postgresql.enabled` is false and neither `externalDatabase` nor `DB_BACKEND` is set, the chart stops with an error: the gateway would otherwise fall back to Cosmos DB and exit.

**MongoDB or Cosmos DB.** The chart does not template them. Turn the bundled database off and set the gateway's own variables:

```yaml
postgresql:
  enabled: false
gateway:
  extraEnv:
    - {name: DB_BACKEND, value: mongodb}
    - name: MONGO_URI
      valueFrom: {secretKeyRef: {name: cenodia-mongo, key: uri}}
    - {name: MONGO_DATABASE, value: cenodia}
  # Cosmos DB: DB_BACKEND=cosmos, COSMOS_ENDPOINT, COSMOS_DATABASE (and its credentials)
```

With the bundled Keycloak you still need `keycloak.database.*` (a PostgreSQL), or turn Keycloak off.

## Sign-in

Exactly one identity provider is wired, in this order: bundled Keycloak, else `oidc.issuer`, else `entra.tenantId`. With none of them, the dashboard API answers 401 until you set one (through values, or through your own variables in `gateway.extraEnv` and `dashboard.extraEnv`).

### Bundled Keycloak (default)

The chart imports a realm named `cenodia` on Keycloak's first start. It contains the bearer-only client `cenodia` (the token audience, `OIDC_AUDIENCE`), the public PKCE client `cenodia-dashboard`, the groups `/cenodia-owners`, `/cenodia-admins` and `/cenodia-users` (mapped to the roles Owner, Admin and Member with `OIDC_ROLE_GROUP_*`), and the mappers that put the audience and a `groups` claim into the access token. The client's redirect URI is `https://<host>/*`, derived from `host` or `publicUrl`. The realm is hardened: the dashboard client does not allow the password grant, brute-force protection is on, and the password policy is `length(12) and notUsername`. A first user (`keycloak.initialUser`, group `cenodia-owners`) is created with a generated, **temporary** password that Keycloak makes you change at the first sign-in; it is not stored in the ConfigMap but substituted from the Keycloak Secret.

Notes:

- **The admin console is not published.** Only `/realms` and `/resources` reach Keycloak from outside (the master realm's login pages under `/realms/master` are still reachable; they need the admin password). Reach the console with `kubectl -n cenodia port-forward svc/cenodia-keycloak 8081:8080` and open <http://localhost:8081> (`keycloak.adminConsoleUrl`). To publish everything, set `keycloak.exposeAdminConsole=true`.
- Keycloak imports the realm **once**. If you change `host` or `keycloak.host` later, update the redirect and post-logout URIs of the `cenodia-dashboard` client in the Keycloak console (or reset Keycloak's database).
- Create your people in the Keycloak console and add them to the groups. To federate a directory or another identity provider, do it in Keycloak.
- Keycloak runs one replica. Its database and user are created inside the bundled PostgreSQL by an init container.
- The gateway's MCP login (a single `/mcp` endpoint that signs people in) needs Microsoft Entra in this gateway version and is not available with Keycloak or another generic OIDC provider.

### Your own OpenID Connect provider

```yaml
keycloak:
  enabled: false
oidc:
  issuer: https://login.example.org/realms/main   # exactly the token's "iss"
  audience: cenodia                               # the token's "aud"
  clientId: cenodia-dashboard                     # public SPA client (PKCE)
  # jwksUrl: ""        # optional, skips discovery
  # tokenType: id      # "id" for Auth0 and Cognito, "access" otherwise
  # groupsClaim: groups
roleGroups:               # token group value -> gateway role (OIDC_ROLE_GROUP_<ROLE>)
  OWNER: /cenodia-owners
  ADMIN: /cenodia-admins
  MEMBER: /cenodia-users
```

Register `https://<host>/auth/callback` as the redirect URI and `https://<host>` as the post-logout URI. The access token needs the audience (for Keycloak, an audience mapper on the client). The roles are Owner, Admin, Developer, Member, Auditor, Finance and Security.

### Microsoft Entra ID

```yaml
keycloak:
  enabled: false
entra:
  tenantId: <tenant id>                   # ENTRA_TENANT_ID and NEXT_PUBLIC_ENTRA_TENANT_ID
  clientId: <backend app registration>    # ENTRA_CLIENT_ID
  dashboardClientId: <SPA app registration>  # NEXT_PUBLIC_ENTRA_CLIENT_ID
  existingSecret: cenodia-entra           # optional, ENTRA_CLIENT_SECRET (key ENTRA_CLIENT_SECRET)
roleGroups:
  ADMIN: <Entra group object id>
```

Register `https://<host>/auth/callback` as a single-page-application redirect URI of the dashboard app. The gateway reference (`docs/oidc.md`, `docs/deployment.md`) covers the Entra specifics, including the MCP login.

## The first administrator

Your first person must become **Owner**, otherwise nobody can open the license page or the admin area.

- **Bundled Keycloak:** the user `owner` (`keycloak.initialUser`) is in the group `/cenodia-owners` and is the easy path, see the commands in the quick start.
- **Your own OIDC provider or Microsoft Entra:** map at least one group to `OWNER` in `roleGroups` **before the first sign-in**, and put yourself in it. A person who signs in first with no mapped group becomes a Member.

  ```yaml
  roleGroups:
    OWNER: /cenodia-owners           # OIDC: the token's group value; Entra: the group's object id
  ```

- **Break-glass administrator key.** If nobody can sign in, an admin API key lets you reach the admin API, for example to enter the license. Keep it in a Secret that you create, and reference it; never put the value in your values:

  ```bash
  kubectl create secret generic cenodia-breakglass -n cenodia \
    --from-literal=GATEWAY_ADMIN_API_KEY="$(openssl rand -hex 32)"
  ```

  ```yaml
  gateway:
    extraEnv:
      - name: GATEWAY_ADMIN_API_KEY
        valueFrom: {secretKeyRef: {name: cenodia-breakglass, key: GATEWAY_ADMIN_API_KEY}}
  ```

  Remove the variable and delete the Secret after use, and rotate it if it was ever shown.

## Redis

Redis is optional for one replica and needed for more: without it rate limits, budget gates and background-task leadership are per pod, so an effective limit is roughly *replicas x configured*.

```yaml
redis:
  enabled: true          # a small cache-only Valkey with a generated password; sets REDIS_URL
gateway:
  replicaCount: 2
```

For an external Redis leave `redis.enabled` off and set the URL:

```yaml
gateway:
  extraEnv:
    - name: REDIS_URL
      valueFrom: {secretKeyRef: {name: cenodia-redis, key: url}}
```

The password of the bundled cache goes into `REDIS_URL`, and the gateway's client percent-decodes it. A password you supply in `redis.existingSecret` must therefore not contain `/`, `?`, `#` or `%` (the same holds for a database password in `externalDatabase`). Use letters and digits, or pass the complete URL yourself with `gateway.extraEnv`.

The bundled cache is Valkey, a BSD-licensed Redis-compatible server. It keeps nothing on disk: every key the gateway stores in it is ephemeral or reconstructible.

## Exposing cenodia

Enable one of two:

```yaml
ingress:
  enabled: true
  className: traefik
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
  tls:
    enabled: true        # secrets <fullname>-tls and <fullname>-keycloak-tls
```

```yaml
httpRoute:
  enabled: true
  parentRefs:
    - name: shared-gateway
      namespace: gateway-system
  requestTimeout: 0s     # optional: do not cut long streams
```

**Paths.** The gateway receives these prefixes; everything else goes to the dashboard. The list comes from the gateway's router and is the value `exposure.gatewayPaths`:

`/api`, `/v1`, `/v1beta`, `/mcp`, `/proxy`, `/integrations`, `/.well-known/oauth-protected-resource`, `/.well-known/oauth-authorization-server`, `/.well-known/mcp-client`, `/.well-known/openid-configuration`, `/.well-known/jwks.json`.

`/healthz`, `/readyz`, `/startupz` and `/metrics` are not exposed; add them with `exposure.extraGatewayPaths` if you need them (`/metrics` should then have `METRICS_API_KEY` set). Both the Ingress and the HTTPRoute send `keycloak.host` to Keycloak, but only its `/realms` and `/resources` paths unless `keycloak.exposeAdminConsole` is set. Their host names are always derived from `publicUrl` / `keycloak.publicUrl` (default `https://<host>`), the same values the gateway, the dashboard and the realm use.

**Timeouts and size.** LLM answers can stream for minutes and request bodies can be large (the gateway accepts up to 128 MiB by default): raise your controller's read or idle timeout and body limit and turn buffering off, see [Swap a component](#swap-a-component).

For the MCP login the gateway must be reachable over public IPv4 and https, and `/mcp` and `/.well-known/oauth-authorization-server` must stay out of any WAF block.

## Secrets and backups

The chart generates these once and keeps them across `helm upgrade` with `lookup`:

`<fullname>` is the release name, with `-cenodia` appended unless the release name already contains `cenodia`.

| Secret | Keys | If lost |
|---|---|---|
| `<fullname>-gateway` | `CREDENTIAL_ENCRYPTION_KEY`, `API_KEY_PEPPER` | See below. |
| `<fullname>-postgresql` | `password`, `keycloak-password` | The bundled database no longer accepts the gateway. |
| `<fullname>-keycloak` | `admin-password`, `initial-user-password` | Reset in the Keycloak console. |

### Back up `CREDENTIAL_ENCRYPTION_KEY`

`CREDENTIAL_ENCRYPTION_KEY` encrypts every provider credential (API keys and cloud credentials) stored in the database with AES-256-GCM. **If it is lost, those credentials cannot be recovered**: you would have to enter every provider again. Copy it somewhere safe right after the first install, outside the cluster and outside git:

```bash
kubectl -n cenodia get secret cenodia-gateway \
  -o jsonpath='{.data.CREDENTIAL_ENCRYPTION_KEY}' | base64 -d > cenodia-credential-key.txt
```

`API_KEY_PEPPER` is just as permanent: changing it invalidates every API key already issued, so back it up the same way. The gateway Secret is **always** kept when the release is uninstalled, so a reinstall under the same release name finds the same keys; the PostgreSQL and Keycloak secrets are kept too while `secrets.keepOnUninstall` is true. Delete them yourself when you really want them gone. Deleting the PostgreSQL secret while its volume remains makes the new random password differ from the one stored in the data directory, and the gateway can no longer log in.

### Without `lookup` (Argo CD, Flux, `helm template`)

`lookup` needs a live cluster. A renderer without one would generate new values on every sync and break a running install, so the chart **refuses**:

- on an upgrade, when the generated gateway or PostgreSQL Secret cannot be found (for a dry run use `--dry-run=server`, because a client-side dry run cannot look secrets up);
- when the Argo CD CRD is installed (`argoproj.io/v1alpha1`) and a secret would be generated, unless `secrets.allowGenerated=true`.

This also bites tools that render without a cluster. **`helm diff upgrade` and Helmfile on Helm 3** run `helm template --is-upgrade --dry-run=client`, where `lookup` returns nothing, so the guard stops them. Use `--dry-run=server` (Helmfile: `helmDefaults.diffArgs: ["--dry-run=server"]`) or reference your own Secrets with `existingSecret`. The Argo CD check looks for the Argo CD CRD in the cluster being rendered against, so an Argo CD that manages *another* cluster is **not** detected: under any GitOps tool, use `existingSecret`.

Supply the secrets yourself and reference them. **If this is an existing install, copy the values that are already in the cluster into your own Secret. Never create new random values for an install that has data**: a new `CREDENTIAL_ENCRYPTION_KEY` loses every stored provider credential, a new `API_KEY_PEPPER` invalidates every API key, and a new database password no longer matches the data directory.

```bash
# An existing install: copy the generated values (the Secret is kept on uninstall)
kubectl -n cenodia get secret cenodia-gateway -o yaml   # note API_KEY_PEPPER and CREDENTIAL_ENCRYPTION_KEY
# A new install: draw them once
kubectl -n cenodia create secret generic cenodia-gateway-keys \
  --from-literal=API_KEY_PEPPER="$(openssl rand -hex 16)" \
  --from-literal=CREDENTIAL_ENCRYPTION_KEY="$(openssl rand -base64 32)"
```

```yaml
gateway:
  existingSecret: cenodia-gateway-keys
postgresql:
  existingSecret: cenodia-postgresql-auth   # keys: password, keycloak-password
keycloak:
  existingSecret: cenodia-keycloak-auth     # keys: admin-password, initial-user-password
redis:
  existingSecret: cenodia-redis-auth        # key: password (only when redis.enabled)
license:
  existingSecret: cenodia-license           # key: LICENSE_KEY
```

Seal them with your tool of choice (External Secrets, Sealed Secrets or SOPS) so the values never land in git in plain text.

## Upgrades

```bash
git pull
helm upgrade cenodia charts/cenodia -n cenodia -f my-values.yaml
```

- The chart version and the application version move together for now; the default image tag is `v` plus `appVersion` (`v1.17.2`). Pin another gateway version with `gateway.image.tag` and `dashboard.image.tag` (keep the two equal).
- The gateway runs its database migrations at start-up, before it accepts connections. The Deployment rolls out one pod at a time with `maxUnavailable: 0`, and the startup probe allows five minutes, so old pods keep serving while a new one migrates. Read the gateway release notes before a minor upgrade: a stored-data change can set a rollback floor.
- Generated secrets are reused, so passwords and keys do not change. If one cannot be found on an upgrade, the chart stops instead of generating a new one. That includes `helm diff` and Helmfile on Helm 3 (client-side rendering has no `lookup`): pass `--dry-run=server` or use `existingSecret`, see "Without `lookup`". Enabling `postgresql`, `redis` or `keycloak` for the first time in an upgrade creates a genuinely new Secret; do that with the Secret supplied through `existingSecret`.
- Changing `keycloak.database.name` or `keycloak.database.username` after the install makes the init container create a new, empty Keycloak database; the old one stays untouched and the realm is imported again.
- The Keycloak realm is imported only on the first start; later values changes do not alter it.
- Changing `postgresql.image.tag` to another major version does not migrate the data directory. Dump and restore instead.
- Roll back with `helm rollback cenodia -n cenodia` only to a version at or above the gateway's rollback floor.

## Security defaults

- Every container runs as a non-root user with a read-only root filesystem, no privilege escalation, all capabilities dropped and the `RuntimeDefault` seccomp profile. Writable paths are explicit `emptyDir` mounts. The namespace passes the `restricted` Pod Security Standard.
- Service account tokens are not mounted.
- Memory limits equal memory requests; there is no CPU limit.
- Secrets are generated in the cluster or referenced; no secret value is in the chart.
- `networkPolicy.enabled` (on by default) restricts ingress: PostgreSQL accepts only the gateway and Keycloak, Redis only the gateway, and the gateway, the dashboard and Keycloak accept traffic on their ports from `networkPolicy.allowFrom` (default: any source, which includes load balancers that are not pods). To restrict it, list your ingress controller's `namespaceSelector` and, for an ALB in IP mode, AGIC or the GKE NEG health checks, their `ipBlock` (the load balancer's source range, which is not a pod):

  ```yaml
  networkPolicy:
    allowFrom:
      - namespaceSelector:
          matchLabels:
            kubernetes.io/metadata.name: traefik
      - ipBlock:
          cidr: 10.0.0.0/16   # your load balancer or node range
  ```

  Egress is not restricted because the gateway must reach your LLM providers. A cluster whose CNI does not enforce NetworkPolicy ignores these objects.
- The bundled Valkey (Redis protocol) requires a generated password, which is in `REDIS_URL`.
- The bundled PostgreSQL is pinned to an exact patch version (`17.12-alpine`), and so are Valkey and Keycloak. Bump them deliberately.
- Add `gateway.pdb.enabled` and, with more than one replica, `gateway.autoscaling.enabled` for production.

## Development and CI

```bash
hack/validate.sh     # helm lint, helm template for every ci/*-values.yaml combination, kubeconform -strict,
                     # a check that every referenced Secret is rendered or provided, and the guard tests
                     # (needs helm, kubeconform and python3 with PyYAML)
```

The workflow [`lint.yml`](.github/workflows/lint.yml) runs that script, `ct lint`, and, when the repository secret `CENODIA_PULL_SECRET` exists, a smoke install on kind with the real images. The secret holds the contents of the registry `key.json` described above; without it the smoke job is skipped.

The Keycloak realm in `charts/cenodia/files/realm.json` derives from the gateway's self-host realm, without demo users; the chart sets the redirect URIs, `sslRequired` and the initial user.
