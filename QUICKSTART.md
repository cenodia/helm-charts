# Quick start: cenodia on your machine

From nothing to a first answer from a model through cenodia, on a local Kubernetes cluster. It takes about ten minutes; the install itself is about two. Everything stays on your machine: nothing is published, and one command removes it again.

The steps were run as written on macOS with Docker Desktop, kind and a model served by LM Studio. For production, and for every setting, see the [README](README.md).

## What you need

- Docker, [kind](https://kind.sigs.k8s.io/), kubectl and Helm 3.8 or newer (or Helm 4). Any other local cluster works too (minikube, k3d, Docker Desktop); the commands below use kind.
- Two keys, both from innFactory AI in the [AI Hub](https://hub.innfactory.ai/licenses) under your cenodia license (see [Your two keys](README.md#your-two-keys-from-innfactory-ai)):
  - the **Google pull key** `key.json` (see [Registry credentials](README.md#registry-credentials)); the images are private, also for the free license;
  - the **license key** (`lk_...`) issued for the domain `cenodia.localhost`. cenodia is free for up to 3 users.
- A model to talk to: an API key of a cloud provider, or a model server on your machine such as LM Studio or Ollama.

## 1. Create a local cluster

```bash
kind create cluster --name cenodia
kubectl config current-context    # must print: kind-cenodia
```

Every command below names this cluster (`--context kind-cenodia`, `--kube-context kind-cenodia`), so nothing can land in another cluster that your kubeconfig knows.

## 2. Prepare the credential and the license

Turn `key.json` into the Docker config file the chart takes. This needs no cluster:

```bash
kubectl create secret docker-registry cenodia-pull \
  --docker-server=europe-west3-docker.pkg.dev --docker-username=_json_key \
  --docker-password="$(cat key.json)" --dry-run=client \
  -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d > cenodia-pull.json
```

Put the license key into a Secret:

```bash
kubectl --context kind-cenodia create namespace cenodia
kubectl --context kind-cenodia -n cenodia create secret generic cenodia-license \
  --from-literal=LICENSE_KEY=lk_...
```

You can also skip the license Secret, leave `--set license.existingSecret=cenodia-license` out of the next command, and paste the key on the lock screen after the first sign-in (**Enter license**).

## 3. Install

```bash
helm install cenodia oci://ghcr.io/cenodia/charts/cenodia \
  --kube-context kind-cenodia -n cenodia --create-namespace \
  --set-file imageCredentials.dockerconfigjson=cenodia-pull.json \
  --set license.existingSecret=cenodia-license \
  --set local.demoUsers.enabled=true \
  --wait --timeout 10m
```

From a checkout of this repository, use `charts/cenodia` in place of the `oci://` address.

The default host is `cenodia.localhost`, which is [local mode](README.md#local-mode): plain http, a development gateway, and a small edge proxy that serves the dashboard, the API and Keycloak on one address. `local.demoUsers.enabled=true` adds two demo accounts, see the next step.

## 4. Open the dashboard

Forward the port and keep the command running:

```bash
kubectl --context kind-cenodia -n cenodia port-forward svc/cenodia-edge 8080:8080
```

Open **<http://cenodia.localhost:8080>** in Chrome, Firefox or Edge and press **Continue with company account**. Sign-in works on exactly this address; a page opened on `localhost:8080` or `127.0.0.1:8080` is redirected to it.

| Account | Password | Role |
|---|---|---|
| `admin` | `adminpass` | Owner: everything, including the license, providers and users |
| `user` | `userpass` | Member: uses what an administrator has shared |
| `owner` | generated and temporary, see `helm get notes cenodia -n cenodia` | Owner |

`admin` and `user` are demo accounts with public passwords. They exist only in local mode and only with `local.demoUsers.enabled=true`; the chart refuses that value on a real host. Each person who signs in takes one of the three seats of the free license.

## 5. Connect a model

Sign in as `admin`, open **Providers & models**, then **Providers**, and choose **Add provider**. The wizard asks for the type, the credentials, tests the connection and lists the provider's models. Enable the models you want; a newly imported model stays disabled until you do. The steps are described in the [documentation](https://docs.cenodia.io/).

**A cloud provider** (OpenAI, Anthropic, Gemini, Mistral, ...) needs only its API key.

**A model server on your machine** (LM Studio, Ollama) needs an address the cluster can reach, and the gateway accepts plain http only for an IP address, not for a host name. `http://host.docker.internal:1234/v1` is refused; use the IP address behind that name:

```bash
kubectl --context kind-cenodia -n cenodia exec deploy/cenodia-gateway -c gateway -- \
  getent hosts host.docker.internal
# 192.168.65.254  host.docker.internal        (Docker Desktop)
```

For LM Studio: start its local server (port 1234), choose the provider type **LM Studio** and enter `http://192.168.65.254:1234/v1` as the endpoint. This was tested with LM Studio's API authentication switched off.

**An MCP server or an HTTP API on your machine or in the cluster.** From cenodia 1.19 one switch, `GATEWAY_ALLOW_PRIVATE_UPSTREAM`, decides whether the gateway may reach private and cluster addresses: MCP servers, API upstreams, outbound webhooks, external guardrails, detectors and provider endpoints. When it is not set, it follows `ENVIRONMENT`, and local mode runs a development gateway, so these targets are **allowed in local mode** without any setting. An address such as `http://my-mcp.my-namespace.svc.cluster.local:8080/mcp` is accepted. To try the production behaviour locally, switch it off:

```bash
helm upgrade cenodia oci://ghcr.io/cenodia/charts/cenodia \
  --kube-context kind-cenodia -n cenodia --reuse-values \
  --set-string gateway.env.GATEWAY_ALLOW_PRIVATE_UPSTREAM=false
```

On a real host the gateway runs in production and refuses private targets unless you set `gateway.env.GATEWAY_ALLOW_PRIVATE_UPSTREAM=true`, see the README, "Gateway settings".

## 6. Send the first request

Create an API key in the dashboard (**Access**, then **API keys**); it starts with `aig_`. Then call the gateway like the OpenAI API, with the model name the dashboard shows:

```bash
curl http://cenodia.localhost:8080/v1/chat/completions \
  -H "Authorization: Bearer aig_..." -H "Content-Type: application/json" \
  -d '{"model": "google/gemma-4-e4b", "messages": [{"role": "user", "content": "Hello"}]}'
```

The same key works in the other formats, for example Anthropic's (`POST /v1/messages` with the header `x-api-key`), and with `"stream": true`. In an SDK, set the base URL to `http://cenodia.localhost:8080/v1`. A client that cannot resolve `*.localhost` names can use `http://localhost:8080/v1`: the API answers there too, only the dashboard does not.

## 7. Clean up

```bash
kind delete cluster --name cenodia
```

This removes the cluster with everything in it, including the database.

## If something does not work

| Symptom | Fix |
|---|---|
| Keycloak shows "Invalid parameter: redirect_uri" | The browser is on another address or port than `http://cenodia.localhost:8080`. Open exactly that address and forward exactly port 8080. |
| The page stopped answering | The port-forward ended, for example after a `helm upgrade`. Start it again. |
| Pods stay in `ImagePullBackOff` | The registry credential is missing, rotated or disabled. Fetch it again in the AI Hub and repeat step 2. Every fetch replaces the previous credential. |
| The dashboard shows the lock screen | No valid license, or the license was not issued for `cenodia.localhost`. Compare "Domain of this gateway" on the lock screen with your license. |
| The provider test says "HTTP is not allowed for hostname" | Use the IP address in the endpoint, see step 5. |
| An MCP server or API is refused with "upstream_url must use https://" | Local mode allows private targets; on a real host set `gateway.env.GATEWAY_ALLOW_PRIVATE_UPSTREAM=true` (and use https for public targets), see step 5. |
| A coding tool (Claude Code, OpenCode) gets an error from a local model that answers `curl` | These tools send about 20,000 tokens of instructions with every request, more than the context window a small local model is loaded with by default (8,192 tokens in the LM Studio test). Load the model with a larger context window. |
| The request answers `401 Invalid API key` | The call needs an `aig_` key from the dashboard. The break-glass admin key reaches the admin API only. |

More: [Troubleshooting](README.md#troubleshooting) in the README.
