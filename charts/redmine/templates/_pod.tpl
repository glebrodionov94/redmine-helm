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

{{- define "redmine.app" -}}
{{- $c := .root -}}
{{- $v := $c.Values -}}
{{- $ext := include "redmine.extensions" $c | fromJson -}}
{{- $all := concat $ext.plugins $ext.themes -}}
{{- $cfg := $v.configuration -}}
{{- $boot := $v.bootstrap -}}
{{- $role := .role -}}
{{- $web := eq $role "web" -}}
{{- $init := eq $role "bootstrap" -}}
{{ include "redmine.commonPod" $c }}
{{- if not $web }}
restartPolicy: Never
{{- else }}
{{- with $v.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $v.topologySpreadConstraints }}
topologySpreadConstraints:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
initContainers:
  - name: prepare-config
    image: {{ include "redmine.image" $c | quote }}
    imagePullPolicy: {{ $v.image.pullPolicy }}
    {{- include "redmine.security" $c | nindent 4 }}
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
{{- range $group := list "plugins" "themes" }}
{{- range $i, $item := get $ext $group }}
{{- $id := printf "%s-%d" $group $i }}
{{- if eq $item.type "s3" }}
  - name: fetch-{{ $id }}
    image: {{ $v.helpers.aws | quote }}
    workingDir: /tmp
    {{- include "redmine.security" $c | nindent 4 }}
    command: ["aws"]
    args: ["s3", "cp", {{ $item.url | quote }}, "/incoming/{{ $id }}", "--only-show-errors"]
    env:
      {{- include "redmine.awsEnv" $v.extensions.s3 | nindent 6 }}
      {{- if $cfg.customCAConfigMap }}
      - {name: AWS_CA_BUNDLE, value: /work/ca.pem}
      {{- end }}
    envFrom:
      - secretRef: {name: {{ $item.existingSecret | quote }}}
    volumeMounts:
      - {name: incoming, mountPath: /incoming}
      {{- if $cfg.customCAConfigMap }}
      - {name: work, mountPath: /work, readOnly: true}
      {{- end }}
{{- else if eq $item.type "oci" }}
  - name: fetch-{{ $id }}
    image: {{ $v.helpers.oras | quote }}
    {{- include "redmine.security" $c | nindent 4 }}
    command: ["/bin/oras"]
    args:
      - blob
      - fetch
      - --output
      - /incoming/{{ $id }}
      {{- if $item.existingSecret }}
      - --registry-config
      - /auth/.dockerconfigjson
      {{- end }}
      {{- if $cfg.customCAConfigMap }}
      - --ca-file
      - /work/ca.pem
      {{- end }}
      - {{ printf "%s@sha256:%s" (trimPrefix "oci://" $item.url) $item.sha256 | quote }}
    volumeMounts:
      - {name: incoming, mountPath: /incoming}
      {{- if $item.existingSecret }}
      - {name: auth-{{ $id }}, mountPath: /auth, readOnly: true}
      {{- end }}
      {{- if $cfg.customCAConfigMap }}
      - {name: work, mountPath: /work, readOnly: true}
      {{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- if $all }}
  - name: prepare-extensions
    image: {{ $v.helpers.python | quote }}
    {{- include "redmine.security" $c | nindent 4 }}
    command: ["python3", "-c"]
    args:
      - |
        {{- $c.Files.Get "files/extensions.py" | nindent 8 }}
    env:
      - name: EXTENSION_SPEC
        value: {{ $ext | toJson | quote }}
      - {name: HOME, value: /tmp}
      {{- if $cfg.customCAConfigMap }}
      - {name: SSL_CERT_FILE, value: /work/ca.pem}
      - {name: GIT_SSL_CAINFO, value: /work/ca.pem}
      {{- end }}
    volumeMounts:
      - {name: work, mountPath: /work}
      - {name: incoming, mountPath: /incoming, readOnly: true}
      {{- range $group := list "plugins" "themes" }}
      {{- range $i, $item := get $ext $group }}
      {{- if and $item.existingSecret (has $item.type (list "git" "archive" "tarball")) }}
      - {name: auth-{{ $group }}-{{ $i }}, mountPath: /keys/{{ $group }}-{{ $i }}, readOnly: true}
      {{- end }}
      {{- end }}
      {{- end }}
{{- end }}
containers:
  - name: {{ if $web }}redmine{{ else }}{{ $role }}{{ end }}
    image: {{ include "redmine.image" $c | quote }}
    imagePullPolicy: {{ $v.image.pullPolicy }}
    {{- include "redmine.security" $c | nindent 4 }}
    resources:
      {{- toYaml $v.resources | nindent 6 }}
    {{- if $web }}
    ports:
      - {name: http, containerPort: 3000}
    startupProbe:
      httpGet: {path: /login, port: http}
      {{- toYaml $v.probes.startup | nindent 6 }}
    readinessProbe:
      httpGet: {path: /login, port: http}
      {{- toYaml $v.probes.readiness | nindent 6 }}
    livenessProbe:
      tcpSocket: {port: http}
      {{- toYaml $v.probes.liveness | nindent 6 }}
    {{- else if eq $role "migrate" }}
    args:
      - rake
      - db:migrate
      {{- if $v.database.migrations.plugins }}
      - redmine:plugins:migrate
      {{- end }}
    {{- else if $init }}
    args:
      - rails
      - runner
      - |
        {{- $c.Files.Get "files/bootstrap.rb" | nindent 8 }}
    {{- else if eq $role "imap" }}
    args: ["rake", "redmine:email:receive_imap"]
    {{- else if eq $role "scm" }}
    args: ["rake", "redmine:fetch_changesets"]
    {{- end }}
    env:
      - {name: REDMINE_NO_DB_MIGRATE, value: "1"}
      - {name: RAILS_ENV, value: production}
      - {name: RAILS_LOG_TO_STDOUT, value: "true"}
      {{- include "redmine.secretEnv" (dict "env" "REDMINE_DB_PASSWORD" "secret" $v.secrets.existingSecret "key" $v.secrets.databasePasswordKey) | nindent 6 }}
      {{- include "redmine.secretEnv" (dict "env" "SECRET_KEY_BASE" "secret" $v.secrets.existingSecret "key" $v.secrets.secretKeyBaseKey) | nindent 6 }}
      {{- if $v.smtp.enabled }}
      {{- include "redmine.secretEnv" (dict "env" "SMTP_USERNAME" "secret" $v.smtp.existingSecret "key" "username") | nindent 6 }}
      {{- include "redmine.secretEnv" (dict "env" "SMTP_PASSWORD" "secret" $v.smtp.existingSecret "key" "password") | nindent 6 }}
      {{- end }}
      {{- if $cfg.customCAConfigMap }}
      - {name: SSL_CERT_FILE, value: /opt/trust/ca.pem}
      - {name: BUNDLE_SSL_CA_CERT, value: /opt/trust/ca.pem}
      - {name: PGSSLROOTCERT, value: /opt/trust/ca.pem}
      - {name: GIT_SSL_CAINFO, value: /opt/trust/ca.pem}
      {{- end }}
      {{- if $v.gems.lockConfigMap }}
      - {name: BUNDLE_FROZEN, value: "true"}
      {{- end }}
      {{- with $v.gems.mirror }}
      - {name: BUNDLE_APP_CONFIG, value: /opt/bundler}
      {{- end }}
      {{- with $cfg.extraEnv }}
      {{- toYaml . | nindent 6 }}
      {{- end }}
      {{- if $init }}
      {{- $spec := pick $boot "mode" "initializeAdmin" "settings" "pluginSettings" }}
      {{- if $boot.initializeAdmin }}
      {{- include "redmine.secretEnv" (dict "env" "ADMIN_PASSWORD" "secret" $v.secrets.existingSecret "key" $v.secrets.adminPasswordKey) | nindent 6 }}
      {{- end }}
      {{- if $boot.pluginSettingsSecret }}
      {{- include "redmine.secretEnv" (dict "env" "PLUGIN_SECRETS" "secret" $boot.pluginSettingsSecret "key" "plugins.json") | nindent 6 }}
      {{- end }}
      {{- if $v.ldap.enabled }}
      {{- $_ := set $spec "ldap" $v.ldap }}
      {{- include "redmine.secretEnv" (dict "env" "LDAP_BIND_DN" "secret" $v.ldap.existingSecret "key" "bindDN") | nindent 6 }}
      {{- include "redmine.secretEnv" (dict "env" "LDAP_PASSWORD" "secret" $v.ldap.existingSecret "key" "password") | nindent 6 }}
      {{- end }}
      {{- if $v.oidc.enabled }}
      {{- $_ := set $spec "oidc" (pick $v.oidc "clientID" "issuer" "label") }}
      {{- include "redmine.secretEnv" (dict "env" "OIDC_SECRET" "secret" $v.oidc.existingSecret "key" "client-secret") | nindent 6 }}
      {{- end }}
      - name: BOOTSTRAP_SPEC
        value: {{ $spec | toJson | quote }}
      {{- else if eq $role "imap" }}
      {{- $m := $v.maintenance.imap }}
      - {name: host, value: {{ $m.host | quote }}}
      - {name: port, value: {{ $m.port | quote }}}
      - {name: ssl, value: "1"}
      - {name: folder, value: {{ $m.folder | quote }}}
      {{- with $m.project }}
      - {name: project, value: {{ . | quote }}}
      {{- end }}
      {{- include "redmine.secretEnv" (dict "env" "username" "secret" $m.existingSecret "key" "username") | nindent 6 }}
      {{- include "redmine.secretEnv" (dict "env" "password" "secret" $m.existingSecret "key" "password") | nindent 6 }}
      {{- end }}
    volumeMounts:
      - {name: work, mountPath: /usr/src/redmine/config/database.yml, subPath: database.yml, readOnly: true}
      {{- if or $web (eq $role "imap") }}
      - {name: attachments, mountPath: /usr/src/redmine/files}
      {{- end }}
      {{- if $cfg.customCAConfigMap }}
      - {name: work, mountPath: /opt/trust/ca.pem, subPath: ca.pem, readOnly: true}
      {{- end }}
      {{- if or $cfg.existingConfigMap $cfg.existingSecret }}
      - {name: configuration, mountPath: /usr/src/redmine/config/configuration.yml, subPath: configuration.yml, readOnly: true}
      {{- else if $v.smtp.enabled }}
      - {name: work, mountPath: /usr/src/redmine/config/configuration.yml, subPath: configuration.yml, readOnly: true}
      {{- end }}
      {{- if $ext.plugins }}
      - {name: work, mountPath: /usr/src/redmine/plugins, subPath: plugins, readOnly: true}
      {{- end }}
      {{- if $ext.themes }}
      - {name: work, mountPath: /usr/src/redmine/themes, subPath: themes, readOnly: true}
      {{- end }}
      {{- if $v.gems.mirror }}
      - {name: work, mountPath: /opt/bundler/config, subPath: bundler-config, readOnly: true}
      {{- end }}
      {{- if $v.gems.extra }}
      - {name: work, mountPath: /usr/src/redmine/Gemfile.local, subPath: Gemfile.local, readOnly: true}
      {{- end }}
      {{- if $v.gems.lockConfigMap }}
      - {name: work, mountPath: /usr/src/redmine/Gemfile.lock, subPath: Gemfile.lock, readOnly: true}
      {{- end }}
{{- if and $web $v.monitoring.enabled }}
  - name: metrics
    image: {{ $v.helpers.metrics | quote }}
    {{- include "redmine.security" $c | nindent 4 }}
    command: ["python3", "-c"]
    args:
      - |
        {{- $c.Files.Get "files/metrics.py" | nindent 8 }}
    ports:
      - {name: metrics, containerPort: 9394}
    resources:
      requests: {cpu: 10m, memory: 32Mi}
      limits: {memory: 128Mi}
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
