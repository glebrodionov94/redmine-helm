{{- define "redmine.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- define "redmine.fullname" -}}
{{- default (printf "%s-%s" .Release.Name (include "redmine.name" .)) .Values.fullnameOverride | trunc 44 | trimSuffix "-" -}}
{{- end -}}
{{- define "redmine.identity" -}}
app.kubernetes.io/name: {{ include "redmine.name" . | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}
{{- define "redmine.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | quote }}
{{ include "redmine.identity" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}
{{- define "redmine.componentSelector" -}}
{{ include "redmine.identity" .root }}
app.kubernetes.io/component: {{ .component | quote }}
{{- end -}}
{{- define "redmine.selectorLabels" -}}
{{- include "redmine.componentSelector" (dict "root" . "component" "web") }}
{{- end -}}
{{- define "redmine.image" -}}
{{- if .Values.image.digest -}}
{{ .Values.image.repository }}@{{ .Values.image.digest }}
{{- else -}}
{{ .Values.image.repository }}:{{ .Values.image.tag }}
{{- end -}}
{{- end -}}
{{- define "redmine.port" -}}
{{- default (get (dict "postgresql" 5432 "mysql" 3306 "sqlserver" 1433) .Values.database.type) .Values.database.port -}}
{{- end -}}
{{- define "redmine.extensions" -}}
{{- $plugins := .Values.extensions.plugins -}}
{{- if .Values.oidc.enabled -}}
{{- $plugins = append $plugins .Values.oidc.plugin -}}
{{- end -}}
{{- dict "plugins" $plugins "themes" .Values.extensions.themes "limit" .Values.extensions.maxBytes | toJson -}}
{{- end -}}
{{- define "redmine.commonPod" -}}
{{- with .Values.serviceAccountName }}
serviceAccountName: {{ . | quote }}
{{- end }}
automountServiceAccountToken: false
enableServiceLinks: false
securityContext:
  {{- toYaml .Values.podSecurityContext | nindent 2 }}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}
{{- define "redmine.security" -}}
securityContext:
  {{- toYaml .Values.securityContext | nindent 2 }}
{{- end -}}
{{/* The Redmine entrypoint runs Bundler and needs write access. Limit read-only
     roots to the helpers, which bypass the application entrypoint. */}}
{{- define "redmine.helper" -}}
imagePullPolicy: {{ .root.Values.image.pullPolicy }}
securityContext:
  {{- toYaml (mergeOverwrite (deepCopy .root.Values.securityContext) (dict "readOnlyRootFilesystem" true)) | nindent 2 }}
resources:
  {{- toYaml (index .root.Values.helperResources .budget) | nindent 2 }}
{{- end -}}
{{- define "redmine.secretEnv" -}}
- name: {{ .env }}
  valueFrom:
    secretKeyRef:
      name: {{ .secret | quote }}
      key: {{ .key | quote }}
{{- end -}}
{{- define "redmine.claim" -}}
{{- default (include "redmine.fullname" .) .Values.persistence.existingClaim -}}
{{- end -}}

{{- define "redmine.awsCredentials" -}}
{{- range $key := list "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "AWS_SESSION_TOKEN" }}
- name: {{ $key }}
  valueFrom:
    secretKeyRef:
      name: {{ $ | quote }}
      key: {{ $key }}
      optional: {{ eq $key "AWS_SESSION_TOKEN" }}
{{- end }}
{{- end -}}
