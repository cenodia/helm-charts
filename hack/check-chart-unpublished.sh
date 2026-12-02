#!/usr/bin/env bash
# Refuse to overwrite a published chart version. Asks the registry for the manifest of
# <repository>:<version> and decides on the HTTP status:
#   404              not published yet, exit 0
#   200              already published, exit 1
#   anything else    exit 1: a refused token, a network error or another status must never
#                    look like "not found"
#
#   hack/check-chart-unpublished.sh <registry host> <repository> <version>
#     REGISTRY_USER, REGISTRY_PASSWORD  credentials for the token (anonymous when unset)
#     REGISTRY_SCOPE                    token actions, default "pull". The release workflow asks
#                                       for "pull,push": a registry hands out a push token for a
#                                       package that does not exist yet, so the first publish of
#                                       a new package answers 404 instead of "denied".
set -euo pipefail

host="${1:?usage: $0 <registry host> <repository> <version>}"
repo="${2:?usage: $0 <registry host> <repository> <version>}"
version="${3:?usage: $0 <registry host> <repository> <version>}"
ref="${host}/${repo}:${version}"
accept='application/vnd.oci.image.manifest.v1+json, application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.v2+json'

fail() {
  if [[ "${GITHUB_ACTIONS:-}" == true ]]; then echo "::error::$*"; else echo "$*" >&2; fi
  exit 1
}

# The registry names its token service in the challenge of /v2/.
challenge="$(curl -sS -o /dev/null -D - "https://${host}/v2/" 2>/dev/null | tr -d '\r' | grep -i '^www-authenticate:' || true)"
realm="$(sed -n 's/.*realm="\([^"]*\)".*/\1/p' <<<"$challenge")"
service="$(sed -n 's/.*service="\([^"]*\)".*/\1/p' <<<"$challenge")"
[[ -n "$realm" ]] || fail "No token challenge from https://${host}/v2/ (network or registry error), so it is unknown whether ${ref} exists. Refusing to publish."

# Credentials go to curl through a config on stdin, never on the command line.
cfg=""
if [[ -n "${REGISTRY_USER:-}" ]]; then cfg="user = \"${REGISTRY_USER}:${REGISTRY_PASSWORD:-}\""; fi
token_json="$(curl -fsS -K - --get --data-urlencode "service=${service}" \
  --data-urlencode "scope=repository:${repo}:${REGISTRY_SCOPE:-pull}" "$realm" <<<"$cfg")" \
  || fail "The registry refused a token for ${host}/${repo} (credentials or permissions), so it is unknown whether ${ref} exists. Refusing to publish."
token="$(sed -n 's/.*"token":"\([^"]*\)".*/\1/p' <<<"$token_json")"
[[ -n "$token" ]] || fail "The token answer for ${host}/${repo} carried no token. Refusing to publish."

status="$(curl -sS -o /dev/null -w '%{http_code}' -I -K - -H "Accept: ${accept}" \
  "https://${host}/v2/${repo}/manifests/${version}" <<<"header = \"Authorization: Bearer ${token}\"")" \
  || fail "The registry did not answer for ${ref} (network error). Refusing to publish."

case "$status" in
  404) echo "${ref} is not published yet." ;;
  200) fail "${ref} is already published. A version is never overwritten: bump version in charts/cenodia/Chart.yaml and tag again." ;;
  *) fail "The registry answered HTTP ${status} for ${ref}, neither 404 (not published) nor 200 (published). Refusing to publish." ;;
esac
