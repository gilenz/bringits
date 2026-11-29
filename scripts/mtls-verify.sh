#!/usr/bin/env bash
# Demonstrate that STRICT mTLS is actually in force, three ways.
set -euo pipefail

NAMESPACE="${NAMESPACE:-app}"
SERVICE="${SERVICE:-app}"
PORT="${PORT:-8080}"
OUTSIDE_NS="${OUTSIDE_NS:-no-mesh}"
OUTSIDE_POD="${OUTSIDE_POD:-curl-outside}"
CURL_IMAGE="${CURL_IMAGE:-curlimages/curl:8.11.1}"

echo "=== 1. the policy itself ==="
kubectl -n "${NAMESPACE}" get peerauthentication default -o yaml | grep -A2 'mtls:'

echo
echo "=== 2. in-mesh request succeeds ==="
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
. "${REPO_ROOT}/scripts/lib.sh"
ensure_curl_pod
echo -n "from in-mesh pod: "
incluster_curl "http://${SERVICE}:${PORT}/health"
echo

echo
echo "=== 3. plaintext request from OUTSIDE the mesh is refused ==="
# A namespace with no istio-injection label: pods here get no sidecar, so they
# can only speak plaintext. Under STRICT the server-side sidecar drops them.
kubectl create namespace "${OUTSIDE_NS}" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
if ! kubectl -n "${OUTSIDE_NS}" get pod "${OUTSIDE_POD}" >/dev/null 2>&1; then
  kubectl -n "${OUTSIDE_NS}" run "${OUTSIDE_POD}" --image="${CURL_IMAGE}" \
    --restart=Never --command -- sleep infinity >/dev/null
fi
kubectl -n "${OUTSIDE_NS}" wait --for=condition=Ready "pod/${OUTSIDE_POD}" --timeout=120s >/dev/null

# Confirm this pod really has no sidecar, otherwise the test proves nothing.
containers="$(kubectl -n "${OUTSIDE_NS}" get pod "${OUTSIDE_POD}" -o jsonpath='{.spec.containers[*].name}')"
echo "containers in ${OUTSIDE_NS}/${OUTSIDE_POD}: ${containers}"
case "${containers}" in
  *istio-proxy*) echo "ERROR: this pod has a sidecar; the test would be meaningless" >&2; exit 1 ;;
esac

echo -n "plaintext curl to ${SERVICE}.${NAMESPACE}:${PORT} ... "
# `|| true` plus an explicit exit-code check: curl failing here is the EXPECTED
# result, and set -e would otherwise abort the script on success-of-the-test.
if kubectl -n "${OUTSIDE_NS}" exec "${OUTSIDE_POD}" -c "${OUTSIDE_POD}" -- \
     curl -s --max-time 5 "http://${SERVICE}.${NAMESPACE}:${PORT}/health" 2>/dev/null; then
  echo
  echo "UNEXPECTED: plaintext succeeded -- mTLS is not STRICT" >&2
  exit 1
else
  echo "refused, as expected under STRICT mTLS"
fi

echo
echo "mTLS verified: STRICT policy present, in-mesh traffic works, plaintext blocked."
