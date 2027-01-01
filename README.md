<p align="center">
  <a href="https://cenodia.io/en/">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset=".github/assets/cenodia-logo-on-dark.svg">
      <img src=".github/assets/cenodia-logo.svg" alt="cenodia" width="320">
    </picture>
  </a>
</p>

<p align="center">
  <a href="https://cenodia.io/en/">Website</a> ·
  <a href="https://docs.cenodia.io/">Documentation</a> ·
  <a href="https://cenodia.io/en/pricing/">Pricing</a> ·
  <a href="https://cenodia.io/de/lizenzvertrag/">License agreement</a> ·
  <a href="https://cenodia.io/en/managed/">Managed service</a>
</p>

# cenodia Helm charts

Helm charts for cenodia, a self-hostable LLM gateway: an OpenAI, Anthropic and Gemini compatible proxy with tenant-scoped budgets, guardrails, routing, an MCP proxy and a dashboard. The chart starts on a local cluster with one command and moves to production in the cloud of your choice by swapping components through values.

| Chart | What it deploys |
|---|---|
| [`charts/cenodia`](charts/cenodia) | The gateway (port 8080), the dashboard (port 3000) and, optionally, PostgreSQL, Redis (Valkey) and Keycloak. Locally they share one origin behind a small edge proxy; in production they sit on your host behind an Ingress or a Gateway API `HTTPRoute`. |

