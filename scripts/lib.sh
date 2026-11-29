#!/usr/bin/env bash
# Shared helpers. Sourced by smoke.sh and traffic-split.sh, never run directly.

NAMESPACE="${NAMESPACE:-app}"
CURL_POD="${CURL_POD:-curl-client}"
# Pinned by digest-less tag but a fixed minor: curlimages/curl is tiny (~5MB)
# and is the conventional choice for this job.
CURL_IMAGE="${CURL_IMAGE:-curlimages/curl:8.11.1}"

# Create (once) a long-lived pod INSIDE the mesh that we can exec curl in.
#
# Why a pod and not curl from the laptop: this pod is created in the labelled
# namespace, so it gets an istio-proxy sidecar. Its outbound requests pass
# through that sidecar, which is what applies the VirtualService 90/10 rule
# and speaks mTLS to the server side. A curl from your host has no sidecar,
# so it bypasses the rule entirely and would show roughly 50/50.
ensure_curl_pod() {
  if ! kubectl -n "${NAMESPACE}" get pod "${CURL_POD}" >/dev/null 2>&1; then
    echo ">> starting in-mesh client pod ${CURL_POD}"
    # sleep infinity: keep the container alive so we can exec into it
    # repeatedly. Without a long-running command it would exit immediately
    # and Kubernetes would mark it Completed.
    kubectl -n "${NAMESPACE}" run "${CURL_POD}" \
      --image="${CURL_IMAGE}" \
      --restart=Never \
      --command -- sleep infinity >/dev/null
  fi
  # Waits for the Ready condition, which for an injected pod means BOTH
  # containers (curl + istio-proxy) are up.
  kubectl -n "${NAMESPACE}" wait --for=condition=Ready "pod/${CURL_POD}" --timeout=120s >/dev/null
}

# Run curl inside that pod.
#   -c "${CURL_POD}": target the app container explicitly. Without it kubectl
#     picks the first container, and in an injected pod that may be istio-proxy.
#   -s: no progress meter.  --max-time 5: never hang the script.
incluster_curl() {
  kubectl -n "${NAMESPACE}" exec "${CURL_POD}" -c "${CURL_POD}" -- \
    curl -s --max-time 5 "$@"
}

# Send N requests to http://<service>:<port>/ from inside the mesh and echo one
# version string per line.
#
# One `kubectl exec` for the whole loop, not one per request: each exec opens a
# websocket to the API server and costs ~100ms, so 100 of them would take ~30s.
# Looping inside the pod keeps it to about a second.
#
# The loop body is plain `sh` -- curlimages/curl has no bash.
send_requests() {
  local count="$1" service="$2" port="$3"
  kubectl -n "${NAMESPACE}" exec "${CURL_POD}" -c "${CURL_POD}" -- \
    sh -c "i=0; while [ \$i -lt ${count} ]; do curl -s --max-time 5 http://${service}:${port}/; i=\$((i+1)); done"
}
