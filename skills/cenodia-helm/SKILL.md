---
name: cenodia-helm
description: Installs, licenses, moves to production and troubleshoots cenodia (a self-hosted LLM gateway) with its Helm chart. Use when someone wants to run cenodia on Kubernetes (a local cluster, GKE, EKS, AKS or STACKIT), enter its license, replace a bundled component (database, Redis, sign-in, exposure) with a managed one, or fix an install that shows ImagePullBackOff, license_locked, license_required, waiting_for_seat or a sign-in error.
---

# cenodia Helm chart

The chart lives in this repository: `charts/cenodia` (values with comments in `charts/cenodia/values.yaml`), production examples in `examples/`, the full guide in the repository root `README.md`. Read them before you answer; do not invent values. Section links below point into that README.

## Ground rules

- **The render is the first test.** Run `helm template cenodia oci://ghcr.io/cenodia/charts/cenodia <the same flags>` (or `charts/cenodia` in a checkout) before an install. The chart's guards fail with a message that names the fix; quote it instead of guessing.
- **Never weaken a real host.** Plain http and a development `ENVIRONMENT` exist only for `localhost` / `*.localhost` hosts (local mode). Do not suggest `gateway.environment=dev`, an `http://` `publicUrl` or disabling a guard for any other host.
- **Secrets stay references in production.** `imageCredentials.dockerconfigjson` and `license.key` land in the Helm release history: fine for a local try, but for production use `imagePullSecrets`, `license.existingSecret` and the `existingSecret` values.
- **Ask first** when it is unclear: local or which cloud, the licensed domain, and whether the person has the registry credential (`cenodia-pull.json`) and a license key.

## Start locally

1. Prerequisites and the one command: [Quick start on your machine](../../README.md#quick-start-on-your-machine). The images are private, so the registry credential is needed even without a license: [Registry credentials](../../README.md#registry-credentials).
2. After the install: run the printed `kubectl port-forward svc/<release>-edge 8080:8080`, read the `owner` password from the Keycloak Secret, open `http://cenodia.localhost:8080`, sign in and change the password.
3. What local mode derives and its limits (keep `local.port`, browsers, workstation only: no LoadBalancer, NodePort, Ingress or HTTPRoute): [Local mode](../../README.md#local-mode).

## Enter the license

- The license must be issued for the exact host (`cenodia.localhost` locally). Ways to install it: [The license](../../README.md#the-license).
- Nobody can sign in as Owner (own OIDC or Entra without `roleGroups.OWNER`): [The first administrator](../../README.md#the-first-administrator), including the break-glass key `gateway.adminApiKey.existingSecret` (send `Authorization: Bearer <key>`).

## Move to production

1. Set a real `host` (the licensed domain). That alone switches to https, `ENVIRONMENT=prod`, Keycloak on its own `keycloak.host` and production resources.
2. Start from the matching file: `examples/gke-values.yaml`, `eks-values.yaml`, `aks-values.yaml` or `stackit-values.yaml`. Its header lists what to create outside the chart (Secrets, load balancer, cloud identity); walk the person through that list.
3. Replace one component at a time with the table and notes in [Swap a component](../../README.md#swap-a-component): database (with `sslMode` / `sslRootCert`, or a proxy sidecar in `extraInitContainers`), Redis (`REDIS_URL` from a Secret), sign-in (`oidc.*` or `entra.*` plus `roleGroups.OWNER` before the first sign-in), exposure (`ingress.*` or `httpRoute.*`, long timeouts, `networkPolicy.allowFrom` for load balancers that are not pods).
4. Database and Redis TLS need cenodia 1.18 or later; check `appVersion` in `charts/cenodia/Chart.yaml` or the image tag.
5. Render, install, then read `helm get notes <release>` and the gateway log line `Configuration loaded` (it shows the environment).

## Troubleshoot

Start with [Troubleshooting](../../README.md#troubleshooting). The checks behind each row:

| Symptom | Check |
|---|---|
| `ImagePullBackOff` | `kubectl describe pod <pod>` for the registry answer; `kubectl get secret <pull secret>`; a fetched credential rotates the old one, and a suspended or expired license disables it. |
| `403 license_locked` | `kubectl logs deploy/<release>-gateway \| grep -i license`; compare "Domain of this gateway" on the lock screen with the license's domains. |
| `403 license_required` (AI routes) | Never licensed (cenodia 1.18+): enter a license. |
| `403 waiting_for_seat` | Seats used up: an administrator activates the person once a seat is free. |
| "Invalid parameter: redirect_uri" | Wrong host or port in the browser; locally forward exactly `local.port`. The realm is imported once, so a later host change needs the client's URIs updated in Keycloak. |
| Signed in, then 401 | Issuer mismatch: the token's `iss` must equal the gateway's `OIDC_ISSUER` (`kubectl get deploy <release>-gateway -o yaml \| grep -A1 OIDC_ISSUER`); with own OIDC, `oidc.issuer` exactly, trailing slash included. |
| Local URL stopped answering | The port-forward ended (an upgrade replaced the edge pod): start it again. |
