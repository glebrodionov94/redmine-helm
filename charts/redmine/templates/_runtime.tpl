{{- define "redmine.runtime" -}}
{{- $c := .root -}}
{{- $v := $c.Values -}}
{{- $ext := .ext -}}
{{- $cfg := $v.configuration -}}
{{- $boot := $v.bootstrap -}}
{{- $role := .role -}}
{{- $web := eq $role "web" -}}
{{- $init := eq $role "bootstrap" }}
  - name: {{ if $web }}redmine{{ else }}{{ $role }}{{ end }}
    image: {{ include "redmine.image" $c | quote }}
    imagePullPolicy: {{ $v.image.pullPolicy }}
    {{- include "redmine.security" $c | nindent 4 }}
    resources:
      {{- toYaml $v.resources | nindent 6 }}
    {{- if $web }}
    {{- if gt (int $v.rollout.drainSeconds) 0 }}
    lifecycle:
      preStop:
        exec:
          command: ["sleep", {{ $v.rollout.drainSeconds | quote }}]
    {{- end }}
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
{{- end -}}
