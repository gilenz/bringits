#!/usr/bin/env bash
# Prove the service actually answers: /health returns ok, /metrics returns
# Prometheus text. Run from inside the mesh so it exercises the real path.
set -euo pipefail

NAMESPACE="${NAMESPACE:-app}"
SERVICE="${SERVICE:-app}"
PORT="${PORT:-8080}"
CURL_POD="${CURL_POD:-curl-client}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
. "${REPO_ROOT}/scripts/lib.sh"

ensure_curl_pod

echo ">> GET /health"
health="$(incluster_curl "http://${SERVICE}:${PORT}/health")"
echo "${health}"
# grep -q: quiet, exit status only. With set -e a non-match aborts the script,
# so this line IS the assertion.
echo "${health}" | grep -q '"status":"ok"'

echo
echo ">> GET /ready"
ready="$(incluster_curl "http://${SERVICE}:${PORT}/ready")"
echo "${ready}"
echo "${ready}" | grep -q '"status":"ready"'

echo
echo ">> GET /metrics (first lines of Prometheus output)"
metrics="$(incluster_curl "http://${SERVICE}:${PORT}/metrics")"
echo "${metrics}" | grep -E '^app_' | head -5
# A valid Prometheus exposition always carries HELP/TYPE comment lines.
echo "${metrics}" | grep -q '^# HELP app_requests_total'
echo "${metrics}" | grep -q '^# TYPE app_requests_total counter'

echo
echo "smoke OK: /health, /ready and /metrics all answered"
