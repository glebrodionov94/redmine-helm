{{- define "redmine.prepareExtensions" -}}
{{- $c := .root -}}
{{- $v := $c.Values -}}
{{- $cfg := $v.configuration -}}
{{- $ext := .ext -}}
{{- range $group := list "plugins" "themes" }}
{{- range $i, $item := get $ext $group }}
{{- $id := printf "%s-%d" $group $i }}
{{- if eq $item.type "s3" }}
  - name: fetch-{{ $id }}
    image: {{ $v.helpers.aws | quote }}
    workingDir: /tmp
    {{- include "redmine.helper" (dict "root" $c "budget" "transfer") | nindent 4 }}
    command: ["aws"]
    args: ["s3", "cp", {{ $item.url | quote }}, "/incoming/{{ $id }}", "--only-show-errors"]
    env:
      {{- include "redmine.awsEnv" $v.extensions.s3 | nindent 6 }}
      {{- if $cfg.customCAConfigMap }}
      - {name: AWS_CA_BUNDLE, value: /work/ca.pem}
      {{- end }}
      {{- include "redmine.awsCredentials" $item.existingSecret | nindent 6 }}
    volumeMounts:
      - {name: scratch, mountPath: /tmp}
      - {name: incoming, mountPath: /incoming}
      {{- if $cfg.customCAConfigMap }}
      - {name: work, mountPath: /work, readOnly: true}
      {{- end }}
{{- else if eq $item.type "oci" }}
  - name: fetch-{{ $id }}
    image: {{ $v.helpers.oras | quote }}
    {{- include "redmine.helper" (dict "root" $c "budget" "transfer") | nindent 4 }}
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
      - {name: scratch, mountPath: /tmp}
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
  - name: prepare-extensions
    image: {{ $v.helpers.python | quote }}
    {{- include "redmine.helper" (dict "root" $c "budget" "extensions") | nindent 4 }}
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
      - {name: scratch, mountPath: /tmp}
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