- [Your two keys from innFactory AI](#your-two-keys-from-innfactory-ai)
- [Quick start on your machine](#quick-start-on-your-machine)
- [Registry credentials](#registry-credentials)
- [Local mode](#local-mode)
- [The license](#the-license)
- [The first administrator](#the-first-administrator)
- [Production install](#production-install)
- [Swap a component](#swap-a-component)
- [How the pieces fit together](#how-the-pieces-fit-together)
- [Values reference](#values-reference)
- [Gateway settings (environment variables)](#gateway-settings)
- [Database](#database)
- [Sign-in: bundled Keycloak, your own OIDC, Microsoft Entra, and moving between them](#sign-in)
- [Redis](#redis)
- [Exposing cenodia](#exposing-cenodia)
- [Secrets and backups](#secrets-and-backups)
- [Upgrades](#upgrades)
- [Security defaults](#security-defaults)
- [Troubleshooting](#troubleshooting)
- [Claude skill](#claude-skill)
- [Development and CI](#development-and-ci)
- [License](#license)
- [Managed service](#managed-service)
- [Credits](#credits)

## Your two keys from innFactory AI

The chart is public; the cenodia images it starts (`gateway` and `dashboard` in Google Artifact Registry,
`europe-west3-docker.pkg.dev/cenodia/cenodia`) are not. To run them you need two keys, and **you get both from
innFactory AI** with your license, the free license for up to 3 users included:

| Key | What it is | How the chart takes it |
|---|---|---|
| **Google pull key** | a Google service-account key that may pull the two images, downloaded as `key.json` or as the ready-made `cenodia-pull-secret.yaml` | turn `key.json` into `cenodia-pull.json` and pass `--set-file imageCredentials.dockerconfigjson=cenodia-pull.json`; or `kubectl apply -f cenodia-pull-secret.yaml` and set `imagePullSecrets[0].name=cenodia-pull`. See [Registry credentials](#registry-credentials) |
| **License key** | `lk_...`, issued for the domain cenodia runs on (`cenodia.localhost` on your machine) | `--set license.key=lk_...`, or a Secret with `license.existingSecret`, see [The license](#the-license) |

Both are in the [innFactory AI Hub](https://hub.innfactory.ai/licenses) under your cenodia license. Without the
pull key the pods stay in `ImagePullBackOff`; without the license key the dashboard stays locked and AI traffic is
refused (`403 license_required`). The step-by-step guide is [QUICKSTART.md](QUICKSTART.md).

## Quick start on your machine

You need a local Kubernetes cluster (kind, minikube, k3d or Docker Desktop) with about 1 GiB of memory to spare, Helm 3.8 or newer (or Helm 4), kubectl, and the registry credential file `cenodia-pull.json` from the AI Hub (see [Registry credentials](#registry-credentials)). A license is optional at this point.

```bash
helm install cenodia oci://ghcr.io/cenodia/charts/cenodia \
  --set-file imageCredentials.dockerconfigjson=cenodia-pull.json
```

Add `--set license.key=lk_...` to be licensed from the first start; the license must be issued for the domain `cenodia.localhost`. Add `--set local.demoUsers.enabled=true` for two demo accounts (`admin` / `adminpass`, `user` / `userpass`), `--version <chart version>` to pin a version, and `-n <namespace> --create-namespace` for another namespace. `helm install` goes to the cluster of your current kubectl context: check it with `kubectl config current-context` first, or name it with `--kube-context`.

**[QUICKSTART.md](QUICKSTART.md)** walks through the whole way on a fresh kind cluster, from the cluster to a first answer from a model, including a model server on your own machine.

The install notes print the next steps:

```bash
# 1. Forward the port and keep the command running
kubectl port-forward svc/cenodia-edge 8080:8080
# 2. The temporary password of the user "owner"
kubectl get secret cenodia-keycloak -o jsonpath='{.data.initial-user-password}' | base64 -d; echo
```

3. Open <http://cenodia.localhost:8080> in Chrome, Firefox or Edge, press **Continue with company account**, sign in as `owner` and choose a new password (at least 12 characters). Use exactly this address: sign-in works only there, and a page opened on `localhost:8080` is redirected to it.
4. Without a license you see the lock screen. Press **Enter license** and paste the key (see [The license](#the-license)).

Resource names are `<release>-cenodia-<component>`; when the release name already contains `cenodia`, as here, it is `<release>-<component>`. `helm get notes cenodia` prints the exact commands for your release. Then **back up the encryption key**, see [Secrets and backups](#secrets-and-backups).

## Registry credentials

The chart is public; the images (`gateway` and `dashboard` in `europe-west3-docker.pkg.dev/cenodia/cenodia`) are private. Every license, the free license for up to 3 users included, gets its own pull credential from the innFactory AI Hub.

**In the portal.** Open <https://hub.innfactory.ai/licenses>, open the cenodia license, go to **Registry access** (German UI: *Registry-Zugang*) and press **Get pull secret** (*Pull-Secret abrufen*). The portal downloads `cenodia-pull-secret.yaml` (a Secret named `cenodia-pull` of type `kubernetes.io/dockerconfigjson`) or `key.json` (the raw service-account key). Turn `key.json` into the Docker config file `cenodia-pull.json`; this needs no cluster:

```bash
kubectl create secret docker-registry cenodia-pull \
  --docker-server=europe-west3-docker.pkg.dev --docker-username=_json_key \
  --docker-password="$(cat key.json)" --dry-run=client \
  -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d > cenodia-pull.json
```

**Through the API.** `POST https://hub.innfactory.ai/api/v1/customer/licenses/{license_id}/registry-secret` answers **once** with `registry`, `repository`, `username` (`_json_key`), `key_json` and `docker_config_json`; the last one is the content of `cenodia-pull.json` (the chart takes raw JSON or base64).

**Handing it to the chart.** The chart refuses to render with none of these, and against a live cluster it also stops when a named Secret does not exist.

| Values | Effect |
|---|---|
| `--set-file imageCredentials.dockerconfigjson=cenodia-pull.json` | The chart creates the Secret `imageCredentials.name` (`cenodia-pull`) and uses it. The credential lands in the Helm release history. |
| `imagePullSecrets: [{name: cenodia-pull}]` | Uses a Secret you created, for example with `kubectl apply -f cenodia-pull-secret.yaml`. Keeps the credential out of Helm; the choice for production. |
| `image.registry: registry.internal.example/cenodia` | A mirror (air-gapped installs): the chart pulls `<registry>/gateway:<tag>` and `<registry>/dashboard:<tag>`; add `imagePullSecrets` if the mirror needs them. |

Every pod of the release uses the list, so a mirror behind the same credential also serves PostgreSQL, Redis, Keycloak and the edge proxy.

**Rotation and eligibility.** Every fetch rotates the credential: a new key is created and the previous one is deleted at once, so update the Secret (or run `helm upgrade` with the new file) right after a fetch. A license allows 10 fetches per day. Portal-managed licenses that are not air-gapped get registry access. While a license is suspended or expired the credential is disabled: running pods keep running, but a new node cannot pull. Air-gapped licenses use a mirror and `LICENSE_FILE` (mount it with `gateway.extraVolumes` and `gateway.extraVolumeMounts`, set `LICENSE_FILE` in `gateway.env`).

## Local mode

A host `localhost` or `*.localhost`, the default `cenodia.localhost`, is local mode. Browsers treat such a host as a secure context over plain http and never resolve it off the machine, so the chart runs without TLS there and only there:

- The public address is `http://<host>:<local.port>`, by default <http://cenodia.localhost:8080>.
- `gateway.environment: auto` derives `ENVIRONMENT=dev`. That lifts the gateway's https check on the CORS origin. It is not a sign-in bypass: people still sign in, and the release images have no such mode.
- A model server on your machine (LM Studio, Ollama) can be a provider over plain http, but only by IP address: the gateway accepts `http://` for loopback and private addresses and refuses it for a host name such as `host.docker.internal`. [QUICKSTART.md](QUICKSTART.md#5-connect-a-model) shows how to find the address. MCP servers and APIs for the API proxy on a private or cluster address are allowed in local mode: from cenodia 1.19 `GATEWAY_ALLOW_PRIVATE_UPSTREAM` follows `ENVIRONMENT` when it is not set, and local mode runs a development gateway. Set it to `false` to refuse them locally too.
- Keycloak shares the origin: `/realms` and `/resources` go to Keycloak, the admin console stays unpublished.
- A small edge proxy (Caddy, pinned by digest, behind a ClusterIP Service) serves the dashboard, the API and Keycloak on that one origin. Nothing is published outside the cluster; you reach it with the one `kubectl port-forward`, and the NetworkPolicy admits only the edge proxy to the other components.
- The port-forward also answers on `localhost` and `127.0.0.1`. The API works there (for clients that cannot resolve `*.localhost`), but sign-in does not, so the edge proxy redirects dashboard pages opened on those names to the public address.
- `local.demoUsers.enabled=true` adds two demo accounts to the realm: `admin` / `adminpass` (Owner) and `user` / `userpass` (Member), with no forced password change. Their passwords are public, so they exist in local mode only: the chart refuses the value on a real host. They are imported with the realm on Keycloak's first start, so set the value at the install. If you later move the same release to a real host, delete both users in the Keycloak console first.
- `resourcesPreset: auto` picks small requests: about 0.95 GiB of memory and 0.26 CPU in total.

Keep the port. The realm is imported on Keycloak's first start, and its redirect URIs and the token issuer carry `local.port`; a browser on another port ends at Keycloak's "Invalid parameter: redirect_uri". For another port install with `--set local.port=9090` and forward `9090:8080`.

Local mode is for a workstation. It runs a development gateway over plain http, so the chart refuses a LoadBalancer or NodePort Service, an Ingress and an HTTPRoute there; for anything other people reach, set a real host, see [Production install](#production-install). `networkPolicy.allowFrom` keeps its meaning: empty admits only the edge proxy to the other components, while the edge proxy itself admits any pod (the port-forward passes no NetworkPolicy).

The sign-in was tested in Chromium. Firefox treats `*.localhost` the same way by specification (not tested here); Safari is not verified. On any other host the chart refuses `http://` addresses and a development `ENVIRONMENT`, and in local mode it refuses `gateway.environment=prod` with an http address, where the gateway would not start.

## The license

The license is bound to one or more domains, and the gateway checks the host of its public address against them. `host` (or, when set, `publicUrl`) must equal a licensed domain exactly; for local mode request a license for `cenodia.localhost`. A wildcard (`*.ai.example.org`) matches only if the license was issued with it, and then only one label in front. `*.localhost` works as a licensed domain; from cenodia 1.18 an online license may also list `localhost` or an IP address (exact match, for tests on one machine). On any other host the dashboard and the admin API stay locked.

The gateway reports its host to the AI Hub at every activation, and the license server binds the online license to that host; it does not refuse for the host. The gateway itself checks the host of `GATEWAY_BASE_URL` against the domains in the license and reports `domain_mismatch` when they differ, for example after a host change with an offline license file, or with an older license server. It then re-checks every 6 hours by default (the Hub may set 1 to 24 hours). A pod that has not loaded the license state 15 minutes after it started (for example the database was unreachable) answers the AI routes with `503 license_state_unavailable` until a read succeeds.

Three ways to install it:

- **On the lock screen.** The first administrator signs in, presses **Enter license** and pastes the key. The gateway activates it with the AI Hub and keeps it in its database.
- **`license.existingSecret`**: a Secret with the key `LICENSE_KEY`, the choice for production and GitOps.
- **`license.key`**: quick, but the key lands in the Helm release history.

Without a valid license the dashboard and the admin API answer `403 license_locked`. From cenodia 1.18 an installation that was never licensed also answers `403 license_required` on the AI routes; one that was licensed before keeps serving AI traffic when its license lapses. A license caps the users (the free license at 3): a further person who signs in waits with `403 waiting_for_seat` until an administrator activates them on a free seat.

## The first administrator

Your first person must become **Owner**, otherwise nobody can open the license page or the admin area.

- **Bundled Keycloak:** the user `owner` (`keycloak.initialUser`) is in the group `/cenodia-owners`; its temporary password is in the Keycloak Secret (see the quick start).
- **Your own OIDC provider or Microsoft Entra:** map at least one group to `OWNER` in `roleGroups` **before the first sign-in**, and put yourself in it. A person who signs in first with no mapped group becomes a Member.
- **People who only use cenodia.** A Member sees their usage but can neither create an API key nor open the Playground. The role for that is Developer, which the gateway keeps switched off by default: a `roleGroups.DEVELOPER` entry switches it on (the chart sets `DEVELOPER_ROLE_ENABLED=true`), and people in that group get their own keys and the Playground without any administration rights. With the bundled Keycloak, create a group for them in the Keycloak console and name it in `roleGroups.DEVELOPER`.

  ```yaml
  roleGroups:
    OWNER: /cenodia-owners           # OIDC: the token's group value; Entra: the group's object id
  ```

- **Break-glass administrator key.** If nobody can sign in, an admin API key reaches the admin API, for example to enter the license. Keep it in a Secret you create and reference it; the chart never takes the value itself:

  ```bash
  kubectl create secret generic cenodia-breakglass -n cenodia \
    --from-literal=GATEWAY_ADMIN_API_KEY="$(openssl rand -hex 32)"
  ```

  ```yaml
  gateway:
    adminApiKey:
      existingSecret: cenodia-breakglass   # key GATEWAY_ADMIN_API_KEY (gateway.adminApiKey.key)
  ```

  Send it as `Authorization: Bearer <key>`. Remove the value and delete the Secret after use, and rotate the key if it was ever shown.

## Production install

Production sets a real host, the domain of your license, and swaps bundled pieces for your own ([Swap a component](#swap-a-component)). A real host switches local mode off: https, `ENVIRONMENT=prod`, Keycloak on its own host, production resources. The smallest production install, with the bundled PostgreSQL and Keycloak:

```bash
kubectl create namespace cenodia
kubectl create secret generic cenodia-pull -n cenodia \
  --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson=cenodia-pull.json
kubectl create secret generic cenodia-license -n cenodia --from-literal=LICENSE_KEY=lk_...
```

<!-- rendered in CI: charts/cenodia/ci/production-values.yaml -->
```yaml
host: ai.example.org
keycloak:
  host: login.ai.example.org
license:
  existingSecret: cenodia-license
imagePullSecrets:
  - name: cenodia-pull
ingress:
  enabled: true
  className: traefik
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
```

```bash
helm install cenodia oci://ghcr.io/cenodia/charts/cenodia -n cenodia -f values.yaml
```

Both host names must resolve to your ingress controller. The notes printed by `helm install` show the URLs and the commands that read the generated passwords; sign in as `owner` on `https://ai.example.org`.

## Swap a component

Every bundled piece can be replaced through values. Start by setting a real `host`: that switches local mode off, as described above. Four complete examples, each rendered and validated in CI:

| Example | Exposure | Database | Redis | Sign-in |
|---|---|---|---|---|
| [GKE](examples/gke-values.yaml) | Gateway API (global external Application Load Balancer) | Cloud SQL through the Cloud SQL Auth Proxy sidecar | Memorystore | bundled Keycloak |
| [EKS](examples/eks-values.yaml) | AWS Load Balancer Controller (ALB, ACM) | RDS for PostgreSQL, verified TLS | ElastiCache, `rediss://` | Amazon Cognito |
| [AKS](examples/aks-values.yaml) | Application Gateway for Containers (Gateway API) | Azure Database for PostgreSQL flexible server, verified TLS | bundled Valkey | Microsoft Entra ID |
| [STACKIT](examples/stackit-values.yaml) | Traefik and cert-manager | PostgreSQL Flex over TLS | bundled Valkey | bundled Keycloak |

Each file lists, in its header, what you create outside the chart (Secrets, the load balancer, cloud identities). Install with `-f <file>`; database and Redis TLS need cenodia 1.18 or later.

| Component | Bundled | Replace with | You provide |
|---|---|---|---|
| Host and exposure | `cenodia.localhost` over http through the edge proxy | `host`, plus `ingress.*` or `httpRoute.*` | DNS, an ingress controller or Gateway API implementation, a certificate |
| Database | PostgreSQL StatefulSet | `postgresql.enabled=false`, `externalDatabase.*`, `keycloak.database.*` | the databases `cenodia` and `keycloak` with their users |
| Redis | none (limits per pod); `redis.enabled` adds a small Valkey | `REDIS_URL` from a Secret in `gateway.extraEnv`, and `externalRedis.sslRootCert` for a private CA | a Redis endpoint, its CA Secret if the CA is private |
| Sign-in | Keycloak with the `cenodia` realm | `keycloak.enabled=false` plus `oidc.*` or `entra.*`, and `roleGroups.OWNER` | an OIDC client or Entra app registrations |
| License | entered on the lock screen | `license.existingSecret` | the `lk_...` key for your host |
| Images | the private registry with your pull credential | `imagePullSecrets` (an existing Secret), or `image.registry` for a mirror | the credential, or a mirror |
| Generated secrets | created once and kept | `existingSecret` of each component | your own Secrets (GitOps, see [Without `lookup`](#without-lookup-argo-cd-flux-helm-template)) |

**Exposure.** ingress-nginx is retired upstream; use a maintained controller (Traefik, your cloud's load balancer controller) or a Gateway API implementation. Answers stream for minutes and request bodies reach 128 MiB, so give the load balancer an idle or read timeout of about an hour, a body limit of at least 128 MiB, and no response buffering. Health checks that a cloud load balancer sends to the pods: the gateway `/readyz` (or `/healthz`), the dashboard `/`, Keycloak `/realms/cenodia`. A load balancer that is not a pod (ALB in IP mode, Application Gateway for Containers, the GKE load balancer) reaches the pods from its own address range: list it as an `ipBlock` in `networkPolicy.allowFrom`, as the examples do.

**Database.** `externalDatabase.sslMode` (`require`, `verify-ca`, `verify-full`) is appended to `DATABASE_URL`; all three mean verified TLS in the gateway (chain and host name), against `externalDatabase.sslRootCert` (a Secret with your CA bundle, mounted read-only) or else the system roots. `verify-ca` and `verify-full` require `sslRootCert`. On `require` too, a server with a self-signed or private-CA certificate needs it (the gateway checks the chain and host name even there, stricter than libpq). Keycloak's database has its own `keycloak.database.sslMode` and `sslRootCert`; for Keycloak `require` encrypts without verifying, so use `verify-full`. With a database proxy such as the Cloud SQL Auth Proxy, run it as a native sidecar in `gateway.extraInitContainers` and `keycloak.extraInitContainers` (`restartPolicy: Always`, Kubernetes 1.29+), give the pods a ServiceAccount bound to the cloud identity (`serviceAccountName`), and point the hosts at `127.0.0.1` without `sslMode`.

**Redis.** Set `REDIS_URL` from a Secret (`redis://` or, from cenodia 1.18, `rediss://` for TLS). A gateway that cannot use the configured Redis only logs a warning and falls back to limits per pod, so check the gateway log after a change. A managed Redis whose server certificate comes from a private CA (GCP Memorystore signs per instance) needs that CA, like the database: `externalRedis.sslRootCert.existingSecret` names a Secret with the PEM bundle (key `externalRedis.sslRootCert.key`, default `ca.crt`), mounted read-only and passed as `REDIS_SSL_ROOT_CERT`; the bundle is added to the system roots, and a gateway that cannot read it refuses to start. It needs a `rediss://` URL: the chart refuses it with a `redis://` URL it can see (a URL from a Secret cannot be checked, and the gateway ignores the CA with a warning there). ElastiCache and Azure Cache for Redis chain to public roots and need none.

**Sign-in.** With your own provider, map a group to `OWNER` before the first sign-in, see [The first administrator](#the-first-administrator).

## How the pieces fit together

```
  local mode (host *.localhost)                  real host
  kubectl port-forward svc/<release>-edge        Ingress / HTTPRoute, TLS
        |                                         |                         |
   edge :8080  http://cenodia.localhost:8080     https://<host>            https://<keycloak.host>
     /api /v1 /v1beta /mcp ...  -> gateway         /api /v1 ... -> gateway   /realms /resources
     /realms /resources         -> keycloak        everything else          -> keycloak
     everything else            -> dashboard         -> dashboard

  gateway :8080 -> PostgreSQL (bundled or yours), Redis (optional)
  keycloak :8080 -> PostgreSQL (its own database)
```

- **One origin.** The browser calls the API on the dashboard's origin, so no CORS is involved in normal use. `CORS_ORIGIN`, `GATEWAY_BASE_URL` and `GATEWAY_DASHBOARD_URL` come from `publicUrl`.
- **Dashboard runtime configuration.** The dashboard image is generic: its entrypoint writes `public/env.js` from the pod environment at start, so the API address and the sign-in settings are runtime values. The chart copies `public/` into an `emptyDir` with an init container, which keeps the root filesystem read-only.
- **Keycloak** puts its public URL into every token and redirect. On a real host it has its own host; in local mode it shares the origin. The gateway reads Keycloak's signing keys over the in-cluster Service (`OIDC_JWKS_URL`) and only compares the token's issuer with `OIDC_ISSUER`, so it never needs to resolve the public name.

## Values reference

The full list, with comments, is in [`charts/cenodia/values.yaml`](charts/cenodia/values.yaml). The important keys:

| Key | Default | Meaning |
|---|---|---|
| `host` | `cenodia.localhost` | Public host of the dashboard and the API; the domain of your license. `localhost` or `*.localhost` is local mode. |
| `publicUrl` | `""` | Full origin override (default `https://<host>`, in local mode `http://<host>:<local.port>`). When set, the Ingress, the HTTPRoute, CORS and the realm use its host. The same holds for `keycloak.publicUrl`. |
| `local.port` | `8080` | The browser's port in local mode. |
| `local.demoUsers.enabled` | `false` | Demo accounts `admin` / `adminpass` (Owner) and `user` / `userpass` (Member) in the bundled Keycloak. Local mode only; refused on a real host. |
| `local.edge.image.*` | Caddy `2.11.9-alpine` by digest | The edge proxy of local mode. |
| `resourcesPreset` | `auto` | `small` in local mode, `standard` on a real host; a component's own `resources` win. |
| `image.registry` | `europe-west3-docker.pkg.dev/cenodia/cenodia` | Registry prefix of both images; override for a mirror. |
| `gateway.image.tag`, `dashboard.image.tag` | `""` (`v` + chart `appVersion`) | Image tags. |
| `imageCredentials.dockerconfigjson` | `""` | The registry credential (`--set-file`); the chart creates the pull secret `cenodia-pull`. |
| `imagePullSecrets` | `[]` | Existing pull secrets. The chart refuses to render with neither this nor `imageCredentials`. |
| `license.key` / `license.existingSecret` | `""` | The `lk_...` license key (`LICENSE_KEY`). |
| `gateway.environment` | `auto` | `ENVIRONMENT`: `dev` in local mode, `prod` on a real host. A development value is refused on a real host. |
| `gateway.replicaCount` | `1` | Above 1, also configure Redis. |
| `gateway.adminApiKey.existingSecret` | `""` | Break-glass `GATEWAY_ADMIN_API_KEY` from a Secret. |
| `gateway.existingSecret` | `""` | Secret with `API_KEY_PEPPER` and `CREDENTIAL_ENCRYPTION_KEY`; empty means the chart generates and keeps them. |
| `gateway.env`, `gateway.extraEnv`, `gateway.extraEnvFrom` | empty | Any other gateway variable (map, EnvVar list, envFrom), see [Gateway settings](#gateway-settings). |
| `gateway.extraContainers`, `gateway.extraInitContainers`, `gateway.serviceAccountName` | empty | Sidecars (for example a database proxy) and an existing ServiceAccount. Keycloak has the same three. |
| `gateway.allowProviderRegistrationInUi` | `true` | Lets admins add providers in the dashboard. |
| `gateway.pdb.enabled`, `gateway.autoscaling.enabled` | `false` | PodDisruptionBudget and HorizontalPodAutoscaler. |
| `dashboard.*` | | The same shape: `replicaCount`, `resources`, `pdb`, `extraEnv`, ... |
| `postgresql.enabled` | `true` | Bundled PostgreSQL 17 (StatefulSet, 8 Gi volume). |
| `externalDatabase.*` | | Your own PostgreSQL when `postgresql.enabled=false`, with `sslMode` and `sslRootCert` for TLS. |
| `externalRedis.sslRootCert.*` | | CA bundle Secret (`existingSecret`, `key`) for an external `rediss://` Redis with a private CA; sets `REDIS_SSL_ROOT_CERT`. |
| `redis.enabled` | `false` | Bundled cache-only Valkey (Redis protocol) with a generated password; sets `REDIS_URL`. |
| `keycloak.enabled` | `true` | Bundled Keycloak with the cenodia realm. |
| `keycloak.host` | `""` | Public host of Keycloak; required on a real host, empty in local mode (shared origin). |
| `keycloak.cache` | `local` | `KC_CACHE`; one replica needs no cluster discovery. |
| `keycloak.database.*` | | Keycloak's own database when `postgresql.enabled=false`, with `sslMode` and `sslRootCert`. |
| `keycloak.exposeAdminConsole` | `false` | Publish only `/realms` and `/resources`; the admin console stays behind `kubectl port-forward`. |
| `keycloak.initialUser.*` | enabled, user `owner` | First user in the realm, role Owner. |
| `oidc.*`, `entra.*`, `roleGroups` | empty | Your own identity provider when Keycloak is off. Entra needs `entra.tenantId` and `entra.clientId` (one app registration). |
| `entra.groupOverageLookup` | `""` (off) | `obo` resolves the groups of Entra users in too many groups (no `groups` claim in their token) through Microsoft Graph, with `entra.clientSecret` or `entra.existingSecret`. cenodia 1.21 or later. |
| `ingress.*`, `httpRoute.*` | off | Exposure on a real host (refused in local mode). |
| `exposure.gatewayPaths`, `exposure.extraGatewayPaths` | see below | Paths sent to the gateway. |
| `networkPolicy.enabled`, `networkPolicy.allowFrom` | `true`, `[]` | Ingress NetworkPolicies (needs a CNI that enforces them). |
| `metrics.apiKey` / `metrics.existingSecret` | `""` | Sets `METRICS_API_KEY` so `/metrics` needs the key. |
| `secrets.allowGenerated` | `false` | The chart refuses to generate secrets under Argo CD; see "Without `lookup`". |
| `secrets.keepOnUninstall` | `true` | Keep the generated PostgreSQL and Keycloak secrets when the release is removed. The gateway secret is always kept. |

## Gateway settings

The gateway is configured through environment variables. The chart sets the ones that follow from its values, and every other variable passes through unchanged.

**Set by the chart; change the value, not the variable:**

| Variable | From |
|---|---|
| `ENVIRONMENT`, `LOG_LEVEL`, `ALLOW_PROVIDER_REGISTRATION_IN_UI` | `gateway.environment`, `gateway.logLevel`, `gateway.allowProviderRegistrationInUi` |
| `CORS_ORIGIN`, `GATEWAY_BASE_URL`, `GATEWAY_DASHBOARD_URL` | `host` / `publicUrl` |
| `API_KEY_PEPPER`, `CREDENTIAL_ENCRYPTION_KEY` | generated once, or `gateway.existingSecret` |
| `LICENSE_KEY`, `GATEWAY_ADMIN_API_KEY`, `METRICS_API_KEY` | `license.*`, `gateway.adminApiKey.*`, `metrics.*` |
| `DB_BACKEND`, `DATABASE_URL`, `DATABASE_SSL_ROOT_CERT` | `postgresql.*` or `externalDatabase.*` |
| `REDIS_URL`, `REDIS_SSL_ROOT_CERT` | `redis.enabled`, `externalRedis.sslRootCert.*` |
| `OIDC_ISSUER`, `OIDC_AUDIENCE`, `OIDC_JWKS_URL`, `OIDC_GROUPS_CLAIM` | `keycloak.*` or `oidc.*` |
| `ENTRA_TENANT_ID`, `ENTRA_CLIENT_ID`, `ENTRA_CLIENT_SECRET`, `ENTRA_GROUP_OVERAGE_LOOKUP` | `entra.*` |
| `OIDC_ROLE_GROUP_<ROLE>`, `DEVELOPER_ROLE_ENABLED` | `roleGroups` |

The dashboard gets `NEXT_PUBLIC_API_URL` and its sign-in variables (`NEXT_PUBLIC_AUTH_PROVIDER`, `NEXT_PUBLIC_OIDC_*` or `NEXT_PUBLIC_ENTRA_*`) from the same values, and `COMPANION_MANIFEST_URL` from `dashboard.companionManifestUrl`.

**Everything else** goes into `gateway.env` (a map of plain values), `gateway.extraEnv` (EnvVar objects, for a value from a Secret) or `gateway.extraEnvFrom` (a whole ConfigMap or Secret). The gateway reads its variables once at start, so a change needs the rollout that `helm upgrade` does anyway. Some that installs often need:

```yaml
gateway:
  env:
    GATEWAY_ALLOW_PRIVATE_UPSTREAM: "true"            # 1.19+: private or in-cluster targets (providers, MCP, APIs, webhooks, guardrails, detectors); off on a real host by default
    # GATEWAY_MCP_ALLOW_PRIVATE_UPSTREAM / GATEWAY_DETECTOR_ALLOW_PRIVATE_ENDPOINTS: older per-kind overrides; when set, they win for their kinds
    OIDC_PROXY_AUTH_ENABLED: "true"                   # accept a person's OIDC token on /v1 and /mcp, not only aig_ keys
    OTLP_ENDPOINT: http://otel-collector.observability:4317   # traces to an OTLP collector (gRPC; OTLP_PROTOCOL=http for http)
  extraEnv:
    - name: REDIS_URL                                 # an external Redis, see "Redis"
      valueFrom: {secretKeyRef: {name: cenodia-redis, key: url}}
```

**Optional in cenodia 1.24** (all off or at their old behaviour by default; set them only once every pod runs 1.24):

| Variable | Meaning |
|---|---|
| `DATABASE_AUTH` | `password` (default), `entra` or `gcp`: sign in to PostgreSQL with an Entra or Cloud SQL IAM token instead of a stored password, see "Database". |
| `COSMOS_AUTH`, `MONGO_AUTH` | `key` or `entra`, and `uri` or `entra`: Cosmos DB with an Entra token, MongoDB or Azure DocumentDB with MONGODB-OIDC (`tls=true` in `MONGO_URI`). |
| `DB_ENTRA_CLIENT_ID`, `COSMOS_ENTRA_SCOPE`, `DATABASE_ENTRA_SCOPE`, `MONGO_ENTRA_SCOPE` | The user-assigned managed identity and the token audience of the three switches above; the defaults suit the public Azure cloud. |
| `KEYCLOAK_DEPROVISION` | `off` (default), `report` or `on`: the gateway asks the Keycloak realm of `OIDC_ISSUER` and revokes the keys of people who are disabled or gone. `report` only logs and audits. It needs `KEYCLOAK_DEPROVISION_CLIENT_ID` and `KEYCLOAK_DEPROVISION_CLIENT_SECRET` (a confidential realm client whose service account holds `view-users`; take the secret from a Secret with `gateway.extraEnv`), and Keycloak 26.6 or later. The bundled Keycloak has no such client unless you create it. |
| `KEYCLOAK_DEPROVISION_INTERVAL_SECS`, `KEYCLOAK_DEPROVISION_MAX_PER_RUN` | Check interval (default `3600`, at least `300`) and the number of people one run may cut before it cuts nobody (default `5`, or 10 % of those checked if more). |
| `LANGFUSE_EXPORT`, `LANGFUSE_PROJECT_ID` | Langfuse now receives OpenTelemetry. `LANGFUSE_EXPORT=legacy` keeps the old ingestion events for a self-hosted Langfuse older than v3.22; `LANGFUSE_PROJECT_ID` skips the project lookup. |
| `GUARDRAILS_STREAM_SECTION_BYTES`, `GUARDRAILS_STREAM_CHECK_TIMEOUT_MS` | Section size (`256` to `65536`, default `2048`) and the bound of one remote check (`100` to `60000`, default `5000`) of a streamed answer a guardrail policy holds back. A value outside the range stops the gateway at start. |
| `GEMINI_CLI_SETUPS_ENABLED` | cenodia 1.25+: `true` lets admins create Gemini CLI tool setups. Unset (default), they are not offered. cenodia 1.24 cannot read a stored Gemini CLI setup, so set it only where no rollback to 1.24 is planned. |

**New in cenodia 1.26.3:** `PRICE_MISS_REPORTING` is on by default. The gateway reports the enabled models it cannot price from the price catalogue (provider and model names, no prompts, user or usage data), signed in with its licence, at most once a day per model and pod. `false`, `off`, `0` or `no` turns the report off. Without a route to the catalogue the report fails and is only logged.

What each variable does, and the settings that live in a `config.yaml` (`CONFIG_FILE`, mounted with `gateway.extraVolumes`), is described in the gateway documentation, starting at [Konfiguration](https://docs.cenodia.io/de/betrieb/konfiguration/) (in German). Do not repeat a variable from the table in `gateway.env`: the pod would then carry it twice. Change the value it comes from instead.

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
  sslMode: verify-full              # cenodia 1.18 and later
  sslRootCert:
    existingSecret: cenodia-db-ca   # key "ca.crt", your database's CA bundle
  # or a complete DATABASE_URL in a Secret instead of the parts above:
  # existingSecretUrlKey: DATABASE_URL
keycloak:
  database:                         # Keycloak needs its own database; create it first
    host: db.internal.example
    name: keycloak
    username: keycloak
    existingSecret: cenodia-keycloak-db
    sslMode: verify-full
    sslRootCert:
      existingSecret: cenodia-db-ca
```

TLS: see [Swap a component](#swap-a-component). Before cenodia 1.18 the gateway connects without TLS, so leave `externalDatabase.sslMode` empty there. Use a password without URL-special characters, or pass the whole URL with `existingSecretUrlKey` (and put `sslmode` into it). The gateway runs its schema migrations itself at start-up. If `postgresql.enabled` is false and neither `externalDatabase` nor `DB_BACKEND` is set, the chart stops with an error: the gateway would otherwise fall back to Cosmos DB and exit.

**Passwordless sign-in (cenodia 1.24).** The gateway can reach its database without a stored password. Set the switch in `gateway.env`: `DATABASE_AUTH: entra` (Azure Database for PostgreSQL) or `gcp` (Cloud SQL IAM), `COSMOS_AUTH: entra` or `MONGO_AUTH: entra` (see "Gateway settings"). The pod needs the cloud identity: give it an existing ServiceAccount with `gateway.serviceAccountName` and the pod label your platform expects in `gateway.podLabels` (on AKS `azure.workload.identity/use: "true"`; the ServiceAccount carries the `azure.workload.identity/client-id` annotation and you create it yourself). The chart does not create a ServiceAccount and keeps the API token unmounted; workload identity needs only the projected token its webhook adds. The chart's `externalDatabase.*` parts always put a password into `DATABASE_URL`, so for PostgreSQL pass the whole URL without a password through `existingSecretUrlKey` (for example `postgres://cenodia-identity@db.example.internal:5432/cenodia?sslmode=verify-full`). With Cosmos DB on Entra the gateway cannot create containers: create them before the upgrade (`docker run --rm <gateway image> cosmos-catalog` lists them). The example is `charts/cenodia/ci/passwordless-db-values.yaml`.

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

Exactly one identity provider is wired, in this order: bundled Keycloak, else `oidc.issuer`, else `entra.tenantId`. An `oidc.issuer` should be `https`; the gateway accepts `http` only on `localhost` and `*.localhost` (local mode) and warns otherwise. With none of them, the dashboard API answers 401 until you set one (through values, or through your own variables in `gateway.extraEnv` and `dashboard.extraEnv`).

### Bundled Keycloak (default)

The chart imports a realm named `cenodia` on Keycloak's first start. It contains the bearer-only client `cenodia` (the token audience, `OIDC_AUDIENCE`), the public PKCE client `cenodia-dashboard`, the groups `/cenodia-owners`, `/cenodia-admins` and `/cenodia-users` (mapped to the roles Owner, Admin and Member with `OIDC_ROLE_GROUP_*`), and the mappers that put the audience and a `groups` claim into the access token. The client's redirect URI is `<publicUrl>/*`. The realm is hardened: the dashboard client does not allow the password grant, brute-force protection is on, and the password policy is `length(12) and notUsername`. A first user (`keycloak.initialUser`, group `cenodia-owners`) is created with a generated, **temporary** password that Keycloak makes you change at the first sign-in; it is not stored in the ConfigMap but substituted from the Keycloak Secret.

- **The admin console is not published.** Only `/realms` and `/resources` reach Keycloak from outside (the master realm's login pages under `/realms/master` are still reachable; they need the admin password). Reach the console with `kubectl -n cenodia port-forward svc/cenodia-keycloak 8081:8080` and open <http://localhost:8081> (`keycloak.adminConsoleUrl`). On its own host, `keycloak.exposeAdminConsole=true` publishes everything.
- Keycloak imports the realm **once**. If you change `host`, `keycloak.host` or `local.port` later, update the redirect and post-logout URIs of the `cenodia-dashboard` client in the Keycloak console (or reset Keycloak's database).
- Create your people in the Keycloak console and add them to the groups. To federate a directory or another identity provider, do it in Keycloak.
- Keycloak runs one replica with a local cache (`keycloak.cache`). With the bundled PostgreSQL its database and user are created by an init container.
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
  # tokenType: id      # "id" when the provider puts groups only into the ID token (Cognito)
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
  clientId: <client id of the app registration>   # ENTRA_CLIENT_ID and NEXT_PUBLIC_ENTRA_CLIENT_ID
  existingSecret: cenodia-entra           # optional, ENTRA_CLIENT_SECRET (key ENTRA_CLIENT_SECRET)
roleGroups:
  OWNER: <Entra group object id>
```

One app registration serves the dashboard and the API. The dashboard sends its ID token, whose audience is the client id of the registration it signed in with, and the gateway accepts exactly `ENTRA_CLIENT_ID` as the audience. So the chart gives both sides `entra.clientId`; leave `entra.dashboardClientId` empty (another client id there ends in `401 Invalid token audience`).

In the app registration:

1. Add the platform **Single-page application** with the redirect URI `https://<host>/auth/callback`. Register `https://<host>` as well: people return there after signing out.
2. Under **Token configuration**, add a groups claim. Entra then writes the object ids of the groups into the token, and `roleGroups` takes those ids. Let the registration emit only the groups assigned to it (`groupMembershipClaims: ApplicationGroup`): above about 200 groups Entra leaves the list out of the token, and a role that comes from a group is then lost. From cenodia 1.21, `entra.groupOverageLookup: obo` fetches such a user's groups from Microsoft Graph instead; it needs the client secret of point 3 and no further permission.
3. Only for MCP on-behalf-of and the MCP login: a client secret (`entra.existingSecret`), a redirect URI of the type **Web** (`https://<host>/mcp/oauth/callback`) and the delegated scope `access_user` under `api://<client id>`.

The details are in the gateway documentation: [Microsoft Entra ID](https://docs.cenodia.io/de/betrieb/identity-provider-entra/) and [MCP login](https://docs.cenodia.io/de/administration/mcp-login/) (in German).

### Move from the bundled Keycloak to Entra or your own provider

The identity provider can be changed on a running install; the gateway's data does not depend on it.

1. Prepare the provider as above and put yourself into the group you map to `OWNER`.
2. Upgrade with `keycloak.enabled=false`, the `entra.*` (or `oidc.*`) values and `roleGroups` with the new group values. The defaults `/cenodia-owners`, `/cenodia-admins` and `/cenodia-users` apply only to the bundled Keycloak, so without `roleGroups.OWNER` nobody is Owner afterwards (the [break-glass key](#the-first-administrator) still reaches the admin API). `keycloak.host` is no longer needed.
3. Sign in. The administration area appears only for an Owner or Admin; `GET /api/v1/me/identity` names your role.

What stays and what changes:

- **Stays:** providers, models, API keys, cost centers, flows, guardrails, usage and the license. `aig_` keys keep working during and after the change.
- **People:** a sign-in is matched to its user record by the account first and by the e-mail address second. A person whose address in the new provider equals the one in Keycloak keeps their record with its keys and budget. Any other person gets a new record, and the old one (for example `owner@cenodia.local`) stays and keeps its seat of the license until you deactivate or delete it under **Users**. If all seats are taken, free one before the change: otherwise your own first sign-in through the new provider waits for a seat (`403 waiting_for_seat`).
- **Groups:** everything that names a Keycloak group stops matching, because the new tokens carry other group values (Entra: object ids). Besides `roleGroups` that is every group you entered in the dashboard: role mappings, access groups, cost centers and MCP servers that are limited to groups.
- **Keycloak:** the upgrade removes its pod and Service. Its database stays in the bundled PostgreSQL and its Secret in the namespace until you delete them.

## Redis

Redis is optional for one replica and needed for more: without it rate limits, budget gates and background-task leadership are per pod, so an effective limit is roughly *replicas x configured*.

```yaml
redis:
  enabled: true          # a small cache-only Valkey with a generated password; sets REDIS_URL
gateway:
  replicaCount: 2
```

For an external Redis leave `redis.enabled` off and set the URL (`rediss://` for TLS from cenodia 1.18):

```yaml
gateway:
  extraEnv:
    - name: REDIS_URL
      valueFrom: {secretKeyRef: {name: cenodia-redis, key: url}}
externalRedis:
  sslRootCert:
    existingSecret: cenodia-redis-ca   # only for a private CA, as GCP Memorystore: key ca.crt
```

The password of the bundled cache goes into `REDIS_URL`, and the gateway's client percent-decodes it. A password you supply in `redis.existingSecret` must therefore not contain `/`, `?`, `#` or `%` (the same holds for a database password in `externalDatabase`). Use letters and digits, or pass the complete URL yourself with `gateway.extraEnv`. The bundled cache is Valkey, a BSD-licensed Redis-compatible server; it keeps nothing on disk.

## Exposing cenodia

On a real host enable one of two:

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

**Paths.** The gateway receives these prefixes; everything else goes to the dashboard. The list comes from the gateway's router and is the value `exposure.gatewayPaths` (the edge proxy of local mode uses the same list):

`/api`, `/v1`, `/v1beta`, `/mcp`, `/proxy`, `/integrations`, `/.well-known/oauth-protected-resource`, `/.well-known/oauth-authorization-server`, `/.well-known/mcp-client`, `/.well-known/openid-configuration`, `/.well-known/jwks.json`.

`/healthz`, `/readyz`, `/startupz` and `/metrics` are not exposed; add them with `exposure.extraGatewayPaths` if you need them (`/metrics` should then have `METRICS_API_KEY` set). The Ingress and the HTTPRoute send `keycloak.host` to Keycloak, but only its `/realms` and `/resources` paths unless `keycloak.exposeAdminConsole` is set. Host names always come from `publicUrl` / `keycloak.publicUrl`, the same values the gateway, the dashboard and the realm use.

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
helm upgrade cenodia oci://ghcr.io/cenodia/charts/cenodia -n cenodia -f values.yaml   # --version <new>
```

- After a one-command install, repeat its flags on upgrade (`--set-file imageCredentials.dockerconfigjson=cenodia-pull.json`, plus `license.key` if you used it). `--reuse-values` keeps your old values but also skips new defaults. An upgrade that replaces the edge proxy ends a running `kubectl port-forward`; start it again.
- The default image tag is `v` plus the chart's `appVersion`. Pin another gateway version with `gateway.image.tag` and `dashboard.image.tag` (keep the two equal).
- The gateway runs its database migrations at start-up, before it accepts connections. The Deployment rolls out one pod at a time with `maxUnavailable: 0`, and the startup probe allows five minutes, so old pods keep serving while a new one migrates. Read the gateway release notes before a minor upgrade: a stored-data change can set a rollback floor.
- Generated secrets are reused, so passwords and keys do not change. If one cannot be found on an upgrade, the chart stops instead of generating a new one, see "Without `lookup`". Enabling `postgresql`, `redis` or `keycloak` for the first time in an upgrade creates a genuinely new Secret; do that with the Secret supplied through `existingSecret`.
- Changing `keycloak.database.name` or `keycloak.database.username` after the install makes the init container create a new, empty Keycloak database; the old one stays untouched and the realm is imported again.
- The Keycloak realm is imported only on the first start; later values changes do not alter it.
- Changing `postgresql.image.tag` to another major version does not migrate the data directory. Dump and restore instead.
- Roll back with `helm rollback cenodia -n cenodia` only to a version at or above the gateway's rollback floor.

### Release notes: chart 1.7.0 (cenodia 1.27.0)

  - **Breaking for scripts: a person starts an app only from an app profile.** Native Apps run from app profiles an admin maintains; saving a profile updates every app linked to it, capped by the person's access. `POST /api/v1/me/tool-setups` answers `409 app_profile_required`; apps come from `POST /api/v1/me/tool-setups/from-template/{id}`. Stored templates are the app profiles, own setups from before 1.27 keep working read-only, and the automatic "Latest" profile stays on unless an admin switches it off per tool. Nothing to migrate.
  - Scoped system keys: `devices_read` (reduced device view with presence) and role keys that act with one tenant role (expiry mandatory, at most 365 days; never an LLM credential).
  - Entra group names beside the group IDs in the role mappings and the cost-center permissions (needs the directory connection; the stored value stays the ID).
  - MCP servers per LLM key (`allowedMcpServers`); members list theirs under `/api/v1/me/mcp-servers`.
  - The device lists show when a device's sign-in ends, with a warning 7 days before.
  - A model price set by hand (`pricingSource: manual`) is kept by price updates.
  - No values change and no new environment variable. A rollback to chart 1.6.6 keeps running, with the limits the CHANGELOG of 1.27.0 lists: a role key is refused there, a `devices_read` key that 1.26.6 rewrites loses its function, `allowedMcpServers` is ignored, and an app that 1.26.6 rewrites loses its profile link.

### Release notes: chart 1.6.6 (cenodia 1.26.6)

  - The Gemini CLI tool setup works with current Gemini CLI. Its download also holds `gemini-settings.json` with `{"security": {"auth": {"selectedType": "gemini-api-key"}}}`, to merge into `~/.gemini/settings.json`; without it Gemini CLI 0.74.1 stops with "Invalid auth method selected." once the gateway address is set. This applies only where `GEMINI_CLI_SETUPS_ENABLED` is set (`gateway.env`). The entry applies to every Gemini CLI start of that user (`/auth` switches back). The companion's `cenodia run gemini` up to 1.0.1 needs the same entry by hand.
  - A member range ending on or after the next UTC midnight (the companion's day view on a UTC machine, custom ranges on `/api/v1/me/dashboard` and `/api/v1/me/analytics`) reads today completely; it left out today's most recent records before.
  - No values change. No stored type or migration changes; a rollback to chart 1.6.5 is safe.

### Release notes: chart 1.6.5 (cenodia 1.26.5)

  - A flow branch the provider refused before its first content (for example a context overflow on one tier of an auto router) costs nothing: it is recorded as a failed hop at zero tokens and zero cost. Up to 1.26.4 it was booked at the prompt estimate. Records written before stay as they are.
  - The companion's `cenodia mcp on` sees whether MCP clients are offered: `GET /api/v1/me/capabilities` answers a linked device's credential (it got 401 before). Unlinked devices and personal API keys stay refused.
  - No values change. No stored type or migration changes; a rollback to chart 1.6.4 is safe.

### Release notes: chart 1.6.4 (cenodia 1.26.4)

- The default image tag is `v1.26.4`. No chart value changed and no environment variable is new, so an existing values file renders the same except for the image tag.
- Upgrade notes:
  - Recorded ElevenLabs text-to-speech costs go up, and caps on them bind earlier. Up to 1.26.3 the gateway billed the credit figure ElevenLabs returns at the per-character price. That figure is not the character count (flash and turbo count about half a credit per character), so those models were billed at about half or less, and any model whose reported credits fall below its character count was billed too low as well. From 1.26.4 every request bills its characters at the model's price.
  - A chat-typed model whose capability is only OCR (the way companyGPT registers Mistral Document AI) now serves `/v1/ocr` only. A chat request to it gets 403 `capability_not_allowed` instead of failing at the provider, and "Configure automatically" no longer puts it into a chat slot. A model with `chat,ocr` is unchanged.
- Fixed in cenodia 1.26.4:
  - A model limit on a provider that was deleted (for example by Terraform) says "Deleted provider" with a warning instead of showing the provider id. Deleting a provider names the cost centers whose model limit stops applying; the deletion is not refused.
  - Catalogue prices per image, per minute and per hour (Azure Speech) apply, so those models no longer stay unpriced. An unpriced model is filled in the background; a price stored earlier is kept until it is reloaded.
  - companyGPT's OCR models take their catalogue price per page.
- No stored data changes and no migration runs. A rollback to chart 1.6.3 (cenodia 1.26.3) needs no step.

### Release notes: chart 1.6.3 (cenodia 1.26.3)

- The default image tag is `v1.26.3`. No chart value changed. One optional environment variable is new, `PRICE_MISS_REPORTING` (see "Gateway settings"); an existing values file renders the same except for the image tag.
- Upgrade note: a tenant whose display currency is not USD and that has no exchange rate set in Settings now sees its amounts at the automatic rate (operator pin, else the ECB rate). Up to 1.26.2 it saw dollar figures with its currency sign; for EUR the figures are now about 6 % lower. Every cap binds at the dollar amount it bound at before.
- New in cenodia 1.26.3:
  - The gateway reports the enabled models it cannot price to the price catalogue, so the gaps can be filled from the data.
  - Catalogue rows priced per page fill the price of OCR models; Mistral Document AI was billed about 3000 times too low before. A price stored earlier is not corrected automatically: reload the prices of the OCR models under Costs.
- Fixed in cenodia 1.26.3:
  - The `developer` role of a GPT-6 system prompt (companyGPT 0.9.0 and later) reaches models that know only `system` (Mistral, Llama, other Azure AI Foundry deployments and similar) as `system`, so these calls no longer fail with 422.
  - One exchange rate for display, enforcement and new entries.
  - A new tenant no longer sees days before its first usage record as "not computed yet" in Insights.
  - "My devices" also lists the devices an administrator linked to you, and shows which account you are signed in as. `cenodia logout` on a device installed with a fleet token ends its session instead of blocking the device.
- No stored data changes and no migration runs. A rollback to chart 1.6.2 (cenodia 1.26.2) needs no step.

### Release notes: chart 1.6.2 (cenodia 1.26.2)

- The default image tag is `v1.26.2`. No chart value changed and no environment variable is new, so an existing values file renders the same except for the image tag.
- Fixed in cenodia 1.26.2:
  - Mistral models on Azure AI Foundry no longer fail with 422 when a client sends `user` or another field Mistral does not accept. The gateway drops those fields for Mistral models, on Azure and on the Mistral provider, and renames `seed` to `random_seed` and `max_completion_tokens` to `max_tokens`.
  - The flow builder's dialog for a new inbound webhook shows the signing secret with a copy button.
- No stored data changes and no migration runs. A rollback to chart 1.6.1 (cenodia 1.26.1) needs no step.

### Release notes: chart 1.6.1 (cenodia 1.26.1)

- The default image tag is `v1.26.1`. No chart value changed and no environment variable is required, so an existing values file renders the same except for the image tag.
- New in cenodia 1.26.1:
  - Claude Desktop and Cowork work with models other than Claude.
  - Entra ID and Keycloak groups place people in cost centers, and members choose their primary cost center.
  - Group names come from Microsoft Graph without a client secret.
  - Signals (`X-Signal-*` headers) label requests for a cost report and the usage export.
  - Deletes that would break a flow, an agent, an alias or a cost-center placement are refused with the names of what still uses the thing.
- Member groups start empty, so nothing changes until a cost center lists a group. With Keycloak, a token without the `groups` claim then counts as "no groups" for that sync.
- `AUTHORITATIVE_GROUP_ROLES=true` (set it under `gateway.extraEnv`) makes a Keycloak token without the `groups` claim also end roles that came from a group. It is off by default. Read the upgrade notes in the cenodia 1.26.1 changelog before turning it on, and pin at least one Owner by hand.
- With the bundled PostgreSQL, the first start of cenodia 1.26.1 creates five indexes for signals with a plain `CREATE INDEX`. While they build, writes to `usage-records` and `mcp_usage` are blocked. If those tables are large, create the indexes by hand with `CREATE INDEX CONCURRENTLY` before the upgrade. MongoDB creates its indexes at start; Cosmos DB needs no step.
- Creating a provider through the admin API no longer imports its models unless `PROVIDER_AUTO_DISCOVER_MODELS` is on. The dashboard wizard still imports them.
- New webhooks need an id of 1–64 characters (`a-z`, `0-9`, `-`, `_`) and a `timeoutMs` from 1000 to 30000. Stored webhooks keep their id and timeout.
- A rollback to chart 1.6.0 (cenodia 1.26.0) needs no step beforehand. cenodia 1.26.0 drops `acceptSignals` when it saves an MCP server, so set it again after rolling forward.

### Release notes: chart 1.6.0 (cenodia 1.26.0)

- The default image tag is `v1.26.0`. No chart value changed and no environment variable is new, so an existing values file renders the same except for the image tag.
- New in cenodia 1.26: guardrail decision checks and request checks, a review queue and a test bench for policies, Claude Opus and Sonnet 5.6, Gemini price steps and Live billing, background jobs on the Responses API for GPT-6.3 Astra, a web ticket and built-in templates for the cenodia companion, and MCP auto-connect for Claude.
- Background jobs are off until an admin turns on "Background jobs" for a model. They run on OpenAI only; the Azure OpenAI path is locked in this release.
- MCP auto-connect is off until an admin turns it on under Settings → MCP login.
- The gateway creates five new containers or tables at start (`guardrail-feedback`, `guardrail-finding-text`, `guardrail-test-cases`, `mcp-login-assertions`, `response-jobs`). On Cosmos DB with `COSMOS_AUTH=entra`, create them before the upgrade; `docker run --rm <image> cosmos-catalog` lists every container. MongoDB, PostgreSQL and Cosmos DB with a key need no step.
- Before a rollback to chart 1.5.1 (cenodia 1.25.2): switch off or delete every guardrail policy that holds a decision check, and switch off the transcript check of the answer checks. An MCP server edited by cenodia 1.25 loses its guardrail resources and result masking; check them after a roll forward.

### Release notes: chart 1.5.1 (cenodia 1.25.2)

- The default image tag is `v1.25.2`, a patch of 1.25.0. No chart value changed, so an existing values file renders the same except for the image tag. cenodia 1.25.1 has no images, so this chart skips it.
- 1.25.2 fixes the `/v1/videos` job finalizer on Cosmos DB. Its read of every tenant's open and expired jobs was refused by Cosmos, so a finished job nobody polled was not booked, and expired jobs were not removed. MongoDB and PostgreSQL were not affected.
- The backend image upgrades the `login` and `passwd` packages (CVE-2026-150246).
- A rollback to chart 1.5.0 (cenodia 1.25.0) needs no steps. Nothing new is stored.

### Release notes: chart 1.5.0 (cenodia 1.25.0)

- The default image tag is `v1.25.0`. No default value changed, so an existing values file renders the same except for the image tag.
- New in cenodia 1.25: video generation with Veo on `/v1/videos`, Gemini and Imagen images through the OpenAI Images API, Gemini transcription, auto routers with up to ten tiers, and the gateway side of the cenodia companion 1.0.
- The gateway creates two new containers or tables at start (`api-job-bookings`, `video-jobs`); no manual migration step.
- `videos` is now a reserved access-group slug. Rename an access group with that slug before the upgrade.
- Gemini CLI tool setups are off unless `gateway.env.GEMINI_CLI_SETUPS_ENABLED` is `"true"`. Set it only where no rollback to cenodia 1.24 is planned.
- A rollback to chart 1.4.1 (cenodia 1.24.1) needs no steps as long as no Gemini CLI setup and no auto-router tier scale was saved. cenodia 1.24.1 ignores the new containers.

### Release notes: chart 1.4.1 (cenodia 1.24.1)

- The default image tag is `v1.24.1`, a patch of 1.24.0. No chart value changed, so an existing values file renders the same except for the image tag.
- 1.24.1 fixes tool calls streamed through the Responses API (`/v1/flows/responses`, and `/v1/responses` for models without a native Responses API): since 1.24.0 their first event carried pre-filled arguments, which agent clients rejected. Update from 1.24.0 promptly.
- `dashboard.companionManifestUrl` (`COMPANION_MANIFEST_URL`) may name the `latest/` folder of either companion channel, `.../aigw/latest/companion-releases.json` or `.../cenodia/latest/companion-releases.json`. With a manifest that has a `cenodia` channel, the install scripts and the devices page offer the `cenodia` companion; any other manifest behaves as before.
- A request that names an advisor model outside the caller's model access now answers `403 model_not_allowed`.
- A rollback to chart 1.4.0 (cenodia 1.24.0) needs no steps. Nothing new is stored.

### Release notes: chart 1.4.0 (cenodia 1.24.0)

- The default image tag is `v1.24.0`. No default value changed, so an existing values file renders the same except for the image tag.
- New optional gateway variables, all unset by default and set through `gateway.env` or `gateway.extraEnv`: `DATABASE_AUTH`, `COSMOS_AUTH`, `MONGO_AUTH`, `DB_ENTRA_CLIENT_ID`, `COSMOS_ENTRA_SCOPE`, `DATABASE_ENTRA_SCOPE`, `MONGO_ENTRA_SCOPE` (passwordless database sign-in, see "Database"), `KEYCLOAK_DEPROVISION*`, `LANGFUSE_EXPORT`, `LANGFUSE_PROJECT_ID`, `GUARDRAILS_STREAM_SECTION_BYTES` and `GUARDRAILS_STREAM_CHECK_TIMEOUT_MS` (see "Gateway settings"). They need no template change; `values.yaml` lists them as comments.
- Langfuse receives OpenTelemetry by default now. A self-hosted Langfuse older than v3.22 needs `LANGFUSE_EXPORT: legacy`.
- Automatic prompt caching is on for Claude models without a setting; switch it off per model under Settings.
- With `HOOK_TRUSTED_PROXY_HOPS` set, IP allowlists of API keys read the caller only from `X-Forwarded-For` and refuse a request without one. Behind the chart's ingress set it to the number of proxies in front of the gateway.
- Entra ID and Okta can provision people over SCIM at `/api/v1/scim/v2`; the route needs no chart value.
- Add Keycloak agent federations, new agent restrictions and the other stored 1.24 fields only after every pod runs 1.24: a 1.23 pod that saves such a document drops the new fields.
- A rollback to chart 1.3.1 (cenodia 1.23.1) or 1.3.0 (cenodia 1.23.0) needs no chart steps; pause a SCIM provisioning job first, because a 1.23 pod answers 404 there.

### Release notes: chart 1.3.1 (cenodia 1.23.1)

- The default image tag is `v1.23.1`, a patch of 1.23.0. No chart value changed.
- With `AUDIT_LOG_STDOUT=true`, the failed-request audit rows (401, 402, 403, 429, 5xx) are printed as well, so a log collector sees more lines. Guardrail decisions stay in the guardrail audit.
- `502`, `504`, `524` and `408` answers are no longer retried on embeddings, audio, OCR, moderations, token counts and the native Gemini routes.
- `X-Gateway-Deployment-Id` and `X-Gateway-Attempted` carry whole deployment ids (up to 200 characters) with cloud account ids redacted; flow answers carry neither.
- A rollback to chart 1.3.0 (cenodia 1.23.0) or 1.2.0 (cenodia 1.22.1) needs no steps.

### Release notes: chart 1.3.0 (cenodia 1.23.0)

- The default image tag is `v1.23.0`. No chart value changed.
- AI Prices are reached with the gateway's licence only (the `ai-prices` entitlement); a `PRICE_OF_AI_API_TOKEN` in `gateway.env` is ignored with one warning at start-up.
- Optional: `AUDIT_LOG_STDOUT=true` in `gateway.env` also writes every audit row as one JSON line (`"log_type":"audit"`) to stdout, for a log collector. Off by default.
- New metrics on `/metrics`: `agentic_gateway_time_to_first_token_seconds` and the budget gauges `agentic_gateway_budget_used_ratio` and `agentic_gateway_budget_limit_microdollars`. Existing metrics are unchanged.
- Responses carry `X-Gateway-Deployment-Id` and `X-Gateway-Upstream-Ms`, and `X-Gateway-Attempted` when a fallback took part or a request failed. A proxy in front of the gateway passes them through like the other `X-Gateway-*` headers.
- A rollback to chart 1.2.0 (cenodia 1.22.1) needs no steps.

### Release notes: chart 1.2.0 (cenodia 1.22.1)

- The default image tag is `v1.22.1`; it includes cenodia 1.22.0.
- Google's Nano Banana 3 (`gemini-nano-banana-3`) is in the Vertex model list. Google serves it in the `global` location only, so it needs a Gemini provider with the region `global`. The gateway image takes Debian's glibc and util-linux fixes.
- Files and batches belong to the person who created them; Owner and Admin users see all of them. A file or batch created before 1.22.0, or outside the gateway, is visible to Owner and Admin users only. Each line of a batch input file names the provider's model id or deployment name, and a batch is checked against the caller's budget when it is created.
- Provider-run tools need an opt-in tag on the model: `provider_mcp` for provider-side MCP servers and connectors, `azure_on_your_data` for Azure On Your Data. Without the tag such a request is refused.
- Realtime sockets have limits per pod. If the defaults do not fit, set them in `gateway.env`: `REALTIME_IDLE_TIMEOUT_SECS` (300), `REALTIME_MAX_SESSION_SECS` (3600), `REALTIME_MAX_SOCKETS_PER_KEY` (16) and `REALTIME_MAX_MESSAGE_BYTES` (16 MiB). `0` switches one of the first three off; `0` for the message size uses the body limit. The hour-long read timeout recommended under [Timeouts and size](#swap-a-component) matches the session limit.
- The start-up migration creates the new store `proxy-objects` (a table on PostgreSQL, a collection on MongoDB). No value changed.
- A rollback to chart 1.1.1 (cenodia 1.21.3) needs no steps: the older gateway ignores the ownership records, and every key sees every file and batch again.

### Release notes: chart 1.1.1 (cenodia 1.21.3)

- The default image tag is `v1.21.3`; it includes cenodia 1.21.2.
- cenodia 1.21.3: a router's Decision has the setting "When a model fails" (`on_failure`: stronger first, cheaper first, or no failover). New auto routers fail over to a cheaper model first; existing flows keep failing over to a stronger one. A model that just failed (a `429`, an outage) is passed over by the routers of the pod for a while before one request probes it again. No value changed.
- cenodia 1.21.2: a routed model (`auto`) that fails after its `200` but before its first content is now skipped, and the router picks another model, instead of the client getting the error. The response head therefore comes with the first content, at most 45 seconds after the chosen model's `200`; the hour-long read timeout recommended under [Timeouts and size](#swap-a-component) covers it.
- No value changed. A rollback to chart 1.1.0 (cenodia 1.21.1) is possible; cenodia 1.21.1 ignores the new setting and drops it when it saves a flow.

### Release notes: chart 1.1.0 (cenodia 1.21.1)

- The default image tag is `v1.21.1`; it includes cenodia 1.20.1 and 1.21.0.
- New value `entra.groupOverageLookup` (`ENTRA_GROUP_OVERAGE_LOOKUP`), off by default. With `obo` the gateway resolves the groups of an Entra user whose token carries no `groups` claim because they are in too many groups, through Microsoft Graph with the app's client secret (delegated `User.Read`, no new permission). The chart refuses `obo` without `entra.clientSecret` or `entra.existingSecret`. See [Microsoft Entra ID](#microsoft-entra-id).
- From cenodia 1.21 the gateway reads PDF and Office files in short-lived worker processes of its own binary, at most two per pod at a time. The 1 GiB gateway limit of both presets leaves room for them. If you set your own `gateway.resources` with a tight memory limit (512 MiB), give it some headroom: at the limit the kernel ends the worker first, never the gateway, and the file is answered with a note that it could not be read right now.
- No other value changed. A rollback to chart 1.0.0 (cenodia 1.20.0) is possible; the gateway's rollback floor stays at 1.19.

### Release notes: chart 1.0.0 (cenodia 1.20.0)

The first public release of the chart, open source under Apache-2.0.

Renamed or changed since chart 0.1.0, so check your values file before you upgrade:

- `registry.pullSecret.name` is now `imageCredentials.name`, and `registry.pullSecret.dockerconfigjson` is now `imageCredentials.dockerconfigjson`. The chart creates the pull Secret and the `imagePullSecrets` entry itself, so `imagePullSecrets` now defaults to an empty list.
- `host` defaults to `cenodia.localhost` (the one-command local mode) and `keycloak.host` defaults to empty. The old `example.com` defaults are gone. Set both for a real host, and the chart then applies its production rules.
- `gateway.environment` defaults to `auto` instead of `prod`. On a real host with an https `publicUrl` it resolves to production, and the chart refuses a development value on a real host.
- The per-component `resources` defaults are empty. The new `resourcesPreset` (default `auto`) sizes the pods, and a `resources` block you set on a component still wins as a whole. Set your own `resources` if you rely on the old fixed requests.
- New values: `local.*` (the port, the edge proxy and the optional demo accounts of local mode), `gateway.adminApiKey`, `gateway.extraContainers`, `gateway.extraInitContainers`, `gateway.serviceAccountName`, `externalDatabase.sslMode`, `externalDatabase.sslRootCert`, `externalRedis.sslRootCert`, `keycloak.cache` and `keycloak.database.sslMode`. Database and Redis TLS need cenodia 1.18 or later.
- `entra.dashboardClientId` is optional and defaults to `entra.clientId`. Entra sign-in works with one app registration only; a values file with two different client ids ends in `401 Invalid token audience`, so remove `dashboardClientId` from it.
- The default image tag is `v1.20.0`. From cenodia 1.18 an installation that was never licensed answers `403 license_required` on the AI routes, see [The license](#the-license).

## Security defaults

- Every container runs as a non-root user with a read-only root filesystem, no privilege escalation, all capabilities dropped and the `RuntimeDefault` seccomp profile. The one exception is the local-mode edge proxy, which keeps `NET_BIND_SERVICE` because the Caddy binary carries that file capability; the Pod Security Standard `restricted` allows it. Writable paths are explicit `emptyDir` mounts.
- Service account tokens are not mounted, also with `serviceAccountName`.
- Real hosts get the standard resources, where memory limits equal memory requests; local mode gets small requests below their limits. There is no CPU limit.
- Secrets are generated in the cluster or referenced; no secret value is in the chart. The break-glass admin key is a Secret reference only. The one exception is opt-in and local: the demo accounts of `local.demoUsers` have fixed, public passwords, and the chart refuses them on a real host.
- A real host is always https and `ENVIRONMENT=prod`; the chart refuses http and a development environment there. Local mode stays behind a ClusterIP Service and `kubectl port-forward`.
- `networkPolicy.enabled` (on by default) restricts ingress: PostgreSQL accepts only the gateway and Keycloak, Redis only the gateway, and the gateway, the dashboard and Keycloak accept traffic on their ports from `networkPolicy.allowFrom`. On a real host an empty list means any source, which includes load balancers that are not pods; in local mode it means the edge proxy only. To restrict a real host, list your ingress controller's `namespaceSelector` and the `ipBlock` of a load balancer that is not a pod:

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
- The bundled PostgreSQL, Valkey and Keycloak are pinned to exact patch versions, the edge proxy by digest. Bump them deliberately.
- Add `gateway.pdb.enabled` and, with more than one replica, `gateway.autoscaling.enabled` for production.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Pods in `ImagePullBackOff` | The pull credential is missing, rotated or disabled (suspended or expired license). `kubectl describe pod` shows the registry answer. Fetch a new credential and update the Secret, or run `helm upgrade` with the new `cenodia-pull.json`. See [Registry credentials](#registry-credentials). |
| `403 license_locked` on the dashboard or the admin API | No valid license, or the license's domains do not include the host. Compare "Domain of this gateway" on the lock screen with your license, see [The license](#the-license). |
| `503 license_state_unavailable` on AI routes | The pod could not read the license state for 15 minutes after its start (cenodia 1.18 and later). Check the database connection in the gateway log. |
| `403 license_required` on AI routes | The installation was never licensed (cenodia 1.18 and later). Enter a license. |
| `403 waiting_for_seat` at sign-in | All seats of the license are taken. An administrator activates the person once a seat is free, or you move to a larger license. |
| Keycloak shows "Invalid parameter: redirect_uri" | The browser uses another host or port than at install time. Locally, open exactly `http://cenodia.localhost:8080` (not `localhost:8080`; from chart 0.2.0 the edge proxy redirects there) and forward exactly `local.port`; after a host change, update the realm's client (see [Bundled Keycloak](#bundled-keycloak-default)). |
| A provider test says "HTTP is not allowed for hostname" | The gateway accepts a plain http provider endpoint only by loopback or private IP address. Use the IP address instead of the host name, see [QUICKSTART.md](QUICKSTART.md#5-connect-a-model). |
| Signed in, but the dashboard answers 401 | The token's issuer does not equal the gateway's `OIDC_ISSUER`. With your own provider, `oidc.issuer` must match the token's `iss` exactly (also a trailing slash); with Keycloak, `keycloak.host` / `keycloak.publicUrl` must not change after the install. |
| Entra: signed in, but every request answers `401 Invalid token audience` | The dashboard signed in with another client id than the gateway expects. Use one app registration: set `entra.clientId` and leave `entra.dashboardClientId` empty, see [Microsoft Entra ID](#microsoft-entra-id). |
| <http://cenodia.localhost:8080> stopped answering | The port-forward ended (for example after an upgrade replaced the edge proxy). Start it again. |

## Claude skill

[`skills/cenodia-helm/SKILL.md`](skills/cenodia-helm/SKILL.md) is an Agent Skill for Claude. It walks through the local start, entering the license, moving each component to production on GKE, EKS, AKS or STACKIT, and the troubleshooting above, reading the chart and this README as it goes. Claude Code picks it up when you open a checkout of this repository (`.claude/skills/cenodia-helm` links to it).

## Development and CI

```bash
hack/validate.sh     # needs helm, kubeconform and python3 with PyYAML
```

It lints and renders the chart for every `charts/cenodia/ci/*-values.yaml` and `examples/*-values.yaml` file, validates the manifests with kubeconform (strict), checks that every referenced Secret is rendered or provided ([`hack/check-refs.py`](hack/check-refs.py)), asserts derived values such as `ENVIRONMENT`, the issuer, the NetworkPolicy peers and the local-mode requests ([`hack/check-render.py`](hack/check-render.py)), checks that the demo accounts file matches its documented passwords ([`hack/demo-users.py`](hack/demo-users.py)), runs the guards that must refuse a render, and checks that this README's one command and production values match what it renders.

The workflow [`lint.yml`](.github/workflows/lint.yml) runs that script, `ct lint`, and, when the repository secret `CENODIA_PULL_SECRET` (the registry `key.json`) exists, the one command on kind with the real images, checking the dashboard, the API and Keycloak through the edge proxy. [`release.yml`](.github/workflows/release.yml) publishes the chart to `oci://ghcr.io/cenodia/charts` when a tag `chart-v<version>` is pushed: the tag must equal `version` in `Chart.yaml`, and a published version is never overwritten ([`hack/check-chart-unpublished.sh`](hack/check-chart-unpublished.sh) refuses on anything but a "not found" answer from the registry).

The Keycloak realm in `charts/cenodia/files/realm.json` derives from the gateway's self-host realm, without demo users; the chart sets the redirect URIs, `sslRequired` and the initial user.

## License

This repository, the Helm chart included, is open source under the [Apache License 2.0](LICENSE); see [NOTICE](NOTICE). The Apache license covers the chart only, not the software it installs.

cenodia is commercial software by innFactory AI Consulting GmbH. Using it, including the `gateway` and `dashboard` images that this chart installs, is subject to the **[cenodia license agreement](https://cenodia.io/de/lizenzvertrag/)** (*Lizenzvertrag*, in German). cenodia is free for up to 3 users; larger installations need a paid license, see [pricing](https://cenodia.io/en/pricing/).

The third-party images the chart can deploy alongside, such as PostgreSQL, Valkey and Keycloak, are pulled unchanged from their upstream registries and remain under their own licenses.

## Managed service

You do not have to run cenodia yourself. As a [managed service](https://cenodia.io/en/managed/), the gateway, the dashboard and the database run in your own cloud tenant and [innFactory GmbH](https://innfactory.de/en/) operates them for you. As a cloud reseller, innFactory GmbH can also supply the cloud subscription (STACKIT, Google Cloud, Azure or AWS) and the models, so cloud and models arrive on one invoice.

## Credits

cenodia is a product of [innFactory AI Consulting GmbH](https://innfactory.ai/), Rosenheim, Germany.

<table>
  <tr>
    <td align="center" width="33%">
      <a href="https://cenodia.io/en/">
        <picture>
          <source media="(prefers-color-scheme: dark)" srcset=".github/assets/cenodia-logo-on-dark.svg">
          <img src=".github/assets/cenodia-logo.svg" alt="cenodia" width="180">
        </picture>
      </a>
    </td>
    <td align="center" width="33%">
      <a href="https://innfactory.ai/">
        <picture>
          <source media="(prefers-color-scheme: dark)" srcset=".github/assets/innfactory-ai-logo-on-dark.png">
          <img src=".github/assets/innfactory-ai-logo-on-light.png" alt="innFactory AI Consulting GmbH" width="180">
        </picture>
      </a>
    </td>
    <td align="center" width="33%">
      <a href="https://innfactory.de/en/">
        <img src=".github/assets/innfactory-logo.png" alt="innFactory GmbH" width="160">
      </a>
    </td>
  </tr>
  <tr>
    <td align="center"><a href="https://cenodia.io/en/">cenodia.io</a><br>The product: website, <a href="https://docs.cenodia.io/">documentation</a> and <a href="https://cenodia.io/en/pricing/">pricing</a></td>
    <td align="center"><a href="https://innfactory.ai/">innFactory AI Consulting GmbH</a><br>Maker of cenodia; licenses through the <a href="https://hub.innfactory.ai/licenses">AI Hub</a></td>
    <td align="center"><a href="https://innfactory.de/en/">innFactory GmbH</a><br><a href="https://cenodia.io/en/managed/">Managed service</a> and cloud reselling</td>
  </tr>
</table>
