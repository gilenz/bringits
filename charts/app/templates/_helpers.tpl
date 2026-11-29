{{/*
Labels applied to every object in this chart.

app.kubernetes.io/* are the Kubernetes "recommended labels" -- a convention
so that any tool can identify what an object belongs to. They are metadata
only; nothing routes on them here.
*/}}
{{- define "app.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end }}

{{/*
Selector labels: the subset that actually matches pods.

These must be stable forever. A Deployment's spec.selector is immutable --
changing it means deleting and recreating the Deployment -- which is exactly
why the volatile labels above (chart version, release name) are kept out.
*/}}
{{- define "app.selectorLabels" -}}
app: {{ .Values.service.name }}
{{- end }}
