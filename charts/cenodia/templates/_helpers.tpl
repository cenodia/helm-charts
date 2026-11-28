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

{{/* Public URLs */}}
{{- define "cenodia.publicUrl" -}}
{{- if .Values.publicUrl -}}
{{- trimSuffix "/" .Values.publicUrl -}}
{{- else -}}
{{- printf "https://%s" (required "host or publicUrl must be set" .Values.host) -}}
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
{{- printf "https://%s" .Values.keycloak.host -}}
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
{{- if and (include "cenodia.isDevEnvironment" .Values.gateway.environment) (not (include "cenodia.isLocalHost" $host)) -}}
{{- fail (printf "gateway.environment=%s is a development environment, allowed only in local mode (host localhost or *.localhost). The host %s is a real host: leave gateway.environment at its default." .Values.gateway.environment $host) -}}
{{- end -}}
{{/* The images are private: without a pull secret every pod ends in ImagePullBackOff. */}}
{{- $pullSecrets := (include "cenodia.imagePullSecrets" . | fromYaml).imagePullSecrets | default list -}}
{{- if and (not $pullSecrets) (hasPrefix "europe-west3-docker.pkg.dev/cenodia/" .Values.image.registry) -}}
{{- fail "No image pull secret is configured, but the images in image.registry are private. Pass the registry credential from the AI Hub with --set-file imageCredentials.dockerconfigjson=cenodia-pull.json, name an existing pull Secret in imagePullSecrets, or point image.registry at a mirror (see the README, \"Registry credentials\")." -}}
{{- end -}}
{{/* Only against a live cluster (lookup is empty in helm template): the named Secrets must exist. A Secret the chart creates itself from dockerconfigjson does not exist yet on the first install. */}}
{{- if lookup "v1" "Namespace" "" "" -}}
{{- range $pullSecrets -}}
{{- $chartCreates := and $.Values.imageCredentials.dockerconfigjson (eq .name $.Values.imageCredentials.name) -}}
{{- if and (not $chartCreates) (not (lookup "v1" "Secret" $.Release.Namespace .name)) -}}
{{- fail (printf "The image pull secret %q does not exist in namespace %q. Create it first, or pass --set-file imageCredentials.dockerconfigjson=cenodia-pull.json (see the README, \"Registry credentials\"); the pods would end in ImagePullBackOff." .name $.Release.Namespace) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
