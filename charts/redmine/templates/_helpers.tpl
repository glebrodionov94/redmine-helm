{{- define "redmine.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- define "redmine.fullname" -}}
{{- default (printf "%s-%s" .Release.Name (include "redmine.name" .)) .Values.fullnameOverride | trunc 44 | trimSuffix "-" -}}
{{- end -}}
{{- define "redmine.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ include "redmine.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}
{{- define "redmine.selectorLabels" -}}
app.kubernetes.io/name: {{ include "redmine.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: web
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
