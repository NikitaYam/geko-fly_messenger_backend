{{- define "messenger.fullname" -}}
{{- .Release.Name -}}
{{- end -}}

{{- define "messenger.backendServiceName" -}}
{{- include "messenger.fullname" . -}}-backend
{{- end -}}

{{- define "messenger.backendPvcName" -}}
{{- include "messenger.fullname" . -}}-backend-storage
{{- end -}}

{{- define "messenger.postgresServiceName" -}}
{{- include "messenger.fullname" . -}}-postgres
{{- end -}}

{{- define "messenger.postgresHeadlessName" -}}
{{- include "messenger.fullname" . -}}-headless
{{- end -}}

{{- define "messenger.nginxConfigName" -}}
{{- include "messenger.fullname" . -}}-nginx-config
{{- end -}}

{{- define "messenger.selectorLabels" -}}
app.kubernetes.io/name: {{ .root.Chart.Name | quote }}
app.kubernetes.io/instance: {{ .root.Release.Name | quote }}
app.kubernetes.io/component: {{ .component | quote }}
{{- end -}}

{{- define "messenger.labels" -}}
{{ include "messenger.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .root.Release.Service | quote }}
{{- end -}}
