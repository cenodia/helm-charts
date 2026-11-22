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
{{- $tag := default .root.Chart.AppVersion .image.tag -}}
{{- if .image.digest -}}
{{- printf "%s/%s:%s@%s" $registry .image.repository $tag .image.digest -}}
{{- else -}}
{{- printf "%s/%s:%s" $registry .image.repository $tag -}}
{{- end -}}
{{- end -}}

{{/* Pull secrets: an existing secret wins, then the chart-created one, then the plain list. */}}
{{- define "cenodia.imagePullSecrets" -}}
{{- $ps := .Values.registry.pullSecret -}}
{{- if $ps.existingSecret }}
imagePullSecrets:
  - name: {{ $ps.existingSecret }}
{{- else if $ps.dockerconfigjson }}
imagePullSecrets:
  - name: {{ $ps.name }}
{{- else if .Values.imagePullSecrets }}
imagePullSecrets:
{{- toYaml .Values.imagePullSecrets | nindent 2 }}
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

{{- define "cenodia.keycloakPublicUrl" -}}
{{- if .Values.keycloak.publicUrl -}}
{{- trimSuffix "/" .Values.keycloak.publicUrl -}}
{{- else -}}
{{- printf "https://%s" (required "keycloak.host or keycloak.publicUrl must be set" .Values.keycloak.host) -}}
{{- end -}}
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
