{{/* Names and labels */}}
{{- define "cenodia.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "cenodia.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "cenodia.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Common labels. Usage: include "cenodia.labels" (dict "root" . "component" "gateway") */}}
{{- define "cenodia.labels" -}}
helm.sh/chart: {{ include "cenodia.chart" .root }}
{{ include "cenodia.selectorLabels" . }}
app.kubernetes.io/version: {{ .root.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
app.kubernetes.io/part-of: cenodia
{{- end -}}

{{- define "cenodia.selectorLabels" -}}
app.kubernetes.io/name: {{ include "cenodia.name" .root }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* Fully qualified component name, e.g. <release>-cenodia-gateway */}}
{{- define "cenodia.componentName" -}}
{{- printf "%s-%s" (include "cenodia.fullname" .root) .component | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Image reference. Usage: include "cenodia.image" (dict "root" . "image" .Values.gateway.image) */}}
{{- define "cenodia.image" -}}
{{- $registry := default .root.Values.image.registry .image.registry -}}
{{- $tag := default (printf "v%s" .root.Chart.AppVersion) .image.tag -}}
{{- if .image.digest -}}
{{- printf "%s/%s:%s@%s" $registry .image.repository $tag .image.digest -}}
{{- else -}}
{{- printf "%s/%s:%s" $registry .image.repository $tag -}}
{{- end -}}
{{- end -}}

{{/* Pull secrets: the list, plus the chart-created Secret when dockerconfigjson is set. */}}
{{- define "cenodia.imagePullSecrets" -}}
{{- $names := list -}}
{{- range .Values.imagePullSecrets }}{{ $names = append $names .name }}{{ end -}}
{{- if and .Values.imageCredentials.dockerconfigjson (not (has .Values.imageCredentials.name $names)) -}}
{{- $names = append $names .Values.imageCredentials.name -}}
{{- end -}}
{{- if $names }}
imagePullSecrets:
{{- range $names }}
  - name: {{ . }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Soft zone and node spread. Usage: include "cenodia.topologySpread" (dict "root" . "component" "gateway" "spec" .Values.gateway) */}}
{{- define "cenodia.topologySpread" -}}
{{- if .spec.topologySpreadConstraints }}
topologySpreadConstraints:
{{- tpl (toYaml .spec.topologySpreadConstraints) .root | nindent 2 }}
{{- else if .spec.defaultSpread }}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: topology.kubernetes.io/zone
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        {{- include "cenodia.selectorLabels" (dict "root" .root "component" .component) | nindent 8 }}
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        {{- include "cenodia.selectorLabels" (dict "root" .root "component" .component) | nindent 8 }}
{{- end }}
{{- end -}}

{{/* Public URLs. In local mode (a localhost or *.localhost host) the default is http on local.port. */}}
{{- define "cenodia.publicUrl" -}}
{{- if .Values.publicUrl -}}
{{- trimSuffix "/" .Values.publicUrl -}}
{{- else -}}
{{- $host := lower (required "host or publicUrl must be set" .Values.host) -}}
{{- if include "cenodia.isLocalHost" $host -}}
{{- include "cenodia.localUrl" (dict "root" . "host" $host) -}}
{{- else -}}
{{- printf "https://%s" $host -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* http://<host>:<local.port>, without the port for 80. Usage: include "cenodia.localUrl" (dict "root" . "host" "x.localhost") */}}
{{- define "cenodia.localUrl" -}}
{{- $port := int .root.Values.local.port -}}
{{- if eq $port 80 -}}
{{- printf "http://%s" .host -}}
{{- else -}}
{{- printf "http://%s:%d" .host $port -}}
{{- end -}}
{{- end -}}

{{/* Local mode: the effective public host is localhost or *.localhost. */}}
{{- define "cenodia.isLocal" -}}
{{- include "cenodia.isLocalHost" (include "cenodia.publicHost" .) -}}
{{- end -}}

{{/* The two demo accounts with public passwords: local mode and the bundled Keycloak only. */}}
{{- define "cenodia.demoUsersEnabled" -}}
{{- if and .Values.local.demoUsers.enabled .Values.keycloak.enabled (include "cenodia.isLocal" .) -}}true{{- end -}}
{{- end -}}

{{/* The bundled edge proxy: local mode's only way in. */}}
{{- define "cenodia.edgeEnabled" -}}
{{- include "cenodia.isLocal" . -}}
{{- end -}}

{{/*
An origin as scheme://host:port, lower-cased and with the default port spelled out, so
https://host, https://host:443 and https://HOST compare equal. Usage: include "cenodia.origin" "https://x"
*/}}
{{- define "cenodia.origin" -}}
{{- $u := urlParse . -}}
{{- printf "%s://%s:%s" (lower $u.scheme) (lower $u.hostname) (include "cenodia.urlPort" .) -}}
{{- end -}}

{{/* The port of a URL, the scheme's default when it names none. Usage: include "cenodia.urlPort" "http://x:9090" */}}
{{- define "cenodia.urlPort" -}}
{{- $u := urlParse . -}}
{{- $explicit := trimPrefix ":" (trimPrefix $u.hostname $u.host) -}}
{{- if $explicit -}}{{- $explicit -}}{{- else -}}{{- ternary "443" "80" (eq (lower $u.scheme) "https") -}}{{- end -}}
{{- end -}}

{{/* Keycloak serves /realms and /resources on the dashboard's origin (local mode only, see cenodia.validate). */}}
{{- define "cenodia.keycloakSameOrigin" -}}
{{- if and .Values.keycloak.enabled (eq (include "cenodia.origin" (include "cenodia.keycloakPublicUrl" .)) (include "cenodia.origin" (include "cenodia.publicUrl" .))) -}}true{{- end -}}
{{- end -}}

{{/* ENVIRONMENT: `auto` is dev in local mode and prod on a real host. */}}
{{- define "cenodia.environment" -}}
{{- if eq .Values.gateway.environment "auto" -}}
{{- ternary "dev" "prod" (eq (include "cenodia.isLocal" .) "true") -}}
{{- else -}}
{{- .Values.gateway.environment -}}
{{- end -}}
{{- end -}}

{{/*
Requests and limits: the component's own `resources` when set, else the preset (resourcesPreset:
auto is small in local mode, standard on a real host).
Usage: include "cenodia.resources" (dict "root" . "component" "gateway" "resources" .Values.gateway.resources)
*/}}
{{- define "cenodia.resources" -}}
{{- if .resources -}}
{{- toYaml .resources -}}
{{- else -}}
{{- $preset := .root.Values.resourcesPreset -}}
{{- if eq $preset "auto" -}}{{- $preset = ternary "small" "standard" (eq (include "cenodia.isLocal" .root) "true") -}}{{- end -}}
{{- $presets := `
small:
  gateway: {requests: {cpu: 50m, memory: 64Mi}, limits: {memory: 1Gi}}
  dashboard: {requests: {cpu: 50m, memory: 96Mi}, limits: {memory: 256Mi}}
  postgresql: {requests: {cpu: 50m, memory: 128Mi}, limits: {memory: 512Mi}}
  redis: {requests: {cpu: 10m, memory: 32Mi}, limits: {memory: 256Mi}}
  keycloak: {requests: {cpu: 100m, memory: 640Mi}, limits: {memory: 1Gi}}
  edge: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
standard:
  gateway: {requests: {cpu: 250m, memory: 1Gi}, limits: {memory: 1Gi}}
  dashboard: {requests: {cpu: 100m, memory: 256Mi}, limits: {memory: 256Mi}}
  postgresql: {requests: {cpu: 250m, memory: 512Mi}, limits: {memory: 512Mi}}
  redis: {requests: {cpu: 50m, memory: 256Mi}, limits: {memory: 256Mi}}
  keycloak: {requests: {cpu: 250m, memory: 1536Mi}, limits: {memory: 1536Mi}}
  edge: {requests: {cpu: 25m, memory: 32Mi}, limits: {memory: 128Mi}}
` | fromYaml -}}
{{- toYaml (index $presets $preset .component) -}}
{{- end -}}
{{- end -}}

{{/* Host names for Ingress and HTTPRoute, always derived from the effective public URLs. */}}
{{- define "cenodia.publicHost" -}}
{{- (urlParse (include "cenodia.publicUrl" .)).hostname -}}
{{- end -}}

{{- define "cenodia.keycloakHost" -}}
{{- (urlParse (include "cenodia.keycloakPublicUrl" .)).hostname -}}
{{- end -}}

{{- define "cenodia.keycloakPublicUrl" -}}
{{- if .Values.keycloak.publicUrl -}}
{{- trimSuffix "/" .Values.keycloak.publicUrl -}}
{{- else if .Values.keycloak.host -}}
{{- $kcHost := lower .Values.keycloak.host -}}
{{- if include "cenodia.isLocalHost" $kcHost -}}
{{- include "cenodia.localUrl" (dict "root" . "host" $kcHost) -}}
{{- else -}}
{{- printf "https://%s" $kcHost -}}
{{- end -}}
{{- else if include "cenodia.isLocal" . -}}
{{- include "cenodia.publicUrl" . -}}
{{- else -}}
{{- fail (printf "keycloak.host is required for a real host (%s): Keycloak must not share the dashboard's origin in production. Set keycloak.host (or keycloak.publicUrl) to its own name, or turn Keycloak off and use oidc.* or entra.*." (include "cenodia.publicHost" .)) -}}
{{- end -}}
{{- end -}}

{{/*
Local names: "localhost" and "*.localhost". Browsers treat them as a secure context over plain http
and never resolve them off the machine. Usage: include "cenodia.isLocalHost" "cenodia.localhost"
*/}}
{{- define "cenodia.isLocalHost" -}}
{{- $h := lower . -}}
{{- if or (eq $h "localhost") (hasSuffix ".localhost" $h) -}}true{{- end -}}
{{- end -}}

{{/* The gateway's own rule: these ENVIRONMENT values are development, everything else production. */}}
{{- define "cenodia.isDevEnvironment" -}}
{{- if has (lower (trim .)) (list "dev" "development" "local" "test") -}}true{{- end -}}
{{- end -}}

{{/*
The edge proxy's Caddyfile, indented with tabs (Caddy's own format). Handle blocks with named matchers keep their order and the bare handle
comes last, so: Keycloak on its own local host (only /realms and /resources unless exposeAdminConsole), the gateway paths (prefix match like the Ingress,
streamed without buffering), Keycloak's /realms and /resources on the shared origin, the dashboard.
The port-forward also answers on other names of this machine (localhost, 127.0.0.1). The API works
there, but a dashboard opened on such a name cannot sign in (the realm's redirect URIs, the token
issuer and CORS carry the public host), so those page requests are redirected to the public address.
*/}}
{{- define "cenodia.edgeCaddyfile" -}}
{
	admin off
	auto_https off
	persist_config off
	servers {
		protocols h1
	}
}

:8080 {
{{- if .kcOwnHost }}
	@keycloak_host host {{ .kcOwnHost }}
	handle @keycloak_host {
{{- if .kcAdmin }}
		reverse_proxy {{ .kc }}
{{- else }}
		@keycloak_public path /realms /realms/* /resources /resources/*
		handle @keycloak_public {
			reverse_proxy {{ .kc }}
		}
		handle {
			respond 404
		}
{{- end }}
	}
{{- end }}
	@gateway path {{ join " " .gwPaths }}
	handle @gateway {
		reverse_proxy {{ .gw }} {
			flush_interval -1
		}
	}
{{- if .sameOrigin }}
	@keycloak path /realms /realms/* /resources /resources/*
	handle @keycloak {
		reverse_proxy {{ .kc }}
	}
{{- end }}
	@other_local_name host {{ join " " .otherLocalNames }}
	handle @other_local_name {
		redir {{ .publicUrl }}{uri}
	}
	handle {
		reverse_proxy {{ .dash }}
	}
}
{{- end -}}

{{/* Which identity provider is wired: keycloak, oidc, entra or none */}}
{{- define "cenodia.authMode" -}}
{{- if .Values.keycloak.enabled -}}keycloak
{{- else if .Values.oidc.issuer -}}oidc
{{- else if .Values.entra.tenantId -}}entra
{{- else -}}none
{{- end -}}
{{- end -}}

{{- define "cenodia.oidcIssuer" -}}
{{- if .Values.keycloak.enabled -}}
{{- printf "%s/realms/cenodia" (include "cenodia.keycloakPublicUrl" .) -}}
{{- else -}}
{{- .Values.oidc.issuer -}}
{{- end -}}
{{- end -}}

{{/* Secret names */}}
{{- define "cenodia.gatewaySecretName" -}}
{{- default (printf "%s-gateway" (include "cenodia.fullname" .)) .Values.gateway.existingSecret -}}
{{- end -}}

{{- define "cenodia.postgresSecretName" -}}
{{- if and .Values.postgresql.enabled .Values.postgresql.existingSecret -}}
{{- .Values.postgresql.existingSecret -}}
{{- else -}}
{{- printf "%s-postgresql" (include "cenodia.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "cenodia.redisSecretName" -}}
{{- default (printf "%s-redis" (include "cenodia.fullname" .)) .Values.redis.existingSecret -}}
{{- end -}}

{{- define "cenodia.keycloakSecretName" -}}
{{- default (printf "%s-keycloak" (include "cenodia.fullname" .)) .Values.keycloak.existingSecret -}}
{{- end -}}

{{/* Does the chart set the database variables? Not when the user brings their own through env. */}}
{{- define "cenodia.dbManaged" -}}
{{- if or .Values.postgresql.enabled .Values.externalDatabase.host .Values.externalDatabase.existingSecretUrlKey -}}true{{- end -}}
{{- end -}}

{{- define "cenodia.dbHost" -}}
{{- if .Values.postgresql.enabled -}}{{ include "cenodia.componentName" (dict "root" . "component" "postgresql") }}{{- else -}}{{ .Values.externalDatabase.host }}{{- end -}}
{{- end -}}

{{/*
Generated-secret helper: the value already stored in the cluster, else a new one.
Usage: include "cenodia.secretValue" (dict "secret" $existing "key" "password" "generate" (randAlphaNum 32))
*/}}
{{- define "cenodia.secretValue" -}}
{{- if and .secret .secret.data (hasKey .secret.data .key) -}}
{{- index .secret.data .key | b64dec -}}
{{- else -}}
{{- .generate -}}
{{- end -}}
{{- end -}}

{{/* NetworkPolicy peer selecting one component's pods */}}
{{- define "cenodia.npPeer" -}}
- podSelector:
    matchLabels:
      {{- include "cenodia.selectorLabels" . | nindent 6 }}
{{- end -}}

{{/*
Refuse to generate secrets where the result would silently change.
Usage: include "cenodia.guardGenerated" (dict "root" . "existing" $existing "name" $name "destructive" true)
  - Under Argo CD (the CRD is installed) `lookup` does not work, so every sync would draw new values.
  - On an upgrade, a Secret that cannot be found is lost or invisible (client-side dry run), and a new
    random CREDENTIAL_ENCRYPTION_KEY or database password would lock you out of existing data.
*/}}
{{- define "cenodia.guardGenerated" -}}
{{- if not .existing -}}
{{- if and (.root.Capabilities.APIVersions.Has "argoproj.io/v1alpha1") (not .root.Values.secrets.allowGenerated) -}}
{{- fail (printf "Secret %q would be generated, but this looks like an Argo CD render, where `lookup` does not work and every sync would generate new values. Create the Secret yourself and reference it with the chart's existingSecret value (see the README, \"Without lookup\"), or set secrets.allowGenerated=true if you accept that." .name) -}}
{{- end -}}
{{- if and .destructive .root.Release.IsUpgrade -}}
{{- fail (printf "Secret %q was not found in namespace %q on an upgrade, so the chart would generate NEW values and lock you out of existing data (the credential encryption key, the API key pepper, the database password). Restore the Secret from your backup, or supply it yourself with the chart's existingSecret value. A client-side dry run cannot look secrets up, so for a dry run use --dry-run=server; helm-diff and Helmfile on Helm 3 render with --dry-run=client and need --dry-run=server too (Helmfile: helmDefaults.diffArgs: [\"--dry-run=server\"]) or existingSecret. If you are enabling postgresql, redis or keycloak for the first time in this upgrade, the Secret is genuinely new: install with that component first (or supply the Secret with existingSecret) instead of upgrading into it." .name .root.Release.Namespace) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Configuration the chart cannot repair. */}}
{{- define "cenodia.validate" -}}
{{- if not (include "cenodia.dbManaged" .) -}}
{{- $hasBackend := false -}}
{{- range .Values.gateway.extraEnv }}{{ if eq .name "DB_BACKEND" }}{{ $hasBackend = true }}{{ end }}{{ end -}}
{{- if hasKey .Values.gateway.env "DB_BACKEND" }}{{ $hasBackend = true }}{{ end -}}
{{- if .Values.gateway.extraEnvFrom }}{{ $hasBackend = true }}{{ end -}}
{{- if not $hasBackend -}}
{{- fail "No database is configured: postgresql.enabled is false, externalDatabase.host is empty and DB_BACKEND is not set in gateway.env or gateway.extraEnv. The gateway would fall back to Cosmos DB and exit. Enable postgresql, set externalDatabase.*, or set DB_BACKEND (mongodb, cosmos) with its variables." -}}
{{- end -}}
{{- end -}}
{{/*
A real host (anything but localhost or *.localhost) is https and production. A non-localhost
http:// origin is not a secure context: the dashboard cannot sign in there (no PKCE), and
CORS_ORIGIN must be https in a production gateway.
*/}}
{{- $urls := list (include "cenodia.publicUrl" .) -}}
{{- if .Values.keycloak.enabled }}{{ $urls = append $urls (include "cenodia.keycloakPublicUrl" .) }}{{ end -}}
{{- range $urls -}}
{{- $u := urlParse . -}}
{{- if and (eq $u.scheme "http") (not (include "cenodia.isLocalHost" $u.hostname)) -}}
{{- fail (printf "%s uses http on a host that is not localhost or *.localhost. Browsers refuse sign-in on such a non-secure origin, and a production gateway refuses http. Use https (TLS at your ingress or load balancer), or a *.localhost host for a local install." .) -}}
{{- end -}}
{{- end -}}
{{- $host := include "cenodia.publicHost" . -}}
{{- $env := include "cenodia.environment" . -}}
{{- if and (include "cenodia.isDevEnvironment" $env) (not (include "cenodia.isLocal" .)) -}}
{{- fail (printf "gateway.environment=%s is a development environment, allowed only in local mode (host localhost or *.localhost). The host %s is a real host: leave gateway.environment at auto." $env $host) -}}
{{- end -}}
{{- if and (not (include "cenodia.isDevEnvironment" $env)) (eq (urlParse (include "cenodia.publicUrl" .)).scheme "http") -}}
{{- fail (printf "gateway.environment=%s is a production environment, and a production gateway refuses the http origin %s (CORS_ORIGIN must be https). Leave gateway.environment at auto for local mode." $env (include "cenodia.publicUrl" .)) -}}
{{- end -}}
{{/* The demo accounts have public passwords: local mode only, and their names are taken. */}}
{{- if and .Values.local.demoUsers.enabled (not (include "cenodia.isLocal" .)) -}}
{{- fail (printf "local.demoUsers.enabled creates the accounts admin/adminpass and user/userpass, whose passwords are public. They exist only in local mode (host localhost or *.localhost), but %s is a real host: remove local.demoUsers.enabled. If this release ran in local mode with the demo accounts before, delete both users in the Keycloak console as well: the realm is imported once and keeps them." $host) -}}
{{- end -}}
{{- if and (include "cenodia.demoUsersEnabled" .) .Values.keycloak.initialUser.enabled (has (lower .Values.keycloak.initialUser.username) (list "admin" "user")) -}}
{{- fail (printf "keycloak.initialUser.username=%s is also the name of a demo account (local.demoUsers creates admin and user), and Keycloak cannot import two users with one name. Choose another initial user name or turn local.demoUsers.enabled off." .Values.keycloak.initialUser.username) -}}
{{- end -}}
{{/*
Local mode stays on the workstation: a development gateway is reached through kubectl port-forward and the
edge proxy only, never through a load balancer, a node port, an Ingress or an HTTPRoute.
*/}}
{{- if include "cenodia.isLocal" . -}}
{{- $exposed := list -}}
{{- if ne .Values.gateway.service.type "ClusterIP" }}{{ $exposed = append $exposed (printf "gateway.service.type=%s" .Values.gateway.service.type) }}{{ end -}}
{{- if ne .Values.dashboard.service.type "ClusterIP" }}{{ $exposed = append $exposed (printf "dashboard.service.type=%s" .Values.dashboard.service.type) }}{{ end -}}
{{- if .Values.ingress.enabled }}{{ $exposed = append $exposed "ingress.enabled" }}{{ end -}}
{{- if .Values.httpRoute.enabled }}{{ $exposed = append $exposed "httpRoute.enabled" }}{{ end -}}
{{- if $exposed -}}
{{- fail (printf "Local mode (host %s) is for this workstation: it runs a development gateway over plain http and is reached through kubectl port-forward only, so %s is refused. To expose cenodia, set host to your licensed domain (https, production settings) and enable ingress or httpRoute, see the README, \"Production install\"." $host (join ", " $exposed)) -}}
{{- end -}}
{{- end -}}
{{/* Keycloak shares the dashboard's origin in local mode only; on a real host it has its own host name (Ingress and HTTPRoute route by host name, whatever the port). */}}
{{- if and .Values.keycloak.enabled (not (include "cenodia.isLocal" .)) (eq (lower (include "cenodia.keycloakHost" .)) (lower $host)) -}}
{{- fail (printf "Keycloak must not share the dashboard's origin (%s) on a real host: set keycloak.host (or keycloak.publicUrl) to its own name." (include "cenodia.publicUrl" .)) -}}
{{- end -}}
{{- if include "cenodia.keycloakSameOrigin" . -}}
{{- if .Values.keycloak.exposeAdminConsole -}}
{{- fail "keycloak.exposeAdminConsole needs Keycloak on its own host (keycloak.host): on the dashboard's origin only /realms and /resources can reach Keycloak. Use the port-forward to the admin console instead." -}}
{{- end -}}
{{- end -}}
{{- if and .Values.keycloak.enabled (not (include "cenodia.isLocal" .)) (include "cenodia.isLocalHost" (include "cenodia.keycloakHost" .)) -}}
{{- fail (printf "keycloak.host %s is a local name (localhost or *.localhost), but %s is a real host: Keycloak needs its own real host name there, served over https." (include "cenodia.keycloakHost" .) $host) -}}
{{- end -}}
{{/* ENVIRONMENT set directly through gateway.env or gateway.extraEnv follows the same rule as gateway.environment. */}}
{{- $envOverrides := list -}}
{{- if hasKey .Values.gateway.env "ENVIRONMENT" }}{{ $envOverrides = append $envOverrides (toString .Values.gateway.env.ENVIRONMENT) }}{{ end -}}
{{- range .Values.gateway.extraEnv }}{{ if and (eq (toString .name) "ENVIRONMENT") (hasKey . "value") }}{{ $envOverrides = append $envOverrides (toString .value) }}{{ end }}{{ end -}}
{{- range $envOverrides -}}
{{- if and (include "cenodia.isDevEnvironment" .) (not (include "cenodia.isLocal" $)) -}}
{{- fail (printf "ENVIRONMENT=%s (set in gateway.env or gateway.extraEnv) is a development environment, allowed only in local mode (host localhost or *.localhost). The host %s is a real host: remove it and leave gateway.environment at auto." . $host) -}}
{{- end -}}
{{- end -}}
{{/* TLS to an external database: the verify modes need the CA bundle, and a URL from a Secret carries its own sslmode. */}}
{{- if not .Values.postgresql.enabled -}}
{{- $db := .Values.externalDatabase -}}
{{- if and (has $db.sslMode (list "verify-ca" "verify-full")) (not $db.sslRootCert.existingSecret) (include "cenodia.dbManaged" .) -}}
{{- fail (printf "externalDatabase.sslRootCert.existingSecret is required with externalDatabase.sslMode=%s: name the Secret that holds your database's CA bundle (key externalDatabase.sslRootCert.key, default ca.crt). For a server certificate from a public CA use sslMode=require, which verifies against the system roots." $db.sslMode) -}}
{{- end -}}
{{- if and $db.sslMode $db.existingSecretUrlKey -}}
{{- fail "externalDatabase.sslMode cannot be added to a DATABASE_URL that comes from a Secret (externalDatabase.existingSecretUrlKey): put sslmode into that URL (for example ?sslmode=verify-full)." -}}
{{- end -}}
{{- $kdb := .Values.keycloak.database -}}
{{- if and .Values.keycloak.enabled (has $kdb.sslMode (list "verify-ca" "verify-full")) (not $kdb.sslRootCert.existingSecret) -}}
{{- fail (printf "keycloak.database.sslRootCert.existingSecret is required with keycloak.database.sslMode=%s: Keycloak verifies its database against that CA bundle." $kdb.sslMode) -}}
{{- end -}}
{{- end -}}
{{/* A CA bundle for Redis only makes sense with rediss://. The URL is known at render time only when it is a literal value (the bundled Valkey, gateway.env or gateway.extraEnv); one from a Secret cannot be checked. */}}
{{- if .Values.externalRedis.sslRootCert.existingSecret -}}
{{- $redisUrl := "" -}}
{{- if .Values.redis.enabled -}}{{- $redisUrl = "redis://" -}}{{- end -}}
{{- if hasKey .Values.gateway.env "REDIS_URL" -}}{{- $redisUrl = toString .Values.gateway.env.REDIS_URL -}}{{- end -}}
{{- range .Values.gateway.extraEnv -}}{{- if and (eq (toString .name) "REDIS_URL") (hasKey . "value") -}}{{- $redisUrl = toString .value -}}{{- end -}}{{- end -}}
{{- if and $redisUrl (not (hasPrefix "rediss://" (lower $redisUrl))) -}}
{{- fail "externalRedis.sslRootCert.existingSecret needs a rediss:// Redis URL, but REDIS_URL is not rediss:// (the bundled redis.enabled cache is plain too). The CA verifies a TLS server: use a rediss:// URL for your managed Redis, or remove externalRedis.sslRootCert." -}}
{{- end -}}
{{- end -}}
{{/* The images are private: without a pull secret every pod ends in ImagePullBackOff. */}}
{{- $pullSecrets := (include "cenodia.imagePullSecrets" . | fromYaml).imagePullSecrets | default list -}}
{{- if and (not $pullSecrets) (hasPrefix "europe-west3-docker.pkg.dev/cenodia/" .Values.image.registry) -}}
{{- fail "No image pull secret is configured, but the images in image.registry are private. Pass the registry credential from the AI Hub with --set-file imageCredentials.dockerconfigjson=cenodia-pull.json, name an existing pull Secret in imagePullSecrets, or point image.registry at a mirror (see the README, \"Registry credentials\")." -}}
{{- end -}}
{{/*
Only against a live cluster (lookup is empty in helm template): the named Secrets must exist. A Secret the
chart creates itself from dockerconfigjson does not exist yet on the first install.
The live-cluster probe is namespaced on purpose: kube-root-ca.crt exists in every namespace, and a
namespace-scoped installer (a RoleBinding to admin or edit, multi-tenant clusters, OpenShift projects) may
read it, while a cluster-wide Namespace lookup is forbidden for them and Helm aborts on that error. In a
namespace that --create-namespace creates during this install the probe is empty and the check skips.
*/}}
{{- if lookup "v1" "ConfigMap" .Release.Namespace "kube-root-ca.crt" -}}
{{- range $pullSecrets -}}
{{- $chartCreates := and $.Values.imageCredentials.dockerconfigjson (eq .name $.Values.imageCredentials.name) -}}
{{- if and (not $chartCreates) (not (lookup "v1" "Secret" $.Release.Namespace .name)) -}}
{{- fail (printf "The image pull secret %q does not exist in namespace %q. Create it first, or pass --set-file imageCredentials.dockerconfigjson=cenodia-pull.json (see the README, \"Registry credentials\"); the pods would end in ImagePullBackOff." .name $.Release.Namespace) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
