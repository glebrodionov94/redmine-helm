{{- define "redmine.backupPod" -}}
{{- $v := .Values -}}
{{- $b := $v.backup -}}
{{- $r := $v.restore -}}
{{- $restore := $r.enabled -}}
{{- $db := $v.database -}}
{{ include "redmine.commonPod" . }}
restartPolicy: Never
{{ if $restore }}initContainers{{ else }}containers{{ end }}:
  - name: {{ ternary "download" "upload" $restore }}
    image: {{ $v.helpers.aws | quote }}
    workingDir: /tmp
    {{- include "redmine.helper" (dict "root" . "budget" "transfer") | nindent 4 }}
    command: ["/bin/sh", "-ec"]
    args:
      - |
        {{- .Files.Get (ternary "files/download.sh" "files/upload.sh" $restore) | nindent 8 }}
    env:
      {{- include "redmine.awsEnv" $b | nindent 6 }}
      - name: S3_ROOT
        value: {{ printf "s3://%s/%s" $b.bucket $b.prefix | quote }}
      {{- if $restore }}
      - {name: SNAPSHOT, value: {{ $r.snapshot | quote }}}
      {{- end }}
      {{- if $v.configuration.customCAConfigMap }}
      - {name: AWS_CA_BUNDLE, value: /cert/ca.crt}
      {{- end }}
      {{- include "redmine.awsCredentials" $b.existingSecret | nindent 6 }}
    volumeMounts:
      - {name: scratch, mountPath: /tmp}
      - {name: stage, mountPath: /stage}
      {{- if $v.configuration.customCAConfigMap }}
      - {name: ca, mountPath: /cert, readOnly: true}
      {{- end }}
{{ if $restore }}containers{{ else }}initContainers{{ end }}:
  - name: {{ ternary "restore" "dump" $restore }}
    image: {{ $v.helpers.postgres | quote }}
    {{- include "redmine.helper" (dict "root" . "budget" "postgres") | nindent 4 }}
    command: ["/bin/sh", "-ec"]
    args:
      - |
        {{- .Files.Get (ternary "files/restore.sh" "files/dump.sh" $restore) | nindent 8 }}
    env:
      - {name: HOME, value: /tmp}
      - {name: PGHOST, value: {{ ternary $r.targetHost $db.host $restore | quote }}}
      - {name: PGPORT, value: {{ ternary ($r.targetPort | toString) (include "redmine.port" .) $restore | quote }}}
      - {name: PGUSER, value: {{ ternary $r.targetUsername $db.username $restore | quote }}}
      - {name: PGDATABASE, value: {{ ternary $r.targetDatabase $db.name $restore | quote }}}
      - {name: PGCONNECT_TIMEOUT, value: "30"}
      {{- with $db.sslMode }}
      - {name: PGSSLMODE, value: {{ . | quote }}}
      {{- end }}
      {{- if $v.configuration.customCAConfigMap }}
      - {name: PGSSLROOTCERT, value: /cert/ca.crt}
      {{- end }}
      {{- include "redmine.secretEnv" (dict "env" "PGPASSWORD" "secret" (ternary $r.targetSecret $v.secrets.existingSecret $restore) "key" (ternary "database-password" $v.secrets.databasePasswordKey $restore)) | nindent 6 }}
    volumeMounts:
      - {name: scratch, mountPath: /tmp}
      - {name: stage, mountPath: /stage}
      - {name: attachments, mountPath: /files, readOnly: {{ not $restore }}}
      {{- if $v.configuration.customCAConfigMap }}
      - {name: ca, mountPath: /cert, readOnly: true}
      {{- end }}
volumes:
  - name: scratch
    emptyDir: {sizeLimit: "128Mi"}
  - name: stage
    emptyDir: {sizeLimit: {{ $b.scratchSize | quote }}}
  - name: attachments
    persistentVolumeClaim:
      claimName: {{ ternary $r.targetClaim (include "redmine.claim" .) $restore | quote }}
      readOnly: {{ not $restore }}
  {{- if $v.configuration.customCAConfigMap }}
  - name: ca
    configMap: {name: {{ $v.configuration.customCAConfigMap | quote }}}
  {{- end }}
{{- end -}}
