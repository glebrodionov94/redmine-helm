{{/* Web, migration, bootstrap and maintenance pods share the same inputs.
     Hooks must work before release resources exist. */}}
{{- define "redmine.app" -}}
{{- $c := .root -}}
{{- $v := $c.Values -}}
{{- $ext := include "redmine.extensions" $c | fromJson -}}
{{- $all := concat $ext.plugins $ext.themes -}}
{{- $cfg := $v.configuration -}}
{{- $role := .role -}}
{{- $web := eq $role "web" -}}
{{ include "redmine.commonPod" $c }}
{{- if not $web }}
restartPolicy: Never
{{- else }}
terminationGracePeriodSeconds: {{ $v.rollout.terminationGracePeriodSeconds }}
{{- with $v.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- if $v.spreadAcrossNodes }}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        {{- include "redmine.selectorLabels" $c | nindent 8 }}
{{- else if $v.topologySpreadConstraints }}
topologySpreadConstraints:
  {{- toYaml $v.topologySpreadConstraints | nindent 2 }}
{{- end }}
{{- end }}
initContainers:
{{- include "redmine.prepareConfig" $c }}
{{- if $all }}
{{- include "redmine.prepareExtensions" (dict "root" $c "ext" $ext) }}
{{- end }}
containers:
{{- include "redmine.runtime" (dict "root" $c "ext" $ext "role" $role) }}
{{- if and $web $v.monitoring.enabled }}
  - name: metrics
    image: {{ $v.helpers.metrics | quote }}
    {{- include "redmine.helper" (dict "root" $c "budget" "metrics") | nindent 4 }}
    command: ["python3", "-c"]
    args:
      - |
        {{- $c.Files.Get "files/metrics.py" | nindent 8 }}
    ports:
      - {name: metrics, containerPort: 9394}
{{- end }}
volumes:
  - name: work
    emptyDir: {sizeLimit: {{ $v.extensions.storageLimit | quote }}}
  {{- if or $web (eq $role "imap") }}
  - name: attachments
    {{- if $v.persistence.enabled }}
    persistentVolumeClaim: {claimName: {{ include "redmine.claim" $c | quote }}}
    {{- else }}
    emptyDir: {}
    {{- end }}
  {{- end }}
  {{- if $all }}
  - name: scratch
    emptyDir: {sizeLimit: "128Mi"}
  - name: incoming
    emptyDir: {sizeLimit: {{ $v.extensions.storageLimit | quote }}}
  {{- end }}
  {{- range $group := list "plugins" "themes" }}
  {{- range $i, $item := get $ext $group }}
  {{- if and $item.existingSecret (ne $item.type "s3") }}
  - name: auth-{{ $group }}-{{ $i }}
    secret: {secretName: {{ $item.existingSecret | quote }}, defaultMode: 288}
  {{- end }}
  {{- end }}
  {{- end }}
  {{- if $cfg.customCAConfigMap }}
  - name: ca
    configMap: {name: {{ $cfg.customCAConfigMap | quote }}}
  {{- end }}
  {{- if $v.gems.lockConfigMap }}
  - name: lock
    configMap: {name: {{ $v.gems.lockConfigMap | quote }}}
  {{- end }}
  {{- if $cfg.existingConfigMap }}
  - name: configuration
    configMap: {name: {{ $cfg.existingConfigMap | quote }}}
  {{- else if $cfg.existingSecret }}
  - name: configuration
    secret: {secretName: {{ $cfg.existingSecret | quote }}}
  {{- end }}
{{- end -}}
