{{- define "redmine.dbTemplate" -}}
production:
  adapter: {{ get (dict "postgresql" "postgresql" "mysql" "mysql2" "sqlserver" "sqlserver") .Values.database.type }}
  host: {{ .Values.database.host | toJson }}
  port: {{ include "redmine.port" . }}
  database: {{ .Values.database.name | toJson }}
  username: {{ .Values.database.username | toJson }}
  password: <%= ENV.fetch("REDMINE_DB_PASSWORD").to_json %>
  pool: {{ .Values.database.pool }}
  {{- with .Values.database.encoding }}
  encoding: {{ . | toJson }}
  {{- end }}
  {{- with .Values.database.sslMode }}
  sslmode: {{ . | quote }}
  {{- end }}
{{- end -}}

{{- define "redmine.smtpTemplate" -}}
production:
  email_delivery:
    delivery_method: :smtp
    smtp_settings:
      address: {{ .Values.smtp.host | toJson }}
      port: {{ .Values.smtp.port }}
      domain: {{ .Values.smtp.domain | toJson }}
      authentication: :{{ .Values.smtp.authentication }}
      enable_starttls: true
      enable_starttls_auto: false
      openssl_verify_mode: peer
      user_name: <%= ENV.fetch("SMTP_USERNAME").to_json %>
      password: <%= ENV.fetch("SMTP_PASSWORD").to_json %>
{{- end -}}

{{- define "redmine.awsEnv" -}}
- {name: HOME, value: /tmp}
- {name: AWS_EC2_METADATA_DISABLED, value: "true"}
- {name: AWS_DEFAULT_REGION, value: {{ .region | quote }}}
{{- with .endpoint }}
- {name: AWS_ENDPOINT_URL, value: {{ . | quote }}}
{{- end }}
{{- end -}}

{{- define "redmine.prepareConfig" -}}
{{- $c := . -}}
{{- $v := .Values -}}
{{- $cfg := $v.configuration }}
  - name: prepare-config
    image: {{ include "redmine.image" $c | quote }}
    {{- include "redmine.helper" (dict "root" $c "budget" "config") | nindent 4 }}
    command: ["ruby", "-rjson", "-e"]
    args:
      - |
        {{- $c.Files.Get "files/prepare.rb" | nindent 8 }}
    env:
      - name: PREPARE_SPEC
        value: {{ dict "gems" $v.gems.extra "mirror" $v.gems.mirror "customCA" (not (empty $cfg.customCAConfigMap)) "lock" (not (empty $v.gems.lockConfigMap)) | toJson | quote }}
      - name: DATABASE_TEMPLATE
        value: |
          {{- include "redmine.dbTemplate" $c | nindent 10 }}
      {{- if $v.smtp.enabled }}
      - name: SMTP_TEMPLATE
        value: |
          {{- include "redmine.smtpTemplate" $c | nindent 10 }}
      {{- end }}
    volumeMounts:
      - {name: work, mountPath: /work}
      {{- if $cfg.customCAConfigMap }}
      - {name: ca, mountPath: /cert, readOnly: true}
      {{- end }}
      {{- if $v.gems.lockConfigMap }}
      - {name: lock, mountPath: /lock, readOnly: true}
      {{- end }}
{{- end -}}
