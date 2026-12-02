---
name: cenodia-helm
description: Installs, licenses, moves to production and troubleshoots cenodia (a self-hosted LLM gateway) with its Helm chart. Use when someone wants to run cenodia on Kubernetes (a local cluster, GKE, EKS, AKS or STACKIT), enter its license, replace a bundled component (database, Redis, sign-in, exposure) with a managed one, or fix an install that shows ImagePullBackOff, license_locked, license_required, waiting_for_seat or a sign-in error.
---

# cenodia Helm chart

The chart is in the repository [cenodia/helm-charts](https://github.com/cenodia/helm-charts): `charts/cenodia` (values with comments in `charts/cenodia/values.yaml`), production examples in `examples/`, the full guide in `README.md` at the repository root. Read them before you answer; do not invent values. The links below go to sections of that `README.md`; in a checkout, read the same sections locally.

## Ground rules

- **Never handle secrets in the conversation.** Do not ask the person to paste a license key, the registry credential, a password or a Secret's content, and do not print Secret values yourself. The person keeps them in files and passes them with `--set-file`, or creates Secrets and references them (`license.existingSecret`, `imagePullSecrets`, `existingSecret`). Commands that print a password are for the person to run.
- **The render is the first test.** Run `helm template cenodia oci://ghcr.io/cenodia/charts/cenodia <the same flags>` (or `charts/cenodia` in a checkout) before an install. The chart's guards fail with a message that names the fix; quote it instead of guessing.
- **Never weaken a real host.** Plain http and a development `ENVIRONMENT` exist only for `localhost` / `*.localhost` hosts (local mode, for a workstation). Do not suggest `gateway.environment=dev`, an `http://` `publicUrl` or disabling a guard for any other host.
- **Secrets stay references in production.** `imageCredentials.dockerconfigjson` and `license.key` land in the Helm release history: fine for a local try, but for production use `imagePullSecrets`, `license.existingSecret` and the `existingSecret` values.
- **Find resource names, do not guess them.** Names follow the chart's fullname rule (`<release>-cenodia-<component>`, or `<release>-<component>` when the release name contains `cenodia`). List them with `kubectl get svc,deploy -n <namespace> -l app.kubernetes.io/instance=<release>`, or select by label, for example `-l app.kubernetes.io/component=gateway`. `helm get notes <release>` prints the exact commands.
- **Ask first** when it is unclear: local or which cloud, the licensed domain, and whether the person has the registry credential file (`cenodia-pull.json`) and a license.

## Start locally

1. Prerequisites and the one command: [Quick start on your machine](https://github.com/cenodia/helm-charts/blob/main/README.md#quick-start-on-your-machine). The images are private, so the registry credential is needed even without a license: [Registry credentials](https://github.com/cenodia/helm-charts/blob/main/README.md#registry-credentials).
2. After the install the person runs the printed `kubectl port-forward` to the edge Service (component `edge`), reads the `owner` password with the printed command, opens `http://cenodia.localhost:8080` (exactly this address, not `localhost:8080`), signs in and changes the password. For a quick try, `--set local.demoUsers.enabled=true` at the install adds the demo accounts `admin` / `adminpass` (Owner) and `user` / `userpass` (Member); they are local mode only and never for a real host.
3. The whole way on a fresh kind cluster, including a model server on the person's machine (the provider endpoint must be an IP address, plain http is refused for host names): `QUICKSTART.md` in the repository root. Check `kubectl config current-context` before any install, and name the cluster with `--kube-context`.
4. What local mode derives and its limits (keep the port, browsers, workstation only: no LoadBalancer, NodePort, Ingress or HTTPRoute): [Local mode](https://github.com/cenodia/helm-charts/blob/main/README.md#local-mode).

## Enter the license

- The license must be issued for the exact host (`cenodia.localhost` locally; from 1.18 an online license may also name `localhost` or an IP address). The gateway reports its host to the Hub, which binds the online license to it. The gateway itself reports `domain_mismatch` when the host of `GATEWAY_BASE_URL` is not among the license's domains (host change with an offline file, older license server). It re-checks every 6 h. The person enters it on the lock screen or puts it into a Secret: [The license](https://github.com/cenodia/helm-charts/blob/main/README.md#the-license).
- Nobody can sign in as Owner (own OIDC or Entra without `roleGroups.OWNER`): [The first administrator](https://github.com/cenodia/helm-charts/blob/main/README.md#the-first-administrator), including the break-glass key in a Secret (`gateway.adminApiKey.existingSecret`, sent as `Authorization: Bearer <key>`).

## Move to production

1. Set a real `host` (the licensed domain). That alone switches to https, `ENVIRONMENT=prod`, Keycloak on its own `keycloak.host` and production resources.
2. Start from the matching file: `examples/gke-values.yaml`, `eks-values.yaml`, `aks-values.yaml` or `stackit-values.yaml`. Its header lists what to create outside the chart (Secrets, load balancer, cloud identity); walk the person through that list.
3. Replace one component at a time with the table and notes in [Swap a component](https://github.com/cenodia/helm-charts/blob/main/README.md#swap-a-component): database (with `sslMode` / `sslRootCert`; every TLS mode verifies chain and host name, so a self-signed server needs `sslRootCert` even on `require`; or a proxy sidecar in `extraInitContainers`), Redis (`REDIS_URL` from a Secret; with a private CA, as GCP Memorystore, also `externalRedis.sslRootCert.existingSecret`, added to the system roots), sign-in (`oidc.*` or `entra.*` plus `roleGroups.OWNER` before the first sign-in), exposure (`ingress.*` or `httpRoute.*`, long timeouts, `networkPolicy.allowFrom` for load balancers that are not pods).
4. Database and Redis TLS need cenodia 1.18 or later; check `appVersion` in `charts/cenodia/Chart.yaml` or the image tag.
5. Render, install, then read `helm get notes <release>` and the gateway log line `Configuration loaded` (it shows the environment).

## Troubleshoot

Start with [Troubleshooting](https://github.com/cenodia/helm-charts/blob/main/README.md#troubleshooting). The checks behind each row (`-l` selects by label, so no name is guessed; add `-n <namespace>`):

| Symptom | Check |
|---|---|
| `ImagePullBackOff` | `kubectl describe pod -l app.kubernetes.io/instance=<release>` for the registry answer; `kubectl get secret <the name in imagePullSecrets or imageCredentials.name>`. A fetched credential rotates the old one; a suspended or expired license disables it. |
| `403 license_locked` | `kubectl logs -l app.kubernetes.io/component=gateway \| grep -i license`; compare "Domain of this gateway" on the lock screen with the license's domains. |
| `503 license_state_unavailable` (AI routes) | Pod never loaded the license state, 15 min after start (1.18+): check its database connection in the gateway log. |
| `403 license_required` (AI routes) | Never licensed (cenodia 1.18+): enter a license. |
| `403 waiting_for_seat` | Seats used up: an administrator activates the person once a seat is free. |
| "Invalid parameter: redirect_uri" | Wrong host or port in the browser; locally forward exactly the port the notes print. The realm is imported once, so a later host change needs the client's URIs updated in Keycloak. |
| Signed in, then 401 | Issuer mismatch: the token's `iss` must equal the gateway's `OIDC_ISSUER` (`kubectl get deploy -l app.kubernetes.io/component=gateway -o yaml \| grep -A1 OIDC_ISSUER`); with own OIDC, `oidc.issuer` exactly, trailing slash included. |
| Local URL stopped answering | The port-forward ended (an upgrade replaced the edge pod): start it again. |
