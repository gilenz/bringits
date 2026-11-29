#!/usr/bin/env bash
# Install the Istio control plane into the current kind cluster and prepare
# the "app" namespace for sidecar injection.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ISTIOCTL="${REPO_ROOT}/bin/istioctl"
NAMESPACE="${NAMESPACE:-app}"

# --- control plane ------------------------------------------------------------
# profile=default installs istiod plus an ingress gateway, and nothing else.
#   - "demo" would add Prometheus/Grafana/Kiali/Jaeger: more to download, more
#     to go wrong live, and none of it required by this exercise.
#   - "minimal" would be istiod only.
# This installs INTO the cluster kubectl currently points at -- there is no
# hosted Istio and nothing leaves the laptop.
echo ">> installing Istio control plane (sidecar mode)"
"${ISTIOCTL}" install --set profile=default -y

# Wait for istiod before creating any workloads. istiod runs the mutating
# admission webhook that injects sidecars; if a pod is created before istiod
# is serving, it comes up WITHOUT a sidecar and silently sits outside the mesh.
echo ">> waiting for istiod to be ready"
kubectl -n istio-system rollout status deployment/istiod --timeout=180s

# --- namespace ----------------------------------------------------------------
# Created here rather than by the Helm chart: Helm stores its release record
# as a Secret in this namespace, so the namespace has to exist first.
echo ">> creating namespace ${NAMESPACE}"
# "create ... --dry-run=client -o yaml | kubectl apply -f -" is the idiom for
# "create it if absent, do nothing if present" -- plain create would error on
# a second run and break idempotency.
kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

# THE label that turns on sidecar mode. istiod watches for it and injects an
# istio-proxy container into every pod created in this namespace from now on.
# Pods that already exist are not touched -- injection happens at admission --
# which is why this runs before `helm install`.
echo ">> labelling namespace ${NAMESPACE} for sidecar injection"
kubectl label namespace "${NAMESPACE}" istio-injection=enabled --overwrite

echo "Istio ready."
